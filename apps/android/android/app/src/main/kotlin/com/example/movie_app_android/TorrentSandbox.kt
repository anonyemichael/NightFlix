package com.example.movie_app_android

import android.app.DownloadManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.provider.DocumentsContract
import android.os.Environment
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import org.libtorrent4j.AddTorrentParams
import org.libtorrent4j.Priority
import org.libtorrent4j.SessionHandle
import org.libtorrent4j.SessionManager
import org.libtorrent4j.SessionParams
import org.libtorrent4j.SettingsPack
import org.libtorrent4j.Sha1Hash
import org.libtorrent4j.TorrentHandle
import org.libtorrent4j.swig.settings_pack
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * The torrent sandbox: one libtorrent session living in the app process.
 *
 * - Streams are written to a private, size-capped cache the user never sees.
 * - Downloads go to Download/NightFlix (falling back to app storage when the
 *   OS refuses direct writes there).
 * - A "Wi-Fi only" guard pauses the whole session on metered networks.
 * - Watching uses piece deadlines: whatever byte range the player asks for is
 *   fetched first, so seeking works before the file is complete.
 */
object TorrentSandbox {
    private const val TAG = "NightFlixSandbox"
    // Launch playback as soon as the first 1 MB is on disk; container tail &
    // upcoming chunks download in parallel so startup never blocks 40s on one rare tail piece.
    private const val HEAD_BYTES = 1L * 1024 * 1024
    // Parallel sliding read-ahead window so libtorrent fetches upcoming chunks concurrently from multiple peers.
    private const val READ_AHEAD_BYTES = 24L * 1024 * 1024
    private const val STREAM_CACHE_LIMIT = 8L * 1024 * 1024 * 1024

    /**
     * One job per (torrent, file). Season packs hold many episodes in one
     * torrent, so streaming E05 and downloading E06 are separate jobs sharing
     * one libtorrent handle; file priorities are the union of their files.
     */
    data class Job(
        val id: String,            // "<hash>-<fileIdx>" or "<hash>-a" (auto-pick / whole torrent)
        val hash: String,
        val magnet: String,
        var mode: String,          // "stream" | "download"
        val wantIdx: Int?,
        val wantName: String?,
        val addedAt: Long,
        var fileIndex: Int = -1,
        var configured: Boolean = false,
    )

    private lateinit var appContext: Context
    private var session: SessionManager? = null
    private val jobs = ConcurrentHashMap<String, Job>()
    private val prefs by lazy { appContext.getSharedPreferences("nightflix_sandbox", Context.MODE_PRIVATE) }

    lateinit var streamDir: File
        private set
    lateinit var downloadDir: File
        private set

    @Volatile var wifiOnly = false
        private set
    @Volatile private var onMetered = false
    var maxConcurrent = 3
        private set
    var speedLimitKBps = 0
        private set
    var autoExport = true
        private set

    @Synchronized
    fun start(context: Context) {
        if (session != null) return
        appContext = context.applicationContext
        streamDir = File(appContext.externalCacheDir ?: appContext.cacheDir, "streams").apply { mkdirs() }
        downloadDir = pickDownloadDir()
        wifiOnly = prefs.getBoolean("wifiOnly", false)
        maxConcurrent = prefs.getInt("maxConcurrent", 3)
        speedLimitKBps = prefs.getInt("speedLimitKBps", 0)
        autoExport = prefs.getBoolean("autoExport", true)

        val sp = SettingsPack()
        sp.setBoolean(settings_pack.bool_types.enable_dht.swigValue(), true)
        sp.setBoolean(settings_pack.bool_types.enable_lsd.swigValue(), true)
        sp.setBoolean(settings_pack.bool_types.enable_upnp.swigValue(), true)
        sp.setBoolean(settings_pack.bool_types.enable_natpmp.swigValue(), true)
        sp.setBoolean(settings_pack.bool_types.announce_to_all_trackers.swigValue(), true)
        sp.setBoolean(settings_pack.bool_types.announce_to_all_tiers.swigValue(), true)
        sp.connectionsLimit(300)
        sp.activeDownloads(maxConcurrent)
        sp.downloadRateLimit(speedLimitKBps * 1024)
        sp.setDhtBootstrapNodes("dht.libtorrent.org:25401,router.bittorrent.com:6881,dht.transmissionbt.com:6881,router.utorrent.com:6881")
        val s = SessionManager(false)
        s.start(SessionParams(sp))
        session = s

        restoreJobs()
        pruneStreamCache()
        watchNetwork()
        Log.i(TAG, "Sandbox started. downloads=$downloadDir streams=$streamDir")
    }

    /** Download/NightFlix if the OS lets us write there directly, else app storage. */
    private fun pickDownloadDir(): File {
        val public = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "NightFlix")
        try {
            public.mkdirs()
            val probe = File(public, ".nightflix-write-test")
            probe.writeText("ok")
            probe.delete()
            return public
        } catch (e: Exception) {
            Log.w(TAG, "Public Downloads not writable (${e.message}); using app storage")
        }
        return File(appContext.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "NightFlix").apply { mkdirs() }
    }

    private fun handle(hash: String): TorrentHandle? =
        session?.find(Sha1Hash.parseHex(hash))?.takeIf { it.isValid }

    private fun hashOf(magnet: String): String =
        AddTorrentParams.parseMagnetUri(magnet).infoHashes.best.toHex().lowercase()

    // ── Adding ───────────────────────────────────────────────────────
    private fun jobId(hash: String, wantIdx: Int?) = "$hash-${wantIdx ?: "a"}"

    @Synchronized
    fun add(magnet: String, mode: String, wantIdx: Int?, wantName: String?): Map<String, Any?> {
        val s = session ?: return mapOf("error" to "sandbox not running")
        val hash = hashOf(magnet)
        val id = jobId(hash, wantIdx)
        val existing = jobs[id]
        if (existing != null) {
            // Watching something then choosing Download: keep the data, move it to Downloads
            if (existing.mode == "stream" && mode == "download") {
                existing.mode = "download"
                handle(hash)?.moveStorage(downloadDir.absolutePath)
                persist()
                SandboxService.ensureRunning(appContext)
            }
            return mapOf("hash" to id, "existing" to true)
        }
        val job = Job(id, hash, magnet, mode, wantIdx, wantName, System.currentTimeMillis())
        val sharing = jobs.values.any { it.hash == hash }
        jobs[id] = job
        if (sharing) {
            // Same torrent already loaded (another episode of the pack): reuse the handle.
            // Downloads must land in Downloads, so a stream-only handle moves there.
            val h = handle(hash)
            if (h != null) {
                if (mode == "download" && h.savePath() != downloadDir.absolutePath) h.moveStorage(downloadDir.absolutePath)
                if (h.torrentFile() != null) configure(job, h)
            }
        } else {
            val params = AddTorrentParams.parseMagnetUri(magnet)
            params.savePath = (if (mode == "stream") streamDir else downloadDir).absolutePath
            SessionHandle(s.swig()).asyncAddTorrent(params)
        }
        persist()
        if (mode == "download" || mode == "stream") SandboxService.ensureRunning(appContext)
        return mapOf("hash" to id, "existing" to false)
    }

    /** Files every job on this torrent needs; null = keep the whole torrent. */
    private fun applyPriorities(hash: String, h: TorrentHandle) {
        val n = h.torrentFile()?.files()?.numFiles() ?: return
        val mine = jobs.values.filter { it.hash == hash }
        if (mine.any { it.mode == "download" && it.wantIdx == null && it.wantName == null }) {
            h.prioritizeFiles(Array(n) { Priority.DEFAULT })
            return
        }
        val wanted = mine.mapNotNull { j -> j.fileIndex.takeIf { it in 0 until n } }.toSet()
        if (wanted.isNotEmpty()) h.prioritizeFiles(Array(n) { if (it in wanted) Priority.DEFAULT else Priority.IGNORE })
    }

    /** Once metadata arrives: pick the file, skip the rest, front-load what playback needs. */
    private fun configure(job: Job, h: TorrentHandle) {
        val ti = h.torrentFile() ?: return
        val fs = ti.files()
        val n = fs.numFiles()
        var idx = job.wantIdx?.takeIf { it in 0 until n } ?: -1
        if (idx < 0 && !job.wantName.isNullOrBlank()) {
            val clean = { s: String -> s.lowercase().replace(Regex("[^a-z0-9]"), "") }
            val target = clean(job.wantName)
            idx = (0 until n).firstOrNull { clean(fs.fileName(it)).let { f -> f == target || f.contains(target) } } ?: -1
            // Fallback: match SxxExx / episode token inside multi-episode packs
            if (idx < 0) {
                val se = Regex("s(\\d{1,2})e(\\d{1,3})", RegexOption.IGNORE_CASE).find(job.wantName)
                if (se != null) {
                    val sNum = se.groupValues[1].toIntOrNull()
                    val eNum = se.groupValues[2].toIntOrNull()
                    if (sNum != null && eNum != null) {
                        val pat = Regex("s0*${sNum}e0*${eNum}(?!\\d)", RegexOption.IGNORE_CASE)
                        idx = (0 until n).firstOrNull { VIDEO.containsMatchIn(fs.fileName(it)) && pat.containsMatchIn(fs.fileName(it)) } ?: -1
                    }
                }
            }
        }
        if (idx < 0) {
            val videos = (0 until n).filter { VIDEO.containsMatchIn(fs.fileName(it)) }
            idx = (videos.ifEmpty { (0 until n).toList() }).maxByOrNull { fs.fileSize(it) } ?: 0
        }
        job.fileIndex = idx
        // A download without a chosen file keeps the whole torrent (e.g. a season pack)
        applyPriorities(job.hash, h)
        if (job.mode == "stream") {
            h.setFlags(org.libtorrent4j.TorrentFlags.SEQUENTIAL_DOWNLOAD)
            val pl = ti.pieceLength().toLong().coerceAtLeast(1L)
            val off = fs.fileOffset(idx)
            val len = fs.fileSize(idx)
            if (len > 0) {
                val first = (off / pl).toInt()
                val last = ((off + len - 1) / pl).toInt()
                val headLast = minOf(last, ((off + minOf(HEAD_BYTES, len) - 1) / pl).toInt())
                // During startup, focus 100% of peer bandwidth on head + tail (moov/cues)
                // so playback starts fast instead of diluting speed across 24 MB ahead.
                // Once headReady is true, ensureRange() opens the full parallel read-ahead window.
                for ((k, p) in (first..headLast).withIndex()) {
                    h.setPieceDeadline(p, 100 + k * 50)
                }
                if (last > headLast) {
                    h.setPieceDeadline(last, 120) // MP4 moov atom / MKV cues
                }
            }
        }
        job.configured = true
        persist()
    }

    // ── Status ───────────────────────────────────────────────────────
    fun status(id: String): Map<String, Any?> {
        val job = jobs[id] ?: return mapOf("state" to "unknown")
        val h = handle(job.hash) ?: return mapOf("state" to "starting", "hash" to id, "mode" to job.mode)
        val st = h.status()
        val base = mutableMapOf<String, Any?>(
            "hash" to id, "infoHash" to job.hash, "mode" to job.mode, "magnet" to job.magnet, "addedAt" to job.addedAt,
            "peers" to st.numPeers(), "seeds" to st.numSeeds(),
            "speed" to st.downloadPayloadRate(), "upSpeed" to st.uploadPayloadRate(),
            "paused" to (h.getFlags().and_(org.libtorrent4j.TorrentFlags.PAUSED).to_int() != 0),
            "sessionPaused" to (session?.isPaused ?: false),
            "error" to st.errorCode()?.takeIf { it.isError }?.message,
            "name" to (st.name() ?: job.wantName ?: "Fetching torrent info"),
        )
        if (!st.hasMetadata()) return base + ("state" to "metadata")
        if (!job.configured) configure(job, h)
        val ti = h.torrentFile() ?: return base + ("state" to "metadata")
        val fs = ti.files()
        val idx = job.fileIndex
        if (idx !in 0 until fs.numFiles()) return base + ("state" to "metadata")
        val fileLen = fs.fileSize(idx)
        val done = h.fileProgress(TorrentHandle.PIECE_GRANULARITY).getOrElse(idx) { 0L }.coerceAtMost(fileLen)
        val pl = ti.pieceLength().toLong().coerceAtLeast(1L)
        val off = fs.fileOffset(idx)
        val firstPiece = (off / pl).toInt()
        val lastPiece = if (fileLen > 0) ((off + fileLen - 1) / pl).toInt() else firstPiece
        val headEnd = off + minOf(HEAD_BYTES, fileLen.coerceAtLeast(1L)) - 1
        val headLastPiece = (headEnd / pl).toInt().coerceAtMost(lastPiece)
        val totalHeadPieces = (headLastPiece - firstPiece + 1).coerceAtLeast(1)
        val readyHeadPieces = (firstPiece..headLastPiece).count { h.havePiece(it) }
        val headPiecesReady = readyHeadPieces == totalHeadPieces
        val tailReady = fileLen <= HEAD_BYTES || h.havePiece(lastPiece)
        // Do NOT block startup waiting 40s for a single tail piece (MKV and faststart MP4
        // play straight from piece 0; if an MP4 needs a trailing moov atom, ensureRange fetches it).
        val headReady = headPiecesReady
        val headPct = if (headReady) 100 else ((readyHeadPieces * 100) / totalHeadPieces).coerceIn(0, 99)
        // Whole-torrent jobs count the torrent; per-file jobs count only their file
        // (other episodes of the pack may be downloading on the same handle)
        val whole = job.mode == "download" && job.wantIdx == null && job.wantName == null
        val wanted = if (whole) st.totalWanted() else fileLen
        val wantedDone = if (whole) st.totalWantedDone() else done
        val rate = st.downloadPayloadRate()
        return base + mapOf(
            "state" to "ready",
            "name" to fs.fileName(idx),
            "torrentName" to ti.name(),
            "fileIndex" to idx,
            "fileCount" to fs.numFiles(),
            "path" to fs.filePath(idx, h.savePath()),
            "length" to fileLen,
            "downloaded" to done,
            "wanted" to wanted,
            "wantedDone" to wantedDone,
            "progress" to if (wanted > 0) wantedDone.toDouble() / wanted else 0.0,
            "finished" to (wanted > 0 && wantedDone >= wanted),
            "headReady" to headReady,
            "tailReady" to tailReady,
            "headPct" to headPct,
            "headBytes" to HEAD_BYTES,
            "eta" to if (rate > 0) (wanted - wantedDone) / rate else -1,
        )
    }

    fun list(): List<Map<String, Any?>> = jobs.keys.map { status(it) }

    /**
     * True when bytes [start, end] of the job's file are on disk. If not, give
     * those pieces (plus some read-ahead) tight deadlines so they come next.
     */
    fun ensureRange(id: String, start: Long, end: Long): Boolean {
        val job = jobs[id] ?: return false
        val h = handle(job.hash) ?: return false
        val ti = h.torrentFile() ?: return false
        if (job.fileIndex < 0) return false
        val fs = ti.files()
        val pl = ti.pieceLength().toLong().coerceAtLeast(1L)
        val off = fs.fileOffset(job.fileIndex)
        val fileEnd = off + fs.fileSize(job.fileIndex) - 1
        val first = ((off + start) / pl).toInt()
        val last = ((off + end).coerceAtMost(fileEnd) / pl).toInt()
        val have = (first..last).all { h.havePiece(it) }
        // Always keep the parallel read-ahead window populated across peers,
        // even when the requested chunk itself is already on disk.
        val aheadLast = ((off + end + READ_AHEAD_BYTES).coerceAtMost(fileEnd) / pl).toInt()
        var k = 0
        for (p in first..aheadLast) {
            if (!h.havePiece(p)) {
                val deadline = if (p <= last) 100 + k++ * 60 else 250 + k++ * 80
                h.setPieceDeadline(p, deadline)
            }
        }
        return have
    }

    // ── Control ──────────────────────────────────────────────────────
    // Pausing acts on the shared handle (libtorrent pauses whole torrents)
    private fun handleOf(id: String) = jobs[id]?.let { handle(it.hash) }
    fun pause(id: String) { handleOf(id)?.let { it.unsetFlags(org.libtorrent4j.TorrentFlags.AUTO_MANAGED); it.pause() } }
    fun resume(id: String) { handleOf(id)?.let { it.setFlags(org.libtorrent4j.TorrentFlags.AUTO_MANAGED); it.resume() } }
    fun pauseAll() { jobs.keys.forEach { if (jobs[it]?.mode == "download") pause(it) } }
    fun resumeAll() { jobs.keys.forEach { if (jobs[it]?.mode == "download") resume(it) } }

    @Synchronized
    fun remove(id: String, deleteFiles: Boolean) {
        val job = jobs.remove(id) ?: return
        val h = handle(job.hash)
        if (h != null) {
            if (jobs.values.none { it.hash == job.hash }) {
                if (deleteFiles) session?.remove(h, SessionHandle.DELETE_FILES) else session?.remove(h)
            } else {
                // Other episodes still use this torrent: just stop fetching this file
                applyPriorities(job.hash, h)
                if (deleteFiles && job.fileIndex >= 0) {
                    h.torrentFile()?.let { ti -> File(ti.files().filePath(job.fileIndex, h.savePath())).delete() }
                }
            }
        }
        persist()
    }

    /** Streams nobody is watching are dropped (their cache is pruned later). */
    fun dropIdleStreams(activeIds: Set<String>) {
        jobs.values.filter { it.mode == "stream" && it.id !in activeIds }.forEach { remove(it.id, false) }
    }

    fun applySettings(maxConcurrent: Int?, speedLimitKBps: Int?, wifiOnly: Boolean?, autoExport: Boolean? = null) {
        val s = session ?: return
        maxConcurrent?.let { this.maxConcurrent = it.coerceIn(1, 10); s.maxActiveDownloads(this.maxConcurrent) }
        speedLimitKBps?.let { this.speedLimitKBps = it.coerceAtLeast(0); s.downloadRateLimit(this.speedLimitKBps * 1024) }
        wifiOnly?.let { this.wifiOnly = it }
        autoExport?.let { this.autoExport = it }
        prefs.edit()
            .putInt("maxConcurrent", this.maxConcurrent)
            .putInt("speedLimitKBps", this.speedLimitKBps)
            .putBoolean("wifiOnly", this.wifiOnly)
            .putBoolean("autoExport", this.autoExport)
            .apply()
        applyNetworkGuard()
    }

    fun setExportTreeUri(uri: String) {
        val parsed = Uri.parse(uri)
        require(parsed.scheme == "content") { "A valid Android folder must be selected" }
        val old = prefs.getString("exportTreeUri", null)?.let(Uri::parse)
        if (old != null && old != parsed) {
            runCatching {
                appContext.contentResolver.releasePersistableUriPermission(
                    old, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            }
        }
        prefs.edit().putString("exportTreeUri", uri).apply()
    }

    private fun exportTreeUri(): Uri? {
        val uri = prefs.getString("exportTreeUri", null)?.let(Uri::parse) ?: return null
        val stillGranted = appContext.contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isWritePermission
        }
        return uri.takeIf { stillGranted }
    }

    fun exportFile(sourcePath: String, displayName: String): Map<String, Any?> {
        val root = downloadDir.canonicalFile
        val source = File(sourcePath).canonicalFile
        require(source.isFile && source.path.startsWith(root.path + File.separator)) {
            "Only completed files inside the NightFlix download folder can be exported"
        }
        require(source.length() > 0 && VIDEO.containsMatchIn(source.name)) {
            "The selected item is not a completed video file"
        }
        val tree = exportTreeUri()
            ?: throw IllegalStateException("Choose an export folder in Settings first")
        val requestedName = safeDownloadFileName(displayName.ifBlank { source.name })
        val safeName = if (VIDEO.containsMatchIn(requestedName)) requestedName else "$requestedName.${source.extension.lowercase()}"
        val ext = safeName.substringAfterLast('.', "").lowercase()
        val mime = when (ext) {
            "mkv" -> "video/x-matroska"
            "mp4", "m4v" -> "video/mp4"
            "webm" -> "video/webm"
            "avi" -> "video/x-msvideo"
            "mov" -> "video/quicktime"
            "ts" -> "video/mp2t"
            else -> "application/octet-stream"
        }
        val resolver = appContext.contentResolver
        val rootDocument = DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree)
        )
        val destination = DocumentsContract.createDocument(resolver, rootDocument, mime, safeName)
            ?: throw IllegalStateException("Android could not create the exported file")
        try {
            resolver.openOutputStream(destination, "w")?.use { output ->
                source.inputStream().buffered().use { input -> output.buffered().use { input.copyTo(it) } }
            } ?: throw IllegalStateException("Android could not open the destination file")
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, destination) }
            throw e
        }
        return mapOf("status" to "success", "name" to safeName, "bytes" to source.length())
    }

    fun settings(): Map<String, Any?> = mapOf(
        "platform" to "android",
        "downloadDir" to downloadDir.absolutePath, "defaultDir" to downloadDir.absolutePath,
        "maxConcurrent" to maxConcurrent, "speedLimitKBps" to speedLimitKBps,
        "wifiOnly" to wifiOnly, "onMetered" to onMetered, "canChooseFolder" to true,
        "exportFolderConfigured" to (exportTreeUri() != null),
        "autoExport" to autoExport,
        "streamCacheDir" to streamDir.absolutePath,
    )

    fun hasActiveDownloads(): Boolean =
        jobs.values.any { it.mode == "download" && status(it.id)["finished"] != true }

    fun hasActiveStreams(): Boolean =
        jobs.values.any { it.mode == "stream" }

    fun totalSpeed(): Int = session?.downloadRate()?.toInt() ?: 0

    // ── Wi-Fi only guard ─────────────────────────────────────────────
    private fun watchNetwork() {
        val cm = appContext.getSystemService(ConnectivityManager::class.java) ?: return
        // Initialize immediately instead of waiting for the first capability change event.
        cm.activeNetwork?.let { network ->
            cm.getNetworkCapabilities(network)?.let { caps ->
                onMetered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                applyNetworkGuard()
            }
        }
        cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                onMetered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                applyNetworkGuard()
            }
        })
    }

    private fun applyNetworkGuard() {
        val s = session ?: return
        if (wifiOnly && onMetered) { if (!s.isPaused) s.pause() } else if (s.isPaused) s.resume()
    }

    // ── Persistence: downloads survive app restarts ──────────────────
    private fun persist() {
        val arr = JSONArray()
        jobs.values.filter { it.mode == "download" }.forEach {
            arr.put(JSONObject().put("hash", it.hash).put("magnet", it.magnet).put("wantIdx", it.wantIdx ?: -1)
                .put("wantName", it.wantName ?: "").put("addedAt", it.addedAt))
        }
        prefs.edit().putString("jobs", arr.toString()).apply()
    }

    private fun restoreJobs() {
        val s = session ?: return
        val arr = try { JSONArray(prefs.getString("jobs", "[]")) } catch (e: Exception) { JSONArray() }
        val added = mutableSetOf<String>()
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            val idx = o.optInt("wantIdx", -1).takeIf { it >= 0 }
            val hash = o.getString("hash").substringBefore('-') // older saves stored the bare hash
            val job = Job(jobId(hash, idx), hash, o.getString("magnet"), "download", idx,
                o.optString("wantName").ifBlank { null }, o.optLong("addedAt"))
            jobs[job.id] = job
            if (added.add(hash)) { // one handle per torrent, however many episodes
                val params = AddTorrentParams.parseMagnetUri(job.magnet)
                params.savePath = downloadDir.absolutePath
                SessionHandle(s.swig()).asyncAddTorrent(params)
            }
        }
        if (jobs.isNotEmpty()) SandboxService.ensureRunning(appContext)
    }

    private fun pruneStreamCache() {
        val items = streamDir.listFiles()?.sortedBy { it.lastModified() } ?: return
        var total = items.sumOf { it.walkTopDown().filter { f -> f.isFile }.sumOf { f -> f.length() } }
        for (f in items) {
            if (total <= STREAM_CACHE_LIMIT) break
            val size = f.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            f.deleteRecursively()
            total -= size
        }
    }

    // ── Direct (HTTP) downloads go through Android's DownloadManager ──
    private fun safeDownloadFileName(input: String): String {
        val cleaned = input
            .replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]+"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .trim('.')
        require(cleaned.isNotBlank() && cleaned != "." && cleaned != "..") { "A valid download filename is required" }
        return cleaned.take(180)
    }

    fun httpDownload(url: String, fileName: String, headers: Map<String, String>): Long {
        val uri = Uri.parse(url)
        require(uri.scheme.equals("https", true) || uri.scheme.equals("http", true)) {
            "Only HTTP and HTTPS download URLs are supported"
        }
        require(!uri.host.isNullOrBlank() && uri.userInfo == null) { "The download URL is invalid" }
        require(!uri.host.equals("localhost", true) && uri.host != "127.0.0.1" && uri.host != "::1") {
            "Local device URLs cannot be downloaded"
        }
        val safeName = safeDownloadFileName(fileName)
        headers.forEach { (key, value) ->
            require(key.matches(Regex("[!#$%&'*+.^_\u0060|~0-9A-Za-z-]{1,80}"))) { "Invalid download header" }
            require(value.length <= 4096 && !value.contains('\r') && !value.contains('\n')) {
                "Invalid download header value"
            }
        }
        val dm = appContext.getSystemService(DownloadManager::class.java)
        val req = DownloadManager.Request(uri)
            .setTitle(safeName)
            .setDescription("NightFlix")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, "NightFlix/$safeName")
            .setAllowedOverMetered(!wifiOnly)
        headers.forEach { (k, v) -> req.addRequestHeader(k, v) }
        val id = dm.enqueue(req)
        val ids = JSONArray(prefs.getString("httpIds", "[]")).put(id)
        prefs.edit().putString("httpIds", ids.toString()).apply()
        return id
    }

    fun httpList(): List<Map<String, Any?>> {
        val dm = appContext.getSystemService(DownloadManager::class.java)
        val ids = JSONArray(prefs.getString("httpIds", "[]"))
        if (ids.length() == 0) return emptyList()
        val out = mutableListOf<Map<String, Any?>>()
        val q = DownloadManager.Query().setFilterById(*LongArray(ids.length()) { ids.getLong(it) })
        dm.query(q)?.use { c ->
            while (c.moveToNext()) {
                val col = { n: String -> c.getColumnIndex(n) }
                out += mapOf(
                    "id" to c.getLong(col(DownloadManager.COLUMN_ID)),
                    "name" to c.getString(col(DownloadManager.COLUMN_TITLE)),
                    "status" to c.getInt(col(DownloadManager.COLUMN_STATUS)),
                    "reason" to c.getInt(col(DownloadManager.COLUMN_REASON)),
                    "total" to c.getLong(col(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                    "done" to c.getLong(col(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                    "uri" to c.getString(col(DownloadManager.COLUMN_LOCAL_URI)),
                )
            }
        }
        return out
    }

    fun httpRemove(id: Long) {
        appContext.getSystemService(DownloadManager::class.java).remove(id)
        val ids = JSONArray(prefs.getString("httpIds", "[]"))
        val kept = JSONArray()
        for (i in 0 until ids.length()) if (ids.getLong(i) != id) kept.put(ids.getLong(i))
        prefs.edit().putString("httpIds", kept.toString()).apply()
    }

    private val VIDEO = Regex("\\.(mkv|mp4|webm|avi|m4v|mov|ts)$", RegexOption.IGNORE_CASE)
}

package com.example.movie_app_android

import android.app.DownloadManager
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // Separate executors so heavy I/O (exportFile, httpList) never starves live streaming.
    private val streamExecutor = Executors.newFixedThreadPool(4)
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private var sandboxChannel: MethodChannel? = null
    private var pendingFolderResult: MethodChannel.Result? = null
    private val chooseFolderRequest = 7314

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 13+: needed for the download progress notification
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    @Deprecated("Deprecated in Android API  Activity Result migration can follow separately")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != chooseFolderRequest) return
        val pending = pendingFolderResult
        pendingFolderResult = null
        if (resultCode != RESULT_OK || data?.data == null) {
            pending?.success(mapOf("status" to "cancelled"))
            return
        }
        val uri: Uri = data.data!!
        try {
            val flags = data.flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            contentResolver.takePersistableUriPermission(uri, flags)
            TorrentSandbox.setExportTreeUri(uri.toString())
            pending?.success(mapOf("status" to "success", "configured" to true))
        } catch (e: Exception) {
            pending?.error("folder_permission", e.message, null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TorrentSandbox.start(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nightflix/player").setMethodCallHandler { call, result ->
            when (call.method) {
                "playerOrientation" -> {
                    requestedOrientation = when (call.argument<String>("mode")) {
                        "sensor" -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
                        "landscape" -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                        else -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                    }
                    result.success(true)
                }
                "getVolume" -> {
                    val audio = getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
                    val max = audio.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    result.success(audio.getStreamVolume(android.media.AudioManager.STREAM_MUSIC).toDouble() / max)
                }
                "setVolume" -> {
                    val audio = getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
                    val max = audio.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                    val value = (call.argument<Number>("value")?.toFloat() ?: 0f).coerceIn(0f, 1f)
                    try {
                        audio.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, (value * max).toInt(), 0)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("volume", e.message, null)
                    }
                }
                "getBrightness" -> {
                    val current = window.attributes.screenBrightness
                    val brightness = if (current >= 0f) current else
                        Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255f
                    result.success(brightness.toDouble())
                }
                "setBrightness" -> {
                    val value = (call.argument<Number>("value")?.toFloat() ?: 0.5f).coerceIn(0.02f, 1f)
                    runOnUiThread {
                        val attributes = window.attributes
                        attributes.screenBrightness = value
                        window.attributes = attributes
                        result.success(true)
                    }
                }
                "restoreBrightness" -> {
                    runOnUiThread {
                        val attributes = window.attributes
                        attributes.screenBrightness = -1f
                        window.attributes = attributes
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }

        sandboxChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nightflix/sandbox")
        sandboxChannel!!.setMethodCallHandler { call, result ->
            if (call.method == "chooseExportFolder") {
                runOnUiThread {
                    if (pendingFolderResult != null) {
                        result.error("busy", "A folder selection is already open", null)
                    } else {
                        pendingFolderResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                        startActivityForResult(intent, chooseFolderRequest)
                    }
                }
                return@setMethodCallHandler
            }
            val executor = when (call.method) {
                "ensureRange", "status", "add", "remove", "dropIdleStreams" -> streamExecutor
                else -> ioExecutor
            }
            executor.execute {
                try {
                    val a = { k: String -> call.argument<Any>(k) }
                    val value: Any? = when (call.method) {
                        "startDirectDownloadService" -> { SandboxService.ensureRunning(applicationContext, true); true }
                        "stopDirectDownloadService" -> { SandboxService.ensureRunning(applicationContext, false); true }
                        "add" -> TorrentSandbox.add(a("magnet") as String, a("mode") as String,
                            (a("fileIdx") as? Number)?.toInt(), a("name") as? String)
                        "status" -> TorrentSandbox.status(a("hash") as String)
                        "list" -> TorrentSandbox.list()
                        "ensureRange" -> TorrentSandbox.ensureRange(a("hash") as String,
                            (a("start") as Number).toLong(), (a("end") as Number).toLong())
                        "pause" -> { TorrentSandbox.pause(a("hash") as String); true }
                        "resume" -> { TorrentSandbox.resume(a("hash") as String); true }
                        "pauseAll" -> { TorrentSandbox.pauseAll(); true }
                        "resumeAll" -> { TorrentSandbox.resumeAll(); true }
                        "remove" -> { TorrentSandbox.remove(a("hash") as String, a("deleteFiles") == true); true }
                        "dropIdleStreams" -> {
                            @Suppress("UNCHECKED_CAST")
                            TorrentSandbox.dropIdleStreams(((a("keep") as? List<String>) ?: emptyList()).toSet()); true
                        }
                        "settings" -> TorrentSandbox.settings()
                        "applySettings" -> {
                            TorrentSandbox.applySettings(
                                (a("maxConcurrent") as? Number)?.toInt(),
                                (a("speedLimitKBps") as? Number)?.toInt(),
                                a("wifiOnly") as? Boolean,
                                a("autoExport") as? Boolean,
                            )
                            TorrentSandbox.settings()
                        }
                        "httpDownload" -> {
                            @Suppress("UNCHECKED_CAST")
                            TorrentSandbox.httpDownload(a("url") as String, a("name") as String,
                                (a("headers") as? Map<String, String>) ?: emptyMap())
                        }
                        "httpList" -> TorrentSandbox.httpList()
                        "exportFile" -> TorrentSandbox.exportFile(a("path") as String, a("name") as? String ?: "")
                        "httpRemove" -> { TorrentSandbox.httpRemove((a("id") as Number).toLong()); true }
                        "openDownloads" -> {
                            runOnUiThread {
                                startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            }
                            true
                        }
                        else -> throw IllegalArgumentException("Unknown method ${call.method}")
                    }
                    runOnUiThread { result.success(value) }
                } catch (e: Exception) {
                    runOnUiThread { result.error("sandbox", e.message, null) }
                }
            }
        }
    }
}

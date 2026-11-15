package com.example.movie_app_android

import android.app.DownloadManager
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // libtorrent calls can block briefly; keep them off the UI thread
    private val worker = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 13+: needed for the download progress notification
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TorrentSandbox.start(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nightflix/sandbox").setMethodCallHandler { call, result ->
            worker.execute {
                try {
                    val a = { k: String -> call.argument<Any>(k) }
                    val value: Any? = when (call.method) {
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
                            TorrentSandbox.applySettings((a("maxConcurrent") as? Number)?.toInt(),
                                (a("speedLimitKBps") as? Number)?.toInt(), a("wifiOnly") as? Boolean)
                            TorrentSandbox.settings()
                        }
                        "httpDownload" -> {
                            @Suppress("UNCHECKED_CAST")
                            TorrentSandbox.httpDownload(a("url") as String, a("name") as String,
                                (a("headers") as? Map<String, String>) ?: emptyMap())
                        }
                        "httpList" -> TorrentSandbox.httpList()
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

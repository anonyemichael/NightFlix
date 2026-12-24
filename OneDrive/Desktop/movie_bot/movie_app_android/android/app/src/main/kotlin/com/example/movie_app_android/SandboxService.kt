package com.example.movie_app_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Keeps the torrent sandbox alive while downloads run with the app in the
 * background, and shows their progress. Stops itself once nothing is left.
 */
class SandboxService : Service() {
    private var keepAliveForDirectTransfers = false
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            if (!TorrentSandbox.hasActiveDownloads() &&
                !TorrentSandbox.hasActiveStreams() &&
                !keepAliveForDirectTransfers) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return
            }
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, build())
            handler.postDelayed(this, 2000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        TorrentSandbox.start(applicationContext)
        val prefs = getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        if (intent?.hasExtra(EXTRA_DIRECT_TRANSFERS) == true) {
            keepAliveForDirectTransfers = intent.getBooleanExtra(EXTRA_DIRECT_TRANSFERS, false)
            prefs.edit().putBoolean(EXTRA_DIRECT_TRANSFERS, keepAliveForDirectTransfers).apply()
        } else {
            keepAliveForDirectTransfers = prefs.getBoolean(EXTRA_DIRECT_TRANSFERS, false)
        }
        createChannel()
        val n = build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, n)
        }
        handler.removeCallbacks(tick)
        handler.postDelayed(tick, 2000)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "NightFlix download progress"
                })
        }
    }

    private fun build(): Notification {
        val active = TorrentSandbox.list().filter { it["mode"] == "download" && it["finished"] != true }
        val speed = TorrentSandbox.totalSpeed()
        val pct = active.mapNotNull { (it["progress"] as? Double) }.average().takeIf { !it.isNaN() } ?: 0.0
        val title = when {
            active.isEmpty() && keepAliveForDirectTransfers -> "NightFlix download running"
            active.isEmpty() && TorrentSandbox.hasActiveStreams() -> "NightFlix streaming"
            active.isEmpty() -> "Downloads finished"
            active.size == 1 -> active[0]["name"]?.toString() ?: "Downloading"
            else -> "Downloading ${active.size} items"
        }
        val text = when {
            active.isEmpty() && keepAliveForDirectTransfers -> "Transfer running on this device"
            active.isEmpty() && TorrentSandbox.hasActiveStreams() -> "Buffering • ${formatSpeed(speed)}"
            TorrentSandbox.wifiOnly && (TorrentSandbox.settings()["onMetered"] == true) ->
                "Paused: waiting for Wi-Fi"
            else -> "${(pct * 100).toInt()}% • ${formatSpeed(speed)}"
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL)
                else @Suppress("DEPRECATION") Notification.Builder(this)
        return b.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setProgress(100, (pct * 100).toInt(), active.isEmpty())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .build()
    }

    private fun formatSpeed(b: Int): String = when {
        b >= 1024 * 1024 -> String.format("%.1f MB/s", b / 1048576.0)
        b >= 1024 -> "${b / 1024} KB/s"
        else -> "$b B/s"
    }

    companion object {
        private const val CHANNEL = "nightflix_downloads"
        private const val NOTIFICATION_ID = 4107
        private const val PREFERENCES = "nightflix_download_service"
        private const val EXTRA_DIRECT_TRANSFERS = "direct_transfers_active"

        fun ensureRunning(context: Context, directTransfersActive: Boolean = false) {
            val i = Intent(context, SandboxService::class.java)
                .putExtra(EXTRA_DIRECT_TRANSFERS, directTransfersActive)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i) else context.startService(i)
            } catch (e: Exception) {
                // Background-start restrictions: downloads still run while the app is open
                android.util.Log.w("NightFlixSandbox", "Could not start service: ${e.message}")
            }
        }
    }
}

package app.shiftstudy.mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/** One user-requested transfer, independent of the activity and its navigation stack. */
class UpdateDownloadService : Service() {
    companion object {
        internal const val CHANNEL = "studyshift_updates"
        private const val NOTICE = 78412
        private var active: String? = null
        private var failedKey: String? = null
        private var received = 0L
        private var current: UpdateDownloadService? = null

        // All calls are on the Android main thread, including engine callbacks.
        fun start(context: Context, manifest: String) {
            val key = JSONObject(manifest).getString("apkSha256")
            if (active == key) return
            check(active == null) { "An update is already downloading." }
            context.startForegroundService(
                Intent(context, UpdateDownloadService::class.java).putExtra("manifest", manifest),
            )
            failedKey = null
            active = key
            received = 0L
        }

        // Null means idle (a verified APK may exist), -1 means this attempt failed.
        fun progress(key: String): Long? = when (key) {
            active -> received
            failedKey -> -1L
            else -> null
        }

        fun cancel(key: String) {
            if (active != key) return
            current?.finish() ?: run { active = null }
        }
    }

    private var engine: FlutterEngine? = null
    private val handler = Handler(Looper.getMainLooper())
    private var lastPercent = -1
    private val manager get() = getSystemService(NotificationManager::class.java)

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        current = this
        try {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_LOW),
            )
            startForeground(NOTICE, notice(0))
            val manifest = requireNotNull(intent?.getStringExtra("manifest"))
            val json = JSONObject(manifest)
            if (active != json.getString("apkSha256")) {
                stopSelf(startId)
                return START_NOT_STICKY
            }
            val total = json.getLong("apkSizeBytes")
            require(total > 0)
            val directory = StudyShiftUpdateInstaller.updateDirectory(cacheDir)
            val worker = FlutterEngine(applicationContext, null, false)
            engine = worker
            MethodChannel(worker.dartExecutor.binaryMessenger, "app.shiftstudy/update_worker")
                .setMethodCallHandler { call, result ->
                    if (engine !== worker) return@setMethodCallHandler result.success(null)
                    when (call.method) {
                        "progress" -> {
                            received = (call.arguments as Number).toLong()
                            val percent = (received * 100 / total).toInt()
                            if (percent != lastPercent) {
                                lastPercent = percent
                                manager.notify(NOTICE, notice(percent))
                            }
                            result.success(null)
                        }
                        "done", "failed" -> {
                            result.success(null)
                            handler.post {
                                if (engine === worker) finish(failed = call.method == "failed")
                            }
                        }
                        else -> result.notImplemented()
                    }
                }
            worker.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                    "downloadStudyShiftUpdate",
                ),
                listOf(manifest, directory.absolutePath),
            )
            handler.postDelayed({ finish(failed = true) }, 30 * 60 * 1000L)
        } catch (_: Exception) {
            finish(failed = true)
        }
        return START_NOT_STICKY
    }

    private fun notice(percent: Int): Notification {
        val status = updateTransferStatus(percent)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("StudyShift update")
            .setContentText(status)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setProgress(100, percent, percent == 0 || percent == 100)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .apply {
                // A small update can finish before a deferred notification appears.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                }
            }
            .build()
    }

    private fun finish(failed: Boolean = false) {
        if (failed && current === this) failedKey = active
        releaseWorker()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun releaseWorker() {
        handler.removeCallbacksAndMessages(null)
        if (current === this) {
            active = null
            current = null
        }
        engine?.destroy()
        engine = null
    }

    override fun onTimeout(startId: Int, fgsType: Int) = finish(failed = true)

    override fun onDestroy() {
        releaseWorker()
        super.onDestroy()
    }
}

internal fun updateTransferStatus(percent: Int): String = when (percent) {
    0 -> "Starting download…"
    100 -> "Verifying download…"
    else -> "Downloading $percent%"
}

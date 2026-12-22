package app.shiftstudy.mobile

import android.Manifest
import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper

class UpdateInstallStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_INSTALL_STATUS) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirmation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                } ?: return
                confirmation.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(confirmation)
            }
            PackageInstaller.STATUS_SUCCESS -> {
                if (isOwnInstallSession(
                        context.packageName,
                        intent.getStringExtra(PackageInstaller.EXTRA_PACKAGE_NAME),
                        intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1),
                    )
                ) {
                    // Post first. A task can disappear between inspection and
                    // return, and Android may silently refuse the transition.
                    try {
                        notifyUpdateReady(context)
                    } catch (error: RuntimeException) {
                        // A notification failure must not interrupt foreground recovery.
                        android.util.Log.w("StudyShiftUpdate", "Open notification unavailable", error)
                    }
                    restoreAfterConfirmation(context)
                }
            }
            else -> {
                // Keep installer diagnostics local and content-free.
                context.getSharedPreferences("app_update_status", Context.MODE_PRIVATE)
                    .edit()
                    .putInt("last_install_status", intent.getIntExtra(
                        PackageInstaller.EXTRA_STATUS,
                        PackageInstaller.STATUS_FAILURE,
                    ))
                    .apply()
            }
        }
    }

    private fun restoreAfterConfirmation(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return
        val keyguard = context.getSystemService(KeyguardManager::class.java) ?: return
        if (keyguard.isKeyguardLocked) return
        val manager = context.getSystemService(ActivityManager::class.java) ?: return
        val launcher = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?.component ?: return
        // Android can report success before the confirmation screen has left.
        // Only the original task can be resumed while the installer exits.
        fun inspect(task: ActivityManager.AppTask, expectedId: Int? = null): Int? {
            try {
                val info = task.taskInfo ?: return null
                if (expectedId != null && expectedId != info.taskId) return null
                val top = info.topActivity ?: return null
                if (top.packageName != context.packageName || keyguard.isKeyguardLocked) return null
                val launcherOnTop = top == launcher || top.className == MainActivity::class.java.name
                if (canResumeTask(info.isVisible, info.isRunning, launcherOnTop)) {
                    task.moveToFront()
                } else if (shouldRecheck(info.isVisible, info.isRunning, launcherOnTop, info.taskId)) {
                    return info.taskId
                }
            } catch (_: SecurityException) {
                // The notification remains available when Android requires a tap.
            } catch (_: IllegalArgumentException) {
                // Package replacement may have removed the task.
            }
            return null
        }
        val task = try {
            val tasks = manager.appTasks
            tasks.singleOrNull() ?: tasks.singleOrNull { it.taskInfo?.isVisible == true } ?: return
        } catch (_: SecurityException) {
            return
        } catch (_: IllegalArgumentException) {
            return
        }
        val id = inspect(task) ?: return
        val pending = goAsync() ?: return
        val handler = Handler(Looper.getMainLooper())
        val started = android.os.SystemClock.uptimeMillis()
        fun queue(attempt: Int) {
            val delay = transitionDelay(attempt, android.os.SystemClock.uptimeMillis() - started)
            if (delay == null) {
                pending.finish()
                return
            }
            val queued = handler.postDelayed({
                var waiting = false
                try {
                    if (android.os.SystemClock.uptimeMillis() - started <= RETURN_WINDOW_MS) {
                        waiting = inspect(task, id) == id
                    }
                } finally {
                    if (waiting) queue(attempt + 1) else pending.finish()
                }
            }, delay)
            if (!queued) pending.finish()
        }
        queue(0)
    }

    private fun notifyUpdateReady(context: Context) {
        // A background start can be silently blocked. Let Android handle a user tap.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (!manager.areNotificationsEnabled()) return
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        val open = PendingIntent.getActivity(
            context, 0, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        try {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "App updates", NotificationManager.IMPORTANCE_LOW),
            )
            if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return
            val notification = Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("StudyShift updated")
                .setContentText("Tap to open StudyShift")
                .setContentIntent(open)
                .addAction(Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(context, android.R.drawable.ic_menu_view),
                    "Open StudyShift",
                    open,
                ).build())
                .setAutoCancel(true)
                .setTimeoutAfter(60 * 60 * 1000L)
                .build()
            manager.notify(CHANNEL, 0, notification)
        } catch (_: SecurityException) {
            // Permission was revoked during delivery. The launcher remains available.
        }
    }

    companion object {
        const val ACTION_INSTALL_STATUS = "app.shiftstudy.action.UPDATE_INSTALL_STATUS"
        // Share the download service's channel so the user's existing preference applies.
        private const val CHANNEL = UpdateDownloadService.CHANNEL

        // Stop as soon as the task closes, changes identity, or becomes visible.
        // No polling after the brief confirmation transition, even on a busy main thread.
        private const val RETURN_WINDOW_MS = 2000L
        private val recheckDelays = longArrayOf(250L, 500L, 1000L)

        internal fun transitionDelay(attempt: Int, elapsedMs: Long): Long? =
            recheckDelays.getOrNull(attempt)?.takeIf { elapsedMs in 0L..(RETURN_WINDOW_MS - it) }

        internal fun canResumeTask(visible: Boolean, running: Boolean, launcherOnTop: Boolean) =
            visible && running && launcherOnTop

        internal fun shouldRecheck(visible: Boolean, running: Boolean, launcherOnTop: Boolean, taskId: Int) =
            !visible && running && launcherOnTop && taskId >= 0

        internal fun isOwnInstallSession(app: String, installed: String?, sessionId: Int) =
            installed == app && sessionId >= 0

        internal fun dismissUpdateNotice(context: Context) {
            context.getSystemService(NotificationManager::class.java)?.cancel(CHANNEL, 0)
        }
    }
}

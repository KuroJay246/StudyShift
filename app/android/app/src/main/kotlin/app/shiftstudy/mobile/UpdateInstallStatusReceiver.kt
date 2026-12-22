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
                    notifyUpdateReady(context)
                    restoreVisibleTask(context)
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

    private fun restoreVisibleTask(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return
        val keyguard = context.getSystemService(KeyguardManager::class.java) ?: return
        if (keyguard.isKeyguardLocked) return
        val manager = context.getSystemService(ActivityManager::class.java) ?: return
        val launcher = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?.component ?: return
        // Only resume an existing, visible StudyShift launcher task. Never
        // bring a background task on top of Home or an unrelated application.
        try {
            val task = manager.appTasks.firstOrNull { candidate ->
                val info = candidate.taskInfo ?: return@firstOrNull false
                canResumeTask(
                    visible = info.isVisible,
                    running = info.isRunning,
                    launcherOnTop = info.topActivity == launcher ||
                        info.topActivity?.className == MainActivity::class.java.name,
                )
            }
            task?.moveToFront()
        } catch (_: SecurityException) {
            // Android requires a user gesture. The notification remains available.
        } catch (_: IllegalArgumentException) {
            // Package replacement may have already removed the old task.
        }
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

        internal fun canResumeTask(visible: Boolean, running: Boolean, launcherOnTop: Boolean) =
            visible && running && launcherOnTop

        internal fun isOwnInstallSession(app: String, installed: String?, sessionId: Int) =
            installed == app && sessionId >= 0

        internal fun dismissUpdateNotice(context: Context) {
            context.getSystemService(NotificationManager::class.java)?.cancel(CHANNEL, 0)
        }
    }
}

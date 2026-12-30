package app.shiftstudy.mobile

import android.app.AlarmManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver
import java.util.concurrent.Executor
import java.util.concurrent.Executors

private const val quickBootPowerOnAction = "android.intent.action.QUICKBOOT_POWERON"
private const val htcQuickBootPowerOnAction = "com.htc.intent.action.QUICKBOOT_POWERON"

/**
 * Returns an action understood by the pinned notifications plugin's recovery
 * receiver. That receiver ignores time/time-zone broadcasts, even though this
 * app also listens for them, so normalize those broadcasts to its supported
 * reschedule action.
 */
internal fun scheduledNotificationRecoveryAction(action: String?): String? = when (action) {
    Intent.ACTION_BOOT_COMPLETED,
    Intent.ACTION_MY_PACKAGE_REPLACED,
    quickBootPowerOnAction,
    htcQuickBootPowerOnAction -> action
    Intent.ACTION_TIME_CHANGED,
    Intent.ACTION_TIMEZONE_CHANGED -> Intent.ACTION_BOOT_COMPLETED
    else -> null
}

internal fun shouldRescheduleScheduledNotifications(action: String?): Boolean =
    scheduledNotificationRecoveryAction(action) != null

internal fun dispatchReminderReschedule(
    executor: Executor,
    reschedule: () -> Unit,
    finish: () -> Unit,
    onError: (Exception) -> Unit = {},
    exactAllowed: () -> Boolean = { true },
    notificationsEnabled: () -> Boolean = { false },
    requestRefill: () -> Unit = {},
    sourceAction: String? = null,
) {
    try {
        executor.execute {
            try {
                // A failed plugin restore can leave part or all of the alarm cache
                // unscheduled. Give the normal, serialized planner one recovery pass.
                val restoreFailed = try {
                    reschedule()
                    false
                } catch (error: Exception) {
                    onError(error)
                    true
                }
                // Plugin 21 drops denied exact alarms from its cache without throwing.
                // Let the normal planner restore them inexactly from the saved schedule.
                // Restoring the plugin cache cannot add an event that just entered
                // the planning window. A persisted minimum latency still measures
                // elapsed time from before a wall-clock or local-date change.
                val clockChanged = sourceAction == Intent.ACTION_TIME_CHANGED ||
                    sourceAction == Intent.ACTION_TIMEZONE_CHANGED
                if ((restoreFailed || clockChanged || !exactAllowed()) && notificationsEnabled()) {
                    requestRefill()
                }
            } catch (error: Exception) {
                onError(error)
            } finally {
                finish()
            }
        }
    } catch (error: RuntimeException) {
        onError(error)
        finish()
    }
}

/** Keeps the notification plugin's alarm recovery off Android's broadcast/UI thread. */
class ScheduledNotificationRecoveryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!shouldRescheduleScheduledNotifications(intent.action)) return

        val pendingResult = goAsync()
        val recoveryAction = scheduledNotificationRecoveryAction(intent.action)
        if (recoveryAction == null) {
            pendingResult.finish()
            return
        }
        val recoveryIntent = Intent(recoveryAction)
        val app = context.applicationContext
        dispatchReminderReschedule(
            executor = recoveryExecutor,
            sourceAction = intent.action,
            reschedule = {
                ScheduledNotificationBootReceiver().onReceive(
                    app,
                    recoveryIntent,
                )
            },
            exactAllowed = {
                Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                    app.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()
            },
            notificationsEnabled = {
                app.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
            },
            requestRefill = { ReminderRefillJob.requestRecovery(app) },
            finish = { pendingResult.finish() },
            onError = { error ->
                // Plugin exceptions can contain serialized notification content.
                Log.e("StudyShiftReminders", "Reminder recovery failed (${error.javaClass.simpleName}).")
            },
        )
    }

    private companion object {
        val recoveryExecutor: Executor = Executors.newSingleThreadExecutor { command ->
            Thread(command, "studyshift-reminder-recovery").apply { isDaemon = true }
        }
    }
}

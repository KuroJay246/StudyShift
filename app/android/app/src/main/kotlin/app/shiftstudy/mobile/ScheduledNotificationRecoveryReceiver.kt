package app.shiftstudy.mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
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
) {
    try {
        executor.execute {
            try {
                reschedule()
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
        dispatchReminderReschedule(
            executor = recoveryExecutor,
            reschedule = {
                ScheduledNotificationBootReceiver().onReceive(
                    context.applicationContext,
                    recoveryIntent,
                )
            },
            finish = { pendingResult.finish() },
            onError = { error ->
                Log.e("StudyShiftReminders", "Could not restore scheduled reminders.", error)
            },
        )
    }

    private companion object {
        val recoveryExecutor: Executor = Executors.newSingleThreadExecutor { command ->
            Thread(command, "studyshift-reminder-recovery").apply { isDaemon = true }
        }
    }
}

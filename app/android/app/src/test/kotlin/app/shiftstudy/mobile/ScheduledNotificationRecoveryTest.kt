package app.shiftstudy.mobile

import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.Executor

class ScheduledNotificationRecoveryTest {
    @Test
    fun recognizesEveryNotificationRescheduleBroadcast() {
        assertEquals(true, shouldRescheduleScheduledNotifications(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(true, shouldRescheduleScheduledNotifications(Intent.ACTION_MY_PACKAGE_REPLACED))
        assertEquals(true, shouldRescheduleScheduledNotifications(Intent.ACTION_TIME_CHANGED))
        assertEquals(true, shouldRescheduleScheduledNotifications(Intent.ACTION_TIMEZONE_CHANGED))
        assertEquals(
            true,
            shouldRescheduleScheduledNotifications("android.intent.action.QUICKBOOT_POWERON"),
        )
        assertEquals(
            true,
            shouldRescheduleScheduledNotifications("com.htc.intent.action.QUICKBOOT_POWERON"),
        )
        assertEquals(false, shouldRescheduleScheduledNotifications("app.shiftstudy.UNRELATED"))
        assertEquals(false, shouldRescheduleScheduledNotifications(null))
    }

    @Test
    fun normalizesTimeChangesToThePluginSupportedRecoveryAction() {
        assertEquals(
            Intent.ACTION_BOOT_COMPLETED,
            scheduledNotificationRecoveryAction(Intent.ACTION_TIME_CHANGED),
        )
        assertEquals(
            Intent.ACTION_BOOT_COMPLETED,
            scheduledNotificationRecoveryAction(Intent.ACTION_TIMEZONE_CHANGED),
        )
        assertEquals(
            Intent.ACTION_MY_PACKAGE_REPLACED,
            scheduledNotificationRecoveryAction(Intent.ACTION_MY_PACKAGE_REPLACED),
        )
        assertEquals(null, scheduledNotificationRecoveryAction("app.shiftstudy.UNRELATED"))
    }

    @Test
    fun finishesTheBroadcastAfterReschedulingWork() {
        val calls = mutableListOf<String>()

        dispatchReminderReschedule(
            executor = Executor { command -> command.run() },
            reschedule = { calls += "reschedule" },
            finish = { calls += "finish" },
        )

        assertEquals(listOf("reschedule", "finish"), calls)
    }

    @Test
    fun rejectedRecoveryReportsTheErrorAndFinishesOnceWithoutRunningWork() {
        val calls = mutableListOf<String>()
        val rejection = java.util.concurrent.RejectedExecutionException("synthetic rejection")
        dispatchReminderReschedule(
            executor = Executor { throw rejection },
            reschedule = { calls += "reschedule" },
            finish = { calls += "finish" },
            onError = { error ->
                assertEquals(rejection, error)
                calls += "error"
            },
        )
        assertEquals(listOf("error", "finish"), calls)
    }

    @Test
    fun finishesTheBroadcastWhenReschedulingFails() {
        val calls = mutableListOf<String>()

        dispatchReminderReschedule(
            executor = Executor { command -> command.run() },
            reschedule = {
                calls += "reschedule"
                throw IllegalStateException("synthetic reschedule failure")
            },
            finish = { calls += "finish" },
        )

        assertEquals(listOf("reschedule", "finish"), calls)
    }
}

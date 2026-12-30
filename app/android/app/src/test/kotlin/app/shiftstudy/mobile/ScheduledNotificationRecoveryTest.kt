package app.shiftstudy.mobile

import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.Executor

class ScheduledNotificationRecoveryTest {
    @Test
    fun failedCacheRestoreReplansOnceFromSavedFactsOnlyWithPermission() {
        for (action in listOf(Intent.ACTION_MY_PACKAGE_REPLACED, Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED)) {
            for (enabled in listOf(true, false)) {
                val calls = mutableListOf<String>()
                dispatchReminderReschedule(
                    executor = Executor { it.run() },
                    sourceAction = action,
                    reschedule = { throw IllegalStateException("synthetic restore failure") },
                    notificationsEnabled = { enabled },
                    requestRefill = { calls += "refill" },
                    onError = { calls += "error" },
                    finish = { calls += "finish" },
                )
                val expected = if (enabled) listOf("error", "refill", "finish") else listOf("error", "finish")
                assertEquals(expected, calls)
            }
        }
    }

    @Test
    fun clockChangesReplanTheHorizonEvenWhenExactAlarmsAreAllowed() {
        fun recover(action: String, enabled: Boolean, exact: Boolean = true): List<String> {
            val calls = mutableListOf<String>()
            dispatchReminderReschedule(
                executor = Executor { it.run() },
                sourceAction = action,
                reschedule = { calls += "restore" },
                exactAllowed = { exact },
                notificationsEnabled = { enabled },
                requestRefill = { calls += "refill" },
                finish = { calls += "finish" },
            )
            return calls
        }

        for (action in listOf(Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)) {
            assertEquals(listOf("restore", "refill", "finish"), recover(action, true))
            assertEquals(listOf("restore", "refill", "finish"), recover(action, true, exact = false))
            assertEquals(listOf("restore", "finish"), recover(action, false))
        }
        // Restoring cached alarms on a routine package upgrade needs no extra work.
        assertEquals(listOf("restore", "finish"), recover(Intent.ACTION_MY_PACKAGE_REPLACED, true))
    }

    @Test
    fun requestsReplanningAfterSilentExactAlarmLossOnlyWhenNotificationsAreEnabled() {
        fun recover(exactAllowed: Boolean, enabled: Boolean): List<String> {
            val calls = mutableListOf<String>()
            dispatchReminderReschedule(
                executor = Executor { it.run() },
                reschedule = {
                    calls += "restore"
                    // Plugin 21 silently removes denied exact entries while restoring the rest.
                    if (exactAllowed) calls += "exact"
                },
                exactAllowed = { exactAllowed },
                notificationsEnabled = { enabled },
                requestRefill = { calls += "refill" },
                finish = { calls += "finish" },
            )
            return calls
        }

        assertEquals(listOf("restore", "refill", "finish"), recover(false, true))
        assertEquals(listOf("restore", "finish"), recover(false, false))
        assertEquals(listOf("restore", "exact", "finish"), recover(true, true))
    }

    @Test
    fun finishesOnceWhenTheRecoverySchedulerRejectsTheOneOffWakeup() {
        val calls = mutableListOf<String>()
        dispatchReminderReschedule(
            executor = Executor { it.run() },
            reschedule = { calls += "restore" },
            exactAllowed = { false },
            notificationsEnabled = { true },
            requestRefill = { throw IllegalStateException("synthetic rejection") },
            onError = { calls += "error" },
            finish = { calls += "finish" },
        )
        assertEquals(listOf("restore", "error", "finish"), calls)
    }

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

package app.shiftstudy.mobile

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateInstallStatusReceiverTest {
    @Test
    fun onlyOurPackageWithAValidSessionCanOfferReturn() {
        val app = "app.shiftstudy.mobile.review"
        assertTrue(UpdateInstallStatusReceiver.isOwnInstallSession(app, app, 0))
        assertFalse(UpdateInstallStatusReceiver.isOwnInstallSession(app, null, 42))
        assertFalse(UpdateInstallStatusReceiver.isOwnInstallSession(app, "app.shiftstudy.mobile", 42))
        assertFalse(UpdateInstallStatusReceiver.isOwnInstallSession(app, app, -1))
    }

    @Test
    fun returnRequiresVisibleRunningLauncherAndNeverRevivesAHiddenTask() {
        assertTrue(UpdateInstallStatusReceiver.canResumeTask(true, true, true))
        assertFalse(UpdateInstallStatusReceiver.canResumeTask(false, true, true))
        assertFalse(UpdateInstallStatusReceiver.canResumeTask(true, false, true))
        assertFalse(UpdateInstallStatusReceiver.canResumeTask(true, true, false))
    }

    @Test
    fun onlyAnObscuredLiveLauncherCanWaitForConfirmationToClose() {
        assertTrue(UpdateInstallStatusReceiver.shouldRecheck(false, true, true, 42))
        assertFalse(UpdateInstallStatusReceiver.shouldRecheck(true, true, true, 42))
        assertFalse(UpdateInstallStatusReceiver.shouldRecheck(false, false, true, 42))
        assertFalse(UpdateInstallStatusReceiver.shouldRecheck(false, true, false, 42))
        assertFalse(UpdateInstallStatusReceiver.shouldRecheck(false, true, true, -1))
    }

    @Test
    fun confirmationTransitionStopsAfterThreeChecksOrTwoSeconds() {
        assertEquals(250L, UpdateInstallStatusReceiver.transitionDelay(0, 0L))
        assertEquals(500L, UpdateInstallStatusReceiver.transitionDelay(1, 250L))
        assertEquals(1000L, UpdateInstallStatusReceiver.transitionDelay(2, 750L))
        assertNull(UpdateInstallStatusReceiver.transitionDelay(3, 1750L))
        assertNull(UpdateInstallStatusReceiver.transitionDelay(2, 1001L))
        assertNull(UpdateInstallStatusReceiver.transitionDelay(0, 2100L))
    }

    @Test
    fun backgroundSuccessRequiresUserTapAndRespectsNotificationSettings() {
        val receiver = File("src/main/kotlin/app/shiftstudy/mobile/UpdateInstallStatusReceiver.kt").readText()
        val success = receiver.substringAfter("PackageInstaller.STATUS_SUCCESS ->")
        assertFalse(success.contains("startActivity("))
        assertTrue(success.contains("PendingIntent.getActivity("))
        assertTrue(success.contains("PendingIntent.FLAG_IMMUTABLE"))
        assertTrue(success.contains(".setContentIntent(open)"))
        assertTrue(success.contains("Manifest.permission.POST_NOTIFICATIONS"))
        assertTrue(success.contains("!manager.areNotificationsEnabled()"))
        assertTrue(success.contains("NotificationManager.IMPORTANCE_NONE"))
    }
}

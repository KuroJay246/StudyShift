package app.shiftstudy.mobile

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

class ScheduleRecoveryManifestTest {
    private val lifecycle = setOf(
        "android.intent.action.BOOT_COMPLETED",
        "android.intent.action.MY_PACKAGE_REPLACED",
        "android.intent.action.TIME_SET",
        "android.intent.action.TIMEZONE_CHANGED",
    )

    @Test
    fun reminderReceiverRoutesRecoveryBroadcastsToPlugin() {
        val quickBoot = setOf(
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
        )
        val actions = actionsFor(".ScheduledNotificationRecoveryReceiver")
        assertEquals(lifecycle + quickBoot, actions)
        for (action in actions) {
            val expected = when (action) {
                "android.intent.action.TIME_SET",
                "android.intent.action.TIMEZONE_CHANGED" -> "android.intent.action.BOOT_COMPLETED"
                else -> action
            }
            assertEquals(action, expected, scheduledNotificationRecoveryAction(action))
        }
    }

    @Test
    fun widgetReceiverHandlesAlarmAndSystemChanges() {
        val actions = actionsFor(".ScheduleWidgetRefreshReceiver")
        assertEquals(
            lifecycle + setOf(
                ScheduleWidgetRefreshScheduler.ACTION_BOUNDARY,
                "android.intent.action.DATE_CHANGED",
                "android.intent.action.CONFIGURATION_CHANGED",
            ),
            actions,
        )
        for (action in actions) assertTrue(action, shouldRefreshAllWidgets(action))
    }

    private fun actionsFor(name: String): Set<String> {
        val manifest = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            .newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val namespace = "http://schemas.android.com/apk/res/android"
        val receivers = manifest.getElementsByTagName("receiver")
        val receiver = (0 until receivers.length).map { receivers.item(it) as Element }
            .single { it.getAttributeNS(namespace, "name") == name }
        assertEquals("false", receiver.getAttributeNS(namespace, "exported"))
        val actions = receiver.getElementsByTagName("action")
        return (0 until actions.length).map {
            (actions.item(it) as Element).getAttributeNS(namespace, "name")
        }.toSet()
    }
}

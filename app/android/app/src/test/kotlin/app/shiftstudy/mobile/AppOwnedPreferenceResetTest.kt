package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppOwnedPreferenceResetTest {
    @Test
    fun clearsEveryUserOwnedNativePreferenceFileButKeepsPreviewCache() {
        val attempted = mutableListOf<String>()
        val files = AppOwnedPreferenceReset.preferenceFileNames.associateWith { name ->
            mapOf<String, Any?>("setting" to name)
        }.toMutableMap()

        val success = AppOwnedPreferenceReset.clearPreferenceFiles(
            snapshot = { name -> files.getValue(name) },
            clear = { name ->
                attempted += name
                files[name] = emptyMap()
                true
            },
            restore = { name, values ->
                files[name] = values
                true
            },
        )

        assertEquals(AppOwnedPreferenceResetResult.CLEARED, success)
        assertEquals(AppOwnedPreferenceReset.preferenceFileNames, attempted)
        assertTrue(files.values.all { it.isEmpty() })
        assertTrue("studyshift_security" in attempted)
        assertFalse("studyshift_widget_preview" in attempted)
    }

    @Test
    fun restoresAllPreferenceFilesWhenAnyClearFailsPartwayThrough() {
        val files = AppOwnedPreferenceReset.preferenceFileNames.associateWith { name ->
            mapOf<String, Any?>("setting" to name)
        }.toMutableMap()
        val originalFiles = files.toMap()
        val attempted = mutableListOf<String>()
        val restored = mutableListOf<String>()

        val success = AppOwnedPreferenceReset.clearPreferenceFiles(
            snapshot = { name -> files.getValue(name) },
            clear = { name ->
                attempted += name
                files[name] = emptyMap()
                name != "shift_study_widget"
            },
            restore = { name, values ->
                restored += name
                files[name] = values
                true
            },
        )

        assertEquals(AppOwnedPreferenceResetResult.FAILED_AND_RESTORED, success)
        assertEquals(AppOwnedPreferenceReset.preferenceFileNames, attempted)
        assertEquals(AppOwnedPreferenceReset.preferenceFileNames.asReversed(), restored)
        assertEquals(originalFiles, files)
    }

    @Test
    fun reportsWhenResetFailureCannotRestoreEveryPreferenceFile() {
        val restored = mutableListOf<String>()

        val result = AppOwnedPreferenceReset.clearPreferenceFiles(
            snapshot = { mapOf<String, Any?>("setting" to it) },
            clear = { false },
            restore = { name, _ ->
                restored += name
                name != "startup_appearance"
            },
        )

        assertEquals(AppOwnedPreferenceResetResult.RESTORE_FAILED, result)
        assertEquals(AppOwnedPreferenceReset.preferenceFileNames.asReversed(), restored)
    }

    @Test
    fun restoresPreferencesWhenAFileClearThrows() {
        val files = AppOwnedPreferenceReset.preferenceFileNames.associateWith { name ->
            mapOf<String, Any?>("setting" to name)
        }.toMutableMap()
        val originalFiles = files.toMap()

        val result = AppOwnedPreferenceReset.clearPreferenceFiles(
            snapshot = { name -> files.getValue(name) },
            clear = { name ->
                files[name] = emptyMap()
                if (name == "shift_study_widget") error("synthetic clear failure")
                true
            },
            restore = { name, values ->
                files[name] = values
                true
            },
        )

        assertEquals(AppOwnedPreferenceResetResult.FAILED_AND_RESTORED, result)
        assertEquals(originalFiles, files)
    }
}

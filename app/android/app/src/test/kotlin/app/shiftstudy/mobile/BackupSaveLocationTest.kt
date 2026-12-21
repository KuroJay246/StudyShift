package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class BackupSaveLocationTest {
    @Test
    fun backupSavePickerStartsInDownloads() {
        assertEquals(
            "content://com.android.externalstorage.documents/document/primary%3ADownload",
            backupSaveInitialUri(),
        )
    }
}

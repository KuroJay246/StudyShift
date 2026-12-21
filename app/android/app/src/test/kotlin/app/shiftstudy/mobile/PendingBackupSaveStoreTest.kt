package app.shiftstudy.mobile

import java.io.File
import java.nio.file.Files
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PendingBackupSaveStoreTest {
    @Test
    fun resultHolderRetainsOneReplyAcrossActivityRecreation() {
        val result = object : MethodChannel.Result {
            override fun success(result: Any?) = Unit
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = Unit
            override fun notImplemented() = Unit
        }
        PendingBackupSaveResultHolder.clear()

        PendingBackupSaveResultHolder.set(result)

        assertEquals(result, PendingBackupSaveResultHolder.take())
        assertNull(PendingBackupSaveResultHolder.take())
    }

    @Test
    fun encryptedPayloadAndNameSurviveStoreRecreation() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val encryptedPayload = byteArrayOf(0x53, 0x53, 0x42, 0x01, 0x02)
            PendingBackupSaveStore(directory).begin(
                encryptedPayload,
                "shift-study-2026-12-03.ssbackup",
            )

            val restored = PendingBackupSaveStore(directory).readPending()

            assertEquals("shift-study-2026-12-03.ssbackup", restored?.fileName)
            assertArrayEquals(encryptedPayload, restored?.bytes)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun completionRetainsOneOutcomeAndRemovesEncryptedPayload() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val store = PendingBackupSaveStore(directory)
            store.begin(byteArrayOf(0x53, 0x53, 0x42), "test.ssbackup")
            store.finish("saved")

            assertNull(store.readPending())
            assertEquals("saved", PendingBackupSaveStore(directory).consumeOutcome())
            assertNull(PendingBackupSaveStore(directory).consumeOutcome())
            assertTrue(directory.listFiles().orEmpty().isEmpty())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun newSaveReplacesStaleEncryptedOperationWithoutReusingOutcome() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val store = PendingBackupSaveStore(directory)
            store.begin(byteArrayOf(1, 2, 3), "old.ssbackup")
            store.finish("failed")
            store.begin(byteArrayOf(4, 5, 6), "new.ssbackup")

            assertNull(store.consumeOutcome())
            assertEquals("new.ssbackup", store.readPending()?.fileName)
            assertArrayEquals(byteArrayOf(4, 5, 6), store.readPending()?.bytes)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun consumingAfterProcessDeathBeforeMetadataWriteClearsOrphanedEncryptedTemps() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            File(directory, "studyshift_pending_backup.enc").writeBytes(byteArrayOf(1, 2, 3))
            File(directory, "studyshift_pending_backup.enc.tmp").writeBytes(byteArrayOf(4, 5, 6))
            File(directory, "studyshift_pending_backup.properties.tmp").writeText("state=pending")

            assertNull(PendingBackupSaveStore(directory).consumeOutcome())

            assertTrue(directory.listFiles().orEmpty().isEmpty())
        } finally {
            directory.deleteRecursively()
        }
    }
}

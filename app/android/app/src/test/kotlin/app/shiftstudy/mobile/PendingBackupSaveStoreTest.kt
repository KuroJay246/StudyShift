package app.shiftstudy.mobile

import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class PendingBackupSaveStoreTest {
    @Test
    fun mismatchedPickerCallbackCannotConsumeAnotherRequest() {
        val backup = 1
        val restore = 2
        val calendar = 3
        val openImport = 4
        val holder = PendingBackupSaveResultHolder
        val original = reply()
        val bytes = byteArrayOf(1, 2)
        try {
            val exporting = PendingDocumentPicker(calendar, original, bytes)
            assertNull(holder.completePicker(exporting, restore, backup))
            assertNull(holder.completePicker(exporting, backup, backup))
            val matched = holder.completePicker(exporting, calendar, backup)
            assertEquals(original, matched?.reply)
            assertArrayEquals(bytes, matched?.bytes)
            val restoring = PendingDocumentPicker(restore, original)
            assertNull(holder.completePicker(restoring, openImport, backup))
            assertEquals(original, holder.completePicker(restoring, restore, backup)?.reply)

            // A recreated activity can recover an encrypted save, never an
            // import or restore. A stale import cannot steal the saved reply.
            assertTrue(holder.tryBeginPicker(null, original) {})
            assertNull(holder.completePicker(PendingDocumentPicker(backup, original), openImport, backup))
            assertNull(holder.completePicker(null, openImport, backup))
            assertNull(holder.completePicker(null, restore, backup))
            assertEquals(original, holder.completePicker(null, backup, backup)?.reply)
            val orphan = holder.completePicker(null, backup, backup)
            assertEquals(backup, orphan?.requestCode)
            assertNull(orphan?.reply)
        } finally {
            holder.clear()
        }
    }

    @Test
    fun olderPendingSaveSurvivesUpgradeButEmptyPayloadIsRejected() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            File(directory, "studyshift_pending_backup.properties")
                .writeText("state=pending\nfileName=legacy.ssbackup\n")
            val file = File(directory, "studyshift_pending_backup.enc")
            val original = byteArrayOf(1, 2, 3)
            file.writeBytes(original)
            val store = PendingBackupSaveStore(directory)
            assertArrayEquals(original, store.readPending()?.bytes)
            file.writeBytes(byteArrayOf())
            assertThrows(IOException::class.java) { store.readPending() }
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun interruptedSaveRejectsDamagedCiphertextBeforeOpeningTheDestination() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val original = byteArrayOf(1, 2, 3)
            for (damaged in listOf(byteArrayOf(1), byteArrayOf(1, 2, 4))) {
                PendingBackupSaveStore(directory).begin(original, "test.ssbackup")
                File(directory, "studyshift_pending_backup.enc").writeBytes(damaged)
                val reopened = PendingBackupSaveStore(directory)
                assertThrows(IOException::class.java) { reopened.readPending() }
                reopened.finish("failed")
                assertEquals("failed", reopened.consumeOutcome())
                assertNull(reopened.consumeOutcome())
            }
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun reply() = object : MethodChannel.Result {
        override fun success(result: Any?) = Unit
        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = Unit
        override fun notImplemented() = Unit
    }

    @Test
    fun busyPickerRejectsBackupBeforeWritingAnyPrivateFiles() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val store = PendingBackupSaveStore(directory)
            assertFalse(PendingBackupSaveResultHolder.tryBeginPicker(reply(), reply()) {
                store.begin(byteArrayOf(1), "busy.ssbackup")
            })
            assertTrue(directory.listFiles().orEmpty().isEmpty())
            assertNull(PendingBackupSaveResultHolder.take())
        } finally {
            PendingBackupSaveResultHolder.clear()
            directory.deleteRecursively()
        }
    }

    @Test
    fun secondSaveCannotReplaceFirstPayloadOrReplyAcrossActivityRecreation() {
        val directory = Files.createTempDirectory("studyshift-pending-backup").toFile()
        try {
            val store = PendingBackupSaveStore(directory)
            val first = reply()
            val original = byteArrayOf(1, 2, 3)
            assertTrue(PendingBackupSaveResultHolder.tryBeginPicker(null, first) {
                store.begin(original, "first.ssbackup")
            })
            for (active in listOf(first, null)) {
                assertFalse(PendingBackupSaveResultHolder.tryBeginPicker(active, reply()) {
                    store.begin(byteArrayOf(4, 5), "second.ssbackup")
                })
                val pending = store.readPending()
                assertEquals("first.ssbackup", pending?.fileName)
                assertArrayEquals(original, pending?.bytes)
            }
            assertFalse(PendingBackupSaveResultHolder.tryBeginPicker(null, reply()))
            assertEquals(first, PendingBackupSaveResultHolder.take())
            assertNull(PendingBackupSaveResultHolder.take())
            assertTrue(PendingBackupSaveResultHolder.tryBeginPicker(null, reply()))
        } finally {
            PendingBackupSaveResultHolder.clear()
            directory.deleteRecursively()
        }
    }

    @Test
    fun failedPreparationLeavesPickerAvailable() {
        assertThrows(IOException::class.java) {
            PendingBackupSaveResultHolder.tryBeginPicker(null, reply()) {
                throw IOException("Synthetic write failure")
            }
        }
        assertNull(PendingBackupSaveResultHolder.take())
        assertTrue(PendingBackupSaveResultHolder.tryBeginPicker(null, reply()))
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

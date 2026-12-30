package app.shiftstudy.mobile

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.Properties
import java.util.zip.CRC32

internal const val MAX_BACKUP_BYTES = 10 * 1024 * 1024

internal data class PendingBackupSave(
    val fileName: String,
    val bytes: ByteArray,
)

/** Keeps only the already-encrypted backup payload while Android's picker is open. */
internal class PendingBackupSaveStore(private val directory: File) {
    fun begin(bytes: ByteArray, fileName: String) {
        require(bytes.size in 1..MAX_BACKUP_BYTES) { "Backup payload size is invalid." }
        require(fileName.isNotBlank() && fileName.length <= MAX_FILE_NAME_LENGTH) {
            "Backup file name is invalid."
        }
        ensureDirectory()
        clear()
        try {
            writeAtomically(payloadFile, bytes)
            writeMetadata(
                Properties().apply {
                    setProperty(KEY_STATE, STATE_PENDING)
                    setProperty(KEY_FILE_NAME, fileName)
                    setProperty(KEY_PAYLOAD_CHECK, payloadCheck(bytes))
                },
            )
        } catch (error: Exception) {
            clear()
            throw error
        }
    }

    fun readPending(): PendingBackupSave? {
        val metadata = readMetadata() ?: return null
        if (metadata.getProperty(KEY_STATE) != STATE_PENDING) return null
        val fileName = metadata.getProperty(KEY_FILE_NAME)?.takeIf(String::isNotBlank)
            ?: throw IOException("Pending backup file name is unavailable.")
        if (!payloadFile.isFile) throw IOException("Pending encrypted backup is unavailable.")
        if (payloadFile.length() !in 1L..MAX_BACKUP_BYTES.toLong()) {
            throw IOException("Pending encrypted backup size is invalid.")
        }
        val bytes = payloadFile.readBytes()
        // Older pending operations predate this local corruption check. The
        // exported encrypted format and its authentication remain unchanged.
        val expected = metadata.getProperty(KEY_PAYLOAD_CHECK)
        if (expected != null && expected != payloadCheck(bytes)) {
            throw IOException("Pending encrypted backup is damaged.")
        }
        return PendingBackupSave(fileName, bytes)
    }

    private fun payloadCheck(bytes: ByteArray): String =
        "${bytes.size}:${CRC32().apply { update(bytes) }.value}"

    fun finish(outcome: String) {
        require(outcome in ALLOWED_OUTCOMES) { "Backup outcome is invalid." }
        val metadata = readMetadata() ?: return
        if (metadata.getProperty(KEY_STATE) != STATE_PENDING) return
        metadata.setProperty(KEY_STATE, outcome)
        writeMetadata(metadata)
        if (payloadFile.exists() && !payloadFile.delete()) {
            throw IOException("Could not clear the temporary encrypted backup.")
        }
    }

    /** Returns a completed operation once, for the app after Activity/process recreation. */
    fun consumeOutcome(): String? {
        val metadata = readMetadata() ?: run {
            // A process can stop after writing the encrypted payload or a temp
            // file, but before the pending metadata becomes visible. With no
            // metadata there is no resumable operation; clean those orphans.
            clear()
            return null
        }
        val outcome = metadata.getProperty(KEY_STATE)
            ?.takeIf(ALLOWED_OUTCOMES::contains)
            ?: return null
        clear()
        return outcome
    }

    fun clear() {
        for (file in listOf(payloadFile, metadataFile, payloadTempFile, metadataTempFile)) {
            if (file.exists() && !file.delete()) {
                throw IOException("Could not clear temporary backup operation data.")
            }
        }
    }

    private fun ensureDirectory() {
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw IOException("Could not prepare private backup operation storage.")
        }
    }

    private fun readMetadata(): Properties? {
        if (!metadataFile.isFile) return null
        return Properties().also { properties ->
            metadataFile.inputStream().use(properties::load)
        }
    }

    private fun writeMetadata(properties: Properties) {
        writeAtomically(metadataFile) { output -> properties.store(output, null) }
    }

    private fun writeAtomically(target: File, bytes: ByteArray) {
        writeAtomically(target) { it.write(bytes) }
    }

    private fun writeAtomically(target: File, writer: (FileOutputStream) -> Unit) {
        ensureDirectory()
        val temporary = if (target == payloadFile) payloadTempFile else metadataTempFile
        FileOutputStream(temporary).use { output ->
            writer(output)
            output.flush()
            output.fd.sync()
        }
        if (target.exists() && !target.delete()) {
            temporary.delete()
            throw IOException("Could not replace temporary backup operation data.")
        }
        if (!temporary.renameTo(target)) {
            temporary.delete()
            throw IOException("Could not save temporary backup operation data.")
        }
    }

    private val payloadFile get() = File(directory, PAYLOAD_FILE)
    private val metadataFile get() = File(directory, METADATA_FILE)
    private val payloadTempFile get() = File(directory, "$PAYLOAD_FILE.tmp")
    private val metadataTempFile get() = File(directory, "$METADATA_FILE.tmp")

    private companion object {
        const val PAYLOAD_FILE = "studyshift_pending_backup.enc"
        const val METADATA_FILE = "studyshift_pending_backup.properties"
        const val KEY_STATE = "state"
        const val KEY_FILE_NAME = "fileName"
        const val KEY_PAYLOAD_CHECK = "payloadCheck"
        const val STATE_PENDING = "pending"
        const val MAX_FILE_NAME_LENGTH = 255
        val ALLOWED_OUTCOMES = setOf("saved", "cancelled", "failed")
    }
}

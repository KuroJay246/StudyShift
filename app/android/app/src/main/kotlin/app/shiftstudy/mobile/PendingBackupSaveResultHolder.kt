package app.shiftstudy.mobile

import io.flutter.plugin.common.MethodChannel

internal class PendingDocumentPicker(
    val requestCode: Int,
    val reply: MethodChannel.Result?,
    val bytes: ByteArray? = null,
)

/** Retains the in-flight Dart reply while Android recreates its activity in the same process. */
internal object PendingBackupSaveResultHolder {
    @Volatile
    private var result: MethodChannel.Result? = null

    /** Called on the activity's main thread for all document requests. */
    fun tryBeginPicker(
        activityResult: MethodChannel.Result?,
        reply: MethodChannel.Result,
        prepareBackup: (() -> Unit)? = null,
    ): Boolean {
        // begin() replaces the previous encrypted payload. Check both the current
        // activity and a retained save reply before allowing any disk writes.
        if (activityResult != null || result != null) return false
        if (prepareBackup != null) {
            prepareBackup()
            result = reply
        }
        return true
    }

    fun completePicker(
        active: PendingDocumentPicker?,
        requestCode: Int,
        saveBackupCode: Int,
    ): PendingDocumentPicker? {
        // A late callback must leave a different picker and its payload alone.
        // Only encrypted backup saves have recovery after activity loss.
        if (active != null && active.requestCode != requestCode) return null
        val completed = active ?: if (requestCode == saveBackupCode) {
            PendingDocumentPicker(requestCode, take())
        } else {
            return null
        }
        if (requestCode == saveBackupCode) clear()
        return completed
    }

    fun take(): MethodChannel.Result? {
        val pending = result
        result = null
        return pending
    }

    fun clear() {
        result = null
    }
}

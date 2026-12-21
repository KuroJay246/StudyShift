package app.shiftstudy.mobile

import io.flutter.plugin.common.MethodChannel

/** Retains the in-flight Dart reply while Android recreates its activity in the same process. */
internal object PendingBackupSaveResultHolder {
    @Volatile
    private var result: MethodChannel.Result? = null

    fun set(value: MethodChannel.Result) {
        result = value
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

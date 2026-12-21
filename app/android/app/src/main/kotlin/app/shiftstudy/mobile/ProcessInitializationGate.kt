package app.shiftstudy.mobile

/** Runs an initializer at most once within the lifetime of this process. */
internal class ProcessInitializationGate {
    @Volatile
    private var initialized = false

    fun initialize(action: () -> Unit) {
        synchronized(this) {
            if (initialized) return
            action()
            initialized = true
        }
    }
}

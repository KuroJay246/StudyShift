package app.shiftstudy.mobile

// Device wall time can change during travel. Use Android's monotonic timestamp.
internal fun isFreshWeatherFix(fixNanos: Long, nowNanos: Long): Boolean =
    fixNanos > 0 && nowNanos - fixNanos in 0L..60_000_000_000L

// Android may retain a fix much longer than the app considers current.
internal fun <T> freshestWeatherFix(
    fixes: Iterable<T>,
    nowNanos: Long,
    capturedAt: (T) -> Long,
): T? = fixes.filter { isFreshWeatherFix(capturedAt(it), nowNanos) }.maxByOrNull(capturedAt)

// Flutter can request a refresh while the activity is leaving the foreground.
// Pause the lookup without implying that the user changed Android permissions.
internal fun foregroundWeatherError(foreground: Boolean, permitted: () -> Boolean): String? = when {
    !foreground -> "location_interrupted"
    !permitted() -> "location_permission_denied"
    else -> null
}

/** One main-thread request, including its optional asynchronous area lookup. */
internal class WeatherFixRequest(private val onError: (String) -> Unit) {
    private var stopUpdates: (() -> Unit)? = null
    private var finished = false

    private var fallback: (() -> Unit)? = null

    fun start(stop: () -> Unit, fallback: (() -> Unit)? = null, register: () -> Unit) {
        stopUpdates = stop
        this.fallback = fallback
        attempt(register)
    }

    // Keep the primary request running if there is nowhere else to ask.
    fun onSlowFix(alternativeEnabled: () -> Boolean) {
        if (finished || stopUpdates == null || fallback == null) return
        val enabled = try {
            alternativeEnabled()
        } catch (_: SecurityException) {
            fail("location_permission_denied")
            return
        } catch (_: IllegalArgumentException) {
            false
        }
        if (enabled) unavailable()
    }

    // Both attempts share the same timeout and foreground cancellation.
    fun unavailable(anotherPending: Boolean = false) {
        if (finished || stopUpdates == null || anotherPending) return
        val next = fallback
        fallback = null
        if (next == null) fail() else attempt(next)
    }

    private fun attempt(register: () -> Unit) {
        try {
            register()
        } catch (_: SecurityException) {
            fail("location_permission_denied")
        } catch (_: IllegalArgumentException) {
            unavailable()
        }
    }

    // Stop listening immediately, but allow a pause to cancel the pending lookup.
    fun takeFix(): Boolean {
        if (finished || stopUpdates == null) return false
        detach()
        return true
    }

    fun fail(code: String = "location_unavailable") = finish { onError(code) }

    fun finish(reply: () -> Unit) {
        if (finished) return
        finished = true
        detach()
        reply()
    }

    private fun detach() {
        val stop = stopUpdates ?: return
        stopUpdates = null
        fallback = null
        // Android may have revoked access or removed the provider during cleanup.
        try {
            stop()
        } catch (_: SecurityException) {
            // A denied removal must not suppress the single method-channel reply.
        } catch (_: IllegalArgumentException) {
            // The provider or listener is already gone.
        }
    }
}

package app.shiftstudy.mobile

// Device wall time can change during travel. Use Android's monotonic timestamp.
internal fun isFreshWeatherFix(fixNanos: Long, nowNanos: Long): Boolean =
    fixNanos > 0 && nowNanos - fixNanos in 0L..60_000_000_000L

// Reject invalid provider coordinates before selecting a fix or cancelling
// another provider. Zero and the exact geographic limits are legitimate.
internal fun validWeatherCoordinates(latitude: Double, longitude: Double): Boolean =
    latitude in -90.0..90.0 && longitude in -180.0..180.0

// Android may retain a fix much longer than the app considers current.
internal fun <T> freshestWeatherFix(
    fixes: Iterable<T>,
    nowNanos: Long,
    validCoordinates: (T) -> Boolean = { true },
    capturedAt: (T) -> Long,
): T? = fixes.filter {
    validCoordinates(it) && isFreshWeatherFix(capturedAt(it), nowNanos)
}.maxByOrNull(capturedAt)

// Flutter can request a refresh while the activity is leaving the foreground.
// Pause the lookup without implying that the user changed Android permissions.
internal fun foregroundWeatherError(foreground: Boolean, permitted: () -> Boolean): String? = when {
    !foreground -> "location_interrupted"
    !permitted() -> "location_permission_denied"
    else -> null
}

/** Owns lookups for a single Activity. The Android permission dialog can
 * deliver a grant before onResume. Never start the sensor during that gap.
 */
internal class WeatherFixLifecycle {
    var resumed = false
        private set
    private var granted: (() -> Unit)? = null
    private var oneTime: WeatherFixRequest? = null
    private var follow: WeatherFixRequest? = null

    fun resume() {
        resumed = true
        val start = granted
        granted = null
        start?.invoke()
    }

    fun pause() {
        resumed = false
        granted = null
        oneTime?.fail("location_interrupted")
        follow?.fail("location_interrupted")
    }

    fun start(
        following: Boolean,
        onError: (String) -> Unit,
        begin: (WeatherFixRequest) -> Unit,
    ) {
        // An automatic Follow refresh must not supersede an explicit selection.
        val previous = if (following) follow else oneTime
        previous?.fail("location_interrupted")
        val request = WeatherFixRequest { code ->
            if (following) follow = null else oneTime = null
            onError(code)
        }
        if (following) follow = request else oneTime = request
        when {
            resumed -> begin(request)
            following -> request.fail("location_interrupted")
            else -> granted = { begin(request) }
        }
    }

    fun finish(request: WeatherFixRequest, reply: () -> Unit) {
        request.finish {
            if (follow === request) follow = null
            if (oneTime === request) oneTime = null
            reply()
        }
    }
}

/** One main-thread request, including its optional asynchronous area lookup. */
internal class WeatherFixRequest(private val onError: (String) -> Unit) {
    companion object {
        const val TIMEOUT_MS = 12_000L
        // Give fused a head start, but leave eight seconds for a cold network fix.
        const val NETWORK_START_MS = 4_000L
    }

    private var stopUpdates: (() -> Unit)? = null
    private var finished = false

    private var fallback: (() -> Unit)? = null
    private var onExhausted: (() -> Unit)? = null

    fun start(
        stop: () -> Unit,
        fallback: (() -> Unit)? = null,
        onExhausted: (() -> Unit)? = null,
        register: () -> Unit,
    ) {
        stopUpdates = stop
        this.fallback = fallback
        this.onExhausted = onExhausted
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
        if (!enabled) return
        // The initial provider is still waiting. If the network disappears
        // between checking and registering, keep that initial request alive.
        val next = fallback ?: return
        fallback = null
        attempt(next, anotherPending = true)
    }

    // Both attempts share the same timeout and foreground cancellation.
    fun unavailable(anotherPending: Boolean = false) {
        if (finished || stopUpdates == null || anotherPending) return
        val next = fallback
        fallback = null
        if (next != null) {
            attempt(next)
        } else {
            val lastAttempt = onExhausted
            onExhausted = null
            if (lastAttempt == null) fail() else attempt(lastAttempt)
        }
    }

    private fun attempt(register: () -> Unit, anotherPending: Boolean = false) {
        try {
            register()
        } catch (_: SecurityException) {
            fail("location_permission_denied")
        } catch (_: IllegalArgumentException) {
            unavailable(anotherPending)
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
        onExhausted = null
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

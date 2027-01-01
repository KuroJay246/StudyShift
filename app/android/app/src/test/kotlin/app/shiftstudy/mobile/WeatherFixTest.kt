package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WeatherFixTest {
    @Test
    fun lastKnownIsConsultedOnlyOnceAfterBothLiveAttemptsFinish() {
        val calls = mutableListOf<String>()
        val request = WeatherFixRequest { calls.add(it) }
        request.start(
            stop = { calls.add("stop") },
            fallback = { calls.add("network") },
            onExhausted = {
                calls.add("recent")
                assertTrue(request.takeFix())
            },
        ) { calls.add("current") }
        assertEquals(listOf("current"), calls)
        request.onSlowFix { true }
        request.unavailable(anotherPending = true)
        assertEquals(listOf("current", "network"), calls)
        request.unavailable()
        request.unavailable()
        assertEquals(listOf("current", "network", "recent", "stop"), calls)
    }

    @Test
    fun oneTimeGrantWaitsForResumeAndPauseRetiresGeocoderReply() {
        val lifecycle = WeatherFixLifecycle()
        val replies = mutableListOf<String>()
        var started = 0
        lateinit var pending: WeatherFixRequest
        lifecycle.start(false, { replies.add(it) }) { request ->
            started++
            pending = request
            request.start(stop = {}) {}
        }
        assertEquals(0, started)
        lifecycle.resume()
        assertTrue(pending.takeFix())
        lifecycle.pause()
        lifecycle.resume()
        lifecycle.finish(pending) { replies.add("late") }
        assertEquals(1, started)
        assertEquals(listOf("location_interrupted"), replies)
    }

    @Test
    fun followRetryLeavesOneTimeSelectionAloneAndPauseCancelsBoth() {
        val lifecycle = WeatherFixLifecycle()
        val failures = mutableListOf<String>()
        val stopped = mutableListOf<String>()
        lifecycle.resume()
        fun start(name: String, follow: Boolean) {
            lifecycle.start(follow, { failures.add(name) }) {
                it.start(stop = { stopped.add(name) }) {}
            }
        }
        start("once", false)
        start("previous", true)
        start("new", true)
        assertEquals(listOf("previous"), stopped)
        lifecycle.pause()
        lifecycle.pause()
        assertEquals(listOf("previous", "once", "new"), stopped)
        assertEquals(stopped, failures)
    }

    @Test
    fun abandonedGrantNeverStartsLaterAndSuccessfulFixOnlyRepliesOnce() {
        val lifecycle = WeatherFixLifecycle()
        val replies = mutableListOf<String>()
        lifecycle.start(false, { replies.add(it) }) { error("grant abandoned") }
        lifecycle.pause()
        lifecycle.resume()
        lifecycle.start(false, { replies.add(it) }) { request ->
            lifecycle.finish(request) { replies.add("done") }
        }
        lifecycle.pause()
        assertEquals(listOf("location_interrupted", "done"), replies)
    }

    @Test
    fun freshCoarseCacheUsesNewestUsableFixOnly() {
        val now = 180_000_000_000L
        val valid = now - 35_000_000_000L
        val expired = now - 60_000_000_001L
        val times = listOf(0L, now + 1, expired)
        assertEquals(null, freshestWeatherFix(times, now) { it })
        assertEquals(valid, freshestWeatherFix(times + valid + (valid - 1000L), now) { it })
    }

    @Test
    fun invalidCoordinatesCannotDisplaceAUsableCacheEntry() {
        val now = 90_000_000_000L
        val valid = Triple(now - 1, 0.0, 0.0)
        val fixes = listOf(
            valid,
            Triple(now, Double.NaN, 0.0),
            Triple(now, 0.0, 181.0),
            Triple(now, -91.0, 0.0),
            Triple(now, 0.0, Double.NEGATIVE_INFINITY),
        )
        val result = freshestWeatherFix(
            fixes, now, validCoordinates = { validWeatherCoordinates(it.second, it.third) },
        ) { it.first }
        assertEquals(valid, result)
    }

    @Test
    fun coordinatesIncludeBoundariesButExcludeInvalidProviderValues() {
        assertTrue(validWeatherCoordinates(90.0, -180.0))
        assertTrue(validWeatherCoordinates(-90.0, 180.0))
        assertFalse(validWeatherCoordinates(90.1, 0.0))
        assertFalse(validWeatherCoordinates(0.0, -180.1))
        assertFalse(validWeatherCoordinates(Double.POSITIVE_INFINITY, 0.0))
        assertFalse(validWeatherCoordinates(0.0, Double.NaN))
    }

    @Test
    fun emptyNetworkReplyDoesNotDiscardPendingFusedFix() {
        val errors = mutableListOf<String>()
        var stops = 0
        val request = WeatherFixRequest { errors.add(it) }
        request.start(stop = { stops++ }, fallback = {}) {}
        request.onSlowFix { true }
        request.unavailable(anotherPending = true)
        assertTrue(request.takeFix())
        assertFalse(request.takeFix())
        assertEquals(1, stops)
        assertTrue(errors.isEmpty())
    }

    @Test
    fun pausedFollowRequestDoesNotReportPermissionDenialOrRequestAccess() {
        assertEquals("location_interrupted", foregroundWeatherError(false) { error("Unexpected check") })
        assertEquals("location_permission_denied", foregroundWeatherError(true) { false })
        assertEquals(null, foregroundWeatherError(true) { true })
    }

    @Test
    fun permissionRevokedDuringRegistrationCancelsTimeoutAndRepliesOnce() {
        val errors = mutableListOf<String>()
        val request = WeatherFixRequest { errors.add(it) }
        var stops = 0
        request.start(stop = { stops++ }) { throw SecurityException() }

        request.fail("location_timeout")
        assertFalse(request.takeFix())
        assertEquals(1, stops)
        assertEquals(listOf("location_permission_denied"), errors)
    }

    @Test
    fun disappearingProviderAndRejectedListenerRemovalStillReplyOnce() {
        val errors = mutableListOf<String>()
        val request = WeatherFixRequest { errors.add(it) }
        request.start(stop = { throw SecurityException() }) { throw IllegalArgumentException() }

        request.fail()
        assertFalse(request.takeFix())
        assertEquals(listOf("location_unavailable"), errors)
    }

    @Test
    fun foregroundPauseDuringAreaLookupDiscardsDelayedSuccess() {
        val replies = mutableListOf<String>()
        val request = WeatherFixRequest { replies.add(it) }
        var stops = 0
        request.start(stop = { stops++ }) {}
        assertTrue(request.takeFix())
        assertFalse(request.takeFix())
        assertEquals(1, stops)
        request.fail()
        request.finish { replies.add("success") }

        assertEquals(listOf("location_unavailable"), replies)
        assertEquals(1, stops)
    }

    @Test
    fun timeoutAndSuccessEachIgnoreLateCallbacks() {
        for (timeout in listOf(true, false)) {
            val replies = mutableListOf<String>()
            val request = WeatherFixRequest { replies.add(it) }
            var stops = 0
            request.start(stop = { stops++ }) {}
            if (timeout) request.fail("location_timeout")
            if (request.takeFix()) request.finish { replies.add("success") }
            request.fail("location_timeout")
            assertFalse(request.takeFix())
            assertEquals(1, stops)
            assertEquals(listOf(if (timeout) "location_timeout" else "success"), replies)
        }
    }

    @Test
    fun unusableFixAllowsOneAlternativeBeforeTheOriginalDeadline() {
        val replies = mutableListOf<String>()
        var stops = 0
        var attempts = 0
        val request = WeatherFixRequest { replies.add(it) }
        request.start(stop = { stops++ }, fallback = { attempts++ }) {}
        request.unavailable()
        assertEquals(1, attempts)
        assertEquals(0, stops)
        assertTrue(request.takeFix())
        request.unavailable()
        request.finish { replies.add("success") }
        request.fail("location_timeout")
        assertEquals(1, stops)
        assertEquals(listOf("success"), replies)
    }

    @Test
    fun bothProvidersUnavailableOrPermissionRevokedDuringFallback() {
        for (denied in listOf(false, true)) {
            val errors = mutableListOf<String>()
            var attempts = 0
            val request = WeatherFixRequest { errors.add(it) }
            request.start(stop = {}, fallback = {
                attempts++
                if (denied) throw SecurityException()
            }) { throw IllegalArgumentException() }
            request.unavailable()
            request.unavailable()
            assertEquals(1, attempts)
            assertEquals(listOf(if (denied) "location_permission_denied" else "location_unavailable"), errors)
        }
    }

    @Test
    fun cancellationTimeoutAndPermissionDenialNeverTriggerAnotherLookup() {
        for (reason in listOf("location_timeout", "location_unavailable", "location_permission_denied")) {
            val errors = mutableListOf<String>()
            val request = WeatherFixRequest { errors.add(it) }
            request.start(stop = {}, fallback = { error("unexpected retry") }) {
                if (reason == "location_permission_denied") throw SecurityException()
            }
            request.fail(reason)
            request.unavailable()
            assertEquals(listOf(reason), errors)
        }
    }

    @Test
    fun slowNetworkFixFitsInsideSharedDeadlineWhenFusedStalls() {
        // Synthetic clock. Fused never answers, network takes 6.8 seconds.
        val replies = mutableListOf<String>()
        var stops = 0
        val request = WeatherFixRequest { replies.add(it) }
        val events = sortedMapOf<Long, () -> Unit>()
        events[WeatherFixRequest.TIMEOUT_MS] = { request.fail("location_timeout") }
        events[WeatherFixRequest.NETWORK_START_MS] = { request.onSlowFix { true } }
        request.start(stop = { stops++ }, fallback = {
            events[WeatherFixRequest.NETWORK_START_MS + 6_800L] = {
                if (request.takeFix()) request.finish { replies.add("network") }
            }
        }) {}
        while (events.isNotEmpty()) events.remove(events.firstKey())!!.invoke()
        assertEquals(12_000L, WeatherFixRequest.TIMEOUT_MS)
        assertEquals(1, stops)
        assertEquals(listOf("network"), replies)
    }

    @Test
    fun slowProviderHandsOffOnlyOnceBeforeAbsoluteTimeout() {
        val errors = mutableListOf<String>()
        var alternatives = 0
        var stops = 0
        val request = WeatherFixRequest { errors.add(it) }
        request.start(stop = { stops++ }, fallback = { alternatives++ }) {}
        request.onSlowFix { true }
        request.onSlowFix { error("already on the alternative") }
        assertEquals(1, alternatives)
        assertEquals(0, stops)
        request.fail("location_timeout")
        request.onSlowFix { error("already finished") }
        assertFalse(request.takeFix())
        assertEquals(1, stops)
        assertEquals(listOf("location_timeout"), errors)
    }

    @Test
    fun networkDisappearsDuringSlowFallbackWithoutCancellingFused() {
        val results = mutableListOf<String>()
        val request = WeatherFixRequest { results.add(it) }
        var stops = 0
        request.start(stop = { stops++ }, fallback = {
            throw IllegalArgumentException("Provider removed after availability check")
        }) {}
        request.onSlowFix { true }
        assertEquals(0, stops)
        assertTrue(request.takeFix())
        request.finish { results.add("fused") }
        assertEquals(1, stops)
        assertEquals(listOf("fused"), results)
    }

    @Test
    fun unavailableAlternativeKeepsWaitingForTheOriginalFix() {
        val results = mutableListOf<String>()
        val request = WeatherFixRequest { results.add(it) }
        request.start(stop = {}, fallback = { error("no enabled alternative") }) {}
        request.onSlowFix { false }
        assertTrue(request.takeFix())
        request.onSlowFix { error("geocoding must not trigger a second fix") }
        request.finish { results.add("success") }
        assertEquals(listOf("success"), results)
    }

    @Test
    fun permissionLossOrCancellationPreventsSlowFixHandoff() {
        for (cancel in listOf(true, false)) {
            val results = mutableListOf<String>()
            val request = WeatherFixRequest { results.add(it) }
            request.start(stop = {}, fallback = { error("unwanted handoff") }) {}
            if (cancel) request.fail()
            request.onSlowFix { throw SecurityException() }
            assertFalse(request.takeFix())
            assertEquals(listOf(if (cancel) "location_unavailable" else "location_permission_denied"), results)
        }
    }

    @Test
    fun rejectsStaleAndInvalidLocationAfterTravel() {
        val now = 1_000_000_000_000L
        assertTrue(isFreshWeatherFix(now - 60_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now - 900_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now + 1, now))
        assertFalse(isFreshWeatherFix(0, now))
    }
}

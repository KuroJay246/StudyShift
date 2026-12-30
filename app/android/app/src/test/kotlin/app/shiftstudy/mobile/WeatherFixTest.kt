package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WeatherFixTest {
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
    fun rejectsStaleAndInvalidLocationAfterTravel() {
        val now = 1_000_000_000_000L
        assertTrue(isFreshWeatherFix(now - 60_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now - 900_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now + 1, now))
        assertFalse(isFreshWeatherFix(0, now))
    }
}

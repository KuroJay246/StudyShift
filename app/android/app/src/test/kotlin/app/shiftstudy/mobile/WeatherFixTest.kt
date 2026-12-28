package app.shiftstudy.mobile

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WeatherFixTest {
    @Test
    fun rejectsStaleAndInvalidLocationAfterTravel() {
        val now = 1_000_000_000_000L
        assertTrue(isFreshWeatherFix(now - 60_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now - 900_000_000_000L, now))
        assertFalse(isFreshWeatherFix(now + 1, now))
        assertFalse(isFreshWeatherFix(0, now))
    }
}

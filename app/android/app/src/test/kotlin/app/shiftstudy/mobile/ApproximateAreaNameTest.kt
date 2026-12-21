package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ApproximateAreaNameTest {
    @Test
    fun prefersLocalityAndShowsBroadRegionAndCountry() {
        val result = ApproximateAreaName.fromComponents(
            locality = " Bridgetown ",
            subAdministrativeArea = "Saint Michael",
            administrativeArea = "Saint Michael",
            countryName = "Barbados",
        )

        assertEquals("Bridgetown", result?.name)
        assertEquals("Bridgetown, Saint Michael, Barbados", result?.label)
    }

    @Test
    fun fallsBackToBroadAdministrativeAreaWhenLocalityIsMissing() {
        val result = ApproximateAreaName.fromComponents(
            locality = null,
            subAdministrativeArea = " Saint Michael ",
            administrativeArea = "Saint Michael",
            countryName = "Barbados",
        )

        assertEquals("Saint Michael", result?.name)
        assertEquals("Saint Michael, Barbados", result?.label)
    }

    @Test
    fun returnsNoNameWhenTheGeocoderHasNoBroadAreaInformation() {
        assertNull(
            ApproximateAreaName.fromComponents(
                locality = " ",
                subAdministrativeArea = null,
                administrativeArea = null,
                countryName = null,
            ),
        )
    }
}

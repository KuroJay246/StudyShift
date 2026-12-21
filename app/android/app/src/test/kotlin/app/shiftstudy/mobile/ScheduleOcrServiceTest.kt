package app.shiftstudy.mobile

import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class ScheduleOcrServiceTest {
    @Test
    fun `positioned OCR payload overflow is rejected instead of silently truncated`() {
        val token = OcrTextToken("x".repeat(300_001), .1f, .1f, .9f, .2f, 0)

        val error = assertThrows(IOException::class.java) {
            listOf(token).toJsonWithinLimit()
        }

        assertTrue(error.message!!.contains("verify completely"))
    }

    @Test
    fun `positioned OCR payload retains observation provenance`() {
        val token = OcrTextToken(
            text = "A1",
            left = .1f,
            top = .1f,
            right = .2f,
            bottom = .2f,
            page = 2,
            observationId = "mlkit-full-page-page-2/page-2/token-0",
            recognitionPassId = "mlkit-full-page-page-2",
            source = "fullPageOcr",
            geometryOrigin = "ocrElementBounds",
        )

        val encoded = listOf(token).toJsonWithinLimit()

        assertTrue(encoded.contains("\"observationId\":\"mlkit-full-page-page-2/page-2/token-0\""))
        assertTrue(encoded.contains("\"recognitionPassId\":\"mlkit-full-page-page-2\""))
        assertTrue(encoded.contains("\"source\":\"fullPageOcr\""))
        assertTrue(encoded.contains("\"geometryOrigin\":\"ocrElementBounds\""))
        assertTrue(encoded.contains("\"confidence\":null"))
    }

    @Test
    fun `visual fill evidence is transported separately with confidence and source`() {
        val region = OcrVisualRegion(
            id = "synthetic-page-0-fill-1",
            page = 0,
            left = .15f,
            top = .20f,
            right = .25f,
            bottom = .24f,
            argb = 0xFF22AA66.toInt(),
            confidence = .91f,
            source = "renderedPdfPixels",
        )
        val encoded = listOf(
            OcrTextToken(
                text = "Synthetic Staff",
                left = .01f,
                top = .2f,
                right = .1f,
                bottom = .23f,
                page = 0,
                visualRegions = listOf(region),
            ),
        ).toJsonWithinLimit()

        assertTrue(encoded.contains("\"visualRegions\":["))
        assertTrue(encoded.contains("\"id\":\"synthetic-page-0-fill-1\""))
        assertTrue(encoded.contains("\"argb\":${region.argb.toLong() and 0xFFFFFFFFL}"))
        assertTrue(encoded.contains("\"confidence\":${region.confidence.toDouble()}"))
        assertTrue(encoded.contains("\"source\":\"renderedPdfPixels\""))
    }
}

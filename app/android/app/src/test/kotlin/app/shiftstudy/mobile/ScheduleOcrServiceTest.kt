package app.shiftstudy.mobile

import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import org.junit.Assert.assertEquals

class ScheduleOcrServiceTest {
    @Test
    fun denseSheetRetainsPositionsWithinPipeBudget() {
        val tokens = List(5000) { i ->
            OcrTextToken("Q$i", .01f, .1f, .9f, .2f, 0, observationId = "example-grid-position-$i")
        }
        val encoded = tokens.toPipeLayout()
        assertTrue(encoded.startsWith("{\"layoutV1\":[[\"Q0\","))
        assertTrue(encoded.endsWith("]]}"))
        assertEquals(tokens.size, "example-grid-position-".toRegex().findAll(encoded).count())
        assertTrue(encoded.length <= MAX_PIPE_LAYOUT_CHARS)
    }

    @Test
    fun `dense grid survives bounded pipe transport without losing any observations`() {
        val tokens = List(1550) { i ->
            OcrTextToken("Q$i", .01f, .1f, .9f, .2f, 0, observationId = "example-grid-position-$i")
        }
        val layout = tokens.toJsonWithinLimit(MAX_PIPE_LAYOUT_CHARS)
        assertTrue(layout.length > 300_000)
        val text = "Synthetic résumé 🌎".repeat(12_000)
        val output = ByteArrayOutputStream()
        writeOcrPayload(output, text, layout)
        val bytes = output.toByteArray()
        assertTrue(bytes.size > 562_412)
        assertEquals(text to layout, readOcrPayload(ByteArrayInputStream(bytes)))
        assertThrows(IOException::class.java) {
            readOcrPayload(ByteArrayInputStream(bytes, 0, bytes.size - 1))
        }
    }

    @Test
    fun `invalid lengths and malformed strings fail closed before reaching review`() {
        for (bytes in listOf(
            byteArrayOf(-1, -1, -1, -1),
            byteArrayOf(127, -1, -1, -1),
            byteArrayOf(0, 0, 0, 1, -1, 0, 0, 0, 2, 91, 93),
        )) {
            assertThrows(IOException::class.java) { readOcrPayload(ByteArrayInputStream(bytes)) }
        }
        assertThrows(IOException::class.java) {
            writeOcrPayload(ByteArrayOutputStream(), "x".repeat(500_001), "[]")
        }
        assertThrows(IOException::class.java) {
            writeOcrPayload(ByteArrayOutputStream(), "text", "x".repeat(MAX_PIPE_LAYOUT_CHARS + 1))
        }
    }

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

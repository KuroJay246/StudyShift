package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.TimeoutException

class ScheduleOcrRenderingTest {
    @Test
    fun darkTableWithSectionDividerKeepsGlyphsAndDivider() {
        val black = 0xff000000.toInt()
        val raster = object : PixelRaster {
            override val width = 640
            override val height = 480
            override fun readRow(y: Int, pixels: IntArray) {
                pixels.fill(-1)
                if (y in 40..440) {
                    for (x in listOf(20, 120, 170, 220, 300, 520)) pixels[x] = black
                    pixels.fill(black, 260, 268)
                    if (y % 40 == 0) pixels.fill(black, 20, 521)
                }
                if (y == 65) pixels.fill(black, 42, 80)
            }
        }
        val rules = requireNotNull(detectRuledRoster(raster))
        assertTrue(rules.supplementalOnly)
        val pixels = IntArray(raster.width)
        raster.readRow(65, pixels)
        rules.clearRow(65, pixels)
        assertEquals(-1, pixels[120])
        assertEquals(black, pixels[60])
        assertEquals(black, pixels[263])
        raster.readRow(80, pixels)
        rules.clearRow(80, pixels)
        assertEquals(-1, pixels[130])
        assertEquals(black, pixels[263])
    }

    @Test
    fun sparseRuledRosterRecoversOnlyContinuousBorders() {
        val vertical = setOf(10, 90, 230, 340, 460, 590)
        val horizontal = setOf(50, 90, 130, 170, 210, 250)
        val grey = 0xff888888.toInt()
        val raster = object : PixelRaster {
            override val width = 600
            override val height = 340
            var ruled = true
            override fun readRow(y: Int, pixels: IntArray) {
                pixels.fill(-1)
                if (ruled && y in 50..250) {
                    for (x in vertical) pixels[x] = grey
                    if (y in horizontal) pixels.fill(grey, 10, 591)
                }
                if (y == 70) pixels.fill(0xff000000.toInt(), 30, 56)
                if (y == 300) pixels.fill(grey, 10, 591) // unrelated underline
            }
        }
        val grid = detectRuledRoster(raster)!!
        assertFalse(grid.supplementalOnly)
        assertEquals(vertical, grid.columns.toSet())
        assertEquals(horizontal, grid.rows.toSet())
        val pixels = IntArray(raster.width)
        for (y in 0 until raster.height) {
            raster.readRow(y, pixels)
            grid.clearRow(y, pixels)
            val expected = IntArray(raster.width) { -1 }
            if (y == 70) expected.fill(0xff000000.toInt(), 30, 56)
            if (y == 300) expected.fill(grey, 10, 591)
            assertTrue(pixels.contentEquals(expected))
        }
        raster.ruled = false
        assertNull(detectRuledRoster(raster))
    }

    @Test
    fun retiredWorkerCannotContinuePdfRecognitionOrDeliverTimeoutFallback() {
        val old = OcrServiceLifetime()
        val page = OcrDocument("Synthetic page", emptyList())
        var attempts = 0
        assertThrows(InterruptedIOException::class.java) {
            combinePdfTextWithRasterOrFallback(page, old) {
                attempts++
                old.retire()
                throw TimeoutException("Client disconnected during recognition")
            }
        }
        assertThrows(InterruptedIOException::class.java) {
            combinePdfTextWithRasterOrFallback(null, old) {
                attempts++
                page
            }
        }
        assertEquals(1, attempts)
        val disconnected = OcrServiceLifetime()
        assertThrows(InterruptedIOException::class.java) {
            combinePdfTextWithRasterOrFallback(null, disconnected) {
                disconnected.retire()
                page
            }
        }
        val retry = OcrServiceLifetime()
        assertEquals(page, combinePdfTextWithRasterOrFallback(null, retry) { page })
    }

    @Test
    fun denseRosterNormalizesEachObservationOnce() {
        val cells = List(512) { i ->
            val left = (i % 16) / 16f
            val top = (i / 16) / 32f
            OcrTextToken("Q${i % 16}", left, top, left + .04f, top + .02f, 0, "printed-$i")
        }
        val copies = cells.mapIndexed { i, cell ->
            cell.copy(text = " ${cell.text.lowercase()} ", observationId = "scan-$i")
        }
        val conflict = cells.first().copy(text = "R9", observationId = "different")
        val nextPage = cells.first().copy(page = 1, observationId = "page-two")
        val input = cells + copies + conflict + nextPage
        var normalizations = 0
        val result = deduplicateOcrTokens(input) {
            normalizations++
            it.trim().lowercase()
        }
        assertEquals(cells + conflict + nextPage, result)
        assertEquals(input.size, normalizations)
        assertEquals(result, deduplicateOcrTokens(input))
    }

    @Test
    fun denseRosterReadsOneBitmapRowPerSampledRow() {
        // A two-pixel stride. Alpha must still composite against white.
        val raster = SyntheticRaster(1600, 1200)
        raster.fillRect(80, 100, 160, 180, 0x80000000.toInt())
        val fill = detectCandidateFillRegions(raster, page = 3, source = "renderedPdfPixels").single()
        assertEquals("page-3-fill-0", fill.id)
        assertEquals(0xFF7F7F7F.toInt(), fill.argb)
        assertEquals(80 / 1600f, fill.left, 0f)
        assertEquals(180 / 1200f, fill.bottom, 0f)
        assertEquals(600, raster.reads)
    }

    @Test
    fun `unpositioned words use only the exact selectable offset and preserve raster evidence`() {
        val box = PdfTextBounds(10f, 20f, 30f, 40f)
        val raster = listOf(OcrTextToken("Training", 0f, 0f, .1f, .1f, 0))
        val found = missingPdfWords("Training TR A1 VA", raster) { word ->
            when (word) {
                "TR" -> listOf(0 to box, 9 to box)
                "A1" -> listOf(12 to box, 12 to box)
                "VA" -> throw IllegalArgumentException()
                else -> throw AssertionError("Existing raster word was searched")
            }
        }
        assertEquals(listOf(PdfTextEntry("TR", listOf(box))), found)
        assertTrue(missingPdfWords("a ".repeat(65), emptyList()) { error("too large") }.isEmpty())
    }

    @Test
    fun `candidate detector tolerates small within-fill color variation`() {
        val raster = SyntheticRaster(120, 80)
        raster.fillWithVariation(20, 18, 58, 48, 0xFF70A060.toInt())

        val regions = detectCandidateFillRegions(raster, page = 2, source = "renderedPdfPixels")

        assertEquals(1, regions.size)
        val region = regions.single()
        assertEquals(2, region.page)
        assertEquals("renderedPdfPixels", region.source)
        assertTrue(region.left in .15f.. .18f)
        assertTrue(region.top in .20f.. .24f)
        assertTrue(region.right in .45f.. .51f)
        assertTrue(region.bottom in .56f.. .64f)
        assertTrue(region.confidence >= .75f)
    }

    @Test
    fun `white page with small text and isolated noise yields no fill candidate`() {
        val raster = SyntheticRaster(160, 100)
        raster.fillRect(20, 10, 23, 17, 0xFF101010.toInt()) // synthetic text
        raster.fillRect(45, 10, 48, 17, 0xFF101010.toInt())
        raster.fillRect(90, 40, 93, 43, 0xFF31A86B.toInt()) // isolated noise

        assertTrue(
            detectCandidateFillRegions(raster, page = 0, source = "renderedImagePixels").isEmpty(),
        )
    }

    @Test
    fun `partial and merged fills remain bounded candidates rather than cells`() {
        val raster = SyntheticRaster(200, 100)
        // A partial fill in one synthetic cell and a second fill spanning two
        // adjacent cells. Without table-line evidence the detector must report
        // the actual connected regions, not fabricate cell boundaries.
        raster.fillRect(25, 30, 70, 65, 0xFF4080B0.toInt())
        raster.fillRect(100, 25, 180, 68, 0xFFB08040.toInt())

        val regions = detectCandidateFillRegions(raster, page = 0, source = "renderedPdfPixels")

        assertEquals(2, regions.size)
        assertTrue(regions.all { it.left >= 0f && it.top >= 0f && it.right <= 1f && it.bottom <= 1f })
        assertTrue(regions.any { it.left < .15f && it.right in .30f.. .40f })
        assertTrue(regions.any { it.left in .45f.. .55f && it.right >= .85f })
    }

    @Test
    fun `candidate regions do not assign a schedule meaning`() {
        val raster = SyntheticRaster(100, 100).apply {
            fillRect(20, 20, 80, 80, 0xFF101010.toInt())
        }

        val region = detectCandidateFillRegions(raster, page = 0, source = "renderedImagePixels").single()

        assertEquals(0xFF101010.toInt(), region.argb)
    }

    @Test
    fun `invalid OCR confidence is treated as unavailable`() {
        assertEquals(0f, normalizeOcrConfidence(0f))
        assertEquals(0.42f, normalizeOcrConfidence(0.42f))
        assertNull(normalizeOcrConfidence(-0.1f))
        assertNull(normalizeOcrConfidence(1.1f))
        assertNull(normalizeOcrConfidence(Float.NaN))
        assertNull(normalizeOcrConfidence(Float.POSITIVE_INFINITY))
    }

    @Test
    fun `OCR confidence survives the Android Flutter token payload`() {
        val confidence = 0.42f
        val json = listOf(
            OcrTextToken(
                text = "SyntheticName",
                left = .1f,
                top = .2f,
                right = .2f,
                bottom = .3f,
                page = 0,
                confidence = confidence,
            ),
        ).toJsonWithinLimit()

        assertTrue(json.contains("\"confidence\":${confidence.toDouble()}"))
    }

    @Test
    fun `recognition evidence identities are unique between extraction runs`() {
        val firstRun = extractionEvidenceIdentity(
            extractionRunId = "synthetic-run-one",
            passName = "pdf-text-page-0",
            page = 0,
            tokenIndex = 0,
        )
        val secondRun = extractionEvidenceIdentity(
            extractionRunId = "synthetic-run-two",
            passName = "pdf-text-page-0",
            page = 0,
            tokenIndex = 0,
        )

        assertEquals("synthetic-run-one/pdf-text-page-0", firstRun.recognitionPassId)
        assertEquals(
            "synthetic-run-one/pdf-text-page-0/page-0/token-0",
            firstRun.observationId,
        )
        assertTrue(firstRun.recognitionPassId != secondRun.recognitionPassId)
        assertTrue(firstRun.observationId != secondRun.observationId)
    }

    @Test
    fun `PDF roster preserves selectable text and marks visual verification incomplete on timeout`() {
        val textLayer = OcrDocument(
            text = "1 2 3\nSynthetic Worker\nA1",
            tokens = listOf(OcrTextToken("A1", .2f, .3f, .24f, .32f, 0)),
        )

        val result = combinePdfTextWithRasterOrFallback(textLayer) {
            throw TimeoutException("synthetic OCR timeout")
        }

        assertEquals(textLayer.text, result.text)
        assertEquals(textLayer.tokens, result.tokens)
        assertTrue(result.visualVerificationIncomplete)
    }

    @Test
    fun `scanned roster without selectable text still fails when OCR times out`() {
        val error = assertThrows(TimeoutException::class.java) {
            combinePdfTextWithRasterOrFallback(null) {
                throw TimeoutException("synthetic OCR timeout")
            }
        }

        assertTrue(error.message!!.contains("synthetic OCR timeout"))
    }

    @Test
    fun `structured roster PDF trusts positioned text instead of merging unrelated OCR`() {
        assertEquals(
            PdfExtractionStrategy.TEXT_LAYER,
            pdfExtractionStrategy(
                rosterTable = true,
                hasTextLayer = true,
                hasStructuredRosterTableText = true,
            ),
        )
        assertEquals(
            PdfExtractionStrategy.ROSTER_HYBRID,
            pdfExtractionStrategy(
                rosterTable = true,
                hasTextLayer = true,
                hasStructuredRosterTableText = false,
            ),
        )
        assertEquals(
            PdfExtractionStrategy.ROSTER_HYBRID,
            pdfExtractionStrategy(
                rosterTable = true,
                hasTextLayer = true,
                hasStructuredRosterTableText = true,
                forceVisualVerification = true,
            ),
        )
    }

    @Test
    fun `structured table detection uses geometry rather than employer vocabulary`() {
        val tokens = buildList {
            for (day in 1..15) {
                val centerX = .2f + (day - 1) * .04f
                add(OcrTextToken(day.toString(), centerX - .008f, .1f, centerX + .008f, .115f, 0))
            }
            for (row in 0..3) {
                val y = .16f + row * .04f
                add(OcrTextToken("Worker${row + 1}", .02f, y, .12f, y + .015f, 0))
                for (day in 1..15) {
                    val centerX = .2f + (day - 1) * .04f
                    add(OcrTextToken("C${day}", centerX - .01f, y, centerX + .01f, y + .015f, 0))
                }
            }
        }

        assertTrue(hasStructuredRosterTableText(tokens))
    }


    @Test
    fun `structured roster with a wholly missing date column requires visual verification`() {
        val missingDay = 8
        val tokens = buildList {
            for (day in 1..15) {
                val centerX = .2f + (day - 1) * .04f
                add(OcrTextToken(day.toString(), centerX - .008f, .1f, centerX + .008f, .115f, 0))
            }
            for (row in 0..3) {
                val y = .16f + row * .04f
                add(OcrTextToken("Worker${row + 1}", .02f, y, .12f, y + .015f, 0))
                for (day in 1..15) {
                    if (day == missingDay) continue
                    val centerX = .2f + (day - 1) * .04f
                    add(OcrTextToken("C${day}", centerX - .01f, y, centerX + .01f, y + .015f, 0))
                }
            }
        }

        assertTrue(!hasStructuredRosterTableText(tokens))
    }

    @Test
    fun `weak roster text keeps targeted raster verification`() {
        assertEquals(
            PdfExtractionStrategy.ROSTER_HYBRID,
            pdfExtractionStrategy(
                rosterTable = true,
                hasTextLayer = true,
                hasStructuredRosterTableText = false,
            ),
        )
    }

    @Test
    fun `numeric prose is not considered a complete roster table`() {
        val tokens = listOf(
            OcrTextToken("1", .1f, .1f, .12f, .12f, 0),
            OcrTextToken("2", .2f, .1f, .22f, .12f, 0),
            OcrTextToken("3", .3f, .1f, .32f, .12f, 0),
            OcrTextToken("4", .4f, .1f, .42f, .12f, 0),
            OcrTextToken("5", .5f, .1f, .52f, .12f, 0),
            OcrTextToken("Notes", .1f, .2f, .2f, .22f, 0),
            OcrTextToken("for", .21f, .2f, .25f, .22f, 0),
            OcrTextToken("the", .26f, .2f, .3f, .22f, 0),
            OcrTextToken("week", .31f, .2f, .4f, .22f, 0),
        )

        assertTrue(!hasStructuredRosterTableText(tokens))
    }

    @Test
    fun `repeated values in one date column do not prove a complete roster grid`() {
        val tokens = buildList {
            for (day in 1..15) {
                val centerX = .2f + (day - 1) * .04f
                add(OcrTextToken(day.toString(), centerX - .008f, .1f, centerX + .008f, .115f, 0))
            }
            for (row in 0..3) {
                val y = .16f + row * .04f
                add(OcrTextToken("Worker${row + 1}", .02f, y, .12f, y + .015f, 0))
                add(OcrTextToken("A1", .2f, y, .22f, y + .015f, 0))
                add(OcrTextToken("B2", .21f, y, .23f, y + .015f, 0))
            }
        }

        assertFalse(hasStructuredRosterTableText(tokens))
    }

    @Test
    fun `roster text with only a small portion of date columns falls back to verification`() {
        val tokens = buildList {
            for (day in 1..15) {
                val centerX = .2f + (day - 1) * .04f
                add(OcrTextToken(day.toString(), centerX - .008f, .1f, centerX + .008f, .115f, 0))
            }
            for (row in 0..3) {
                val y = .16f + row * .04f
                add(OcrTextToken("Worker${row + 1}", .02f, y, .12f, y + .015f, 0))
                for (day in 0..4) {
                    val centerX = .2f + day * .04f
                    add(OcrTextToken("A1", centerX - .01f, y, centerX + .01f, y + .015f, 0))
                }
            }
        }

        assertFalse(hasStructuredRosterTableText(tokens))
    }

    @Test
    fun `merged text and raster token overflow is reported instead of truncated`() {
        val tokens = (0..10_000).map { index ->
            OcrTextToken("token$index", .1f, .1f, .2f, .12f, index)
        }

        try {
            combineOcrDocuments(
                OcrDocument("selectable text", tokens),
                OcrDocument("raster text", emptyList()),
            )
            throw AssertionError("Expected OCR token overflow to be rejected")
        } catch (expected: IOException) {
            assertTrue(expected.message!!.contains("verify completely"))
        }
    }

    @Test
    fun `hybrid roster OCR keeps selectable text and adds raster-only tokens`() {
        val dateToken = OcrTextToken("15", .4f, .1f, .42f, .12f, 0)
        val combined = combineOcrDocuments(
            preferred = OcrDocument("Permanent supervisors\nSynthetic One", listOf(dateToken)),
            supplemental = OcrDocument(
                "raster text",
                listOf(
                    OcrTextToken("15", .401f, .101f, .421f, .121f, 0),
                    OcrTextToken("VA", .4f, .2f, .43f, .22f, 0),
                ),
            ),
        )

        assertEquals("Permanent supervisors\nSynthetic One", combined.text)
        assertEquals(listOf("15", "VA"), combined.tokens.map { it.text })
        assertEquals(dateToken, combined.tokens.first())
    }

    @Test
    fun `hybrid roster OCR retains visual fills when duplicate raster text is removed`() {
        val pdfText = OcrTextToken("Roster", .1f, .1f, .2f, .12f, 0)
        val fill = OcrVisualRegion(
            id = "page-0-fill-1",
            page = 0,
            left = .2f,
            top = .2f,
            right = .3f,
            bottom = .3f,
            argb = 0xffe6f4e7.toInt(),
            confidence = .96f,
            source = "renderedPdfPixels",
        )
        val rasterDuplicate = pdfText.copy(visualRegions = listOf(fill))

        val combined = combineOcrDocuments(
            preferred = OcrDocument("Roster", listOf(pdfText)),
            supplemental = OcrDocument("Roster", listOf(rasterDuplicate)),
        )

        assertEquals(listOf("Roster"), combined.tokens.map(OcrTextToken::text))
        assertEquals(listOf(fill), combined.tokens.flatMap(OcrTextToken::visualRegions))
    }

    @Test
    fun `hybrid roster OCR preserves overlapping conflicting readings with provenance`() {
        val pdfText = OcrTextToken(
            text = "AL",
            left = .4f,
            top = .1f,
            right = .45f,
            bottom = .12f,
            page = 0,
            observationId = "pdf-observation",
            recognitionPassId = "pdf-text-pass",
            source = "pdfText",
            geometryOrigin = "pdfWordBounds",
            confidence = 1f,
        )
        val rasterOcr = OcrTextToken(
            text = "L",
            left = .401f,
            top = .101f,
            right = .449f,
            bottom = .119f,
            page = 0,
            observationId = "ocr-observation",
            recognitionPassId = "mlkit-strip-pass",
            source = "regionOcr",
            geometryOrigin = "ocrElementBounds",
            confidence = .7f,
        )

        val combined = combineOcrDocuments(
            preferred = OcrDocument("AL", listOf(pdfText)),
            supplemental = OcrDocument("L", listOf(rasterOcr)),
        )

        assertEquals(listOf("AL", "L"), combined.tokens.map(OcrTextToken::text))
        assertEquals(listOf("pdfText", "regionOcr"), combined.tokens.map(OcrTextToken::source))
        assertEquals(
            listOf("pdf-text-pass", "mlkit-strip-pass"),
            combined.tokens.map(OcrTextToken::recognitionPassId),
        )
        assertEquals(listOf("pdf-observation", "ocr-observation"), combined.tokens.map(OcrTextToken::observationId))
    }

    @Test
    fun `ordinary PDF keeps the selectable text optimization`() {
        assertEquals(
            PdfExtractionStrategy.TEXT_LAYER,
            pdfExtractionStrategy(rosterTable = false, hasTextLayer = true),
        )
    }

    @Test
    fun `positioned PDF text becomes normalized tokens on the original page`() {
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(
                PdfTextEntry(
                    text = "Synthetic Staff",
                    bounds = listOf(PdfTextBounds(left = 72f, top = 72f, right = 144f, bottom = 90f)),
                ),
                PdfTextEntry(
                    text = "A1",
                    bounds = listOf(PdfTextBounds(left = 210f, top = 72f, right = 228f, bottom = 90f)),
                ),
            ),
            pageWidthPoints = 612f,
            pageHeightPoints = 792f,
            page = 3,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(listOf("Synthetic", "Staff", "A1"), tokens.map { it.text })
        assertEquals(3, tokens[0].page)
        assertEquals(.1176f, tokens[0].left, .0001f)
        assertEquals(.0909f, tokens[0].top, .0001f)
        assertEquals(.2353f, tokens[1].right, .0001f)
        assertEquals(.1136f, tokens[0].bottom, .0001f)
        assertEquals("pdfText", tokens[0].source)
        assertEquals("pdfWordBounds", tokens[0].geometryOrigin)
        assertEquals(
            "synthetic-pdf-run/pdf-text-page-3",
            tokens[0].recognitionPassId,
        )
        assertEquals(
            "synthetic-pdf-run/pdf-text-page-3/page-3/token-0",
            tokens[0].observationId,
        )
    }

    @Test
    fun `positioned PDF text splits a multi date line across its line bounds`() {
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(
                PdfTextEntry(
                    text = "1 2 3 4",
                    bounds = listOf(PdfTextBounds(0f, 0f, 300f, 12f)),
                ),
            ),
            pageWidthPoints = 300f,
            pageHeightPoints = 100f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(listOf("1", "2", "3", "4"), tokens.map { it.text })
        assertTrue(tokens.zipWithNext().all { (left, right) ->
            (left.left + left.right) < (right.left + right.right)
        })
    }

    @Test
    fun `positioned PDF text reports token-limit overflow instead of truncating`() {
        val entries = (0..10_000).map { index ->
            val left = index.toFloat()
            PdfTextEntry(
                text = "A1",
                bounds = listOf(PdfTextBounds(left, 0f, left + .5f, .5f)),
            )
        }

        assertThrows(IOException::class.java) {
            pdfTextEntriesToOcrTokens(
                entries = entries,
                pageWidthPoints = 20_000f,
                pageHeightPoints = 10f,
                page = 0,
                extractionRunId = "synthetic-pdf-run",
            )
        }
    }

    @Test
    fun `positioned PDF text tolerates grouped bounds that do not match word count`() {
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(
                PdfTextEntry(
                    text = "1 2 3 4 5 6",
                    bounds = listOf(
                        PdfTextBounds(10f, 20f, 38f, 32f),
                        PdfTextBounds(44f, 20f, 72f, 32f),
                        PdfTextBounds(80f, 20f, 110f, 32f),
                    ),
                ),
            ),
            pageWidthPoints = 120f,
            pageHeightPoints = 100f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(listOf("1", "2", "3", "4", "5", "6"), tokens.map { it.text })
        assertTrue(tokens.first().left < .1f)
        assertTrue(tokens.last().right > .9f)
        assertTrue(tokens.zipWithNext().all { (left, right) -> left.left < right.left })
    }

    @Test
    fun `multiline PDF text maps glyph bounds to actual nonuniform line positions`() {
        val text = "1 2 3 4 5\nWorker A1"
        val headerY = 12f
        val workerY = 84f
        val glyphBounds = buildList {
            var x = 10f
            for (character in "12345") {
                add(PdfTextBounds(x, headerY, x + 6f, headerY + 10f))
                x += 12f
            }
            x = 20f
            for (character in "WorkerA1") {
                add(PdfTextBounds(x, workerY, x + 6f, workerY + 10f))
                x += 9f
            }
        }

        val entry = PdfTextEntry(text = text, bounds = glyphBounds)
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(entry),
            pageWidthPoints = 150f,
            pageHeightPoints = 120f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(listOf("1", "2", "3", "4", "5", "Worker", "A1"), tokens.map { it.text })
        assertTrue(tokens.take(5).all { it.top == headerY / 120f && it.bottom == (headerY + 10f) / 120f })
        assertTrue(tokens.drop(5).all { it.top == workerY / 120f && it.bottom == (workerY + 10f) / 120f })
        assertEquals(text, pdfTextEntriesToRecognizedText(listOf(entry)))
    }

    @Test
    fun `multiline PDF text with unmatchable bounds remains text without invented positions`() {
        val entry = PdfTextEntry(
            text = "1 2 3 4 5\nWorker A1",
            bounds = listOf(
                PdfTextBounds(10f, 12f, 45f, 22f),
                PdfTextBounds(20f, 84f, 45f, 94f),
                PdfTextBounds(48f, 84f, 60f, 94f),
            ),
        )

        assertEquals(
            emptyList<OcrTextToken>(),
            pdfTextEntriesToOcrTokens(
                entries = listOf(entry),
                pageWidthPoints = 150f,
                pageHeightPoints = 120f,
                page = 0,
                extractionRunId = "synthetic-pdf-run",
            ),
        )
        assertEquals(entry.text, pdfTextEntriesToRecognizedText(listOf(entry)))
    }

    @Test
    fun `PDF text preserves a dense fifteen day run with one bound per word`() {
        val dayLabels = (1..15).joinToString(" ")
        val bounds = (1..15).map { day ->
            val left = day * 16f
            PdfTextBounds(left, 20f, left + 8f, 32f)
        }

        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(PdfTextEntry(text = dayLabels, bounds = bounds)),
            pageWidthPoints = 260f,
            pageHeightPoints = 100f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals((1..15).map(Int::toString), tokens.map { it.text })
        assertEquals(15, tokens.size)
        assertTrue(tokens.zipWithNext().all { (left, right) -> left.right < right.left })
    }

    @Test
    fun `unbounded PDF text remains available without positional tokens`() {
        val entries = listOf(
            PdfTextEntry("unbounded synthetic note", emptyList()),
        )
        val tokens = pdfTextEntriesToOcrTokens(
            entries = entries,
            pageWidthPoints = 612f,
            pageHeightPoints = 792f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )
        val recognized = pdfTextEntriesToRecognizedText(
            entries,
        )

        assertEquals("unbounded synthetic note", recognized)
        assertEquals(emptyList<OcrTextToken>(), tokens)
    }

    @Test
    fun `unbounded PDF text does not become a false-positioned roster token`() {
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(PdfTextEntry(text = "Unbounded PDF text", bounds = emptyList())),
            pageWidthPoints = 612f,
            pageHeightPoints = 792f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(emptyList<OcrTextToken>(), tokens)
    }

    @Test
    fun `shuffled multi column PDF text is emitted in visual row order`() {
        val tokens = pdfTextEntriesToOcrTokens(
            entries = listOf(
                pdfEntry("Tuesday", 220f, 100f),
                pdfEntry("A1", 40f, 140f),
                pdfEntry("Monday", 40f, 100f),
                pdfEntry("OFF", 220f, 140f),
            ),
            pageWidthPoints = 612f,
            pageHeightPoints = 792f,
            page = 0,
            extractionRunId = "synthetic-pdf-run",
        )

        assertEquals(listOf("Monday", "Tuesday", "A1", "OFF"), tokens.map { it.text })
    }

    @Test
    fun `PDF parser text preserves platform order for explicit supervisor sections`() {
        val entries = listOf(
            pdfEntry("Permanent Supervisors", 310f, 60f),
            pdfEntry("Permanent One", 300f, 110f),
            pdfEntry("Permanent Two", 300f, 130f),
            pdfEntry("Acting Supervisors", 40f, 300f),
            pdfEntry("Acting One", 40f, 350f),
            pdfEntry("Acting Two", 40f, 370f),
        )

        assertEquals(
            "Permanent Supervisors\nPermanent One\nPermanent Two\n" +
                "Acting Supervisors\nActing One\nActing Two",
            pdfTextEntriesToRecognizedText(entries),
        )
    }

    @Test
    fun `mixed PDF page text preserves positioned and unpositioned entries for review`() {
        val entries = listOf(
            pdfEntry("Monday A1", 40f, 100f),
            PdfTextEntry("Unplaced footer note", emptyList()),
            pdfEntry("Tuesday OFF", 40f, 140f),
        )

        assertEquals(
            "Monday A1\nUnplaced footer note\nTuesday OFF",
            pdfTextEntriesToRecognizedText(entries),
        )
    }

    @Test
    fun `unbounded-only PDF page text remains available to text parsers`() {
        val entries = listOf(
            PdfTextEntry("Synthetic heading", emptyList()),
            PdfTextEntry("Synthetic schedule note", emptyList()),
        )

        assertEquals(
            "Synthetic heading\nSynthetic schedule note",
            pdfTextEntriesToRecognizedText(entries),
        )
    }

    @Test
    fun `PDF text bounds share one document budget across all pages`() {
        assertEquals(20_000, pdfTextBoundsPerPageLimit(pageCount = 1))
        assertEquals(1_666, pdfTextBoundsPerPageLimit(pageCount = 12))
        assertTrue(12 * pdfTextBoundsPerPageLimit(pageCount = 12) <= 20_000)
        assertTrue(pdfTextBoundsExceedRemainingBudget(entryBounds = 1, remaining = 0))
        assertTrue(!pdfTextBoundsExceedRemainingBudget(entryBounds = 2, remaining = 3))
        assertTrue(pdfTextExceedsRemainingBudget(textLength = 4, remaining = 3))
        assertTrue(!pdfTextExceedsRemainingBudget(textLength = 3, remaining = 3))
    }

    private fun pdfEntry(text: String, left: Float, top: Float) = PdfTextEntry(
        text = text,
        bounds = listOf(PdfTextBounds(left, top, left + 60f, top + 16f)),
    )

    @Test
    fun `portrait roster PDF is rendered at the higher readable resolution`() {
        assertEquals(
            OcrPixelSize(width = 1584, height = 2448),
            pdfOcrPixelSize(pageWidth = 792, pageHeight = 1224),
        )
    }

    @Test
    fun `wide pages stay within the raster size bound`() {
        val size = pdfOcrPixelSize(pageWidth = 4000, pageHeight = 2000)

        assertEquals(3000, maxOf(size.width, size.height))
        assertEquals(1500, minOf(size.width, size.height))
    }

    @Test
    fun `roster OCR work budget accounts for the extra recognition passes`() {
        assertEquals(24_000_000L, pdfOcrWorkPixels(3000, 2000, rosterTable = true))
        assertEquals(6_000_000L, pdfOcrWorkPixels(3000, 2000, rosterTable = false))
    }

    @Test
    fun expandedRosterStripsShareTheDocumentPixelCeiling() {
        val limit = 80_000_000L
        val page = 1_000_000L
        val budget = rosterStripBudget(page, 8 * page, limit)
        assertEquals(9_000_000L, budget)
        fun eightPageCost(size: OcrPixelSize) = 8 * (page + 2L * size.width * size.height)
        val original = pdfOcrPixelSize(780, 600, maxScale = 3f, maxPixels = budget / 2)
        assertEquals(75_392_000L, eightPageCost(original))
        val unbounded = pdfOcrPixelSize(820, 630, maxScale = 3f)
        assertEquals(82_390_400L, eightPageCost(unbounded))
        val bounded = pdfOcrPixelSize(820, 630, maxScale = 3f, maxPixels = budget / 2)
        assertEquals(79_980_480L, eightPageCost(bounded))
        // A single page and a single combined strip retain their prior resolution.
        assertEquals(unbounded, pdfOcrPixelSize(820, 630, maxScale = 3f, maxPixels = budget))
        assertEquals(79_000_000L, rosterStripBudget(page, 0, limit))
    }

    @Test
    fun mixedPageSizesCannotSpendTheNextPagesStripBudget() {
        val limit = 80_000_000L
        val areas = listOf(1_000_000L, 2_200_000L, 4_300_000L, 6_000_000L)
        val total = areas.sum()
        assertTrue(areas.sumOf { it + rosterStripBudget(it, total, limit) } <= limit)
        // Large selectable pages can bypass OCR. The existing four-pass
        // admission check still bounds the remaining raster pages.
        assertEquals(3_000_000L, rosterStripBudget(1_000_000L, 31_000_000L, limit))
    }

    @Test
    fun `sparse PDF skips only white margins and retains raster footer and page offsets`() {
        val sparse = rosterPdfContentRows(2000) { it !in 150..320 }
        assertEquals(OcrStrip(102, 369), sparse)
        assertEquals(listOf(sparse), rosterOcrStrips(2000, bounds = sparse))
        val middle = rosterPdfContentRows(2000) { it != 1000 }
        assertEquals(listOf(middle), rosterOcrStrips(2000, bounds = middle))

        val footer = rosterPdfContentRows(2000) { it !in 150..320 && it != 1999 }
        assertEquals(OcrStrip(102, 2000), footer)
        assertEquals(2000, rosterOcrStrips(2000, bounds = footer).last().bottomExclusive)
        assertEquals(OcrStrip(0, 2000), rosterPdfContentRows(2000) { true })
        assertEquals(OcrStrip(0, 2000), rosterPdfContentRows(2000) { false })
    }

    @Test
    fun `roster OCR strips overlap while covering the full page with two passes`() {
        assertEquals(
            listOf(OcrStrip(0, 600), OcrStrip(400, 1000)),
            rosterOcrStrips(pageHeight = 1000),
        )
    }

    @Test
    fun `focused roster OCR keeps the dense table side within page coordinates`() {
        assertEquals(780, rosterOcrFocusWidth(pageWidth = 1000))
        assertEquals(1, rosterOcrFocusWidth(pageWidth = 1))
    }

    @Test
    fun rosterStripsKeepWholeLegendWordsAndStaffRows() {
        val words = listOf(
            OcrTextToken("Station", .763f, .21f, .802f, .22f, 0),
            OcrTextToken("Worker", .022f, .395f, .131f, .412f, 0),
            OcrTextToken("Team", .062f, .592f, .116f, .607f, 0),
        )
        val width = rosterOcrFocusWidth(1000, words = words)
        val strips = rosterOcrStrips(1000, words = words)
        assertEquals(listOf(802, 395, 607), listOf(width, strips.last().top, strips.first().bottomExclusive))
        assertEquals(listOf(OcrStrip(0, 607), OcrStrip(395, 1000)), strips)
    }

    @Test
    fun stripExpansionRespectsPageBoundsAndDoesNotClipAnotherWord() {
        val bridge = OcrTextToken("Panel", .792f, .388f, .814f, .398f, 0)
        val word = OcrTextToken("Sign", .767f, .395f, .802f, .405f, 0)
        val words = listOf(bridge, word)
        val bounds = OcrStrip(100, 900)
        assertEquals(814, rosterOcrFocusWidth(1000, words = words))
        assertEquals(
            listOf(OcrStrip(100, 600), OcrStrip(388, 900)),
            rosterOcrStrips(1000, bounds = bounds, words = words),
        )
        // A large ambiguous observation must not turn the strips into whole-page duplicates.
        val oversized = word.copy(left = 0f, right = 1f, top = 0f, bottom = 1f)
        assertEquals(780, rosterOcrFocusWidth(1000, words = words + oversized))
        assertEquals(rosterOcrStrips(1000), rosterOcrStrips(1000, words = words + oversized))
    }

    @Test
    fun `focused OCR strips can upscale further while respecting the pixel cap`() {
        assertEquals(
            OcrPixelSize(width = 3000, height = 1500),
            pdfOcrPixelSize(
                pageWidth = 1000,
                pageHeight = 500,
                maxDimension = 3000,
                maxScale = 3f,
            ),
        )
    }

    @Test
    fun `repeated OCR passes merge overlapping copies but retain real repeated words`() {
        val tokens = listOf(
            OcrTextToken("Kevin", .10f, .20f, .15f, .22f, 0),
            OcrTextToken("Kevin", .101f, .201f, .151f, .221f, 0),
            OcrTextToken("Kevin", .17f, .20f, .22f, .22f, 0),
            OcrTextToken("Kevin", .13f, .20f, .18f, .22f, 0),
        )

        assertEquals(
            listOf(tokens[0], tokens[2]),
            deduplicateOcrTokens(tokens),
        )
    }

    @Test
    fun `repeated OCR passes preserve conflicting one-letter prefix variants`() {
        val tokens = listOf(
            OcrTextToken("Worker", .0429f, .108f, .0756f, .123f, 0),
            OcrTextToken("VWorker", .0428f, .108f, .0767f, .123f, 0),
        )

        assertEquals(tokens, deduplicateOcrTokens(tokens))
    }

    @Test
    fun `nearby exact OCR readings deduplicate only across distinct passes`() {
        val fullPage = OcrTextToken(
            text = "TR",
            left = .190025f,
            top = .142045f,
            right = .212121f,
            bottom = .154040f,
            page = 0,
            observationId = "full-page-tr",
            recognitionPassId = "full-page-pass",
            source = "fullPageOcr",
        )
        val cropped = OcrTextToken(
            text = "TR",
            left = .190240f,
            top = .140383f,
            right = .211551f,
            bottom = .141423f,
            page = 0,
            observationId = "strip-tr",
            recognitionPassId = "top-strip-pass",
            source = "regionOcr",
        )
        val samePassFirst = cropped.copy(
            observationId = "same-strip-pass-first",
            left = .33f,
            top = .30f,
            right = .35f,
            bottom = .31f,
            recognitionPassId = "same-strip-pass",
        )
        val samePassRepeat = samePassFirst.copy(
            observationId = "same-strip-pass-repeat",
            top = .292f,
            bottom = .302f,
        )
        val neighboringCode = fullPage.copy(
            observationId = "neighbor-tr",
            recognitionPassId = "neighbor-strip-pass",
            left = .216f,
            right = .238f,
        )
        val conflictingReading = cropped.copy(
            text = "T1",
            observationId = "conflicting-reading",
        )

        assertEquals(
            listOf(
                fullPage,
                samePassFirst,
                samePassRepeat,
                neighboringCode,
                conflictingReading,
            ),
            deduplicateOcrTokens(
                listOf(
                    fullPage,
                    cropped,
                    samePassFirst,
                    samePassRepeat,
                    neighboringCode,
                    conflictingReading,
                ),
            ),
        )
    }
}

private class SyntheticRaster(
    override val width: Int,
    override val height: Int,
) : PixelRaster {
    private val pixels = IntArray(width * height) { 0xFFFFFFFF.toInt() }

    var reads = 0
        private set

    override fun readRow(y: Int, pixels: IntArray) {
        reads++
        this.pixels.copyInto(pixels, 0, y * width, (y + 1) * width)
    }

    fun fillRect(left: Int, top: Int, right: Int, bottom: Int, color: Int) {
        for (y in top until bottom) for (x in left until right) pixels[y * width + x] = color
    }

    fun fillWithVariation(left: Int, top: Int, right: Int, bottom: Int, base: Int) {
        for (y in top until bottom) {
            for (x in left until right) {
                val delta = if ((x + y) % 2 == 0) 2 else -2
                val red = ((base ushr 16) and 0xff) + delta
                val green = ((base ushr 8) and 0xff) - delta
                val blue = (base and 0xff) + delta
                pixels[y * width + x] = (base and -0x1000000) or
                    ((red.coerceIn(0, 255)) shl 16) or
                    ((green.coerceIn(0, 255)) shl 8) or
                    blue.coerceIn(0, 255)
            }
        }
    }
}

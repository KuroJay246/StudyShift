package app.shiftstudy.mobile

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import java.io.IOException
import java.util.Locale
import java.util.concurrent.TimeoutException
import java.util.UUID
import kotlin.math.absoluteValue
import kotlin.math.roundToInt

internal object ScheduleOcrReader {
    private const val MAX_PAGES = 12
    private const val MAX_DIMENSION = 1800
    // Keep the full-page first pass below the recognition time limit on slower emulators.
    // Dense roster regions are separately enlarged by the strip pass below.
    private const val MAX_PDF_DIMENSION = 3200
    private const val MAX_TEXT_CHARS = 500_000
    private const val MAX_PDF_OCR_WORK_PIXELS = 80_000_000L

    fun extract(
        context: Context,
        uri: Uri,
        name: String,
        rosterTable: Boolean = false,
        forceVisualVerification: Boolean = false,
        lifetime: OcrServiceLifetime = OcrServiceLifetime(),
    ): OcrDocument {
        val resolver = context.contentResolver
        var recognizer: LocalScheduleRecognizer? = null
        val getRecognizer = {
            lifetime.ensureActive()
            recognizer ?: LocalScheduleRecognizer(context, MAX_TEXT_CHARS, lifetime).also { recognizer = it }
        }
        val extractionRunId = UUID.randomUUID().toString()
        return try {
            val text = when (name.substringAfterLast('.', "").lowercase()) {
                "pdf" -> extractPdf(
                    resolver, uri, getRecognizer, rosterTable, forceVisualVerification, extractionRunId, lifetime,
                )
                "png", "jpg", "jpeg", "webp", "bmp" -> extractImage(
                    resolver,
                    uri,
                    getRecognizer(),
                    rosterTable,
                    extractionRunId,
                )
                else -> throw IOException("Choose a PDF or a PNG, JPG, WebP or BMP image.")
            }
            OcrDocument(
                text.text.take(MAX_TEXT_CHARS),
                text.tokens,
                extractionRunId,
                text.visualVerificationIncomplete,
            )
        } finally {
            recognizer?.close()
        }
    }

    private fun extractImage(
        resolver: ContentResolver,
        uri: Uri,
        recognizer: LocalScheduleRecognizer,
        rosterTable: Boolean,
        extractionRunId: String,
    ): OcrDocument {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        val boundsStream = resolver.openInputStream(uri)
            ?: throw IOException("The selected image could not be opened.")
        boundsStream.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw IOException("The image could not be read.")
        val largestSide = maxOf(bounds.outWidth, bounds.outHeight)
        var sample = 1
        // Avoid halving a near-limit roster and losing its small date digits.
        val limit = if (rosterTable) 2048 else MAX_DIMENSION
        while (largestSide / sample > limit) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inMutable = rosterTable
        }
        val bitmap = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: throw IOException("The selected image could not be opened.")
        if (rosterTable && bitmap.isMutable) normalizeGrayPaper(bitmap)
        return bitmap.useOcr(
            recognizer,
            page = 0,
            rosterTable = rosterTable,
            extractionRunId = extractionRunId,
            visualSource = "renderedImagePixels",
        )
    }

    // Only adjust a uniformly shaded gray sheet. Never recolor photos or
    // colored cell markers. Work in-place on the disposable recognition bitmap.
    private fun normalizeGrayPaper(bitmap: Bitmap) {
        val paper = bitmap.getPixel(0, 0)
        val level = Color.red(paper)
        if (level !in 195..239 || Color.green(paper) != level ||
            Color.blue(paper) != level || Color.alpha(paper) != 255) return
        var matches = 0
        var samples = 0
        for (y in 0 until bitmap.height step 17) for (x in 0 until bitmap.width step 17) {
            samples++
            if (bitmap.getPixel(x, y) == paper) matches++
        }
        if (matches * 10 < samples * 9) return
        val pixels = IntArray(bitmap.width)
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(pixels, 0, bitmap.width, 0, y, bitmap.width, 1)
            for (i in pixels.indices) {
                val c = pixels[i]
                val value = Color.red(c)
                if (value == Color.green(c) && value == Color.blue(c) && Color.alpha(c) == 255) {
                    val v = minOf(255, (value * 255 + level / 2) / level)
                    pixels[i] = Color.rgb(v, v, v)
                }
            }
            bitmap.setPixels(pixels, 0, bitmap.width, 0, y, bitmap.width, 1)
        }
    }

    private fun extractPdf(
        resolver: ContentResolver,
        uri: Uri,
        recognizer: () -> LocalScheduleRecognizer,
        rosterTable: Boolean,
        forceVisualVerification: Boolean,
        extractionRunId: String,
        lifetime: OcrServiceLifetime,
    ): OcrDocument {
        val descriptor = resolver.openFileDescriptor(uri, "r")
            ?: throw IOException("The selected PDF could not be opened.")
        return descriptor.use { file ->
            PdfRenderer(file).use { renderer ->
                if (renderer.pageCount > MAX_PAGES) {
                    throw IOException("This PDF has ${renderer.pageCount} pages. Choose a document with $MAX_PAGES pages or fewer.")
                }
                val text = StringBuilder()
                val tokens = mutableListOf<OcrTextToken>()
                // Only dimensions are needed here. Reserve space for later
                // pages before spending spare pixels on the first strips.
                val documentPixels = if (rosterTable && renderer.pageCount > 1) {
                    (0 until renderer.pageCount).sumOf { index ->
                        lifetime.ensureActive()
                        renderer.openPage(index).use { page ->
                            val size = page.ocrRasterSize()
                            size.width.toLong() * size.height
                        }
                    }
                } else 0L
                var ocrWorkPixels = 0L
                var visualVerificationIncomplete = false
                for (index in 0 until renderer.pageCount) {
                    lifetime.ensureActive()
                    if (text.length >= MAX_TEXT_CHARS) {
                        throw IOException(
                            "This PDF contains too much text to read safely. " +
                                "Choose fewer pages or a smaller export.",
                        )
                    }
                    renderer.openPage(index).use { page ->
                        val size = page.ocrRasterSize()
                        val width = size.width
                        val height = size.height
                        val textLayer = if (
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM
                        ) {
                            page.toPositionedTextDocument(
                                pageIndex = index,
                                maxBounds = pdfTextBoundsPerPageLimit(renderer.pageCount),
                                extractionRunId = extractionRunId,
                            )
                        } else {
                            null
                        }
                        val hasStructuredRosterTableText =
                            textLayer?.tokens?.let(::hasStructuredRosterTableText) == true
                        val extractionStrategy = pdfExtractionStrategy(
                            rosterTable = rosterTable,
                            hasTextLayer = textLayer?.tokens?.isNotEmpty() == true,
                            hasStructuredRosterTableText = hasStructuredRosterTableText,
                            forceVisualVerification = forceVisualVerification,
                        )
                        val rasterDocument: () -> OcrDocument = {
                            val work = pdfOcrWorkPixels(width, height, rosterTable)
                            if (ocrWorkPixels + work > MAX_PDF_OCR_WORK_PIXELS) {
                                throw IOException(
                                    "This PDF needs too much image processing to read safely. " +
                                        "Choose fewer pages or a smaller export.",
                                )
                            }
                            ocrWorkPixels += work
                            val raster = page.toRasterOcrDocument(
                                recognizer = recognizer(),
                                pageIndex = index,
                                width = width,
                                height = height,
                                rosterTable = rosterTable,
                                extractionRunId = extractionRunId,
                                stripBudget = rosterStripBudget(
                                    width.toLong() * height, documentPixels, MAX_PDF_OCR_WORK_PIXELS,
                                ),
                            )
                            // Some Android renderers expose selectable text without any
                            // rectangles. Raster OCR can miss an entire colored row.
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM &&
                                rosterTable && textLayer != null && textLayer.tokens.isEmpty()
                            ) {
                                val recovered = missingPdfWords(textLayer.text, raster.tokens) { word ->
                                    page.searchText(word).mapNotNull { match ->
                                        val rect = match.bounds.singleOrNull() ?: return@mapNotNull null
                                        match.textStartIndex to PdfTextBounds(
                                            rect.left, rect.top, rect.right, rect.bottom,
                                        )
                                    }
                                }
                                raster.copy(tokens = raster.tokens + pdfTextEntriesToOcrTokens(
                                    recovered, page.width.toFloat(), page.height.toFloat(),
                                    index, extractionRunId,
                                ))
                            } else raster
                        }
                        val document = when (extractionStrategy) {
                            PdfExtractionStrategy.TEXT_LAYER -> requireNotNull(textLayer)
                            PdfExtractionStrategy.ROSTER_HYBRID ->
                                combinePdfTextWithRasterOrFallback(textLayer, lifetime, rasterDocument)
                            PdfExtractionStrategy.RASTER_OCR,
                            PdfExtractionStrategy.ROSTER_RASTER_OCR,
                            -> combinePdfTextWithRasterOrFallback(null, lifetime, rasterDocument)
                        }
                        visualVerificationIncomplete =
                            visualVerificationIncomplete || document.visualVerificationIncomplete
                        val pagePrefix = "\n--- Page ${index + 1} ---\n"
                        val remainingCharacters = (
                            MAX_TEXT_CHARS - text.length - pagePrefix.length - 1
                        ).coerceAtLeast(0)
                        if (pdfTextExceedsRemainingBudget(document.text.length, remainingCharacters)) {
                            throw IOException(
                                "This PDF contains too much text to read safely. " +
                                    "Choose fewer pages or a smaller export.",
                            )
                        }
                        text.append(pagePrefix)
                        text.append(document.text)
                        text.append('\n')
                        if (document.tokens.size > MAX_TOKENS - tokens.size) {
                            throw IOException(
                                "This PDF has too much positioned text to verify completely. " +
                                    "Choose fewer pages or a smaller export.",
                            )
                        }
                        tokens.addAll(document.tokens)
                    }
                }
                OcrDocument(
                    text.toString().take(MAX_TEXT_CHARS),
                    tokens,
                    extractionRunId,
                    visualVerificationIncomplete,
                )
            }
        }
    }

    private fun Bitmap.useOcr(
        recognizer: LocalScheduleRecognizer,
        page: Int,
        rosterTable: Boolean = false,
        extractionRunId: String,
        visualSource: String,
        stripBudget: Long = Long.MAX_VALUE,
    ): OcrDocument = try {
        val bounds = if (rosterTable && visualSource == "renderedPdfPixels") {
            val row = IntArray(width)
            rosterPdfContentRows(height) { y ->
                getPixels(row, 0, width, 0, y, width, 1)
                row.all { it == Color.WHITE }
            }
        } else {
            OcrStrip(0, height)
        }
        // Preserve original visual evidence before preparing the disposable
        // PDF bitmap shared by the page and strip recognition passes.
        val visualRegions = if (rosterTable) {
            detectCandidateFillRegions(asPixelRaster(), page, visualSource)
        } else {
            emptyList()
        }
        val rules = if (rosterTable && isMutable) detectRuledRoster(asPixelRaster()) else null
        fun prepareGrid(grid: RuledRoster) {
            val pixels = IntArray(width)
            for (y in grid.rows.first()..grid.rows.last()) {
                getPixels(pixels, 0, width, 0, y, width, 1)
                grid.clearRow(y, pixels)
                setPixels(pixels, 0, width, 0, y, width, 1)
            }
        }
        if (rules != null && !rules.supplementalOnly) prepareGrid(rules)
        val input = if (bounds.top == 0 && bounds.bottomExclusive == height) this
            else Bitmap.createBitmap(this, 0, bounds.top, width, bounds.bottomExclusive - bounds.top)
        var isolatedGrid = false
        val recognized = try {
            val first = recognizer.recognize(input, rosterTable)
            val grid = if (rosterTable) recognizer.readSeparatedCells(input, first) else null
            isolatedGrid = grid != null
            grid ?: first
        } finally {
            if (input !== this) input.recycle()
        }
        if (pdfTextExceedsRemainingBudget(recognized.text.length, MAX_TEXT_CHARS)) {
            throw IOException(
                "This document contains too much text to read safely. " +
                    "Choose a smaller image or export.",
            )
        }
        val tokens = recognized.toTokens(
            page = page,
            width = width,
            height = bounds.bottomExclusive - bounds.top,
            pageTop = bounds.top,
            pageHeight = height,
            sourceStripHeight = bounds.bottomExclusive - bounds.top,
            extractionRunId = extractionRunId,
        ).toMutableList()
        if (rosterTable && !isolatedGrid) {
            // Dark ink can also belong to text. Keep the original full-page
            // observations and clean only the existing regional cross-check.
            if (rules != null && rules.supplementalOnly) prepareGrid(rules)
            tokens.addAll(recognizeRosterStrips(recognizer, page, extractionRunId, bounds, tokens, stripBudget))
        }
        val deduplicated = deduplicateOcrTokens(tokens)
        requireTokenLimit(deduplicated.size, MAX_TOKENS)
        val tokensWithVisuals = if (visualRegions.isEmpty() || deduplicated.isEmpty()) {
            deduplicated
        } else {
            deduplicated.toMutableList().also { result ->
                result[0] = result[0].copy(visualRegions = visualRegions)
            }
        }
        OcrDocument(recognized.text.take(MAX_TEXT_CHARS), tokensWithVisuals)
    } finally {
        recycle()
    }

    private fun PdfRenderer.Page.toPositionedTextDocument(
        pageIndex: Int,
        maxBounds: Int,
        extractionRunId: String,
    ): OcrDocument? = try {
        val entries = mutableListOf<PdfTextEntry>()
        var characterCount = 0
        var remainingBounds = maxBounds
        val pageTextContents = textContents
        for (content in pageTextContents) {
            if (entries.size >= MAX_TOKENS) {
                if (content.text.isNotBlank() || content.bounds.isNotEmpty()) {
                    throw IOException(
                        "This PDF contains too much selectable text to read safely. " +
                            "Choose fewer pages or a smaller export.",
                    )
                }
                continue
            }
            val remainingCharacters = MAX_TEXT_CHARS - characterCount
            if (content.text.length > remainingCharacters ||
                pdfTextBoundsExceedRemainingBudget(content.bounds.size, remainingBounds)
            ) {
                throw IOException(
                    "This PDF contains too much selectable text to read safely. " +
                        "Choose fewer pages or a smaller export.",
                )
            }
            val contentText = content.text
            characterCount += contentText.length
            val contentBounds = content.bounds.map { bounds ->
                PdfTextBounds(bounds.left, bounds.top, bounds.right, bounds.bottom)
            }
            remainingBounds -= contentBounds.size
            entries += PdfTextEntry(
                text = contentText,
                bounds = contentBounds,
            )
        }
        val tokens = pdfTextEntriesToOcrTokens(
            entries = entries,
            pageWidthPoints = width.toFloat(),
            pageHeightPoints = height.toFloat(),
            page = pageIndex,
            extractionRunId = extractionRunId,
        )
        val text = pdfTextEntriesToRecognizedText(entries)
        if (pdfTextExceedsRemainingBudget(text.length, MAX_TEXT_CHARS)) {
            throw IOException(
                "This PDF contains too much selectable text to read safely. " +
                    "Choose fewer pages or a smaller export.",
            )
        }
        if (text.isBlank()) null else OcrDocument(text, tokens)
    } catch (_: RuntimeException) {
        // Text-layer extraction is an optimization. Unsupported or malformed
        // PDF text data must keep using the existing local raster OCR path.
        null
    }

    private fun PdfRenderer.Page.ocrRasterSize() = pdfOcrPixelSize(width, height, MAX_PDF_DIMENSION)

    private fun PdfRenderer.Page.toRasterOcrDocument(
        recognizer: LocalScheduleRecognizer,
        pageIndex: Int,
        width: Int,
        height: Int,
        rosterTable: Boolean,
        extractionRunId: String,
        stripBudget: Long,
    ): OcrDocument {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        return try {
            Canvas(bitmap).drawColor(Color.WHITE)
            render(
                bitmap,
                Rect(0, 0, width, height),
                null,
                PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY,
            )
            bitmap.useOcr(
                recognizer,
                page = pageIndex,
                rosterTable = rosterTable,
                extractionRunId = extractionRunId,
                visualSource = "renderedPdfPixels",
                stripBudget = stripBudget,
            )
        } finally {
            if (!bitmap.isRecycled) bitmap.recycle()
        }
    }

    private fun Bitmap.recognizeRosterStrips(
        recognizer: LocalScheduleRecognizer,
        page: Int,
        extractionRunId: String,
        bounds: OcrStrip,
        words: List<OcrTextToken>,
        stripBudget: Long,
    ): List<OcrTextToken> {
        val result = mutableListOf<OcrTextToken>()
        // Roster pages often place a dense date grid beside a separate
        // legend. Re-read the left table area without spending OCR pixels on
        // the unrelated right-hand panel; keep the full-page pass above too.
        val focusedWidth = rosterOcrFocusWidth(width, words = words)
        val inFocus = words.filter { it.left * width < focusedWidth }
        val strips = rosterOcrStrips(height, bounds = bounds, words = inFocus)
        for (strip in strips) {
            val stripHeight = strip.bottomExclusive - strip.top
            val crop = Bitmap.createBitmap(this, 0, strip.top, focusedWidth, stripHeight)
            val size = pdfOcrPixelSize(
                crop.width,
                crop.height,
                MAX_STRIP_DIMENSION,
                maxScale = MAX_STRIP_SCALE,
                maxPixels = stripBudget / strips.size,
            )
            val scaled = if (size.width == crop.width && size.height == crop.height) {
                crop
            } else {
                Bitmap.createScaledBitmap(crop, size.width, size.height, true)
            }
            try {
                val recognized = recognizer.recognize(scaled, roster = true)
                result.addAll(
                    recognized.toTokens(
                        page = page,
                        width = scaled.width,
                        height = scaled.height,
                        pageWidth = width,
                        sourceStripWidth = focusedWidth,
                        pageTop = strip.top,
                        pageHeight = height,
                        sourceStripHeight = stripHeight,
                        extractionRunId = extractionRunId,
                        recognitionPassName = "tesseract-roster-strip-page-$page-top-${strip.top}",
                        source = "regionOcr",
                    ),
                )
            } finally {
                if (scaled !== crop) scaled.recycle()
                crop.recycle()
            }
        }
        val deduplicated = deduplicateOcrTokens(result)
        requireTokenLimit(deduplicated.size, MAX_TOKENS)
        return deduplicated
    }

    private fun LocalText.toTokens(
        page: Int,
        width: Int,
        height: Int,
        pageWidth: Int = width,
        pageLeft: Int = 0,
        sourceStripWidth: Int = pageWidth,
        pageTop: Int = 0,
        pageHeight: Int = height,
        sourceStripHeight: Int = pageHeight,
        extractionRunId: String,
        recognitionPassName: String = "tesseract-full-page-page-$page",
        source: String = "fullPageOcr",
    ): List<OcrTextToken> =
        words.asSequence()
            .mapNotNull { element ->
                val box = element.boundingBox
                if (element.text.isBlank()) return@mapNotNull null
                OcrTextToken(
                    text = element.text,
                    left = (
                        (pageLeft + box.left.toFloat() / width * sourceStripWidth) /
                            pageWidth
                        ).coerceIn(0f, 1f),
                    top = ((pageTop + box.top.toFloat() / height * sourceStripHeight) / pageHeight).coerceIn(0f, 1f),
                    right = (
                        (pageLeft + box.right.toFloat() / width * sourceStripWidth) /
                            pageWidth
                        ).coerceIn(0f, 1f),
                    bottom = ((pageTop + box.bottom.toFloat() / height * sourceStripHeight) / pageHeight).coerceIn(0f, 1f),
                    page = page,
                    confidence = normalizeOcrConfidence(element.confidence),
                )
            }
            .mapIndexed { index, token ->
                val identity = extractionEvidenceIdentity(
                    extractionRunId = extractionRunId,
                    passName = recognitionPassName,
                    page = page,
                    tokenIndex = index,
                )
                token.copy(
                    observationId = identity.observationId,
                    recognitionPassId = identity.recognitionPassId,
                    source = source,
                    geometryOrigin = "ocrElementBounds",
                )
            }
            .take(MAX_TOKENS + 1)
            .toList()
            .also { requireTokenLimit(it.size, MAX_TOKENS) }

    private fun requireTokenLimit(count: Int, maximum: Int) {
        if (count > maximum) {
            throw IOException(
                "This document has too much positioned text to verify completely. " +
                    "Choose fewer pages or a smaller export.",
            )
        }
    }

    private const val MAX_TOKENS = 10_000
    private const val MAX_STRIP_DIMENSION = 3000
    private const val MAX_STRIP_SCALE = 3f
}

/** Read-only raster seam so region extraction can be tested without Android UI. */
internal interface PixelRaster {
    val width: Int
    val height: Int
    fun readRow(y: Int, pixels: IntArray)
}

/** Restrict OCR cleanup to thin intersecting neutral-grey rules. Never
 * extrapolate cells from these coordinates or use them as staff evidence. */
internal data class RuledRoster(
    val rows: List<Int>,
    val columns: List<Int>,
    val supplementalOnly: Boolean,
    val dividers: Set<Int>,
) {
    fun clearRow(y: Int, pixels: IntArray) {
        if (y !in rows.first()..rows.last()) return
        if (rows.binarySearch(y) >= 0) {
            for (x in columns.first()..columns.last()) {
                if (x !in dividers && isGreyRule(pixels[x])) pixels[x] = -1
            }
        } else {
            for (x in columns) if (isGreyRule(pixels[x])) pixels[x] = -1
        }
    }
}

private fun isGreyRule(pixel: Int): Boolean {
    val grey = pixel and 255
    return grey in 0..215 && pixel == (0xff000000.toInt() or (grey * 0x010101))
}

internal fun detectRuledRoster(raster: PixelRaster): RuledRoster? {
    val width = raster.width
    val height = raster.height
    if (width < 240 || height < 120) return null
    val pixels = IntArray(width)
    var darkRules = false
    val vertical = IntArray(width)
    val longest = IntArray(width)
    val tops = IntArray(width)
    val lefts = IntArray(height)
    val lengths = IntArray(height)
    for (y in 0 until height) {
        raster.readRow(y, pixels)
        var run = 0
        for (x in pixels.indices) {
            if (!isGreyRule(pixels[x])) {
                run = 0
                vertical[x] = 0
                continue
            }
            run++
            vertical[x]++
            if ((pixels[x] and 255) < 75 && (run >= width / 2 || vertical[x] >= height / 3)) {
                darkRules = true
            }
            if (run > lengths[y]) {
                lengths[y] = run
                lefts[y] = x - run + 1
            }
            if (vertical[x] > longest[x]) {
                longest[x] = vertical[x]
                tops[x] = y - vertical[x] + 1
            }
        }
    }
    val candidates = longest.indices.filter { longest[it] >= height / 3 }
    // A filled gutter separates panels. Do not erase it or count it as
    // several employee columns. Still require four thin aligned rulings.
    val dividers = mutableSetOf<Int>()
    var i = 0
    while (i < candidates.size) {
        val start = i++
        while (i < candidates.size && candidates[i] == candidates[i - 1] + 1) i++
        if (i - start > 4) dividers.addAll(candidates.subList(start, i))
    }
    val columns = candidates.filterNot { it in dividers }
    if (columns.size < 4 || columns.last() - columns.first() < width / 2) return null
    val top = columns.maxOf { tops[it] }
    val bottom = columns.minOf { tops[it] + longest[it] - 1 }
    val rows = (top..bottom).filter {
        lefts[it] <= columns.first() && lefts[it] + lengths[it] > columns.last()
    }
    fun thinSpacedRules(lines: List<Int>): Boolean {
        var count = 0
        var thickness = 0
        var previous = -100
        for (line in lines) {
            if (line > previous + 1) {
                if (line - previous < 10) return false
                count++
                thickness = 0
            }
            if (++thickness > 4) return false
            previous = line
        }
        return count >= 4
    }
    if (!thinSpacedRules(columns) || !thinSpacedRules(rows)) return null
    return RuledRoster(rows, columns, darkRules || dividers.isNotEmpty(), dividers)
}

/** Finds only large, contiguous non-paper color regions. These are candidate
 * fill areas, not table cells or schedule meanings. Grid and legend evidence
 * must be resolved separately before the importer can interpret them. */
internal fun detectCandidateFillRegions(
    raster: PixelRaster,
    page: Int,
    source: String,
): List<OcrVisualRegion> {
    if (raster.width < 8 || raster.height < 8 || page < 0 || source.isBlank()) {
        return emptyList()
    }
    val stride = maxOf(
        1,
        kotlin.math.ceil(kotlin.math.sqrt(
            raster.width.toDouble() * raster.height / 600_000.0,
        )).toInt(),
    )
    val sampleWidth = (raster.width + stride - 1) / stride
    val sampleHeight = (raster.height + stride - 1) / stride
    val sampleCount = sampleWidth * sampleHeight
    val queue = IntArray(sampleCount)
    val neighbors = IntArray(4)
    val minPixels = maxOf(24, (sampleCount * .00008).toInt())
    val result = mutableListOf<OcrVisualRegion>()
    var nextRegion = 0

    fun onWhite(raw: Int): Int {
        val alpha = raw ushr 24 and 0xff
        if (alpha == 0xff) return raw
        fun composite(channel: Int) =
            (channel * alpha + 255 * (255 - alpha) + 127) / 255
        return (0xff shl 24) or
            (composite(raw ushr 16 and 0xff) shl 16) or
            (composite(raw ushr 8 and 0xff) shl 8) or
            composite(raw and 0xff)
    }

    fun isPaper(color: Int): Boolean {
        val red = color ushr 16 and 0xff
        val green = color ushr 8 and 0xff
        val blue = color and 0xff
        return red >= 244 && green >= 244 && blue >= 244
    }

    fun colorKey(color: Int): Int {
        fun quantize(value: Int) = ((value + 8) / 16).coerceIn(0, 15)
        return (quantize(color ushr 16 and 0xff) shl 8) or
            (quantize(color ushr 8 and 0xff) shl 4) or
            quantize(color and 0xff)
    }

    // Read only sampled rows across the Android bitmap boundary. Keep the
    // bounded sample grid, never a second full-resolution bitmap. After
    // compositing all colors are opaque, so a clear alpha marks paper or a
    // queued sample without losing the RGB needed by the region averages.
    val colors = IntArray(sampleCount)
    val row = IntArray(raster.width)
    for (sy in 0 until sampleHeight) {
        raster.readRow(sy * stride, row)
        for (sx in 0 until sampleWidth) {
            val color = onWhite(row[sx * stride])
            if (!isPaper(color)) colors[sy * sampleWidth + sx] = color
        }
    }

    for (start in 0 until sampleCount) {
        val seedColor = colors[start]
        if (seedColor ushr 24 == 0) continue
        val key = colorKey(seedColor)
        var head = 0
        var tail = 0
        queue[tail++] = start
        colors[start] = seedColor and 0x00FFFFFF
        var minX = sampleWidth
        var minY = sampleHeight
        var maxX = -1
        var maxY = -1
        var redTotal = 0L
        var greenTotal = 0L
        var blueTotal = 0L
        var pixelCount = 0

        while (head < tail) {
            val current = queue[head++]
            val sx = current % sampleWidth
            val sy = current / sampleWidth
            val color = colors[current]
            minX = minOf(minX, sx)
            minY = minOf(minY, sy)
            maxX = maxOf(maxX, sx)
            maxY = maxOf(maxY, sy)
            redTotal += color ushr 16 and 0xff
            greenTotal += color ushr 8 and 0xff
            blueTotal += color and 0xff
            pixelCount++

            neighbors[0] = if (sx > 0) current - 1 else -1
            neighbors[1] = if (sx + 1 < sampleWidth) current + 1 else -1
            neighbors[2] = if (sy > 0) current - sampleWidth else -1
            neighbors[3] = if (sy + 1 < sampleHeight) current + sampleWidth else -1
            for (neighbor in neighbors) {
                if (neighbor < 0) continue
                val neighborColor = colors[neighbor]
                if (neighborColor ushr 24 != 0 && colorKey(neighborColor) == key) {
                    colors[neighbor] = neighborColor and 0x00FFFFFF
                    queue[tail++] = neighbor
                }
            }
        }

        val boxWidth = maxX - minX + 1
        val boxHeight = maxY - minY + 1
        val boxArea = boxWidth * boxHeight
        val aspect = boxWidth.toDouble() / boxHeight
        if (pixelCount < minPixels || boxWidth < 4 || boxHeight < 4 ||
            boxArea == 0 || pixelCount.toDouble() / boxArea < .55 ||
            aspect < .08 || aspect > 12.0) {
            continue
        }
        val leftPx = minX * stride
        val topPx = minY * stride
        val rightPx = minOf((maxX + 1) * stride, raster.width)
        val bottomPx = minOf((maxY + 1) * stride, raster.height)
        val argb = (0xff shl 24) or
            (((redTotal / pixelCount).toInt().coerceIn(0, 255)) shl 16) or
            (((greenTotal / pixelCount).toInt().coerceIn(0, 255)) shl 8) or
            (blueTotal / pixelCount).toInt().coerceIn(0, 255)
        if (result.size >= 2_000) {
            throw IOException(
                "This page contains too many separate visual regions to verify safely. " +
                    "Choose a cleaner or smaller document.",
            )
        }
        result += OcrVisualRegion(
            id = "page-$page-fill-${nextRegion++}",
            page = page,
            left = leftPx.toFloat() / raster.width,
            top = topPx.toFloat() / raster.height,
            right = rightPx.toFloat() / raster.width,
            bottom = bottomPx.toFloat() / raster.height,
            argb = argb,
            confidence = (pixelCount.toFloat() / boxArea).coerceIn(0f, 1f),
            source = source,
        )
    }
    return result
}

private fun Bitmap.asPixelRaster(): PixelRaster = object : PixelRaster {
    override val width: Int = this@asPixelRaster.width
    override val height: Int = this@asPixelRaster.height
    override fun readRow(y: Int, pixels: IntArray) {
        this@asPixelRaster.getPixels(pixels, 0, width, 0, y, width, 1)
    }
}

internal data class OcrDocument(
    val text: String,
    val tokens: List<OcrTextToken>,
    val extractionRunId: String? = null,
    val visualVerificationIncomplete: Boolean = false,
)

internal data class OcrEvidenceIdentity(
    val recognitionPassId: String,
    val observationId: String,
)

internal fun extractionEvidenceIdentity(
    extractionRunId: String,
    passName: String,
    page: Int,
    tokenIndex: Int,
): OcrEvidenceIdentity {
    val passId = "$extractionRunId/$passName"
    return OcrEvidenceIdentity(
        recognitionPassId = passId,
        observationId = "$passId/page-$page/token-$tokenIndex",
    )
}

private val OcrTextToken.centerX: Float
    get() = (left + right) / 2f

private val OcrTextToken.centerY: Float
    get() = (top + bottom) / 2f

internal enum class PdfExtractionStrategy {
    TEXT_LAYER,
    ROSTER_HYBRID,
    RASTER_OCR,
    ROSTER_RASTER_OCR,
}

internal fun pdfExtractionStrategy(
    rosterTable: Boolean,
    hasTextLayer: Boolean,
    hasStructuredRosterTableText: Boolean = false,
    forceVisualVerification: Boolean = false,
): PdfExtractionStrategy = when {
    rosterTable && hasTextLayer && hasStructuredRosterTableText && !forceVisualVerification ->
        PdfExtractionStrategy.TEXT_LAYER
    rosterTable && hasTextLayer -> PdfExtractionStrategy.ROSTER_HYBRID
    rosterTable -> PdfExtractionStrategy.ROSTER_RASTER_OCR
    hasTextLayer -> PdfExtractionStrategy.TEXT_LAYER
    else -> PdfExtractionStrategy.RASTER_OCR
}

/**
 * A selectable text layer is preferred only when its geometry demonstrates
 * an actual date-column table: a numeric header followed by multiple rows
 * with a row label and cells aligned to those columns. This deliberately
 * avoids assuming a particular employer, code vocabulary, or person name.
 */
internal fun hasStructuredRosterTableText(tokens: List<OcrTextToken>): Boolean {
    if (tokens.size < 16) return false
    val lines = groupTokensIntoVisualLines(tokens)
    for ((headerIndex, header) in lines.withIndex()) {
        val dates = header.filter { token ->
            token.text.toIntOrNull()?.let { it in 1..31 } == true
        }.distinctBy { (it.left + it.right) / 2f }.sortedBy { (it.left + it.right) / 2f }
        if (dates.size < 5) continue
        val firstDateX = (dates.first().left + dates.first().right) / 2f
        val lastDateX = (dates.last().left + dates.last().right) / 2f
        val typicalGap = dates.zipWithNext { left, right ->
            ((left.left + left.right) / 2f - (right.left + right.right) / 2f).absoluteValue
        }.sorted().let { it[it.size / 2] }
        if (lastDateX - firstDateX < .2f || typicalGap <= 0f) continue

        val candidateRows = lines.drop(headerIndex + 1).takeWhile { line ->
            line.minOfOrNull { it.centerY }?.let { y ->
                y - header.maxOf { it.centerY } < .35f
            } ?: false
        }
        val coveredColumns = mutableSetOf<Int>()
        var alignedRows = 0
        for (line in candidateRows) {
            val hasRowLabel = line.any { token ->
                token.right < firstDateX && token.text.any(Char::isLetter)
            }
            val alignedColumns = line.mapNotNull { token ->
                if (!token.text.any(Char::isLetterOrDigit)) return@mapNotNull null
                val centerX = (token.left + token.right) / 2f
                val nearest = dates.indices.minByOrNull { index ->
                    ((dates[index].left + dates[index].right) / 2f - centerX).absoluteValue
                } ?: return@mapNotNull null
                val dateCenter = (dates[nearest].left + dates[nearest].right) / 2f
                nearest.takeIf { (dateCenter - centerX).absoluteValue <= typicalGap * .35f }
            }.toSet()
            if (hasRowLabel && alignedColumns.size >= 2) {
                alignedRows++
                coveredColumns.addAll(alignedColumns)
            }
        }
        // This is a gate for skipping visual verification, so partial coverage
        // is not enough. A single absent column can hide a roster date even
        // when the remaining text forms a convincing grid.
        val minimumCoveredColumns = dates.size
        if (alignedRows >= 3 && coveredColumns.size >= minimumCoveredColumns) return true
    }
    return false
}

private fun groupTokensIntoVisualLines(tokens: List<OcrTextToken>): List<List<OcrTextToken>> {
    val lines = mutableListOf<MutableList<OcrTextToken>>()
    for (token in tokens.sortedWith(compareBy<OcrTextToken>({ it.page }, { it.centerY }, { it.left }))) {
        val line = lines.lastOrNull()?.takeIf { candidate ->
            candidate.first().page == token.page &&
                candidate.map { it.centerY }.average().toFloat().let { averageY ->
                    (averageY - token.centerY).absoluteValue <=
                        maxOf((token.bottom - token.top) * 1.2f, .004f)
                }
        }
        if (line == null) lines += mutableListOf(token) else line += token
    }
    return lines.map { it.sortedBy(OcrTextToken::left) }
}

internal fun combineOcrDocuments(
    preferred: OcrDocument,
    supplemental: OcrDocument,
): OcrDocument {
    // Keep positioned PDF observations and raster observations separate when
    // they disagree. A different reading at the same location is evidence of
    // uncertainty that must reach the review stage, not be silently discarded.
    // Matching readings are duplicate observations and are removed below.
    val supplementalEvidence = supplemental.tokens.filter { token ->
        val overlappingText = preferred.tokens.filter { textToken ->
            textToken.page == token.page && hasMeaningfulTokenOverlap(textToken, token)
        }
        overlappingText.isEmpty() || overlappingText.any { textToken ->
            normalizeOcrReading(textToken.text) != normalizeOcrReading(token.text)
        }
    }
    val tokens = deduplicateOcrTokens(preferred.tokens + supplementalEvidence)
    // Visual fills are page evidence, not part of the recognized word they
    // were carried on. The first raster token commonly duplicates selectable
    // PDF text and is removed above, so carry its fill regions onto the
    // surviving text tokens for that page before returning the hybrid result.
    val visualRegionsByPage = supplemental.tokens
        .flatMap(OcrTextToken::visualRegions)
        .groupBy(OcrVisualRegion::page)
    val tokensWithVisualEvidence = tokens.map { token ->
        val pageRegions = visualRegionsByPage[token.page].orEmpty()
        if (pageRegions.isEmpty()) {
            token
        } else {
            token.copy(
                visualRegions = (token.visualRegions + pageRegions)
                    .distinctBy(OcrVisualRegion::id),
            )
        }
    }
    if (tokensWithVisualEvidence.size > 10_000) {
        throw IOException(
            "This document has too much text to verify completely. " +
                "Choose fewer pages or a smaller export.",
        )
    }
    return OcrDocument(
        text = preferred.text.ifBlank { supplemental.text },
        tokens = tokensWithVisualEvidence,
    )
}

private fun hasMeaningfulTokenOverlap(first: OcrTextToken, second: OcrTextToken): Boolean {
    val overlapWidth = (minOf(first.right, second.right) - maxOf(first.left, second.left)).coerceAtLeast(0f)
    val overlapHeight = (minOf(first.bottom, second.bottom) - maxOf(first.top, second.top)).coerceAtLeast(0f)
    val intersection = overlapWidth * overlapHeight
    val smallerArea = minOf(
        (first.right - first.left) * (first.bottom - first.top),
        (second.right - second.left) * (second.bottom - second.top),
    )
    return smallerArea > 0f && intersection / smallerArea >= .15f
}

private val ocrWhitespace = Regex("\\s+")

private fun normalizeOcrReading(text: String): String =
    text.trim().split(ocrWhitespace).joinToString(" ").lowercase(Locale.ROOT)

internal fun combinePdfTextWithRasterOrFallback(
    textLayer: OcrDocument?,
    lifetime: OcrServiceLifetime = OcrServiceLifetime(),
    rasterRecognition: () -> OcrDocument,
): OcrDocument {
    lifetime.ensureActive()
    val raster = try {
        rasterRecognition()
    } catch (timeout: TimeoutException) {
        lifetime.ensureActive()
        if (textLayer == null) throw timeout
        return textLayer.copy(visualVerificationIncomplete = true)
    }
    lifetime.ensureActive()
    return if (textLayer == null) raster else combineOcrDocuments(textLayer, raster)
}

internal data class OcrPixelSize(val width: Int, val height: Int)

internal data class OcrStrip(val top: Int, val bottomExclusive: Int)

internal data class PdfTextBounds(
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
)

internal data class PdfTextEntry(val text: String, val bounds: List<PdfTextBounds>)

internal const val MAX_PDF_TEXT_BOUNDS = 20_000

internal fun pdfTextBoundsPerPageLimit(
    pageCount: Int,
    maxTotalBounds: Int = MAX_PDF_TEXT_BOUNDS,
): Int {
    require(pageCount > 0 && maxTotalBounds > 0)
    return (maxTotalBounds / pageCount).coerceAtLeast(1)
}

private const val ROSTER_RASTER_PASSES = 4L

internal fun pdfOcrWorkPixels(width: Int, height: Int, rosterTable: Boolean): Long {
    require(width > 0 && height > 0)
    val rasterPasses = if (rosterTable) ROSTER_RASTER_PASSES else 1L
    return width.toLong() * height.toLong() * rasterPasses
}

// The existing admission check reserves four raster areas per roster page.
// One covers the full page. Share spare capacity in proportion to page area.
// Where some pages bypass OCR, the original admission check still bounds the
// sum of the minimum allocations for every page actually rendered.
internal fun rosterStripBudget(pagePixels: Long, documentPixels: Long, limit: Long): Long {
    val share = limit * pagePixels / maxOf(pagePixels, documentPixels)
    return maxOf(pagePixels * ROSTER_RASTER_PASSES, share) - pagePixels
}

// Search only short, unpositioned pages. Accept a rectangle only for the
// original whole word at the exact character offset, never a substring or
// an inferred column. A failed lookup leaves the existing raster evidence.
internal fun missingPdfWords(
    text: String,
    raster: List<OcrTextToken>,
    search: (String) -> List<Pair<Int, PdfTextBounds>>,
): List<PdfTextEntry> {
    if (text.length !in 1..2048) return emptyList()
    val words = Regex("\\S+").findAll(text).take(65).toList()
    if (words.size > 64) return emptyList()
    val seen = raster.mapTo(mutableSetOf()) { it.text.uppercase() }
    val missing = words.filter { it.value.length <= 48 && it.value.uppercase() !in seen }
        .groupBy { it.value }
    if (missing.size > 32) return emptyList()
    return missing.flatMap { (word, occurrences) ->
        val hits = try {
            search(word)
        } catch (_: RuntimeException) {
            emptyList()
        }
        occurrences.mapNotNull { occurrence ->
            val hit = hits.singleOrNull { it.first == occurrence.range.first }
                ?: return@mapNotNull null
            PdfTextEntry(word, listOf(hit.second))
        }
    }
}

internal fun pdfTextEntriesToOcrTokens(
    entries: List<PdfTextEntry>,
    pageWidthPoints: Float,
    pageHeightPoints: Float,
    page: Int,
    extractionRunId: String,
): List<OcrTextToken> {
    if (!pageWidthPoints.isFinite() || !pageHeightPoints.isFinite() ||
        pageWidthPoints <= 0f || pageHeightPoints <= 0f
    ) return emptyList()

    val tokens = mutableListOf<OcrTextToken>()
    for (entry in entries) {
        val text = entry.text.trim()
        if (text.isEmpty()) continue
        val bounds = entry.bounds.filter { rect ->
            rect.left.isFinite() && rect.top.isFinite() &&
                rect.right.isFinite() && rect.bottom.isFinite() &&
                rect.right > rect.left && rect.bottom > rect.top
        }
        if (bounds.isEmpty()) continue

        val lines = text.lines().map(String::trim).filter(String::isNotEmpty)
        if (lines.size > 1 && bounds.size != lines.size) {
            val positionedWords = pdfMultiLineWordsFromBounds(lines, bounds)
                ?: continue
            for (line in positionedWords) {
                for ((word, rect) in line) {
                    val normalizedLeft = (rect.left / pageWidthPoints).coerceIn(0f, 1f)
                    val normalizedRight = (rect.right / pageWidthPoints).coerceIn(0f, 1f)
                    val top = (rect.top / pageHeightPoints).coerceIn(0f, 1f)
                    val bottom = (rect.bottom / pageHeightPoints).coerceIn(0f, 1f)
                    if (normalizedRight <= normalizedLeft || bottom <= top) continue
                    appendPdfTextToken(
                        tokens,
                        OcrTextToken(word, normalizedLeft, top, normalizedRight, bottom, page),
                        extractionRunId,
                    )
                }
            }
            continue
        }
        val lineBounds = when {
            bounds.size == lines.size -> bounds.zip(lines)
            bounds.size == 1 && lines.size == 1 -> listOf(bounds.single() to lines.single())
            lines.size == 1 &&
                bounds.size == Regex("\\S+").findAll(lines.single()).count() ->
                bounds.zip(
                    Regex("\\S+").findAll(lines.single()).map { it.value }.toList(),
                )
            else -> {
                // PdfRenderer can return a single content string with bounds
                // grouped by glyph, word, or text run. Keep those readable
                // strings usable by approximating word positions inside the
                // union of their bounds instead of dropping the whole entry.
                val union = PdfTextBounds(
                    left = bounds.minOf { it.left },
                    top = bounds.minOf { it.top },
                    right = bounds.maxOf { it.right },
                    bottom = bounds.maxOf { it.bottom },
                )
                val lineHeight = (union.bottom - union.top) / lines.size
                lines.mapIndexed { index, line ->
                    PdfTextBounds(
                        left = union.left,
                        top = union.top + lineHeight * index,
                        right = union.right,
                        bottom = union.top + lineHeight * (index + 1),
                    ) to line
                }
            }
        }
        for ((rect, line) in lineBounds) {
            val width = rect.right - rect.left
            val words = Regex("\\S+").findAll(line).toList()
            for (word in words) {
                val left = (rect.left + width * word.range.first / line.length) / pageWidthPoints
                val right = (rect.left + width * (word.range.last + 1) / line.length) / pageWidthPoints
                val top = (rect.top / pageHeightPoints).coerceIn(0f, 1f)
                val bottom = (rect.bottom / pageHeightPoints).coerceIn(0f, 1f)
                val normalizedLeft = left.coerceIn(0f, 1f)
                val normalizedRight = right.coerceIn(0f, 1f)
                if (normalizedRight <= normalizedLeft || bottom <= top) continue
                appendPdfTextToken(
                    tokens,
                    OcrTextToken(word.value, normalizedLeft, top, normalizedRight, bottom, page),
                    extractionRunId,
                )
            }
        }
    }
    return orderOcrTokensForReading(tokens)
}

private fun appendPdfTextToken(
    tokens: MutableList<OcrTextToken>,
    token: OcrTextToken,
    extractionRunId: String,
) {
    if (tokens.size >= 10_000) {
        throw IOException(
            "This PDF has too much positioned text to verify completely. " +
                "Choose fewer pages or a smaller export.",
        )
    }
    val identity = extractionEvidenceIdentity(
        extractionRunId = extractionRunId,
        passName = "pdf-text-page-${token.page}",
        page = token.page,
        tokenIndex = tokens.size,
    )
    tokens += token.copy(
        observationId = identity.observationId,
        recognitionPassId = identity.recognitionPassId,
        source = "pdfText",
        geometryOrigin = "pdfWordBounds",
    )
}

/**
 * Maps multi-line entries only when their bounds can be grouped into the same
 * visual lines as the text. PdfRenderer normally returns one rectangle per
 * line; some providers return word or glyph rectangles instead. In those
 * cases, preserve their actual vertical positions rather than dividing the
 * whole entry into equally sized bands.
 */
private fun pdfMultiLineWordsFromBounds(
    lines: List<String>,
    bounds: List<PdfTextBounds>,
): List<List<Pair<String, PdfTextBounds>>>? {
    val groupedBounds = mutableListOf<MutableList<PdfTextBounds>>()
    for (bound in bounds.sortedWith(compareBy(PdfTextBounds::top, PdfTextBounds::left))) {
        val matchingLine = groupedBounds
            .map { line ->
                val lineTop = line.minOf(PdfTextBounds::top)
                val lineBottom = line.maxOf(PdfTextBounds::bottom)
                val overlap = (minOf(bound.bottom, lineBottom) - maxOf(bound.top, lineTop))
                    .coerceAtLeast(0f)
                val denominator = minOf(
                    bound.bottom - bound.top,
                    (lineBottom - lineTop).coerceAtLeast(0f),
                )
                line to if (denominator > 0f) overlap / denominator else 0f
            }
            .filter { (_, overlap) -> overlap >= .5f }
            .maxByOrNull { (_, overlap) -> overlap }
            ?.first
        if (matchingLine == null) {
            groupedBounds += mutableListOf(bound)
        } else {
            matchingLine += bound
        }
    }
    if (groupedBounds.size != lines.size) return null

    val result = mutableListOf<List<Pair<String, PdfTextBounds>>>()
    for ((line, lineBounds) in lines.zip(groupedBounds)) {
        val words = Regex("\\S+").findAll(line).map { it.value }.toList()
        val orderedBounds = lineBounds.sortedBy(PdfTextBounds::left)
        when {
            orderedBounds.size == words.size -> {
                result += words.zip(orderedBounds)
            }
            line.all { it.code in 0x20..0x7e } &&
                orderedBounds.size == line.count { !it.isWhitespace() } -> {
                var boundIndex = 0
                val wordBounds = words.map { word ->
                    val glyphs = orderedBounds.subList(boundIndex, boundIndex + word.length)
                    boundIndex += word.length
                    word to PdfTextBounds(
                        left = glyphs.minOf(PdfTextBounds::left),
                        top = glyphs.minOf(PdfTextBounds::top),
                        right = glyphs.maxOf(PdfTextBounds::right),
                        bottom = glyphs.maxOf(PdfTextBounds::bottom),
                    )
                }
                result += wordBounds
            }
            else -> return null
        }
    }
    return result
}

/**
 * Android documents PdfRenderer textContents as left-to-right/top-to-bottom.
 * Preserve that sequence for text-based import parsers; geometry sorting is
 * reserved for positioned tokens used by roster-grid detection.
 */
internal fun pdfTextEntriesToRecognizedText(entries: List<PdfTextEntry>): String =
    entries.asSequence()
        .map(PdfTextEntry::text)
        .filter(String::isNotBlank)
        .joinToString("\n")

internal fun pdfTextBoundsExceedRemainingBudget(entryBounds: Int, remaining: Int): Boolean {
    require(entryBounds >= 0 && remaining >= 0)
    return entryBounds > remaining
}

internal fun pdfTextExceedsRemainingBudget(textLength: Int, remaining: Int): Boolean {
    require(textLength >= 0 && remaining >= 0)
    return textLength > remaining
}

internal fun rosterOcrFocusWidth(
    pageWidth: Int,
    widthFraction: Float = .78f,
    words: List<OcrTextToken> = emptyList(),
): Int {
    require(pageWidth > 0 && widthFraction > 0f && widthFraction <= 1f)
    val edge = (pageWidth * widthFraction).toInt().coerceAtLeast(1)
    return extendRosterEdge(edge, minOf(pageWidth, edge + pageWidth / 20), words.map {
        (it.left * pageWidth).roundToInt() until (it.right * pageWidth).roundToInt()
    })
}

// A strip cutting through a full-page word can produce an extra, conflicting
// fragment. Move outwards to a complete edge, including any overlapping boxes.
// Keep the original crop if no such edge is within 5% of the page dimension.
private fun extendRosterEdge(edge: Int, limit: Int, spans: List<IntRange>): Int {
    if (limit == edge || spans.isEmpty()) return edge
    val increasing = limit > edge
    val ordered = if (increasing) spans.sortedBy { it.first } else spans.sortedByDescending { it.last }
    var result = edge
    for (span in ordered) {
        if (span.first < result && result <= span.last) {
            result = if (increasing) span.last + 1 else span.first
            if ((result - edge).absoluteValue > (limit - edge).absoluteValue) return edge
        }
    }
    return result
}

// Scan every pixel in each discarded row. Even a faint mark or a raster-only
// footer must keep its original page coordinates and visual verification.
internal fun rosterPdfContentRows(height: Int, isWhite: (Int) -> Boolean): OcrStrip {
    val full = OcrStrip(0, height)
    if (height < 128) return full
    val first = (0 until height).firstOrNull { !isWhite(it) } ?: return full
    val last = (height - 1 downTo first).first { !isWhite(it) }
    return OcrStrip(maxOf(0, first - 48), minOf(height, last + 49))
}

internal fun rosterOcrStrips(
    pageHeight: Int,
    stripCount: Int = 2,
    bounds: OcrStrip = OcrStrip(0, pageHeight),
    words: List<OcrTextToken> = emptyList(),
): List<OcrStrip> {
    require(pageHeight > 0 && stripCount > 0)
    if (stripCount == 1) return listOf(bounds)
    val stripHeight = (pageHeight / stripCount * 1.2f)
        .toInt()
        .coerceAtLeast(1)
        .coerceAtMost(pageHeight)
    val step = (pageHeight - stripHeight).toFloat() / (stripCount - 1)
    val rows = words.map {
        (it.top * pageHeight).roundToInt() until (it.bottom * pageHeight).roundToInt()
    }
    return List(stripCount) { index ->
        val top = (step * index).toInt()
        val start = maxOf(top, bounds.top)
        val end = minOf(top + stripHeight, bounds.bottomExclusive)
        // A very short intersection contains only the white padding. Keep
        // the original pass for small images where no trimming was applied.
        OcrStrip(start, end)
    }.filter { it.bottomExclusive - it.top >= minOf(stripHeight, 48) }
        .map { strip ->
            OcrStrip(
                extendRosterEdge(strip.top, maxOf(bounds.top, strip.top - pageHeight / 20), rows),
                extendRosterEdge(
                    strip.bottomExclusive, minOf(bounds.bottomExclusive, strip.bottomExclusive + pageHeight / 20), rows,
                ),
            )
        }
        .let { strips -> if (bounds in strips) listOf(bounds) else strips }
}

internal fun pdfOcrPixelSize(
    pageWidth: Int,
    pageHeight: Int,
    maxDimension: Int = 3000,
    maxScale: Float = 2f,
    maxPixels: Long = Long.MAX_VALUE,
): OcrPixelSize {
    require(pageWidth > 0 && pageHeight > 0 && maxDimension > 0 && maxScale > 0f && maxPixels > 0)
    val scale = minOf(
        maxScale,
        maxDimension.toFloat() / pageWidth,
        maxDimension.toFloat() / pageHeight,
    )
    val size = OcrPixelSize(
        width = (pageWidth * scale).toInt().coerceAtLeast(1),
        height = (pageHeight * scale).toInt().coerceAtLeast(1),
    )
    if (size.width.toLong() * size.height <= maxPixels) return size
    // Reduce the scale only. Retain the full crop and its page coordinates.
    val cappedScale = kotlin.math.sqrt(maxPixels.toDouble() / pageWidth / pageHeight)
    val w = (pageWidth * cappedScale).toInt().coerceIn(1, minOf(size.width.toLong(), maxPixels).toInt())
    val h = (pageHeight * cappedScale).toInt().coerceIn(1, minOf(size.height.toLong(), maxPixels / w).toInt())
    return OcrPixelSize(w, h)
}

internal fun normalizeOcrConfidence(confidence: Float?): Float? =
    confidence
        ?.takeIf { it.isFinite() && it in 0f..1f }

internal data class OcrTextToken(
    val text: String,
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
    val page: Int,
    val observationId: String? = null,
    val recognitionPassId: String? = null,
    val source: String = "unknown",
    val geometryOrigin: String = "unknown",
    val confidence: Float? = null,
    val visualRegions: List<OcrVisualRegion> = emptyList(),
)

/** Raw color-region observation from a rendered page. The color is not a
 * schedule meaning unless the document contains an explicit mapped legend. */
internal data class OcrVisualRegion(
    val id: String,
    val page: Int,
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
    val argb: Int,
    val confidence: Float,
    val source: String,
)

/**
 * Groups positioned text into visual lines, then orders pages, lines and
 * within-line text consistently. PDF text APIs may return columns/blocks in
 * source order, which is not necessarily the order a person reads the page.
 */
internal fun orderOcrTokensForReading(tokens: List<OcrTextToken>): List<OcrTextToken> =
    tokens.groupBy(OcrTextToken::page)
        .toSortedMap()
        .values
        .flatMap { pageTokens ->
            val lines = mutableListOf<MutableList<OcrTextToken>>()
            for (token in pageTokens.sortedWith(compareBy(OcrTextToken::top, OcrTextToken::left))) {
                val tokenHeight = (token.bottom - token.top).coerceAtLeast(0f)
                val matchingLine = lines
                    .map { line ->
                        val lineTop = line.minOf(OcrTextToken::top)
                        val lineBottom = line.maxOf(OcrTextToken::bottom)
                        val overlap = (minOf(token.bottom, lineBottom) - maxOf(token.top, lineTop))
                            .coerceAtLeast(0f)
                        val denominator = minOf(tokenHeight, (lineBottom - lineTop).coerceAtLeast(0f))
                        line to if (denominator > 0f) overlap / denominator else 0f
                    }
                    .filter { (_, overlap) -> overlap >= .5f }
                    .maxByOrNull { (_, overlap) -> overlap }
                    ?.first
                if (matchingLine == null) lines.add(mutableListOf(token)) else matchingLine.add(token)
            }
            lines.sortedWith(
                compareBy<MutableList<OcrTextToken>> { line -> line.minOf(OcrTextToken::top) }
                    .thenBy { line -> line.minOf(OcrTextToken::left) },
            ).flatMap { line -> line.sortedWith(compareBy(OcrTextToken::left, OcrTextToken::top)) }
        }

internal fun deduplicateOcrTokens(
    tokens: List<OcrTextToken>,
    normalize: (String) -> String = ::normalizeOcrReading,
): List<OcrTextToken> {
    val unique = mutableListOf<OcrTextToken>()
    // Keep input order and first-observation provenance. Only an identical
    // reading on this page can pass either duplicate test.
    val byReading = HashMap<Pair<Int, String>, MutableList<OcrTextToken>>()
    for (token in tokens) {
        val candidates = byReading.getOrPut(token.page to normalize(token.text)) { mutableListOf() }
        val duplicated = candidates.any { existing ->
            val overlapWidth = minOf(existing.right, token.right) - maxOf(existing.left, token.left)
            val overlapHeight = minOf(existing.bottom, token.bottom) - maxOf(existing.top, token.top)
            val intersection = overlapWidth.coerceAtLeast(0f) * overlapHeight.coerceAtLeast(0f)
            val smallerArea = minOf(
                (existing.right - existing.left) * (existing.bottom - existing.top),
                (token.right - token.left) * (token.bottom - token.top),
            )
            if (smallerArea <= 0f) return@any false
            val overlapRatio = intersection / smallerArea
            overlapRatio >= .35f || isNearDuplicateAcrossOcrPasses(existing, token)
        }
        if (!duplicated) {
            candidates.add(token)
            unique.add(token)
        }
    }
    return unique
}

private val ocrSources = setOf("fullPageOcr", "regionOcr")

private fun isNearDuplicateAcrossOcrPasses(
    first: OcrTextToken,
    second: OcrTextToken,
): Boolean {
    if (first.source !in ocrSources || second.source !in ocrSources ||
        first.recognitionPassId.isNullOrBlank() ||
        second.recognitionPassId.isNullOrBlank() ||
        first.recognitionPassId == second.recognitionPassId
    ) {
        return false
    }

    val firstWidth = first.right - first.left
    val secondWidth = second.right - second.left
    val firstHeight = first.bottom - first.top
    val secondHeight = second.bottom - second.top
    val largerWidth = maxOf(firstWidth, secondWidth)
    val largerHeight = maxOf(firstHeight, secondHeight)
    if (largerWidth <= 0f || largerHeight <= 0f) return false

    val centerXDistance = kotlin.math.abs(
        (first.left + first.right) / 2f - (second.left + second.right) / 2f,
    )
    val centerYDistance = kotlin.math.abs(
        (first.top + first.bottom) / 2f - (second.top + second.bottom) / 2f,
    )
    // Crop OCR can return a very shallow vertical box for a word whose full
    // page box is taller. Only collapse the same exact reading across distinct
    // OCR passes when both centers still identify the same compact region.
    return centerXDistance <= largerWidth * .25f &&
        centerYDistance <= largerHeight * .75f
}

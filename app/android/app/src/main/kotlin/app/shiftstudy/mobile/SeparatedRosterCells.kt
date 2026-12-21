package app.shiftstudy.mobile

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.os.SystemClock

/** Wide table gutters can turn two codes into one word or drop digits.
 * Re-read only ink-backed cells. Never extrapolate a missing date or code. */
internal fun LocalScheduleRecognizer.readSeparatedCells(bitmap: Bitmap, first: LocalText): LocalText? {
    if (first.words.size !in 8..4000) return null
    val rows = mutableListOf<MutableList<LocalWord>>()
    for (word in first.words.sortedBy { it.boundingBox.centerY() }) {
        val anchor = rows.lastOrNull()?.firstOrNull()?.boundingBox
        if (anchor == null || word.boundingBox.centerY() - anchor.centerY() > anchor.height() / 2) {
            rows.add(mutableListOf())
        }
        rows.last().add(word)
    }
    val header = rows.firstOrNull { row ->
        row.count { it.text.length <= 2 && (it.text.toIntOrNull() ?: -1) in 0..31 } >= 6
    } ?: return null
    val numbers = header.filter { it.text.length <= 2 && (it.text.toIntOrNull() ?: -1) in 0..31 }
        .sortedBy { it.boundingBox.left }
    val h = numbers.map { it.boundingBox.height() }.sorted()[numbers.size / 2]
    if (h !in 7..64) return null
    val gaps = numbers.zipWithNext { a, b -> b.boundingBox.centerX() - a.boundingBox.centerX() }.sorted()
    val pitch = gaps[gaps.size / 2]
    if (pitch < 2 * h || pitch > 12 * h) return null
    val left = numbers.first().boundingBox.left - pitch / 2
    val legend = header.singleOrNull { it.text.equals("SHIFT", true) &&
        it.boundingBox.left > numbers.last().boundingBox.right &&
        header.any { label -> label.text.equals("LEGEND", true) &&
            label.boundingBox.left in it.boundingBox.right..it.boundingBox.right + 2 * h }
    }
    val right = legend?.let { it.boundingBox.left - pitch / 2 }
        ?: (numbers.last().boundingBox.right + pitch / 2)
    val deadline = SystemClock.elapsedRealtime() + 6000
    var budget = 128
    val replacements = mutableMapOf<LocalWord, List<LocalWord>>()
    for (row in rows.dropWhile { it !== header }) {
        val cells = row.filter { it.boundingBox.centerX() in left..right }.sortedBy { it.boundingBox.left }
        if (cells.size < 4) continue
        val isHeader = row === header
        val rowChanges = mutableMapOf<LocalWord, List<LocalWord>>()
        for (word in cells) {
            val b = word.boundingBox
            // OCR may emit punctuation in an entirely white gutter. Never
            // strip punctuation from a printed code or a colored marker.
            if (b.width() in 1..pitch && b.height() in 1..4 * h &&
                b.left >= 0 && b.right <= bitmap.width && b.top >= 0 && b.bottom <= bitmap.height &&
                isBlankGutter(word.text, b.width(), b.height()) { x, y ->
                    bitmap.getPixel(b.left + x, b.top + y)
                }
            ) {
                rowChanges[word] = emptyList()
                continue
            }
            if (b.height() !in h / 2..h * 2 || b.width() !in 1..pitch * 4 ||
                b.left < 0 || b.right > bitmap.width || b.top < 0 || b.bottom > bitmap.height
            ) continue
            val columns = BooleanArray(b.width())
            for (x in columns.indices) {
                columns[x] = (b.top until b.bottom).any { y ->
                    val c = bitmap.getPixel(b.left + x, y)
                    Color.red(c) + Color.green(c) + Color.blue(c) < 450
                }
            }
            val spans = separatedInk(columns, maxOf(h / 2, pitch / 4))
            val reread = mutableListOf<LocalWord>()
            for (span in spans) {
                if (--budget < 0 || SystemClock.elapsedRealtime() >= deadline) return null
                val ink = Rect(b.left + span.first, b.top, b.left + span.last + 1, b.bottom)
                val pad = h / 2
                val x = (ink.left - pad).coerceAtLeast(0)
                val y = (ink.top - pad).coerceAtLeast(0)
                val w = minOf(bitmap.width, ink.right + pad) - x
                val height = minOf(bitmap.height, ink.bottom + pad) - y
                val crop = Bitmap.createBitmap(bitmap, x, y, w, height)
                val enlarged = Bitmap.createScaledBitmap(crop, w * 3, height * 3, true)
                val read = try {
                    recognize(enlarged, roster = true, cell = true).words.singleOrNull()
                } finally {
                    enlarged.recycle()
                    if (crop !== bitmap) crop.recycle()
                }
                if (read == null || read.text.length > 8) break
                reread.add(read.copy(boundingBox = ink))
            }
            if (reread.isNotEmpty() && reread.size == spans.size) {
                // Preserve conflicts between different plausible codes for review.
                if (!isHeader && spans.size == 1 && word.text.all { it.isLetterOrDigit() } &&
                    !word.text.equals(reread.single().text, ignoreCase = true)) {
                    // One disputed cell must not discard a valid date header.
                    // Confirm under a second scale before replacing that cell.
                    val pad = h / 2
                    if (b.left < pad || b.top < pad || b.right + pad > bitmap.width ||
                        b.bottom + pad > bitmap.height || --budget < 0 ||
                        SystemClock.elapsedRealtime() >= deadline) continue
                    val tile = Bitmap.createBitmap(bitmap, b.left - pad, b.top - pad,
                        b.width() + 2 * pad, b.height() + 2 * pad)
                    val enlarged = Bitmap.createScaledBitmap(tile, tile.width * 4, tile.height * 4, true)
                    val check = try {
                        recognize(enlarged, roster = true, cell = true).words.singleOrNull()
                    } finally {
                        enlarged.recycle()
                        if (tile !== bitmap) tile.recycle()
                    }
                    if (check == null || !check.text.equals(reread.single().text, true)) continue
                }
                rowChanges[word] = reread
            }
        }
        if (isHeader) {
            val dates = cells.flatMap { rowChanges[it] ?: listOf(it) }.map { it.text.toIntOrNull() ?: -1 }
            if (!isOrderedDateRow(dates)) {
                // Compression can split or clip a digit in the full-page word boxes.
                // Locate complete glyph groups from the header pixels instead.
                val top = (numbers.minOf { it.boundingBox.top } - h / 2).coerceAtLeast(0)
                val bottom = minOf(bitmap.height, numbers.maxOf { it.boundingBox.bottom } + h / 2)
                val start = left.coerceAtLeast(0)
                val end = minOf(bitmap.width, right)
                if (end <= start || bottom - top !in h..4 * h) return null
                val ink = BooleanArray(end - start) { i ->
                    (top until bottom).any { y ->
                        val c = bitmap.getPixel(start + i, y)
                        Color.red(c) + Color.green(c) + Color.blue(c) < 450
                    }
                }
                val spans = separatedInk(ink, maxOf(h / 2, pitch / 4))
                if (spans.size !in 6..31) return null
                val headerWords = mutableListOf<LocalWord>()
                for (span in spans) {
                    if (--budget < 0 || SystemClock.elapsedRealtime() >= deadline ||
                        span.last - span.first >= pitch) return null
                    val x = (start + span.first - h).coerceAtLeast(0)
                    val w = minOf(bitmap.width, start + span.last + h + 1) - x
                    val crop = Bitmap.createBitmap(bitmap, x, top, w, bottom - top)
                    val zoom = Bitmap.createScaledBitmap(crop, w * 4, crop.height * 4, true)
                    val token = try {
                        recognize(zoom, roster = true, cell = true).words.singleOrNull()
                    } finally {
                        zoom.recycle()
                        if (crop !== bitmap) crop.recycle()
                    } ?: return null
                    headerWords.add(token.copy(boundingBox = Rect(start + span.first, top + h / 2,
                        start + span.last + 1, bottom - h / 2)))
                }
                if (!isOrderedDateRow(headerWords.map { it.text.toIntOrNull() ?: -1 })) return null
                for (cell in cells) rowChanges[cell] = emptyList()
                rowChanges[cells.first()] = headerWords
            }
        } else {
            // Remove empty margins from oversized name boxes, keeping each original word.
            for (word in row) {
                val b = word.boundingBox
                if (b.right >= left || b.height() !in (2 * h)..(4 * h) ||
                    b.left < 0 || b.top < 0 || b.bottom > bitmap.height || b.width() > 500) continue
                val lines = (b.top until b.bottom).filter { y ->
                    (b.left until b.right).any { x ->
                        val c = bitmap.getPixel(x, y)
                        Color.red(c) + Color.green(c) + Color.blue(c) < 450
                    }
                }
                if (lines.isNotEmpty() && lines.last() - lines.first() in h / 2..2 * h) {
                    rowChanges[word] = listOf(word.copy(boundingBox =
                        Rect(b.left, lines.first(), b.right, lines.last() + 1)))
                }
            }
        }
        replacements.putAll(rowChanges)
    }
    if (legend != null) replacements.putAll(legendWords(bitmap, first.words, legend, h))
    val corrected = first.words.flatMap { replacements[it] ?: listOf(it) }
    if (corrected.size > 4000) return null
    return LocalText(rows.joinToString("\n") { row ->
        row.sortedBy { it.boundingBox.left }.flatMap { replacements[it] ?: listOf(it) }.joinToString(" ") { it.text }
    }, corrected)
}

internal fun separatedInk(columns: BooleanArray, gap: Int): List<IntRange> {
    val spans = mutableListOf<IntRange>()
    var start = -1
    var end = -1
    for (i in columns.indices) {
        if (!columns[i]) continue
        if (start < 0 || i - end > gap) {
            if (start >= 0) spans.add(start..end)
            start = i
        }
        end = i
    }
    if (start >= 0) spans.add(start..end)
    return spans
}

internal fun isOrderedDateRow(days: List<Int>): Boolean =
    days.size in 6..31 && days.all { it in 1..31 } && days.zipWithNext().all { (a, b) -> b == a + 1 }

// A distant legend can be read as part of an employee row. Re-read only a
// separately headed column, and require a one-to-one spatial match.
private fun LocalScheduleRecognizer.legendWords(
    image: Bitmap,
    words: List<LocalWord>,
    heading: LocalWord,
    h: Int,
): Map<LocalWord, List<LocalWord>> {
    val x = (heading.boundingBox.left - h * 3 / 2).coerceAtLeast(0)
    val y = heading.boundingBox.bottom + h / 2
    val old = words.filter { it.boundingBox.left >= x && it.boundingBox.top >= y }
    if (old.size !in 4..200) return emptyMap()
    val width = image.width - x
    val height = minOf(image.height, old.maxOf { it.boundingBox.bottom } + h) - y
    if (height <= 0 || width <= 0 || width.toLong() * height > 500000) return emptyMap()
    val crop = Bitmap.createBitmap(image, x, y, width, height)
    val zoom = Bitmap.createScaledBitmap(crop, width * 3, height * 3, true)
    val read = try {
        recognize(zoom, roster = true).words
    } finally {
        zoom.recycle()
        crop.recycle()
    }
    if (read.size != old.size) return emptyMap()
    val aligned = mutableMapOf<LocalWord, List<LocalWord>>()
    for (word in read) {
        val cx = x + word.boundingBox.centerX() / 3
        val cy = y + word.boundingBox.centerY() / 3
        val original = old.singleOrNull {
            val b = it.boundingBox
            cx in b.left - 2..b.right + 2 && cy in b.top - 2..b.bottom + 2
        } ?: return emptyMap()
        if (original in aligned || word.text.isBlank()) return emptyMap()
        aligned[original] = listOf(word.copy(boundingBox = original.boundingBox))
    }
    return aligned
}

internal inline fun isBlankGutter(
    text: String,
    width: Int,
    height: Int,
    pixel: (Int, Int) -> Int,
): Boolean {
    if (text.isEmpty() || text.any { it != '~' } || width <= 0 || height <= 0) return false
    for (y in 0 until height) for (x in 0 until width) {
        if (pixel(x, y) != Color.WHITE) return false
    }
    return true
}

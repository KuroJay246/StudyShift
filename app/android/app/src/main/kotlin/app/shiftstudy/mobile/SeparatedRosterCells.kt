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
    val right = numbers.last().boundingBox.right + pitch / 2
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
                    !word.text.equals(reread.single().text, ignoreCase = true)) return null
                rowChanges[word] = reread
            }
        }
        if (isHeader) {
            val dates = cells.flatMap { rowChanges[it] ?: listOf(it) }.map { it.text.toIntOrNull() ?: return null }
            if (!isOrderedDateRow(dates)) return null
        }
        replacements.putAll(rowChanges)
    }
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

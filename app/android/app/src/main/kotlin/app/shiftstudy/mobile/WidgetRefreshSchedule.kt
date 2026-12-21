package app.shiftstudy.mobile

import java.time.Instant
import java.time.ZoneId

// Today changes at the next civil day even if a snapshot only contains
// untimed days off. Do not create minute ticks for an empty countdown.
internal fun nextWidgetProjectionRefreshAt(
    intervals: Iterable<Pair<Long, Long>>,
    nowMillis: Long,
    refreshCountdown: Boolean,
    zone: ZoneId = ZoneId.systemDefault(),
): Long {
    val tomorrow = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate().plusDays(1)
    val midnight = tomorrow.atStartOfDay(zone).toInstant().toEpochMilli()
    val timed = nextWidgetRefreshAt(intervals, nowMillis, refreshCountdown)
    return minOf(midnight, timed ?: midnight)
}

/** Returns the earliest future start or end across projected timed events. */
internal fun nextWidgetRefreshAt(
    intervals: Iterable<Pair<Long, Long>>,
    nowMillis: Long,
    refreshCountdown: Boolean = false,
): Long? {
    val futureEdges = intervals
    .flatMap { (start, end) -> listOf(start, end) }
    .filter { it > nowMillis }
    val boundary = futureEdges.minOrNull() ?: return null
    if (!refreshCountdown) return boundary

    val nextMinute = ((nowMillis / 60_000L) + 1) * 60_000L
    return minOf(boundary, nextMinute)
}

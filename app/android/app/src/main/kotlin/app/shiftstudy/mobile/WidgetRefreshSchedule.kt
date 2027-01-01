package app.shiftstudy.mobile

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

// Snapshots created before zone tagging stay readable. Zone aliases have
// equivalent transition rules even when their display IDs differ.
internal fun matchesWidgetZone(saved: String?, current: ZoneId): Boolean =
    saved.isNullOrBlank() || saved == current.id ||
        runCatching { ZoneId.of(saved).rules == current.rules }.getOrDefault(false)

// A single RemoteViews payload may contain several independently rendered
// sizes. Use one wall clock, monotonic reading and zone for all of them.
internal class WidgetRenderTime(val instant: Instant, private val elapsedMillis: Long, val zone: ZoneId) {
    val nowMillis = instant.toEpochMilli()
    val today = instant.atZone(zone).toLocalDate()
    val dayStart = today.atStartOfDay(zone).toInstant().toEpochMilli()
    val dayEnd = today.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()

    fun countdownBase(startMillis: Long) =
        launcherCountdownBase(nowMillis, elapsedMillis, startMillis, zone)

    // Active blocks can end after midnight. Their target is an instant
    // on the saved timeline, never the end of the entire split shift.
    fun endCountdownBase(endMillis: Long): Long? =
        if (endMillis - nowMillis > 60_000L) elapsedMillis + (endMillis - nowMillis) else null
}

// Rendering and alarms must agree on which interval is visible. An ongoing
// interval always beats a future one, including a later split block encountered
// before an overlapping event. Ties preserve snapshot order.
internal fun preferWidgetInterval(
    start: Long, end: Long, now: Long,
    selectedStart: Long, selectedEnd: Long,
): Boolean = when {
    start <= 0L || end <= start || end <= now -> false
    start <= now -> selectedStart > now || end < selectedEnd
    else -> start < selectedStart
}

internal class WidgetRefreshIntervals(
    private val schemaVersion: Int,
    private val coverageStart: LocalDate,
    private val coverageEnd: LocalDate,
) {
    private val all = mutableListOf<Pair<Long, Long>>()
    private val countdowns = mutableMapOf<Int, MutableList<Pair<Long, Long>>>()
    private val uncertain = mutableListOf<Pair<Long, Long>>()

    fun add(
        start: Long, end: Long, completed: Boolean, dayOff: Boolean,
        filters: Collection<Int>? = listOf(ScheduleWidgetConfigureActivity.CONTENT_ALL),
    ) {
        val slot = start to end
        all.add(slot)
        // Keep every start/end for other layouts. Only Next needs minute
        // ticks, and it skips completed events and ordinary day-off rows.
        if (completed || dayOff) return
        if (filters == null) {
            uncertain.add(slot)
        } else {
            for (filter in filters) countdowns.getOrPut(filter) { mutableListOf() }.add(slot)
        }
    }

    fun next(nowMillis: Long, refreshCountdown: Boolean, zone: ZoneId = ZoneId.systemDefault()): Long? {
        val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
        if (coverageEnd.isBefore(coverageStart)) return null
        // A clock or zone change can temporarily put us before the saved day.
        if (today.isBefore(coverageStart)) return coverageStart.atStartOfDay(zone).toInstant().toEpochMilli()
        // Next uses the full rolling window. Keep sparse nextByFilter events
        // while that view is usable, then stop waking for a stale projection.
        val expired = isWidgetSnapshotStale(
            ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT, schemaVersion, today, coverageStart, coverageEnd,
        )
        if (expired) return null
        // A running Work shift may hide a later Work countdown while a
        // separate Class widget still needs ticks. Preserve all event edges.
        val visible = countdowns.values.mapNotNull { slots ->
            var selected: Pair<Long, Long>? = null
            for (slot in slots) {
                if (preferWidgetInterval(
                        slot.first, slot.second, nowMillis,
                        selected?.first ?: Long.MAX_VALUE, selected?.second ?: Long.MAX_VALUE,
                    )
                ) selected = slot
            }
            selected
        }
        val timers = visible + uncertain
        val edge = nextWidgetProjectionRefreshAt(all, nowMillis, refreshCountdown, zone, timers)
        if (!refreshCountdown) return edge
        // Ask for a static end label before a launcher clock reaches zero.
        // One transition only, with no minute polling during the block.
        val handoff = timers.asSequence().filter { it.first <= nowMillis }
            .map { it.second - 60_000L }.filter { it > nowMillis }.minOrNull()
        return minOf(edge, handoff ?: edge)
    }
}

// Today changes at the next civil day even if a snapshot only contains
// untimed days off. Do not create minute ticks for an empty countdown.
internal fun nextWidgetProjectionRefreshAt(
    intervals: Iterable<Pair<Long, Long>>,
    nowMillis: Long,
    refreshCountdown: Boolean,
    zone: ZoneId = ZoneId.systemDefault(),
    countdownIntervals: Iterable<Pair<Long, Long>> = intervals,
): Long {
    val tomorrow = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate().plusDays(1)
    val midnight = tomorrow.atStartOfDay(zone).toInstant().toEpochMilli()
    // Only same-day future starts can show a minute countdown. Check every
    // block because another installed widget may use a different filter.
    val needsTicks = refreshCountdown && countdownIntervals.any { (start, _) ->
        // Both the compact "<1m" fallback and the normal "Scheduled"
        // label stay static until the start. Other visible timers still tick.
        start >= nowMillis + 60_000L && start < midnight
    }
    val timed = nextWidgetRefreshAt(intervals, nowMillis, needsTicks)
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

// A launcher Chronometer uses elapsedRealtime, not epoch time. Only start
// one for today's next timed event. Later days keep their calendar label.
internal fun launcherCountdownBase(
    nowMillis: Long,
    elapsedMillis: Long,
    startMillis: Long,
    zone: ZoneId,
): Long? {
    // RemoteViews cannot stop the clock at zero. On the last minute's
    // redraw hand off to the absolute schedule before the boundary alarm.
    if (startMillis - nowMillis <= 60_000L) return null
    val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
    if (Instant.ofEpochMilli(startMillis).atZone(zone).toLocalDate() != today) return null
    return elapsedMillis + (startMillis - nowMillis)
}

// Even the handoff can be deferred. Keep the label neutral and measure the
// signed timer for the current host before opting into a live clock.
internal fun launcherTimerFormat(fits: (String) -> Boolean): String? =
    listOf("Start timer · %s", "Timer · %s").firstOrNull {
        fits(it.replace("%s", "−00:00:00"))
    }

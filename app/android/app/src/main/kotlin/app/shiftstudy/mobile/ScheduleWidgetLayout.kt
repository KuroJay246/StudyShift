package app.shiftstudy.mobile

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal enum class ScheduleWidgetLayout {
    COMPACT,
    SHORT_WIDE,
    TALL_NARROW,
    EXPANDED,
    TALL_EXPANDED,
}

internal enum class ScheduleWidgetContentAlignment {
    CENTER_VERTICAL,
    TOP,
}

internal data class ScheduleWidgetInterval(val startMillis: Long, val endMillis: Long)

internal data class WidgetActualWork(
    val actualMinutes: Int,
    val state: String,
    val unscheduled: Boolean,
)

internal fun formatWidgetTrackedDuration(minutes: Int): String {
    val safeMinutes = minutes.coerceAtLeast(0)
    val hours = safeMinutes / 60
    val remainingMinutes = safeMinutes % 60
    return when {
        hours == 0 -> "${remainingMinutes}m"
        remainingMinutes == 0 -> "${hours}h"
        else -> "${hours}h ${remainingMinutes}m"
    }
}

// A RemoteViews label can remain visible long after Android defers the next
// refresh. Keep its reference time first so even a clipped estimate is dated.
internal fun nextEventTiming(
    nowMillis: Long,
    startMillis: Long,
    zone: java.time.ZoneId,
    clock: java.time.format.DateTimeFormatter,
    fits: (String) -> Boolean,
): String {
    val now = java.time.Instant.ofEpochMilli(nowMillis).atZone(zone)
    val start = java.time.Instant.ofEpochMilli(startMillis).atZone(zone)
    val days = start.toLocalDate().toEpochDay() - now.toLocalDate().toEpochDay()
    if (days == 1L) return "Tomorrow"
    if (days > 1) return "In $days days"
    if (startMillis <= nowMillis) return "Scheduled"
    // Only a launcher Chronometer can advance while Android defers alarms.
    // Static views keep the real scheduled time even if no refresh arrives.
    return "Starts ${start.format(clock)}".takeIf(fits) ?: "Today"
}

// A scheduled interval alone says nothing about whether work has started.
internal fun widgetOngoingLabel(kind: String, work: WidgetActualWork?): String =
    if (kind != "work") "In progress" else when (work?.state) {
        "active" -> "Working"
        "paused" -> "Paused"
        "completed" -> "Finished"
        else -> "Scheduled now"
    }

internal fun widgetActualWorkDetail(
    actualWork: WidgetActualWork?,
    includeState: Boolean = true,
    snapshotTime: String? = null,
): String? {
    actualWork ?: return null
    val duration = formatWidgetTrackedDuration(actualWork.actualMinutes)
    if (actualWork.state == "active") {
        val state = if (includeState) widgetOngoingLabel("work", actualWork) else null
        // Put the timestamp before the cached number even when space is tight.
        val recorded = snapshotTime?.let { "As of $it · $duration" }
        return listOfNotNull(state, recorded).joinToString(" · ").ifEmpty { null }
    }
    val status = when (actualWork.state) {
        "paused" -> "Paused"
        "completed" -> "Finished"
        else -> "Tracked"
    }
    if (actualWork.unscheduled && actualWork.state == "paused" && includeState) {
        return "Paused · $duration tracked"
    }
    val prefix = if (actualWork.unscheduled) "Unscheduled" else "Actual"
    return if (includeState) "$prefix · $duration · $status" else "$prefix · $duration"
}

// Snapshots carry whole minutes, not the open interval's start. Never
// extrapolate after a delayed redraw or attribute yesterday's time to today.
internal fun widgetSnapshotTime(
    generatedAt: Instant?,
    now: Instant,
    zone: ZoneId,
    clock: DateTimeFormatter,
): String? {
    if (generatedAt == null || generatedAt > now) return null
    val saved = generatedAt.atZone(zone)
    return if (saved.toLocalDate() == now.atZone(zone).toLocalDate()) saved.format(clock) else null
}

internal fun widgetTodayLineDetail(
    scheduleDetail: String?,
    actualWork: WidgetActualWork?,
    ongoing: Boolean,
    snapshotTime: String? = null,
): String = listOfNotNull(
    scheduleDetail,
    widgetActualWorkDetail(
        actualWork,
        includeState = !(ongoing && scheduleDetail != null && actualWork?.state == "active"),
        snapshotTime = snapshotTime,
    ),
).joinToString(" · ")

internal fun widgetUnscheduledWorkTitle() = "Unscheduled work"

internal data class WorkWidgetHours(val scheduled: String, val recorded: String, val overtime: String, val estimated: String)

internal fun workWidgetHourLabels(scheduled: Int, recorded: Int, overtime: Int, estimated: Int): WorkWidgetHours {
    fun label(minutes: Int) = if (minutes < 0) "Unknown" else formatWidgetTrackedDuration(minutes)
    return WorkWidgetHours(
        "Scheduled · ${label(scheduled)}", "Recorded · ${label(recorded)}",
        "Est. overtime · ${label(overtime)}", "Est. total · ${label(estimated)}",
    )
}

internal data class ScheduleWidgetPreviewBounds(val widthDp: Float, val heightDp: Float)

/** Prefer the launcher's current allocation so configuration and saved widgets choose the same layout. */
internal fun scheduleWidgetPreviewBounds(
    actualWidthDp: Float,
    actualHeightDp: Float,
    fallbackWidthDp: Float,
    fallbackHeightDp: Float,
): ScheduleWidgetPreviewBounds {
    val hasActualBounds = actualWidthDp.isFinite() && actualHeightDp.isFinite() &&
        actualWidthDp > 0f && actualHeightDp > 0f
    return if (hasActualBounds) {
        ScheduleWidgetPreviewBounds(actualWidthDp, actualHeightDp)
    } else {
        ScheduleWidgetPreviewBounds(
            fallbackWidthDp.takeIf { it.isFinite() && it > 0f } ?: 110f,
            fallbackHeightDp.takeIf { it.isFinite() && it > 0f } ?: 110f,
        )
    }
}

// The legacy options describe two orientations, not one minimum-size rectangle.
internal fun widgetOrientationBounds(
    minWidth: Int, maxWidth: Int, minHeight: Int, maxHeight: Int, landscape: Boolean,
): ScheduleWidgetPreviewBounds {
    val width = if (landscape) maxWidth else minWidth
    val height = if (landscape) minHeight else maxHeight
    return ScheduleWidgetPreviewBounds(
        (width.takeIf { it > 0 } ?: maxOf(minWidth, maxWidth)).toFloat(),
        (height.takeIf { it > 0 } ?: maxOf(minHeight, maxHeight)).toFloat(),
    )
}

internal data class WidgetPreviewGeometry(
    val allocation: ScheduleWidgetPreviewBounds,
    val scale: Float,
) {
    val widthDp get() = allocation.widthDp * scale
    val heightDp get() = allocation.heightDp * scale
}

internal fun closestWidgetAllocation(
    legacy: ScheduleWidgetPreviewBounds,
    sizes: List<ScheduleWidgetPreviewBounds>,
    landscape: Boolean,
): ScheduleWidgetPreviewBounds {
    val valid = sizes.filter { it.widthDp.isFinite() && it.heightDp.isFinite() &&
        it.widthDp > 0f && it.heightDp > 0f }
    if (legacy.widthDp <= 0f || legacy.heightDp <= 0f) {
        return valid.minByOrNull { if (landscape) -it.widthDp else it.widthDp } ?: legacy
    }
    return valid.minByOrNull {
        kotlin.math.abs(it.widthDp - legacy.widthDp) + kotlin.math.abs(it.heightDp - legacy.heightDp)
    } ?: legacy
}

// Render at launcher size first. Shrinking the allocation before rendering
// changes the row count and typography at responsive layout breakpoints.
internal fun scheduleWidgetConfigurationPreviewBounds(
    recommendedBounds: ScheduleWidgetPreviewBounds,
    actualWidthDp: Float,
    actualHeightDp: Float,
    maxPreviewWidthDp: Float,
    launcherScale: Float = 1f,
): WidgetPreviewGeometry {
    val allocated = scheduleWidgetPreviewBounds(
        actualWidthDp, actualHeightDp, recommendedBounds.widthDp, recommendedBounds.heightDp,
    )
    val maxWidth = maxPreviewWidthDp.takeIf { it.isFinite() && it > 0f } ?: allocated.widthDp
    // One UI scales the whole RemoteViews after measuring it. Apply that
    // transform only to the preview, keeping its line breaks identical.
    val hostScale = launcherScale.takeIf { it.isFinite() && it in 0.5f..1f } ?: 1f
    return WidgetPreviewGeometry(allocated, minOf(hostScale, maxWidth / allocated.widthDp))
}

internal data class ScheduleWidgetEvent(
    val id: String,
    val kind: String,
    val title: String,
    val localDate: LocalDate,
    val isDayOff: Boolean,
    val intervals: List<ScheduleWidgetInterval>,
    val isCompleted: Boolean = false,
    val actualWork: WidgetActualWork? = null,
    val hasTimeIssues: Boolean = false,
    val hasKnownDate: Boolean = true,
    val isUntimed: Boolean = false,
) {
    val isDateOnlyDeadline: Boolean
        get() = kind == "deadline" && intervals.isEmpty() && !hasTimeIssues
}

internal data class ScheduleWidgetEventLine(
    val event: ScheduleWidgetEvent,
    val startMillis: Long?,
    val endMillis: Long?,
    val ongoing: Boolean,
    val separateSession: Boolean = false,
)

internal fun widgetStandaloneEvent(
    index: Int,
    work: WidgetActualWork,
    today: LocalDate,
    rawDate: String?,
): ScheduleWidgetEvent {
    val date = rawDate?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        ?.takeUnless { it.isAfter(today) }
    return ScheduleWidgetEvent(
        id = "actual-work-$index",
        kind = "work",
        title = widgetUnscheduledWorkTitle(),
        // Older payloads do not carry a date. Keep them out of dated counts
        // and never label their placeholder day as an occurrence.
        localDate = date ?: today,
        hasKnownDate = date != null,
        isDayOff = false,
        intervals = emptyList(),
        actualWork = work,
    )
}

internal fun widgetTodayLineCategory(line: ScheduleWidgetEventLine, category: String): String {
    if (!line.separateSession) return category
    if (line.event.actualWork?.unscheduled == true) return widgetUnscheduledWorkTitle()
    return "$category · ${line.event.localDate.format(DateTimeFormatter.ofPattern("MMM d"))}"
}

internal fun widgetTodayLineTitle(line: ScheduleWidgetEventLine): String {
    if (!line.separateSession || line.event.actualWork?.unscheduled != true) return line.event.title
    if (!line.event.hasKnownDate) return "Open work session"
    return "From ${line.event.localDate.format(DateTimeFormatter.ofPattern("MMM d, yyyy"))}"
}

internal data class WeekWidgetSelection(
    val date: LocalDate,
    val events: List<ScheduleWidgetEventLine>,
)

internal data class WeekWidgetDay(
    val date: LocalDate,
    val events: List<ScheduleWidgetEventLine>,
)

/** Returns all local Monday-to-Sunday dates, retaining empty days and past scheduled entries. */
internal fun weekWidgetDays(
    events: List<ScheduleWidgetEvent>,
    today: LocalDate,
    nowMillis: Long,
    contentFilter: Int,
    projectedEvents: List<ScheduleWidgetEvent> = emptyList(),
): List<WeekWidgetDay> {
    val monday = today.minusDays((today.dayOfWeek.value - 1).toLong())
    val sunday = monday.plusDays(6)
    // The saved week contains history. The forward projection covers Monday
    // rollover while the app is closed. Prefer the history on overlap.
    val grouped = (events.asSequence() + projectedEvents.asSequence())
        .filter { matchesWidgetContentFilter(contentFilter, it.kind) }
        .filter { !it.localDate.isBefore(monday) && !it.localDate.isAfter(sunday) }
        // Work session and schedule item IDs come from independent tables.
        .distinctBy { Triple(it.actualWork?.unscheduled == true, it.id, it.localDate) }
        .groupBy { it.localDate }

    return (0L..6L).map { offset ->
        val date = monday.plusDays(offset)
        val lines = grouped[date].orEmpty().map { event ->
            val interval = event.intervals
                .filter { it.startMillis > 0L && it.endMillis > it.startMillis }
                .minByOrNull { it.startMillis }
            ScheduleWidgetEventLine(
                event = event,
                startMillis = interval?.startMillis,
                endMillis = interval?.endMillis,
                ongoing = !event.weekCompleted && interval != null && interval.startMillis <= nowMillis &&
                    interval.endMillis > nowMillis,
            )
        }.sortedWith(
            compareBy<ScheduleWidgetEventLine> { it.startMillis ?: Long.MAX_VALUE }
                .thenBy { it.event.title.lowercase() }
                .thenBy { it.event.id },
        )
        WeekWidgetDay(date, lines)
    }
}

internal val ScheduleWidgetEvent.weekCompleted: Boolean
    get() = isCompleted || actualWork?.state == "completed"

internal fun weekWidgetDaySummary(day: WeekWidgetDay): String {
    if (day.events.isEmpty()) return "Nothing planned"
    val title = day.events.first().event.title
    val count = day.events.size
    val done = day.events.count { it.event.weekCompleted }
    if (count == 1 && !day.events.first().event.weekCompleted) {
        val event = day.events.first().event
        if (event.actualWork?.state in setOf("active", "paused")) {
            return "$title · ${widgetOngoingLabel(event.kind, event.actualWork)}"
        }
    }
    val summary = if (count == 1) title else "$title +${count - 1}"
    return when (done) {
        0 -> summary
        count -> "$summary · Completed"
        else -> "$summary · $done completed"
    }
}

internal fun weekWidgetTodayCount(days: List<WeekWidgetDay>, today: LocalDate): String {
    val events = days.firstOrNull { it.date == today }?.events.orEmpty()
    val count = events.size
    if (events.any { it.event.actualWork?.unscheduled == true }) {
        return if (count == 1) "1 session" else "$count items"
    }
    return "$count ${if (count == 1) "event" else "events"}"
}

internal fun completedTodayCount(
    events: List<ScheduleWidgetEvent>, today: LocalDate, contentFilter: Int,
    weekHistory: List<ScheduleWidgetEvent> = emptyList(),
): Int = (events.asSequence() + weekHistory.asSequence().filter { it.actualWork?.unscheduled == true })
    .filter { it.hasKnownDate && it.localDate == today && it.weekCompleted }
    .filter { matchesWidgetContentFilter(contentFilter, it.kind) }
    .distinctBy { (it.actualWork?.unscheduled == true) to it.id }
    .count()

/** Counts only today's entries that are still pending or in progress. */
internal fun todayWidgetEventCount(
    events: List<ScheduleWidgetEvent>,
    today: LocalDate,
    contentFilter: Int,
): Int = events.asSequence()
    .filter { it.localDate == today }
    .filter { matchesWidgetContentFilter(contentFilter, it.kind) }
    .filterNot { it.isCompleted || it.actualWork?.state == "completed" }
    .distinctBy { it.id to it.localDate }
    .count()

internal fun weekWidgetTotalCount(days: List<WeekWidgetDay>): String {
    val entries = days.flatMap { it.events }.filterNot { it.event.isDayOff }
    val completed = entries.count { it.event.weekCompleted }
    if (completed > 0) return "$completed of ${entries.size} completed"
    return "${days.sumOf { it.events.size }} this week"
}

internal fun weekWidgetShowsExpandedAgenda(layout: ScheduleWidgetLayout): Boolean =
    layout == ScheduleWidgetLayout.TALL_EXPANDED

/** The compact 4x1 strip keeps counts; taller sizes add a short event preview. */
internal fun weekWidgetEventLimit(layout: ScheduleWidgetLayout): Int = when (layout) {
    ScheduleWidgetLayout.COMPACT, ScheduleWidgetLayout.SHORT_WIDE -> 0
    ScheduleWidgetLayout.TALL_EXPANDED -> 2
    ScheduleWidgetLayout.TALL_NARROW, ScheduleWidgetLayout.EXPANDED -> 1
}

/** Selects the current or next eventful date within the current Monday-Sunday week. */
internal fun weekWidgetSelection(
    events: List<ScheduleWidgetEvent>,
    today: LocalDate,
    nowMillis: Long,
    limit: Int,
): WeekWidgetSelection {
    require(limit >= 0)
    val weekEnd = today.minusDays((today.dayOfWeek.value - 1).toLong()).plusDays(6)
    val eventsByDate = events.asSequence()
        .filterNot { it.isCompleted }
        .filter { !it.localDate.isBefore(today) && !it.localDate.isAfter(weekEnd) }
        .distinctBy { it.id to it.localDate }
        .groupBy { it.localDate }

    var date = today
    while (!date.isAfter(weekEnd)) {
        val lines = eventsByDate[date].orEmpty().mapNotNull { event ->
            if (event.isDayOff || event.isDateOnlyDeadline) {
                ScheduleWidgetEventLine(event, null, null, false)
            } else {
                val interval = event.intervals
                    .filter { it.startMillis > 0L && it.endMillis > nowMillis && it.endMillis > it.startMillis }
                    .minByOrNull { interval -> if (interval.startMillis <= nowMillis) nowMillis else interval.startMillis }
                    ?: return@mapNotNull null
                ScheduleWidgetEventLine(
                    event = event,
                    startMillis = interval.startMillis,
                    endMillis = interval.endMillis,
                    ongoing = interval.startMillis <= nowMillis,
                )
            }
        }.sortedWith(
            compareBy<ScheduleWidgetEventLine> { it.startMillis ?: Long.MAX_VALUE }
                .thenBy { it.event.id },
        )
        if (lines.isNotEmpty()) return WeekWidgetSelection(date, lines.take(limit))
        date = date.plusDays(1)
    }

    return WeekWidgetSelection(today, emptyList())
}

// nextByFilter is saved when Flutter publishes the snapshot. A redraw can
// happen after the saved interval has ended, even within the coverage window.
internal fun nextWidgetFallbackInterval(
    startMillis: Long,
    endMillis: Long,
    nowMillis: Long,
): ScheduleWidgetInterval? = if (startMillis > 0L && endMillis > startMillis && endMillis > nowMillis) {
    ScheduleWidgetInterval(startMillis, endMillis)
} else null

/** Finds the nearest date-only deadline without inventing a time of day. */
internal fun nextAllDayDeadline(
    events: Iterable<ScheduleWidgetEvent>,
    today: LocalDate,
    nextBeyondVisibleProjection: ScheduleWidgetEvent? = null,
    beforeDate: LocalDate? = null,
): ScheduleWidgetEvent? = sequence {
    yieldAll(events)
    nextBeyondVisibleProjection?.let { yield(it) }
}
    .filter {
        it.isDateOnlyDeadline && !it.isCompleted && !it.localDate.isBefore(today) &&
            (beforeDate == null || it.localDate.isBefore(beforeDate))
    }
    .minByOrNull { it.localDate }

private val ScheduleWidgetEvent.hasOpenSession: Boolean
    get() = actualWork?.state == "active" || actualWork?.state == "paused"

/** Shows open work first, then unique entries remaining in the current local day. */
internal fun todayWidgetEvents(
    events: List<ScheduleWidgetEvent>,
    today: LocalDate,
    nowMillis: Long,
    dayStartMillis: Long,
    dayEndMillis: Long,
    contentFilter: Int,
    limit: Int = 2,
): List<ScheduleWidgetEventLine> {
    return events.asSequence()
        // Use the same category predicate as the native RemoteViews renderer
        // so configuration previews and saved widgets project identical rows.
        .filter { event -> matchesWidgetContentFilter(contentFilter, event.kind) }
        .mapNotNull { event ->
            if (event.isCompleted || event.actualWork?.state == "completed") {
                return@mapNotNull null
            }
            if (event.actualWork?.unscheduled == true) {
                // Allow yesterday's pause to carry across midnight. Older
                // empty pauses remain in Work, outside the Today agenda.
                if (event.hasKnownDate && event.localDate.isBefore(today.minusDays(1)) &&
                    event.actualWork.state == "paused" && event.actualWork.actualMinutes == 0
                ) return@mapNotNull null
                ScheduleWidgetEventLine(
                    event, null, null, false,
                    separateSession = !event.hasKnownDate || event.localDate != today,
                )
            } else if (event.isDayOff || event.isDateOnlyDeadline || event.isUntimed) {
                if (event.localDate == today) ScheduleWidgetEventLine(event, null, null, false)
                else null
            } else {
                val interval = event.intervals
                    .filter { it.endMillis > nowMillis && it.startMillis < dayEndMillis && it.endMillis > dayStartMillis }
                    .minByOrNull { interval -> if (interval.startMillis <= nowMillis) nowMillis else interval.startMillis }
                // An open session survives early starts, split breaks and a late finish.
                // Keep the roster intact but never display a future or expired end as live.
                if (event.hasOpenSession && (interval == null || interval.startMillis > nowMillis)) {
                    // A prior session alone is not a new event today. Keep an
                    // overnight occurrence grouped across any remaining blocks.
                    return@mapNotNull ScheduleWidgetEventLine(
                        event, null, null, false,
                        separateSession = interval == null && event.localDate.isBefore(today),
                    )
                }
                if (interval == null) return@mapNotNull null
                ScheduleWidgetEventLine(
                    event = event,
                    startMillis = interval.startMillis,
                    endMillis = interval.endMillis,
                    ongoing = interval.startMillis <= nowMillis,
                )
            }
        }
        .distinctBy { Triple(it.event.actualWork?.unscheduled == true, it.event.id, it.event.localDate) }
        .sortedWith(
            compareByDescending<ScheduleWidgetEventLine> { it.event.hasOpenSession }
                .thenBy { it.startMillis ?: Long.MAX_VALUE }
                .thenBy { it.event.id },
        )
        .take(limit.coerceAtLeast(0))
        .toList()
}

/** Completed rows follow live ones. Future plans and untracked time remain independent. */
internal fun withCompletedToday(
    remaining: List<ScheduleWidgetEventLine>,
    events: List<ScheduleWidgetEvent>,
    today: LocalDate,
    contentFilter: Int,
): List<ScheduleWidgetEventLine> = remaining + events.asSequence()
    .filter { it.weekCompleted && it.localDate == today && it.actualWork?.unscheduled != true }
    .filter { matchesWidgetContentFilter(contentFilter, it.kind) }
    .distinctBy { it.id }
    .map { event ->
        val slot = event.intervals.firstOrNull()
        ScheduleWidgetEventLine(event, slot?.startMillis, slot?.endMillis, false)
    }.toList()

internal fun widgetSplitLabel(event: ScheduleWidgetEvent, nowMillis: Long): String? {
    if (event.intervals.none { it.endMillis <= nowMillis } ||
        event.intervals.none { it.startMillis > nowMillis } ||
        event.intervals.any { it.startMillis <= nowMillis && nowMillis < it.endMillis }
    ) return null
    return when (event.actualWork?.state) {
        "paused" -> "On break"
        "active" -> "Working"
        else -> "Roster gap"
    }
}

internal fun widgetSplitTimes(event: ScheduleWidgetEvent, zone: java.time.ZoneId, clock: DateTimeFormatter): String? {
    if (event.intervals.size < 2) return null
    return event.intervals.joinToString(" / ") { slot ->
        val start = java.time.Instant.ofEpochMilli(slot.startMillis).atZone(zone)
        val end = java.time.Instant.ofEpochMilli(slot.endMillis).atZone(zone)
        val days = end.toLocalDate().toEpochDay() - start.toLocalDate().toEpochDay()
        "${start.format(clock)}–${end.format(clock)}" + if (days > 0) " +$days" else ""
    }
}

/** A day off is useful Next Event content even though it has no timed interval. */
internal fun nextEventDayOffFallback(
    todayEvents: List<ScheduleWidgetEventLine>,
): ScheduleWidgetEventLine? = todayEvents.firstOrNull { it.event.isDayOff }

internal fun scheduleWidgetShowsSecondTodayEvent(
    widgetType: Int,
    layout: ScheduleWidgetLayout,
): Boolean = isTodayScheduleWidgetType(widgetType) &&
    scheduleWidgetTodayEventLimit(layout) >= 2

internal fun scheduleWidgetShowsThirdTodayEvent(
    widgetType: Int,
    layout: ScheduleWidgetLayout,
): Boolean = isTodayScheduleWidgetType(widgetType) &&
    scheduleWidgetTodayEventLimit(layout) >= 3

internal fun isTodayScheduleWidgetType(widgetType: Int): Boolean =
    widgetType == ScheduleWidgetConfigureActivity.TYPE_TODAY ||
        widgetType == ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY

/** Visible Today rows follow real launcher height; empty space is never filled. */
internal fun scheduleWidgetTodayEventLimit(layout: ScheduleWidgetLayout): Int = when (layout) {
    ScheduleWidgetLayout.COMPACT,
    ScheduleWidgetLayout.SHORT_WIDE,
    ScheduleWidgetLayout.TALL_NARROW -> 1
    ScheduleWidgetLayout.EXPANDED -> 2
    ScheduleWidgetLayout.TALL_EXPANDED -> 3
}

internal data class TodayWidgetAgenda(
    val heading: String,
    val rows: List<ScheduleWidgetEventLine>,
    val overflow: Int,
)

// A day snapshot can include elapsed events and omit overnight or unscheduled
// work. Count the filtered, deduplicated rows before applying the size limit.
internal fun todayWidgetAgenda(
    remaining: List<ScheduleWidgetEventLine>,
    layout: ScheduleWidgetLayout,
): TodayWidgetAgenda {
    val rows = remaining.take(scheduleWidgetTodayEventLimit(layout))
    val open = remaining.count { it.separateSession }
    val other = remaining.size - open
    val heading = if (open == 0) {
        todayWidgetEventCountLabel(remaining.size)
    } else {
        val sessions = if (open == 1) "1 open session" else "$open open sessions"
        val noun = if (remaining.any { !it.separateSession && it.event.actualWork?.unscheduled == true }) "item" else "event"
        when (other) {
            0 -> sessions
            1 -> "1 $noun + $sessions"
            else -> "$other ${noun}s + $sessions"
        }
    }
    return TodayWidgetAgenda(
        heading,
        rows,
        todayWidgetOverflowCount(remaining.size, rows.size),
    )
}

internal fun todayWidgetOverflowCount(totalCount: Int, visibleCount: Int): Int =
    (totalCount - visibleCount).coerceAtLeast(0)

internal data class ScheduleWidgetTextScale(
    val dateSp: Float,
    val countSp: Float,
    val categorySp: Float,
    val headingSp: Float,
    val detailSp: Float,
    val headingMaxLines: Int,
    val detailMaxLines: Int,
) {
    companion object {
        val COMPACT = ScheduleWidgetTextScale(12f, 11f, 11f, 14f, 10f, 1, 1)
        val SHORT_WIDE = ScheduleWidgetTextScale(12f, 12f, 11f, 16f, 13f, 1, 1)
        // A tall 2x2 tile has spare vertical room; keep its typography compact
        // so empty copy and event details do not dominate the launcher tile.
        val TALL_NARROW = ScheduleWidgetTextScale(12f, 11f, 10f, 16f, 12f, 2, 1)
        val EXPANDED = ScheduleWidgetTextScale(14f, 14f, 12f, 20f, 16f, 2, 2)
    }
}

/** Localized empty-state copy sized for the provider's selected content and bounds. */
internal fun scheduleWidgetEmptyResources(contentFilter: Int, compact: Boolean): Pair<Int, Int> {
    val title = when (contentFilter) {
        ScheduleWidgetConfigureActivity.CONTENT_WORK ->
            if (compact) R.string.schedule_widget_empty_work_compact else R.string.schedule_widget_empty_work
        ScheduleWidgetConfigureActivity.CONTENT_STUDY ->
            if (compact) R.string.schedule_widget_empty_study_compact else R.string.schedule_widget_empty_study
        ScheduleWidgetConfigureActivity.CONTENT_CLASSES ->
            if (compact) R.string.schedule_widget_empty_classes_compact else R.string.schedule_widget_empty_classes
        ScheduleWidgetConfigureActivity.CONTENT_DEADLINES ->
            if (compact) R.string.schedule_widget_empty_deadlines_compact else R.string.schedule_widget_empty_deadlines
        ScheduleWidgetConfigureActivity.CONTENT_PLANS ->
            if (compact) R.string.schedule_widget_empty_plans_compact else R.string.schedule_widget_empty_plans
        else -> if (compact) R.string.schedule_widget_empty_compact else R.string.schedule_widget_no_events
    }
    val detail = when {
        compact && contentFilter != ScheduleWidgetConfigureActivity.CONTENT_ALL ->
            R.string.schedule_widget_empty_hint_compact
        compact -> R.string.schedule_widget_no_upcoming_compact
        contentFilter == ScheduleWidgetConfigureActivity.CONTENT_WORK ->
            R.string.schedule_widget_empty_hint_work
        contentFilter == ScheduleWidgetConfigureActivity.CONTENT_STUDY ->
            R.string.schedule_widget_empty_hint_study
        contentFilter == ScheduleWidgetConfigureActivity.CONTENT_CLASSES ->
            R.string.schedule_widget_empty_hint_classes
        contentFilter == ScheduleWidgetConfigureActivity.CONTENT_DEADLINES ->
            R.string.schedule_widget_empty_hint_deadlines
        contentFilter == ScheduleWidgetConfigureActivity.CONTENT_PLANS ->
            R.string.schedule_widget_empty_hint_plans
        else -> R.string.schedule_widget_empty_hint_all
    }
    return title to detail
}

/** Avoids an add prompt when today's entries exist but none are upcoming. */
internal fun scheduleWidgetEmptyHintResource(
    contentFilter: Int,
    compact: Boolean,
    hasTodayItems: Boolean,
): Int = when {
    hasTodayItems && compact -> R.string.schedule_widget_no_upcoming_today_compact
    hasTodayItems -> R.string.schedule_widget_no_upcoming_today
    else -> scheduleWidgetEmptyResources(contentFilter, compact).second
}

/** Classifies actual launcher-provided dp bounds, not a guessed cell count. */
// A taller two-column Today tile has room for more rows even when its
// width stays fixed. Budget extra height for wrapping and enlarged text.
internal fun scheduleWidgetLayoutForType(
    widgetType: Int,
    widthDp: Float,
    heightDp: Float,
    fontScale: Float,
): ScheduleWidgetLayout {
    val layout = scheduleWidgetLayout(widthDp, heightDp)
    if (layout != ScheduleWidgetLayout.TALL_NARROW || !isTodayScheduleWidgetType(widgetType)) {
        return layout
    }
    val scale = fontScale.coerceAtLeast(1f)
    // Padding and gaps stay fixed when the system enlarges the text.
    if (widthDp < 140f + 48f * (scale - 1f)) return layout
    return when {
        heightDp >= 300f * scale -> ScheduleWidgetLayout.TALL_EXPANDED
        heightDp >= 250f + 160f * (scale - 1f) -> ScheduleWidgetLayout.EXPANDED
        else -> layout
    }
}

internal fun scheduleWidgetLayout(widthDp: Float, heightDp: Float): ScheduleWidgetLayout =
    when {
        // Some launchers give a 2x2 widget a narrow width. Only collapse its
        // content when the measured height is short too.
        widthDp < 200f && heightDp < 145f -> ScheduleWidgetLayout.COMPACT
        heightDp < 145f -> ScheduleWidgetLayout.SHORT_WIDE
        // A portrait 2x2 tile has enough height for useful event detail but
        // not enough width for expanded typography without wrapping/cropping.
        widthDp < 220f -> ScheduleWidgetLayout.TALL_NARROW
        // Expand row count only when the launcher provides both the vertical
        // room and enough width for three compact event rows.
        heightDp >= 200f -> ScheduleWidgetLayout.TALL_EXPANDED
        else -> ScheduleWidgetLayout.EXPANDED
    }

internal fun scheduleWidgetTextScale(layout: ScheduleWidgetLayout): ScheduleWidgetTextScale =
    when (layout) {
        ScheduleWidgetLayout.COMPACT -> ScheduleWidgetTextScale.COMPACT
        ScheduleWidgetLayout.SHORT_WIDE -> ScheduleWidgetTextScale.SHORT_WIDE
        ScheduleWidgetLayout.TALL_NARROW -> ScheduleWidgetTextScale.TALL_NARROW
        ScheduleWidgetLayout.EXPANDED -> ScheduleWidgetTextScale.EXPANDED
        ScheduleWidgetLayout.TALL_EXPANDED -> ScheduleWidgetTextScale.EXPANDED
    }

/** Keeps Today readable when launchers resize its wider, denser schedule view. */
internal fun scheduleWidgetTextScaleForType(
    widgetType: Int,
    layout: ScheduleWidgetLayout,
): ScheduleWidgetTextScale {
    if (!isTodayScheduleWidgetType(widgetType)) {
        return scheduleWidgetTextScale(layout)
    }
    return when (layout) {
        ScheduleWidgetLayout.COMPACT ->
            ScheduleWidgetTextScale(12f, 11f, 10f, 14f, 11f, 1, 1)
        ScheduleWidgetLayout.SHORT_WIDE ->
            ScheduleWidgetTextScale(12f, 12f, 10f, 16f, 12f, 1, 1)
        ScheduleWidgetLayout.TALL_NARROW ->
            ScheduleWidgetTextScale(12f, 12f, 10f, 16f, 12f, 2, 2)
        ScheduleWidgetLayout.EXPANDED ->
            ScheduleWidgetTextScale(12f, 12f, 10f, 16f, 12f, 2, 2)
        ScheduleWidgetLayout.TALL_EXPANDED ->
            ScheduleWidgetTextScale(12f, 12f, 9f, 14f, 10f, 1, 1)
    }
}

// A single entry can use the full surface even when the host fits three rows.
internal fun singleWidgetTextScale(
    widthDp: Float,
    heightDp: Float,
    fontScale: Float,
    dayOff: Boolean,
    showCountdown: Boolean = true,
): ScheduleWidgetTextScale {
    val scale = fontScale.coerceAtLeast(1f)
    val width = widthDp / scale
    val height = (heightDp - 24f) / scale
    if (dayOff) {
        val title = minOf(width / 6f, height / 3f).coerceIn(16f, 30f)
        return ScheduleWidgetTextScale((title * .55f).coerceIn(12f, 16f), 12f, 10f, title, 12f,
            if (height >= 100f) 2 else 1, 1)
    }
    // A single agenda item has no countdown. Use the spare row for the
    // event and time, keeping space for a second title line.
    if (width >= 216f && height >= 150f && height < 200f) {
        return if (showCountdown) ScheduleWidgetTextScale(15f, 14f, 12f, 22f, 17f, 2, 1)
        else ScheduleWidgetTextScale(16f, 14f, 13f, 25f, 18f, 2, 1)
    }
    return when {
        height >= 200f && width >= 155f -> ScheduleWidgetTextScale(15f, 14f, 12f, 23f, 16f, 2, 2)
        height >= 160f && width >= 145f -> ScheduleWidgetTextScale(14f, 13f, 11f, 20f, 15f, 2, 2)
        height >= 126f -> ScheduleWidgetTextScale(12f, 11f, 10f, 17f, 13f, 2, 1)
        else -> ScheduleWidgetTextScale.COMPACT
    }
}

internal fun scheduleWidgetHeadingMaxLines(
    @Suppress("UNUSED_PARAMETER")
    widgetType: Int,
    @Suppress("UNUSED_PARAMETER")
    layout: ScheduleWidgetLayout,
    defaultMaxLines: Int,
): Int = defaultMaxLines.coerceAtLeast(1) // Let tall 2 × 2 tiles use their second line.

internal fun scheduleWidgetContentAlignment(
    widgetType: Int,
    hasContent: Boolean = true,
    layout: ScheduleWidgetLayout = ScheduleWidgetLayout.EXPANDED,
): ScheduleWidgetContentAlignment =
    when {
        widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT &&
            layout != ScheduleWidgetLayout.COMPACT && layout != ScheduleWidgetLayout.SHORT_WIDE ->
            ScheduleWidgetContentAlignment.CENTER_VERTICAL
        !hasContent && widgetType == ScheduleWidgetConfigureActivity.TYPE_TODAY ->
            ScheduleWidgetContentAlignment.CENTER_VERTICAL
        !hasContent && widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT ->
            ScheduleWidgetContentAlignment.CENTER_VERTICAL
        else -> ScheduleWidgetContentAlignment.TOP
    }

internal fun monthWidgetTextPalette(
    appearance: Int,
    systemDark: Boolean,
    savedTheme: String,
): WidgetTextPalette = when (appearance) {
    ScheduleWidgetConfigureActivity.APPEARANCE_LIGHT ->
        WidgetTextPalette(0xFF0F172A.toInt(), 0xFF475569.toInt())
    ScheduleWidgetConfigureActivity.APPEARANCE_DARK ->
        WidgetTextPalette(0xFFF8FAFF.toInt(), 0xFFB8C6DE.toInt())
    ScheduleWidgetConfigureActivity.APPEARANCE_GLASS -> if (systemDark) {
        WidgetTextPalette(0xFFFFFFFF.toInt(), 0xFFE2E8F0.toInt())
    } else {
        WidgetTextPalette(0xFF0F172A.toInt(), 0xFF334155.toInt())
    }
    ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT -> {
        val darkBackground = when (savedTheme) {
            "dark" -> true
            "light" -> false
            else -> systemDark
        }
        if (darkBackground) {
            WidgetTextPalette(0xFFFFFFFF.toInt(), 0xFFE2E8F0.toInt())
        } else {
            WidgetTextPalette(0xFF0F172A.toInt(), 0xFF334155.toInt())
        }
    }
    else -> WidgetTextPalette(
        monthWidgetSystemTextColor(systemDark),
        monthWidgetSystemTextColor(systemDark, secondary = true),
    )
}

/** System appearance uses these values for both initial render and RemoteViews night re-application. */
internal fun monthWidgetSystemTextColor(systemDark: Boolean, secondary: Boolean = false): Int = when {
    systemDark && secondary -> 0xFFB8C6DE.toInt()
    systemDark -> 0xFFF8FAFF.toInt()
    secondary -> 0xFF475569.toInt()
    else -> 0xFF0F172A.toInt()
}

internal fun workSummaryEmptyValueTextSizeSp(layout: ScheduleWidgetLayout): Float =
    when (layout) {
        ScheduleWidgetLayout.COMPACT, ScheduleWidgetLayout.SHORT_WIDE -> 22f
        ScheduleWidgetLayout.TALL_NARROW -> 28f
        ScheduleWidgetLayout.EXPANDED, ScheduleWidgetLayout.TALL_EXPANDED -> 30f
    }

internal fun scheduleWidgetUsesCompactEmptyCopy(
    widthDp: Float,
    layout: ScheduleWidgetLayout,
): Boolean = layout == ScheduleWidgetLayout.COMPACT || widthDp < 200f

internal fun weekWidgetSummary(counts: IntArray, compact: Boolean): String {
    require(counts.size == 7)
    val labels = listOf("M", "Tu", "W", "Th", "F", "Sa", "Su")
    return labels.indices.joinToString(if (compact) " " else "     ") { index ->
        if (compact) "${labels[index]}${counts[index]}" else "${labels[index]} ${counts[index]}"
    }
}

internal fun todayWidgetEventCountLabel(count: Int): String {
    val safeCount = count.coerceAtLeast(0)
    val noun = if (safeCount == 1) "schedule item" else "schedule items"
    return "Today · $safeCount $noun"
}

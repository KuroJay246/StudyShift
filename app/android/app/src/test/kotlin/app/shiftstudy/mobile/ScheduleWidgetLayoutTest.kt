package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.LocalTime

class ScheduleWidgetLayoutTest {
    @Test
    fun splitGapDistinguishesBreakWorkAndPlanAndIncludesBothIntervals() {
        val day = LocalDate.parse("2034-03-23")
        val zone = java.time.ZoneId.of("UTC")
        val start = day.atStartOfDay(zone).toInstant().toEpochMilli()
        fun at(hour: Int) = start + hour * 3_600_000L
        val shift = ScheduleWidgetEvent(
            "split", "work", "Synthetic", day, false,
            listOf(ScheduleWidgetInterval(at(6), at(9)), ScheduleWidgetInterval(at(12), at(16))),
        )
        assertEquals("06:00–09:00 / 12:00–16:00", widgetSplitTimes(shift, zone, widgetTimeFormatter(true)))
        assertEquals("Roster gap", widgetSplitLabel(shift, at(9)))
        assertEquals("On break", widgetSplitLabel(shift.copy(actualWork = WidgetActualWork(180, "paused", false)), at(10)))
        assertEquals("Working", widgetSplitLabel(shift.copy(actualWork = WidgetActualWork(240, "active", false)), at(10)))
        assertEquals(null, widgetSplitLabel(shift, at(12)))
        assertEquals(null, widgetSplitLabel(shift, at(16)))
        val render = WidgetRenderTime(java.time.Instant.ofEpochMilli(at(23)), 100L, zone)
        assertEquals(7_200_100L, render.endCountdownBase(at(25)))
        assertEquals(null, render.endCountdownBase(at(23) + 60_000L))
    }

    @Test
    fun completedRowsFollowUntimedPlansAndRosteredDaysOffWithoutDuplication() {
        val day = LocalDate.parse("2034-03-23")
        val off = ScheduleWidgetEvent("off", "work", "Rest", day, true, emptyList())
        val plan = ScheduleWidgetEvent("plan", "personal", "Plan", day, false, emptyList(), isUntimed = true)
        val done = ScheduleWidgetEvent("done", "work", "Shift", day, false, emptyList(), isCompleted = true)
        val events = listOf(done, off, plan, done)
        val all = ScheduleWidgetConfigureActivity.CONTENT_ALL
        val rows = withCompletedToday(todayWidgetEvents(events, day, 0, 0, 1000, all), events, day, all)
        assertEquals(listOf("off", "plan", "done"), rows.map { it.event.id })
        assertTrue(rows.last().event.weekCompleted)
        assertEquals(WorkWidgetHours("Scheduled · 8h", "Recorded · 7h", "Est. overtime · 30m", "Est. total · Unknown"),
            workWidgetHourLabels(480, 420, 30, -1))
        val untracked = workWidgetHourLabels(scheduled = 480, recorded = 0, overtime = 0, estimated = 480)
        assertEquals("Recorded · 0m", untracked.recorded)
        assertEquals("Est. total · 8h", untracked.estimated)
    }

    @Test
    fun widgetTapsPreserveOccurrenceAndNeverRetargetAnOlderRow() {
        val first = widgetTapDestination("work", "team/id-1" to "2030-12-31", false)
        val next = widgetTapDestination("work", "team/id-1" to "2031-01-07", false)
        assertEquals("event/work/2030-12-31/team/id-1", first)
        assertTrue(widgetTapIdentity(first) != widgetTapIdentity(next))
        assertTrue(!widgetTapIdentity(first).contains("id-1"))
        assertEquals("work", widgetTapDestination("work", "id-1" to "2030-02-30", false))
        assertEquals("plans", widgetTapDestination("plans", null, false))
        assertEquals("work", widgetTapDestination("work", "id-1" to "2030-12-31", true))
    }

    @Test
    fun todayKeepsTrackedWorkOutsideRosterWindows() {
        val day = LocalDate.parse("2026-11-14")
        val shift = ScheduleWidgetEvent(
            id = "tracked", kind = "work", title = "Shift", localDate = day,
            isDayOff = false,
            intervals = listOf(ScheduleWidgetInterval(10, 20), ScheduleWidgetInterval(30, 40)),
        )
        val next = shift.copy(id = "next", intervals = listOf(ScheduleWidgetInterval(25, 50)))

        fun visible(event: ScheduleWidgetEvent, now: Long, today: LocalDate = day) =
            todayWidgetEvents(
                listOf(next, event, event), today, now,
                dayStartMillis = if (today == day) 0 else 60,
                dayEndMillis = if (today == day) 60 else 120,
                contentFilter = ScheduleWidgetConfigureActivity.CONTENT_WORK,
            )

        for (state in listOf("active", "paused")) {
            val tracked = shift.copy(actualWork = WidgetActualWork(5, state, false))
            for (now in listOf(41L, 40L, 20L, 5L)) {
                val rows = visible(tracked, now)
                assertEquals("state=$state at $now", listOf("tracked", "next"), rows.map { it.event.id })
                assertEquals(null, rows.first().startMillis)
                assertEquals(null, rows.first().endMillis)
                assertEquals(state, rows.first().event.actualWork?.state)
            }
            assertEquals(tracked, visible(tracked, 61, day.plusDays(1)).single().event)
        }

        for (finished in listOf(shift, shift.copy(actualWork = WidgetActualWork(10, "completed", false)))) {
            assertEquals(listOf(next), visible(finished, 41).map { it.event })
        }
        assertEquals(30L, visible(shift, 21).last().startMillis)
    }

    @Test
    fun galaxyThreeByTwoSingleEventAndScaledPreview() {
        val size = ScheduleWidgetPreviewBounds(245.33f, 179.55f)
        val preview = scheduleWidgetConfigurationPreviewBounds(size, 245.33f, 179.55f, 360f, .8f)
        assertEquals(.8f, preview.scale, .001f)
        assertEquals(size, preview.allocation)
        assertEquals(1f, scheduleWidgetConfigurationPreviewBounds(size, 245f, 179f, 360f, 0f).scale, .001f)
        val next = singleWidgetTextScale(245f, 179f, 1f, false)
        val today = singleWidgetTextScale(245f, 179f, 1f, false, showCountdown = false)
        assertTrue(next.headingSp >= 22f && today.headingSp > next.headingSp)
        assertTrue(next.detailSp >= 17f && today.detailSp >= next.detailSp)
        assertEquals(2, next.headingMaxLines)
        assertEquals(1, today.detailMaxLines)
        assertTrue(singleWidgetTextScale(245f, 179f, 1.5f, false).headingSp < next.headingSp)
    }

    @Test
    fun singleEntryUsesAvailableHeightAndRespectsLargeFonts() {
        val narrow = singleWidgetTextScale(172f, 224f, 1f, false)
        val large = singleWidgetTextScale(172f, 224f, 1.5f, false)
        assertTrue(narrow.headingSp > large.headingSp)
        assertTrue(large.headingSp * 1.5f > narrow.headingSp)
        assertEquals(2, narrow.detailMaxLines)
        assertTrue(singleWidgetTextScale(172f, 224f, 1f, true).headingSp > narrow.headingSp)
        assertEquals(1, singleWidgetTextScale(140f, 105f, 1.5f, true).headingMaxLines)
    }

    @Test
    fun nextEventUsesCalendarDatesAndAvoidsZeroMinuteCountdown() {
        val zone = java.time.ZoneId.of("America/Barbados")
        val now = LocalDate.of(2026, 12, 14).atTime(12, 15).atZone(zone)
        fun label(at: java.time.ZonedDateTime) =
            nextEventTiming(
                now.toInstant().toEpochMilli(), at.toInstant().toEpochMilli(),
                zone, widgetTimeFormatter(true),
            ) { true }
        assertEquals("Scheduled", label(now))
        assertEquals("Starts 12:15", label(now.plusSeconds(45)))
        assertEquals("Starts 12:30", label(now.plusMinutes(15)))
        assertEquals("Starts 13:15", label(now.plusHours(1)))
        assertEquals("Starts 14:30", label(now.plusMinutes(135)))
        assertEquals("Starts 22:15", label(now.plusHours(10)))
        assertEquals("Tomorrow", label(now.plusHours(12)))
        assertEquals("In 2 days", label(now.plusHours(44).plusMinutes(45)))
    }

    @Test
    fun deferredRefreshKeepsScheduledStartAndNarrowWidgetsAvoidClipping() {
        val zone = java.time.ZoneId.of("America/Barbados")
        val noon = LocalDate.of(2026, 12, 22).atTime(12, 0).atZone(zone)
        val start = noon.plusHours(4).toInstant().toEpochMilli()
        fun at(minute: Long, fits: Boolean = true) = nextEventTiming(
            noon.plusMinutes(minute).toInstant().toEpochMilli(), start,
            zone, widgetTimeFormatter(true),
        ) { fits }
        assertEquals("Starts 16:00", at(17))
        assertEquals("Starts 16:00", at(51))
        assertEquals("Today", at(51, fits = false))
        assertEquals("Scheduled", at(241))
    }

    @Test
    fun rosterWindowDoesNotStartOrResumeWork() {
        val session = WidgetActualWork(2, "paused", false)
        assertEquals("Scheduled now", widgetOngoingLabel("work", null))
        assertEquals("Paused", widgetOngoingLabel("work", session))
        assertEquals("Working", widgetOngoingLabel("work", session.copy(state = "active")))
        assertEquals("Finished", widgetOngoingLabel("work", session.copy(state = "completed")))
        assertEquals("In progress", widgetOngoingLabel("classSession", null))
    }

    @Test
    fun widgetTimeLabelsFollowAndroidHourFormat() {
        val afternoon = LocalTime.of(14, 30)
        assertEquals("14:30", afternoon.format(widgetTimeFormatter(true)))
        assertEquals("2:30 PM", afternoon.format(widgetTimeFormatter(false)))
    }

    @Test
    fun configurationPreviewUsesActualLauncherBoundsWhenAvailable() {
        val bounds = scheduleWidgetPreviewBounds(
            actualWidthDp = 168f,
            actualHeightDp = 194f,
            fallbackWidthDp = 352f,
            fallbackHeightDp = 100f,
        )

        assertEquals(168f, bounds.widthDp)
        assertEquals(194f, bounds.heightDp)
        val layout = scheduleWidgetLayout(bounds.widthDp, bounds.heightDp)
        assertEquals(ScheduleWidgetLayout.TALL_NARROW, layout)
        assertTrue(scheduleWidgetUsesCompactEmptyCopy(bounds.widthDp, layout))
        assertEquals(
            R.string.schedule_widget_empty_work_compact,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_WORK,
                scheduleWidgetUsesCompactEmptyCopy(bounds.widthDp, layout),
            ).first,
        )
    }

    @Test
    fun configurationPreviewUsesProviderBoundsWhenLauncherBoundsAreMissing() {
        val bounds = scheduleWidgetPreviewBounds(
            actualWidthDp = 0f,
            actualHeightDp = 0f,
            fallbackWidthDp = 110f,
            fallbackHeightDp = 110f,
        )

        assertEquals(110f, bounds.widthDp)
        assertEquals(110f, bounds.heightDp)
        assertEquals(ScheduleWidgetLayout.COMPACT, scheduleWidgetLayout(bounds.widthDp, bounds.heightDp))
    }

    @Test
    fun selectedSchedulePreviewPreservesTheLauncherLayoutShape() {
        val nextEvent = widgetConfigurationPreviewBounds(
            ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
            maxWidthDp = 320f,
        )
        val today = widgetConfigurationPreviewBounds(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            maxWidthDp = 320f,
        )

        assertEquals(160f, nextEvent.widthDp, 0.01f)
        assertEquals(160f, nextEvent.heightDp, 0.01f)
        assertEquals(320f, today.widthDp, 0.01f)
        assertEquals(160f, today.heightDp, 0.01f)
        assertEquals(2f, today.widthDp / today.heightDp, 0.01f)
    }

    @Test
    fun newScheduleWidgetUsesLauncherSizeBeforeFirstSave() {
        val recommended = widgetConfigurationPreviewBounds(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            maxWidthDp = 320f,
        )
        val bounds = scheduleWidgetConfigurationPreviewBounds(
            recommendedBounds = recommended,
            actualWidthDp = 160f,
            actualHeightDp = 110f,
            maxPreviewWidthDp = 320f,
        )

        assertEquals(160f, bounds.widthDp, 0.01f)
        assertEquals(110f, bounds.heightDp, 0.01f)
    }

    @Test
    fun reconfiguredScheduleWidgetUsesItsActualLauncherSize() {
        val recommended = widgetConfigurationPreviewBounds(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            maxWidthDp = 320f,
        )
        val bounds = scheduleWidgetConfigurationPreviewBounds(
            recommendedBounds = recommended,
            actualWidthDp = 168f,
            actualHeightDp = 194f,
            maxPreviewWidthDp = 320f,
        )

        assertEquals(168f, bounds.widthDp, 0.01f)
        assertEquals(194f, bounds.heightDp, 0.01f)
    }

    @Test
    fun oversizedLauncherAllocationIsScaledWithoutChangingItsShape() {
        val bounds = scheduleWidgetConfigurationPreviewBounds(
            recommendedBounds = ScheduleWidgetPreviewBounds(320f, 160f),
            actualWidthDp = 400f,
            actualHeightDp = 200f,
            maxPreviewWidthDp = 320f,
        )

        assertEquals(320f, bounds.widthDp, 0.01f)
        assertEquals(160f, bounds.heightDp, 0.01f)
    }

    @Test
    fun previewUsesRealSizePairsEvenWhenLegacyOptionsAreMissing() {
        val portrait = ScheduleWidgetPreviewBounds(173.5f, 192f)
        val wide = ScheduleWidgetPreviewBounds(330f, 110f)
        val missing = ScheduleWidgetPreviewBounds(0f, 0f)
        val sizes = listOf(wide, missing, portrait)
        assertEquals(portrait, closestWidgetAllocation(missing, sizes, false))
        assertEquals(wide, closestWidgetAllocation(missing, sizes, true))
        assertEquals(portrait, closestWidgetAllocation(ScheduleWidgetPreviewBounds(174f, 193f), sizes, false))
        assertEquals(wide, closestWidgetAllocation(wide, emptyList(), false))
    }

    @Test
    fun legacyLauncherBoundsPairDimensionsByOrientation() {
        val portrait = widgetOrientationBounds(160, 300, 100, 190, landscape = false)
        val landscape = widgetOrientationBounds(160, 300, 100, 190, landscape = true)
        assertEquals(ScheduleWidgetPreviewBounds(160f, 190f), portrait)
        assertEquals(ScheduleWidgetPreviewBounds(300f, 100f), landscape)
        assertEquals(ScheduleWidgetLayout.TALL_NARROW, scheduleWidgetLayout(portrait.widthDp, portrait.heightDp))
        assertEquals(ScheduleWidgetPreviewBounds(160f, 100f), widgetOrientationBounds(160, 0, 100, 0, false))
    }

    @Test
    fun fittingPreviewDoesNotCollapseLauncherRows() {
        val preview = scheduleWidgetConfigurationPreviewBounds(
            ScheduleWidgetPreviewBounds(160f, 160f), 400f, 180f, 280f,
        )
        assertEquals(0.7f, preview.scale, 0.001f)
        assertEquals(126f, preview.heightDp, 0.01f)
        assertEquals(ScheduleWidgetLayout.EXPANDED,
            scheduleWidgetLayout(preview.allocation.widthDp, preview.allocation.heightDp))
    }

    @Test
    fun todayKeepsDateOnlyDeadlinesUntilMidnightWithoutInventingMissingTimes() {
        val today = LocalDate.parse("2027-03-08")
        val due = ScheduleWidgetEvent(
            id = "due", kind = "deadline", title = "Assignment", localDate = today,
            isDayOff = false, intervals = emptyList(),
        )
        val invalid = due.copy(id = "invalid", hasTimeIssues = true)
        val events = listOf(
            due, due, invalid, due.copy(id = "done", isCompleted = true),
            due.copy(id = "next", localDate = today.plusDays(1)),
        )
        val filter = ScheduleWidgetConfigureActivity.CONTENT_DEADLINES
        fun visible(date: LocalDate, content: Int) = todayWidgetEvents(
            events, date, 99, 0, 100, content,
        )
        val row = visible(today, filter).single()
        assertEquals(due, row.event)
        assertEquals(null, row.startMillis)
        assertEquals(null, row.endMillis)
        assertTrue(visible(today, ScheduleWidgetConfigureActivity.CONTENT_WORK).isEmpty())
        assertEquals("next", visible(today.plusDays(1), filter).single().event.id)
        assertEquals(null, nextAllDayDeadline(listOf(invalid), today))
        // A timed deadline wins same-day ties, but cannot hide a nearer due date.
        assertEquals(null, nextAllDayDeadline(events, today, beforeDate = today))
        assertEquals(due, nextAllDayDeadline(events, today, beforeDate = today.plusDays(1)))
    }

    @Test
    fun nextWidgetDoesNotResurrectAnExpiredCachedIntervalOnRedraw() {
        val interval = ScheduleWidgetInterval(10, 20)
        fun fallback(now: Long, slot: ScheduleWidgetInterval = interval) =
            nextWidgetFallbackInterval(slot.startMillis, slot.endMillis, now)
        assertEquals(interval, fallback(9))
        assertEquals(interval, fallback(10))
        assertEquals(interval, fallback(19))
        assertEquals(null, fallback(20))
        assertEquals(null, fallback(21))
        assertEquals(null, fallback(9, ScheduleWidgetInterval(12, 11)))
        assertEquals(null, fallback(9, ScheduleWidgetInterval(0, 12)))
    }

    @Test
    fun deadlineWidgetIncludesTheNearestDateOnlyDeadline() {
        val today = LocalDate.parse("2026-11-15")
        val selected = nextAllDayDeadline(
            events = listOf(
                ScheduleWidgetEvent(
                    id = "later", kind = "deadline", title = "Later", localDate = today.plusDays(5),
                    isDayOff = false, intervals = emptyList(),
                ),
                ScheduleWidgetEvent(
                    id = "old", kind = "deadline", title = "Past", localDate = today.minusDays(1),
                    isDayOff = false, intervals = emptyList(),
                ),
                ScheduleWidgetEvent(
                    id = "class", kind = "classSession", title = "Class", localDate = today.plusDays(1),
                    isDayOff = false, intervals = emptyList(),
                ),
                ScheduleWidgetEvent(
                    id = "nearest", kind = "deadline", title = "Nearest", localDate = today.plusDays(2),
                    isDayOff = false, intervals = emptyList(),
                ),
            ),
            today = today,
        )

        assertEquals("nearest", selected?.id)
    }

    @Test
    fun deadlineWidgetIncludesDateOnlyDeadlinesBeyondVisibleMonth() {
        val today = LocalDate.parse("2026-11-15")
        val withinProjection = ScheduleWidgetEvent(
            id = "near", kind = "deadline", title = "Near", localDate = today.plusDays(12),
            isDayOff = false, intervals = emptyList(),
        )
        val nextAllDayByFilter = ScheduleWidgetEvent(
            id = "long-range", kind = "deadline", title = "Long range",
            localDate = today.plusDays(45), isDayOff = false, intervals = emptyList(),
        )

        assertEquals(
            "near",
            nextAllDayDeadline(listOf(withinProjection), today, nextAllDayByFilter)?.id,
        )
        assertEquals(
            "long-range",
            nextAllDayDeadline(emptyList(), today, nextAllDayByFilter)?.id,
        )
    }

    @Test
    fun widgetAcceptsSnapshotSchemaEightForLongRangeDateOnlyDeadlines() {
        assertEquals(true, isSupportedWidgetSnapshotSchema(8))
        assertEquals(false, isSupportedWidgetSnapshotSchema(9))
    }

    @Test
    fun todayWidgetShowsNextTwoUniqueEventsAndKeepsSplitIntervalsTogether() {
        val today = LocalDate.parse("2026-11-14")
        val start = 100_000L
        val events = listOf(
            ScheduleWidgetEvent(
                id = "split-work", kind = "work", title = "Ramp shift", localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(start + 10_000, start + 20_000),
                    ScheduleWidgetInterval(start + 30_000, start + 40_000)),
            ),
            ScheduleWidgetEvent(
                id = "class", kind = "classSession", title = "Operations", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(start + 25_000, start + 28_000)),
            ),
            ScheduleWidgetEvent(
                id = "later", kind = "work", title = "Later shift", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(start + 50_000, start + 60_000)),
            ),
        )

        val selected = todayWidgetEvents(
            events = events,
            today = today,
            nowMillis = start,
            dayStartMillis = start - 1_000,
            dayEndMillis = start + 100_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
        )

        assertEquals(listOf("split-work", "class"), selected.map { it.event.id })
        assertEquals(start + 10_000, selected.first().startMillis)
    }

    @Test
    fun todayWidgetFiltersEventsAndKeepsAnOngoingOvernightShiftVisible() {
        val today = LocalDate.parse("2026-11-14")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "overnight", kind = "work", title = "Night shift", localDate = today.minusDays(1),
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(10_000, 30_000)),
            ),
            ScheduleWidgetEvent(
                id = "class", kind = "classSession", title = "Class", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(40_000, 50_000)),
            ),
            ScheduleWidgetEvent(
                id = "off", kind = "work", title = "Rest day", localDate = today,
                isDayOff = true, intervals = emptyList(),
            ),
        )

        val workOnly = todayWidgetEvents(
            events, today, 20_000, 0, 86_400, ScheduleWidgetConfigureActivity.CONTENT_WORK,
        )

        assertEquals(listOf("overnight", "off"), workOnly.map { it.event.id })
        assertEquals(true, workOnly.first().ongoing)
        assertEquals(null, workOnly.last().startMillis)
    }

    @Test
    fun earlyCompletedShiftDoesNotRemainInTodayOrNextEventWidgets() {
        val today = LocalDate.parse("2026-11-14")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "completed-shift", kind = "work", title = "Finished early",
                localDate = today, isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(10_000, 30_000)),
                isCompleted = true,
            ),
            ScheduleWidgetEvent(
                id = "next-class", kind = "classSession", title = "Next class",
                localDate = today, isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(20_000, 40_000)),
            ),
        )

        val todaySelection = todayWidgetEvents(
            events = events,
            today = today,
            nowMillis = 15_000,
            dayStartMillis = 0,
            dayEndMillis = 86_400_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
        )
        val nextSelection = weekWidgetSelection(
            events = events,
            today = today,
            nowMillis = 15_000,
            limit = 1,
        )

        assertEquals(listOf("next-class"), todaySelection.map { it.event.id })
        assertEquals("next-class", nextSelection.events.single().event.id)
    }

    @Test
    fun todayHeaderAndOverflowFollowRemainingRowsAcrossRefreshAndResize() {
        val day = LocalDate.parse("2026-12-14")
        val early = ScheduleWidgetEvent(
            "early", "work", "Early", day, false, listOf(ScheduleWidgetInterval(10, 30)),
        )
        val later = early.copy(id = "later", intervals = listOf(ScheduleWidgetInterval(50, 80)))
        fun refresh(now: Long, layout: ScheduleWidgetLayout) = todayWidgetAgenda(
            todayWidgetEvents(
                listOf(early, later, later), day, now, 0, 100,
                ScheduleWidgetConfigureActivity.CONTENT_WORK, limit = Int.MAX_VALUE,
            ),
            layout,
        )
        val compact = refresh(15, ScheduleWidgetLayout.COMPACT)
        assertEquals(1, compact.overflow)
        assertEquals(2, refresh(15, ScheduleWidgetLayout.EXPANDED).rows.size)
        val afterEnd = refresh(30, ScheduleWidgetLayout.COMPACT)
        assertEquals("later", afterEnd.rows.single().event.id)
        assertEquals(todayWidgetEventCountLabel(1), afterEnd.heading)
        assertEquals(0, afterEnd.overflow)
    }

    @Test
    fun todayCountIncludesOvernightAndUnscheduledWorkOutsideTheDaySnapshot() {
        val day = LocalDate.parse("2026-12-14")
        val night = ScheduleWidgetEvent(
            "night", "work", "Night", day.minusDays(1), false, listOf(ScheduleWidgetInterval(5, 30)),
        )
        val actual = night.copy(
            id = "extra", localDate = day, intervals = emptyList(),
            actualWork = WidgetActualWork(6, "active", true),
        )
        val remaining = todayWidgetEvents(
            listOf(night, actual), day, 15, 10, 100,
            ScheduleWidgetConfigureActivity.CONTENT_WORK, limit = Int.MAX_VALUE,
        )
        val agenda = todayWidgetAgenda(remaining, ScheduleWidgetLayout.COMPACT)
        assertEquals(todayWidgetEventCountLabel(2), agenda.heading)
        assertEquals(1, agenda.overflow)
    }

    @Test
    fun earlierLinkedSessionOnlySeparatesAfterTheLastRosterBlockEnds() {
        val day = LocalDate.parse("2034-05-02")
        val planned = ScheduleWidgetEvent(
            "same-series", "work", "Dispatch", day, false, listOf(ScheduleWidgetInterval(70, 95)),
        )
        val previous = planned.copy(
            localDate = day.minusDays(1),
            intervals = listOf(ScheduleWidgetInterval(5, 25), ScheduleWidgetInterval(40, 50)),
            actualWork = WidgetActualWork(12, "active", false),
        )
        fun agenda(now: Long, prior: ScheduleWidgetEvent = previous) = todayWidgetAgenda(
            todayWidgetEvents(
                listOf(prior, planned, prior), day, now, 10, 100,
                ScheduleWidgetConfigureActivity.CONTENT_WORK, limit = Int.MAX_VALUE,
            ),
            ScheduleWidgetLayout.EXPANDED,
        )
        for (now in listOf(15L, 30L, 40L)) {
            val current = agenda(now)
            assertEquals(todayWidgetEventCountLabel(2), current.heading)
            assertEquals(false, current.rows.first().separateSession)
        }
        for (state in listOf("active", "paused")) {
            val prior = previous.copy(actualWork = WidgetActualWork(12, state, false))
            val result = agenda(50, prior)
            assertEquals("1 event + 1 open session", result.heading)
            assertEquals(listOf(prior, planned), result.rows.map { it.event })
            val carry = result.rows.first()
            assertEquals("Dispatch", widgetTodayLineTitle(carry))
            assertTrue(widgetTodayLineCategory(carry, "Work").startsWith("Work · "))
            assertEquals(null, carry.endMillis)
        }
    }

    @Test
    fun dormantStandalonePauseDoesNotOccupyTodaysWidget() {
        val today = LocalDate.parse("2035-01-01")
        val old = widgetStandaloneEvent(
            0, WidgetActualWork(0, "paused", true), today, today.minusDays(17).toString(),
        )
        val shift = ScheduleWidgetEvent(
            "current", "work", "Morning", today, false, listOf(ScheduleWidgetInterval(40, 90)),
        )
        fun lines(vararg events: ScheduleWidgetEvent) = todayWidgetEvents(
            events.toList(), today, 20, 10, 100, ScheduleWidgetConfigureActivity.CONTENT_WORK, limit = 1,
        ).map { it.event }
        assertTrue(lines(old).isEmpty())
        assertEquals(listOf(shift), lines(old, shift))
        for (preserved in listOf(
            old.copy(localDate = today.minusDays(1)),
            old.copy(actualWork = WidgetActualWork(1, "paused", true)),
            old.copy(actualWork = WidgetActualWork(0, "active", true)),
            old.copy(hasKnownDate = false),
        )) {
            assertEquals(listOf(preserved), lines(preserved))
        }
    }

    @Test
    fun earlierPausedSessionRemainsVisibleWithoutBecomingTodaysSecondEvent() {
        val today = LocalDate.parse("2033-02-10")
        val planned = ScheduleWidgetEvent(
            "planned", "work", "Dispatch", today, false, listOf(ScheduleWidgetInterval(40, 90)),
        )
        val previous = ScheduleWidgetEvent(
            "session", "work", widgetUnscheduledWorkTitle(), today.minusDays(1), false, emptyList(),
            actualWork = WidgetActualWork(0, "paused", true),
        )
        val events = listOf(previous, planned)
        val lines = todayWidgetEvents(events, today, 20, 10, 100, ScheduleWidgetConfigureActivity.CONTENT_ALL)
        val agenda = todayWidgetAgenda(lines, ScheduleWidgetLayout.EXPANDED)
        assertEquals("1 event + 1 open session", agenda.heading)
        assertEquals(listOf(previous, planned), agenda.rows.map { it.event })
        assertEquals(0, agenda.rows.first().event.actualWork?.actualMinutes)
        assertEquals("1 event", weekWidgetTodayCount(weekWidgetDays(
            events, today, 20, ScheduleWidgetConfigureActivity.CONTENT_ALL,
        ), today))
    }

    @Test
    fun standaloneDatesStayIndependentAcrossMidnightAndLegacyPayloads() {
        val day = LocalDate.parse("2033-02-10")
        val paused = WidgetActualWork(0, "paused", true)
        fun line(rawDate: String?, today: LocalDate): ScheduleWidgetEventLine {
            val event = widgetStandaloneEvent(0, paused, today, rawDate)
            return todayWidgetEvents(
                listOf(event), today, 20, 10, 100, ScheduleWidgetConfigureActivity.CONTENT_ALL,
            ).single()
        }
        val original = line(day.toString(), day)
        assertEquals(false, original.separateSession)
        assertEquals("Unscheduled work", widgetTodayLineTitle(original))
        assertEquals("Paused · 0m tracked", widgetActualWorkDetail(paused))
        val carried = line(day.toString(), day.plusDays(1))
        assertEquals(true, carried.separateSession)
        assertEquals("Unscheduled work", widgetTodayLineCategory(carried, "Work"))
        assertEquals(day, carried.event.localDate)
        assertTrue(widgetTodayLineTitle(carried).contains("2033"))
        for (date in listOf(null, "invalid", day.plusDays(1).toString())) {
            val unknown = line(date, day)
            assertEquals("Open work session", widgetTodayLineTitle(unknown))
            assertEquals("1 open session", todayWidgetAgenda(listOf(unknown), ScheduleWidgetLayout.COMPACT).heading)
        }
    }

    @Test
    fun todayCompletionIncludesDatedStandaloneHistoryWithoutIdCollisions() {
        val today = LocalDate.parse("2034-03-13")
        val session = ScheduleWidgetEvent(
            "shared", "work", widgetUnscheduledWorkTitle(), today, false, emptyList(),
            isCompleted = true, actualWork = WidgetActualWork(60, "completed", unscheduled = true),
        )
        val shift = session.copy(title = "Shift", actualWork = null)
        val history = listOf(
            session, session,
            session.copy(id = "past", localDate = today.minusDays(1)),
            session.copy(id = "unknown", hasKnownDate = false),
            session.copy(id = "paused", isCompleted = false, actualWork = WidgetActualWork(0, "paused", true)),
            shift.copy(id = "history-only"),
        )
        val all = ScheduleWidgetConfigureActivity.CONTENT_ALL
        assertEquals(1, completedTodayCount(emptyList(), today, all, history))
        assertEquals(2, completedTodayCount(listOf(shift, shift), today, all, history))
        assertEquals(0, completedTodayCount(emptyList(), today, ScheduleWidgetConfigureActivity.CONTENT_STUDY, history))
        assertEquals(0, completedTodayCount(emptyList(), today.plusDays(1), all, history))
    }

    @Test
    fun completedTrackedShiftIsNotIncludedInTodayWidgetCount() {
        val today = LocalDate.parse("2026-12-14")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "completed-shift",
                kind = "work",
                title = "Finished early",
                localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(10_000, 30_000)),
                actualWork = WidgetActualWork(
                    actualMinutes = 61,
                    state = "completed",
                    unscheduled = false,
                ),
            ),
            ScheduleWidgetEvent(
                id = "active-class",
                kind = "classSession",
                title = "Later class",
                localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(40_000, 50_000)),
                actualWork = WidgetActualWork(
                    actualMinutes = 0,
                    state = "active",
                    unscheduled = false,
                ),
            ),
        )

        val all = ScheduleWidgetConfigureActivity.CONTENT_ALL
        assertEquals(1, completedTodayCount(events + events, today, all))
        assertEquals(0, completedTodayCount(events, today.plusDays(1), all))
        assertEquals(0, completedTodayCount(events, today, ScheduleWidgetConfigureActivity.CONTENT_CLASSES))
        assertEquals(
            1,
            todayWidgetEventCount(
                events = events,
                today = today,
                contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
            ),
        )
        assertEquals(
            0,
            todayWidgetEventCount(
                events = events.take(1),
                today = today,
                contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
            ),
        )
    }

    @Test
    fun dedicatedTodayFiltersUseTheSameClassAndDeadlineProjectionAsWidgetPreviews() {
        val today = LocalDate.parse("2026-11-14")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "day-off", kind = "work", title = "Day off", localDate = today,
                isDayOff = true, intervals = emptyList(),
            ),
            ScheduleWidgetEvent(
                id = "class", kind = "classSession", title = "Class", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(1_000, 2_000)),
            ),
            ScheduleWidgetEvent(
                id = "deadline", kind = "deadline", title = "Assignment", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(3_000, 4_000)),
            ),
        )

        val classes = todayWidgetEvents(
            events, today, 0, 0, 86_400, ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
        )
        val deadlines = todayWidgetEvents(
            events, today, 0, 0, 86_400, ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
        )

        assertEquals(listOf("class"), classes.map { it.event.id })
        assertEquals(listOf("deadline"), deadlines.map { it.event.id })
    }

    @Test
    fun nextEventFallbackShowsTodaysDayOffWhenNoTimedWorkIsUpcoming() {
        val today = LocalDate.parse("2026-12-14")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "day-off",
                kind = "work",
                title = "Day off",
                localDate = today,
                isDayOff = true,
                intervals = emptyList(),
            ),
        )

        val todayLines = todayWidgetEvents(
            events = events,
            today = today,
            nowMillis = 100,
            dayStartMillis = 0,
            dayEndMillis = 86_400_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_WORK,
        )

        assertEquals(
            "Day off",
            nextEventDayOffFallback(todayLines)?.event?.title,
        )
    }

    @Test
    fun secondTodayEntryIsShownOnlyInExpandedTodayWidget() {
        assertEquals(
            true,
            scheduleWidgetShowsSecondTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.EXPANDED,
            ),
        )
        assertEquals(
            false,
            scheduleWidgetShowsSecondTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.TALL_NARROW,
            ),
        )
        assertEquals(
            false,
            scheduleWidgetShowsSecondTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetLayout.EXPANDED,
            ),
        )
        assertEquals(
            true,
            scheduleWidgetShowsThirdTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.TALL_EXPANDED,
            ),
        )
        assertEquals(
            true,
            scheduleWidgetShowsThirdTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY,
                ScheduleWidgetLayout.TALL_EXPANDED,
            ),
        )
        assertEquals(
            false,
            scheduleWidgetShowsThirdTodayEvent(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.EXPANDED,
            ),
        )
    }

    @Test
    fun threeRowExpandedTodaySizeSelectsTheThreeEventLayout() {
        assertEquals(
            ScheduleWidgetLayout.TALL_EXPANDED,
            scheduleWidgetLayout(widthDp = 280f, heightDp = 200f),
        )
        assertEquals(
            3,
            scheduleWidgetTodayEventLimit(
                scheduleWidgetLayout(widthDp = 280f, heightDp = 200f),
            ),
        )
    }

    @Test
    fun widgetSnapshotAcceptsTheCurrentSchemaAndRejectsUnknownVersions() {
        assertEquals(true, isSupportedWidgetSnapshotSchema(4))
        assertEquals(true, isSupportedWidgetSnapshotSchema(5))
        assertEquals(true, isSupportedWidgetSnapshotSchema(6))
        assertEquals(true, isSupportedWidgetSnapshotSchema(7))
        assertEquals(true, isSupportedWidgetSnapshotSchema(8))
        assertEquals(false, isSupportedWidgetSnapshotSchema(3))
        assertEquals(false, isSupportedWidgetSnapshotSchema(9))
    }

    @Test
    fun nextProjectionUsesTheConfiguredContentFilter() {
        assertEquals(
            "all",
            nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_ALL),
        )
        assertEquals(
            "work",
            nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_WORK),
        )
        assertEquals(
            "study",
            nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_STUDY),
        )
    }

    @Test
    fun compactWeekSummaryKeepsAllSevenDaysReadableInTwoColumns() {
        assertEquals(
            "M0 Tu2 W0 Th1 F3 Sa0 Su0",
            weekWidgetSummary(intArrayOf(0, 2, 0, 1, 3, 0, 0), compact = true),
        )
    }

    @Test
    fun wideWeekSummaryKeepsSpacedDayCounts() {
        assertEquals(
            "M 0     Tu 2     W 0     Th 1     F 3     Sa 0     Su 0",
            weekWidgetSummary(intArrayOf(0, 2, 0, 1, 3, 0, 0), compact = false),
        )
    }

    @Test
    fun weeklyWorkTotalsExpireOnMondayButForwardAgendaKeepsItsProjection() {
        val sunday = LocalDate.parse("2027-01-03")
        val monday = sunday.plusDays(1)
        val work = ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY
        val week = ScheduleWidgetConfigureActivity.TYPE_WEEK
        fun stale(type: Int, saved: LocalDate, today: LocalDate, schema: Int = 8) =
            isWidgetSnapshotStale(type, schema, today, saved, saved.plusDays(30))

        assertTrue(stale(work, sunday, monday))
        assertEquals(false, stale(week, sunday, monday))
        assertEquals(false, stale(work, sunday.minusDays(6), sunday))
        assertEquals(false, stale(work, monday, monday))
        assertTrue(stale(work, monday, sunday))
        assertTrue(stale(week, sunday, monday, schema = 4))
        assertTrue(stale(week, sunday, sunday.plusDays(31)))
    }

    @Test
    fun weekKeepsUnscheduledWorkDistinctFromRosterIdsAndOtherFilters() {
        val monday = LocalDate.parse("2027-01-04")
        val unscheduled = ScheduleWidgetEvent(
            id = "synthetic-id", kind = "work", title = widgetUnscheduledWorkTitle(),
            localDate = monday, isDayOff = false, intervals = emptyList(),
            actualWork = WidgetActualWork(60, "completed", unscheduled = true),
        )
        val shift = unscheduled.copy(title = "Shift", actualWork = null, intervals = listOf(ScheduleWidgetInterval(1, 40)))
        val events = listOf(unscheduled, unscheduled)
        val work = weekWidgetDays(events, monday, 100, ScheduleWidgetConfigureActivity.CONTENT_WORK)
        assertEquals("Unscheduled work · Completed", weekWidgetDaySummary(work.first()))
        assertEquals("1 session", weekWidgetTodayCount(work, monday))
        assertEquals("1 of 1 completed", weekWidgetTotalCount(work))
        val all = weekWidgetDays(events, monday, 100, ScheduleWidgetConfigureActivity.CONTENT_ALL, listOf(shift))
        assertEquals("1 of 2 completed", weekWidgetTotalCount(all))
        assertEquals("2 items", weekWidgetTodayCount(all, monday))
        val study = weekWidgetDays(events, monday, 100, ScheduleWidgetConfigureActivity.CONTENT_STUDY)
        assertTrue(study.first().events.isEmpty())
    }

    @Test
    fun weekPlannerRetainsCompletedEventsAndRollsIntoProjectedWeek() {
        val monday = LocalDate.parse("2026-12-07")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "monday-work", kind = "work", title = "Morning shift",
                localDate = monday, isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(1_000L, 2_000L)),
            ),
            ScheduleWidgetEvent(
                id = "tuesday-class", kind = "classSession", title = "Class",
                localDate = monday.plusDays(1), isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(3_000L, 4_000L)),
            ),
            ScheduleWidgetEvent(
                id = "wednesday-done", kind = "work", title = "Finished",
                localDate = monday.plusDays(2), isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(5_000L, 6_000L)),
                isCompleted = true,
            ),
            ScheduleWidgetEvent(
                id = "sunday-deadline", kind = "deadline", title = "Exam",
                localDate = monday.plusDays(6), isDayOff = false,
                intervals = emptyList(),
            ),
            ScheduleWidgetEvent(
                id = "next-week", kind = "work", title = "Next week",
                localDate = monday.plusDays(7), isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(7_000L, 8_000L)),
            ),
        )

        val days = weekWidgetDays(
            events = events,
            today = monday.plusDays(4),
            nowMillis = 1_500L,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
        )

        assertEquals((0L..6L).map(monday::plusDays), days.map { it.date })
        assertEquals(listOf("Morning shift"), days[0].events.map { it.event.title })
        assertEquals(listOf("Class"), days[1].events.map { it.event.title })
        assertEquals("Finished · Completed", weekWidgetDaySummary(days[2]))
        assertEquals("1 of 4 completed", weekWidgetTotalCount(days))
        val withDayOff = weekWidgetDays(
            events + events.first().copy(id = "off", isDayOff = true, localDate = monday.plusDays(4)),
            monday, 1_500L, ScheduleWidgetConfigureActivity.CONTENT_ALL,
        )
        assertEquals("1 of 4 completed", weekWidgetTotalCount(withDayOff))
        val next = weekWidgetDays(
            events.dropLast(1), monday.plusDays(7), 8_000L,
            ScheduleWidgetConfigureActivity.CONTENT_ALL, listOf(events.last()),
        )
        assertEquals("Next week", weekWidgetDaySummary(next.first()))
        assertEquals("1 this week", weekWidgetTotalCount(next))
        assertEquals(listOf("Exam"), days[6].events.map { it.event.title })
        assertEquals(7, days.size)
    }

    @Test
    fun weekPlannerSummaryIdentifiesEmptyDaysAndConciseEventCount() {
        val monday = LocalDate.parse("2026-12-07")
        val days = weekWidgetDays(
            events = listOf(
                ScheduleWidgetEvent(
                    id = "one", kind = "work", title = "Morning shift", localDate = monday,
                    isDayOff = false,
                    intervals = listOf(ScheduleWidgetInterval(1_000L, 2_000L)),
                ),
                ScheduleWidgetEvent(
                    id = "two", kind = "classSession", title = "Class", localDate = monday,
                    isDayOff = false,
                    intervals = listOf(ScheduleWidgetInterval(3_000L, 4_000L)),
                ),
            ),
            today = monday,
            nowMillis = 1_000L,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
        )

        assertEquals("Morning shift +1", weekWidgetDaySummary(days.first()))
        assertEquals("Nothing planned", weekWidgetDaySummary(days[1]))
        assertEquals("2 events", weekWidgetTodayCount(days, monday))
        assertEquals("2 this week", weekWidgetTotalCount(days))
    }

    @Test
    fun weekExpandedAgendaAppearsOnlyWhenWidgetHasExpandedHeight() {
        val compact = scheduleWidgetLayout(widthDp = 334f, heightDp = 179f)
        val expanded = scheduleWidgetLayout(widthDp = 334f, heightDp = 250f)

        assertEquals(false, weekWidgetShowsExpandedAgenda(compact))
        assertEquals(true, weekWidgetShowsExpandedAgenda(expanded))
    }

    @Test
    fun weekPlannerHonorsCategoryFilterAndRetainsAllSevenEmptyCapableDays() {
        val monday = LocalDate.parse("2026-12-07")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "work", kind = "work", title = "Shift", localDate = monday,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(1_000L, 2_000L)),
            ),
            ScheduleWidgetEvent(
                id = "class", kind = "classSession", title = "Lecture", localDate = monday.plusDays(1),
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(3_000L, 4_000L)),
            ),
            ScheduleWidgetEvent(
                id = "completed-session", kind = "work", title = "Finished", localDate = monday.plusDays(2),
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(5_000L, 6_000L)),
                actualWork = WidgetActualWork(actualMinutes = 60, state = "completed", unscheduled = false),
            ),
        )

        val days = weekWidgetDays(
            events = events,
            today = monday.plusDays(4),
            nowMillis = 1_500L,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
        )

        assertEquals(7, days.size)
        assertEquals(listOf("Lecture"), days[1].events.map { it.event.title })
        assertTrue(days[0].events.isEmpty())
        assertTrue(days[2].events.isEmpty())
        assertTrue(days[6].events.isEmpty())
        val work = weekWidgetDays(
            events, monday.plusDays(2), 5_500L, ScheduleWidgetConfigureActivity.CONTENT_ALL,
            listOf(events.last().copy(actualWork = null), events.first().copy(localDate = monday.plusDays(2))),
        )
        assertEquals("Shift +1 · 1 completed", weekWidgetDaySummary(work[2]))
        assertEquals(false, work[2].events.last().ongoing)
        assertEquals("1 of 4 completed", weekWidgetTotalCount(work))
        for ((state, label) in listOf("active" to "Working", "paused" to "Paused")) {
            val shift = events.first().copy(actualWork = WidgetActualWork(5, state, false))
            val active = weekWidgetDays(listOf(shift), monday, 1_500L, ScheduleWidgetConfigureActivity.CONTENT_ALL)
            assertEquals("Shift · $label", weekWidgetDaySummary(active.first()))
        }
    }

    @Test
    fun weekWidgetAddsOneOrTwoEventRowsOnlyWhenResizedTaller() {
        assertEquals(
            0,
            weekWidgetEventLimit(scheduleWidgetLayout(widthDp = 334f, heightDp = 106f)),
        )
        assertEquals(
            1,
            weekWidgetEventLimit(scheduleWidgetLayout(widthDp = 334f, heightDp = 179f)),
        )
        assertEquals(
            2,
            weekWidgetEventLimit(scheduleWidgetLayout(widthDp = 334f, heightDp = 250f)),
        )
    }

    @Test
    fun tallerWeekWidgetSelectsTheNextDayWithUpcomingEventsAndLimitsRows() {
        val today = LocalDate.parse("2026-11-16")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "finished-today", kind = "work", title = "Finished shift", localDate = today,
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(100L, 900L)),
            ),
            ScheduleWidgetEvent(
                id = "class-first", kind = "classSession", title = "Morning class", localDate = today.plusDays(1),
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(2_000L, 3_000L)),
            ),
            ScheduleWidgetEvent(
                id = "shift-second", kind = "work", title = "Ramp shift", localDate = today.plusDays(1),
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(4_000L, 5_000L)),
            ),
            ScheduleWidgetEvent(
                id = "later-tomorrow", kind = "deadline", title = "Later deadline", localDate = today.plusDays(1),
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(6_000L, 7_000L)),
            ),
            ScheduleWidgetEvent(
                id = "next-week", kind = "work", title = "Next week", localDate = today.plusDays(8),
                isDayOff = false, intervals = listOf(ScheduleWidgetInterval(8_000L, 9_000L)),
            ),
        )

        val selection = weekWidgetSelection(events, today, nowMillis = 1_000L, limit = 2)

        assertEquals(today.plusDays(1), selection.date)
        assertEquals(listOf("class-first", "shift-second"), selection.events.map { it.event.id })
        assertEquals(2_000L, selection.events.first().startMillis)
    }

    @Test
    fun tallerWeekWidgetKeepsAnOngoingEventOnTheCurrentDate() {
        val today = LocalDate.parse("2026-11-16")
        val events = listOf(
            ScheduleWidgetEvent(
                id = "active", kind = "work", title = "Active shift", localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(900L, 1_100L)),
            ),
            ScheduleWidgetEvent(
                id = "later-today", kind = "classSession", title = "Later class", localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(1_200L, 1_500L)),
            ),
        )

        val selection = weekWidgetSelection(events, today, nowMillis = 1_000L, limit = 2)

        assertEquals(today, selection.date)
        assertEquals(listOf("active", "later-today"), selection.events.map { it.event.id })
        assertEquals(true, selection.events.first().ongoing)
    }

    @Test
    fun narrowTodayUsesExtraHeightWithoutChangingShortTilesOrOtherWidgets() {
        val todayTypes = listOf(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY,
        )
        for (type in todayTypes) {
            fun capacity(height: Float, scale: Float = 1f) =
                scheduleWidgetTodayEventLimit(scheduleWidgetLayoutForType(type, 172f, height, scale))
            assertEquals(1, capacity(224f))
            assertEquals(2, capacity(270f))
            assertEquals(3, capacity(344f))
            assertEquals(2, capacity(344f, 1.2f))
            assertEquals(2, capacity(344f, 1.5f))
            assertEquals(1, capacity(344f, 2f))
            assertEquals(ScheduleWidgetLayout.EXPANDED, scheduleWidgetLayoutForType(type, 334f, 179f, 1f))
        }
        assertEquals(
            ScheduleWidgetLayout.TALL_NARROW,
            scheduleWidgetLayoutForType(ScheduleWidgetConfigureActivity.TYPE_WEEK, 172f, 344f, 1f),
        )
    }

    @Test
    fun samsungWideTwoRowWidgetUsesExpandedLayout() {
        assertEquals(
            ScheduleWidgetLayout.EXPANDED,
            scheduleWidgetLayout(widthDp = 334f, heightDp = 179f),
        )
        assertEquals(2, scheduleWidgetTodayEventLimit(ScheduleWidgetLayout.EXPANDED))
        assertEquals(
            ScheduleWidgetTextScale.EXPANDED,
            scheduleWidgetTextScale(ScheduleWidgetLayout.EXPANDED),
        )
    }

    @Test
    fun tallerTodayLayoutShowsThreeRowsAndReportsRemainingEvents() {
        val layout = scheduleWidgetLayout(widthDp = 334f, heightDp = 250f)
        assertEquals(ScheduleWidgetLayout.TALL_EXPANDED, layout)
        assertEquals(3, scheduleWidgetTodayEventLimit(layout))

        val today = LocalDate.parse("2026-11-14")
        val events = (0 until 5).map { index ->
            val start = 100_000L + index * 20_000L
            ScheduleWidgetEvent(
                id = "event-$index",
                kind = "work",
                title = "Shift $index",
                localDate = today,
                isDayOff = false,
                intervals = listOf(ScheduleWidgetInterval(start, start + 10_000)),
            )
        }
        val visible = todayWidgetEvents(
            events = events,
            today = today,
            nowMillis = 0,
            dayStartMillis = 0,
            dayEndMillis = 1_000_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
            limit = scheduleWidgetTodayEventLimit(layout),
        )

        assertEquals(listOf("event-0", "event-1", "event-2"), visible.map { it.event.id })
        assertEquals(2, todayWidgetOverflowCount(events.size, visible.size))
    }

    @Test
    fun emptyTodayLayoutKeepsZeroRowsAndNoOverflowAtEverySize() {
        for (layout in ScheduleWidgetLayout.entries) {
            val visible = todayWidgetEvents(
                events = emptyList(),
                today = LocalDate.parse("2026-11-14"),
                nowMillis = 0,
                dayStartMillis = 0,
                dayEndMillis = 1_000,
                contentFilter = ScheduleWidgetConfigureActivity.CONTENT_ALL,
                limit = scheduleWidgetTodayEventLimit(layout),
            )
            assertEquals(0, visible.size)
            assertEquals(0, todayWidgetOverflowCount(0, visible.size))
        }
    }

    @Test
    fun trackedTimeFormattingKeepsActualHoursSeparateAndReadable() {
        assertEquals("0m", formatWidgetTrackedDuration(0))
        assertEquals("45m", formatWidgetTrackedDuration(45))
        assertEquals("1h", formatWidgetTrackedDuration(60))
        assertEquals("1h 30m", formatWidgetTrackedDuration(90))
        assertEquals("0m", formatWidgetTrackedDuration(-5))
    }

    @Test
    fun todayShiftActualDetailsShowStateAndKeepScheduledInterval() {
        val today = LocalDate.parse("2026-11-14")
        val actualWork = WidgetActualWork(
            actualMinutes = 95,
            state = "paused",
            unscheduled = false,
        )
        val event = ScheduleWidgetEvent(
            id = "synthetic-tracked-shift",
            kind = "work",
            title = "Synthetic shift",
            localDate = today,
            isDayOff = false,
            intervals = listOf(ScheduleWidgetInterval(10_000L, 50_000L)),
            actualWork = actualWork,
        )

        val visible = todayWidgetEvents(
            events = listOf(event),
            today = today,
            nowMillis = 20_000L,
            dayStartMillis = 0,
            dayEndMillis = 100_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_WORK,
        ).single()

        assertEquals(10_000L, visible.startMillis)
        assertEquals(50_000L, visible.endMillis)
        assertEquals(actualWork, visible.event.actualWork)
        assertEquals("Actual · 1h 35m · Paused", widgetActualWorkDetail(actualWork))
        assertEquals(null, widgetActualWorkDetail(null))
    }

    @Test
    fun todayDoesNotShowUndatedCachedMinutesAsCurrent() {
        val active = WidgetActualWork(95, "active", unscheduled = false)
        assertEquals(
            "Working · Ends 17:00",
            widgetTodayLineDetail("Working · Ends 17:00", active, ongoing = true),
        )
        assertEquals("Working", widgetTodayLineDetail(null, active.copy(unscheduled = true), ongoing = false))
    }

    @Test
    fun todayDatesActiveMinutesOnlyWhenSnapshotClockIsTrustworthy() {
        val generated = Instant.parse("2026-11-14T03:50:00Z")
        val zone = ZoneId.of("America/Barbados")
        val clock = DateTimeFormatter.ofPattern("HH:mm", java.util.Locale.ROOT)
        fun redraw(seconds: Long) = widgetSnapshotTime(generated, generated.plusSeconds(seconds), zone, clock)
        assertEquals("23:50", redraw(0))
        assertEquals("23:50", redraw(540))
        assertEquals(null, redraw(600))
        assertEquals(null, redraw(-1))
        assertEquals(null, widgetSnapshotTime(null, generated, zone, clock))
        val finished = WidgetActualWork(95, "completed", unscheduled = false)
        assertEquals("Actual · 1h 35m · Finished", widgetTodayLineDetail(null, finished, false, redraw(540)))
    }

    @Test
    fun activeTodayShiftStatesProgressOnlyOnce() {
        val active = WidgetActualWork(213, "active", unscheduled = false)
        val paused = WidgetActualWork(213, "paused", unscheduled = false)
        assertEquals(
            "In progress · ends 5:00 PM · As of 3:45 PM · 3h 33m",
            widgetTodayLineDetail("In progress · ends 5:00 PM", active, ongoing = true, snapshotTime = "3:45 PM"),
        )
        assertEquals(
            "In progress · ends 5:00 PM · Actual · 3h 33m · Paused",
            widgetTodayLineDetail("In progress · ends 5:00 PM", paused, ongoing = true, snapshotTime = "3:45 PM"),
        )
        assertEquals(
            "Working · As of 15:45 · 3h 33m",
            widgetTodayLineDetail(null, active.copy(unscheduled = true), ongoing = false, snapshotTime = "15:45"),
        )
    }

    @Test
    fun unscheduledActualWorkAppearsWithoutInventingAShiftTime() {
        val today = LocalDate.parse("2026-11-14")
        val actualWork = WidgetActualWork(
            actualMinutes = 0,
            state = "active",
            unscheduled = true,
        )
        val event = ScheduleWidgetEvent(
            id = "synthetic-unscheduled-session",
            kind = "work",
            title = widgetUnscheduledWorkTitle(),
            localDate = today,
            isDayOff = false,
            intervals = emptyList(),
            actualWork = actualWork,
        )

        val visible = todayWidgetEvents(
            events = listOf(event),
            today = today,
            nowMillis = 20_000L,
            dayStartMillis = 0,
            dayEndMillis = 100_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_WORK,
        ).single()

        assertEquals("Unscheduled work", visible.event.title)
        assertEquals(null, visible.startMillis)
        assertEquals(null, visible.endMillis)
        assertEquals("Working", widgetActualWorkDetail(actualWork))
        assertEquals("Working · As of 12:00 · 0m", widgetActualWorkDetail(actualWork, snapshotTime = "12:00"))
    }

    @Test
    fun completedUnscheduledActualWorkDoesNotRemainInTodaySchedule() {
        val today = LocalDate.parse("2026-11-14")
        val event = ScheduleWidgetEvent(
            id = "synthetic-finished-unscheduled-session",
            kind = "work",
            title = widgetUnscheduledWorkTitle(),
            localDate = today,
            isDayOff = false,
            intervals = emptyList(),
            actualWork = WidgetActualWork(
                actualMinutes = 12,
                state = "completed",
                unscheduled = true,
            ),
        )

        val visible = todayWidgetEvents(
            events = listOf(event),
            today = today,
            nowMillis = 20_000L,
            dayStartMillis = 0,
            dayEndMillis = 100_000,
            contentFilter = ScheduleWidgetConfigureActivity.CONTENT_WORK,
        )

        assertEquals(emptyList<ScheduleWidgetEventLine>(), visible)
    }

    @Test
    fun completedActualWorkAndWorkSummaryLabelsAreExplicit() {
        assertEquals(
            "Actual · 8h 5m · Finished",
            widgetActualWorkDetail(
                WidgetActualWork(485, "completed", unscheduled = false),
            ),
        )
        assertEquals(
            "Unscheduled · 1h · Finished",
            widgetActualWorkDetail(
                WidgetActualWork(60, "completed", unscheduled = true),
            ),
        )
        val strings = File("src/main/res/values/schedule_widget_strings.xml").readText()
        assertTrue(strings.contains("schedule_widget_actual_time_tracked"))
        assertTrue(strings.contains("schedule_widget_unscheduled_actual"))
        assertTrue(strings.contains("schedule_widget_extra_hours"))
    }

    @Test
    fun tallNarrowProfileUsesWidgetHeightAndKeepsLongTitlesReadable() {
        val narrow = scheduleWidgetTextScale(ScheduleWidgetLayout.TALL_NARROW)
        val wide = scheduleWidgetTextScale(ScheduleWidgetLayout.EXPANDED)

        assertEquals(16f, narrow.headingSp)
        assertEquals(12f, narrow.detailSp)
        assertEquals(2, narrow.headingMaxLines)
        assertEquals(1, narrow.detailMaxLines)
        assertEquals(20f, wide.headingSp)
        assertEquals(16f, wide.detailSp)
        assertEquals(2, wide.headingMaxLines)
        assertEquals(2, wide.detailMaxLines)
    }

    @Test
    fun narrowNextEventWidgetAllowsTwoLinesBeforeNativeEndEllipsis() {
        assertEquals(
            2,
            scheduleWidgetHeadingMaxLines(
                widgetType = ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                layout = ScheduleWidgetLayout.TALL_NARROW,
                defaultMaxLines = 2,
            ),
        )
        assertEquals(
            2,
            scheduleWidgetHeadingMaxLines(
                widgetType = ScheduleWidgetConfigureActivity.TYPE_TODAY,
                layout = ScheduleWidgetLayout.TALL_NARROW,
                defaultMaxLines = 2,
            ),
        )
        assertEquals(
            2,
            scheduleWidgetHeadingMaxLines(
                widgetType = ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                layout = ScheduleWidgetLayout.EXPANDED,
                defaultMaxLines = 2,
            ),
        )
    }

    @Test
    fun todayWidgetUsesResponsiveTypographyAtCompactAndExpandedSizes() {
        assertEquals(
            ScheduleWidgetTextScale(12f, 11f, 10f, 14f, 11f, 1, 1),
            scheduleWidgetTextScaleForType(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.COMPACT,
            ),
        )
        assertEquals(
            ScheduleWidgetTextScale(12f, 12f, 10f, 16f, 12f, 2, 2),
            scheduleWidgetTextScaleForType(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.EXPANDED,
            ),
        )
        assertEquals(
            ScheduleWidgetTextScale(12f, 12f, 10f, 16f, 12f, 2, 2),
            scheduleWidgetTextScaleForType(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetLayout.TALL_NARROW,
            ),
        )
    }

    @Test
    fun populatedNextEventWidgetUsesVerticalSpaceOnlyWhenItsTileIsTall() {
        assertEquals(
            ScheduleWidgetLayout.TALL_NARROW,
            scheduleWidgetLayout(widthDp = 156f, heightDp = 179f),
        )
        assertEquals(
            ScheduleWidgetContentAlignment.CENTER_VERTICAL,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                hasContent = true,
                layout = ScheduleWidgetLayout.TALL_NARROW,
            ),
        )
        assertEquals(
            ScheduleWidgetContentAlignment.TOP,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                hasContent = true,
                layout = ScheduleWidgetLayout.SHORT_WIDE,
            ),
        )
    }

    @Test
    fun shortTwoColumnWidgetKeepsCompactLayout() {
        assertEquals(
            ScheduleWidgetLayout.COMPACT,
            scheduleWidgetLayout(widthDp = 175f, heightDp = 106f),
        )
        assertEquals(1, scheduleWidgetTodayEventLimit(ScheduleWidgetLayout.COMPACT))
    }

    @Test
    fun wideSingleRowWidgetUsesShortWideLayout() {
        assertEquals(
            ScheduleWidgetLayout.SHORT_WIDE,
            scheduleWidgetLayout(widthDp = 334f, heightDp = 90f),
        )
    }

    @Test
    fun emptySummaryWidgetsCenterAndPopulatedSingleEventWidgetsUseTheTileBetter() {
        assertEquals(
            ScheduleWidgetContentAlignment.CENTER_VERTICAL,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                hasContent = false,
            ),
        )
        assertEquals(
            ScheduleWidgetContentAlignment.CENTER_VERTICAL,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                hasContent = true,
            ),
        )
        assertEquals(
            ScheduleWidgetContentAlignment.TOP,
            scheduleWidgetContentAlignment(ScheduleWidgetConfigureActivity.TYPE_TODAY, hasContent = true),
        )
        assertEquals(
            ScheduleWidgetContentAlignment.TOP,
            scheduleWidgetContentAlignment(ScheduleWidgetConfigureActivity.TYPE_WEEK),
        )
    }

    @Test
    fun emptyWorkSummaryUsesAResponsiveProminentZeroHoursValue() {
        assertEquals(22f, workSummaryEmptyValueTextSizeSp(ScheduleWidgetLayout.COMPACT))
        assertEquals(22f, workSummaryEmptyValueTextSizeSp(ScheduleWidgetLayout.SHORT_WIDE))
        assertEquals(28f, workSummaryEmptyValueTextSizeSp(ScheduleWidgetLayout.TALL_NARROW))
        assertEquals(30f, workSummaryEmptyValueTextSizeSp(ScheduleWidgetLayout.EXPANDED))
        assertEquals(30f, workSummaryEmptyValueTextSizeSp(ScheduleWidgetLayout.TALL_EXPANDED))
    }

    @Test
    fun emptyWorkWidgetOffersAnImportOrAddActionInsteadOfRepeatingItsStatus() {
        val emptyCopy = scheduleWidgetEmptyResources(
            ScheduleWidgetConfigureActivity.CONTENT_WORK,
            compact = false,
        )

        assertEquals(R.string.schedule_widget_empty_work, emptyCopy.first)
        assertEquals(R.string.schedule_widget_empty_hint_work, emptyCopy.second)
    }

    @Test
    fun emptyTodayWidgetDoesNotSuggestAddingAnEventWhenTodayAlreadyHasItems() {
        assertEquals(
            R.string.schedule_widget_no_upcoming_today,
            scheduleWidgetEmptyHintResource(
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
                compact = false,
                hasTodayItems = true,
            ),
        )
        assertEquals(
            R.string.schedule_widget_empty_hint_all,
            scheduleWidgetEmptyHintResource(
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
                compact = false,
                hasTodayItems = false,
            ),
        )
        assertEquals(
            R.string.schedule_widget_no_upcoming_today_compact,
            scheduleWidgetEmptyHintResource(
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
                compact = true,
                hasTodayItems = true,
            ),
        )
    }

    @Test
    fun emptyTodayWidgetCentersItsShortCopyInTheAvailableTile() {
        assertEquals(
            ScheduleWidgetContentAlignment.CENTER_VERTICAL,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                hasContent = false,
            ),
        )
    }

    @Test
    fun emptyExpandedTodayWidgetKeepsItsCopyAtTheTopOfTheTallTile() {
        assertEquals(
            ScheduleWidgetContentAlignment.TOP,
            scheduleWidgetContentAlignment(
                ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY,
                hasContent = false,
                layout = ScheduleWidgetLayout.TALL_EXPANDED,
            ),
        )
    }

    @Test
    fun widgetCardFillsAndPacksContentAtTheTopOfTheLauncherAllocation() {
        val layout = File("src/main/res/layout/schedule_widget.xml").readText()
        val cardAttributes = layout
            .substringAfter("android:id=\"@+id/widget_card\"")
            .substringBefore(">")

        assertTrue(cardAttributes.contains("android:gravity=\"top\""))
        assertTrue(cardAttributes.contains("android:layout_height=\"match_parent\""))

        listOf(
            "schedule_widget_preview.xml",
            "next_class_widget_preview.xml",
            "deadline_widget_preview.xml",
        ).forEach { name ->
            val preview = File("src/main/res/layout/$name").readText()
            val previewCard = preview
                .substringAfter("<LinearLayout")
                .substringBefore(">")
            assertTrue("$name should fill the 2x2 preview height", previewCard.contains("android:layout_height=\"match_parent\""))
        }
    }

    @Test
    fun todayAndWeekWidgetPreviewsUseTheirIntendedContentAlignment() {
        val today = File("src/main/res/layout/today_widget_preview.xml").readText()
        assertTrue("Today empty state should be vertically centered", today.contains("android:gravity=\"center_vertical\""))
        assertTrue("Today preview should not imply a next event exists", !today.contains("UP NEXT"))
        assertTrue("Today preview should use the actual empty state", today.contains("Nothing scheduled today"))

        val week = File("src/main/res/layout/week_widget_preview.xml").readText()
        assertTrue("Week schedule content should align at the top", week.contains("android:gravity=\"top\""))
    }

    @Test
    fun monthWidgetGridCellsUseWeightedZeroHeightRows() {
        val cell = File("src/main/res/layout/widget_month_day.xml").readText()

        assertTrue("month grid cells must let GridLayout assign row height", cell.contains("android:layout_height=\"0dp\""))
        assertTrue("month grid cells must share row height", cell.contains("android:layout_rowWeight=\"1\""))
        assertTrue("month grid cells must share column width", cell.contains("android:layout_columnWeight=\"1\""))
    }

    @Test
    fun monthWidgetSystemAppearanceUsesContrastingTextForLightAndDarkSystemThemes() {
        assertEquals(
            WidgetTextPalette(0xFF0F172A.toInt(), 0xFF475569.toInt()),
            monthWidgetTextPalette(ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM, false, "light"),
        )
        assertEquals(
            WidgetTextPalette(0xFFF8FAFF.toInt(), 0xFFB8C6DE.toInt()),
            monthWidgetTextPalette(ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM, true, "dark"),
        )
    }

    @Test
    fun monthWidgetSystemColorsCanBeResolvedAgainAfterTheSystemThemeChanges() {
        assertEquals(0xFF0F172A.toInt(), monthWidgetSystemTextColor(systemDark = false))
        assertEquals(0xFFF8FAFF.toInt(), monthWidgetSystemTextColor(systemDark = true))
        assertEquals(0xFF475569.toInt(), monthWidgetSystemTextColor(systemDark = false, secondary = true))
        assertEquals(0xFFB8C6DE.toInt(), monthWidgetSystemTextColor(systemDark = true, secondary = true))
    }
}

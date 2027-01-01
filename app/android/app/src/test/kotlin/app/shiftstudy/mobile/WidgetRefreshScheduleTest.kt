package app.shiftstudy.mobile

import android.content.Intent
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WidgetRefreshScheduleTest {
    private fun epoch(iso: String) = Instant.parse(iso).toEpochMilli()

    @Test
    fun failedInventoryHasOneRetryAndPreservesEarlierKnownAlarm() {
        val now = 2_000_000L
        assertEquals(now + 900_000L, widgetScanRetryAt(now, null, false))
        assertEquals(now + 900_000L, widgetScanRetryAt(now, now - 5, false))
        assertEquals(now + 15L, widgetScanRetryAt(now, now + 15L, false))
        assertNull(widgetScanRetryAt(now, null, true))
    }

    @Test
    fun activeBlockSuppressesTicksForHiddenLaterBlockUntilItsEnd() {
        val now = epoch("2034-03-23T08:00:00Z")
        val day = LocalDate.parse("2034-03-23")
        val slots = WidgetRefreshIntervals(8, day, day)
        val end = now + 600_000L
        slots.add(now + 900_000L, now + 1_800_000L, completed = false, dayOff = false)
        slots.add(now - 60_000L, end, completed = false, dayOff = false)
        assertEquals(end - 60_000L, slots.next(now, true, ZoneId.of("UTC")))
        assertEquals(end, slots.next(end - 60_000L, true, ZoneId.of("UTC")))
        assertEquals(end + 60_000L, slots.next(end, true, ZoneId.of("UTC")))
    }

    @Test
    fun onlyVisibleNextKindsRequestMinuteTicksButAllKeepBoundaryAlarms() {
        val now = epoch("2034-03-23T08:00:00Z")
        val start = epoch("2034-03-23T16:00:00Z")
        val day = LocalDate.parse("2034-03-23")
        fun next(
            kind: String,
            withClass: Boolean = false,
            missingClass: Boolean = false,
            key: String? = null,
            unreadable: Boolean = false,
        ): Long? {
            val scan = WidgetScanStatus {
                if (unreadable) error("missing preference")
                ScheduleWidgetConfigureActivity.CONTENT_WORK
            }
            val types = installedWidgetTypes(
                idsForProvider = {
                    when (it) {
                        ScheduleWidgetProvider::class.java -> intArrayOf(7)
                        TodayWidgetProvider::class.java -> intArrayOf(8)
                        NextClassWidgetProvider::class.java -> when {
                            missingClass -> error("unavailable provider")
                            withClass -> intArrayOf(9)
                            else -> intArrayOf()
                        }
                        else -> intArrayOf()
                    }
                },
                savedType = { _, defaultType -> defaultType },
                onIncomplete = scan::missing,
                onNext = scan::foundNext,
            )
            val slots = WidgetRefreshIntervals(8, day, day)
            slots.add(
                start, start + 3_600_000L, completed = false, dayOff = false,
                filters = scan.countdownFilters(kind, key),
            )
            return slots.next(now, scan.needsCountdown(types), ZoneId.of("UTC"))
        }

        val tick = now + 60_000L
        assertEquals(start, next("classSession"))
        assertEquals(tick, next("work"))
        assertEquals(tick, next("classSession", withClass = true))
        assertEquals(start, next("deadline", withClass = true))
        assertEquals(tick, next("classSession", missingClass = true))
        assertEquals(tick, next("classSession", unreadable = true))
        assertEquals(tick, next(""))
        assertEquals(start, next("work", key = "all"))
        assertEquals(tick, next("", key = "work"))
    }

    @Test
    fun zoneAliasesKeepProjectionButChangingCivilZoneRequiresFreshSnapshot() {
        val zone = ZoneId.of("America/New_York")
        assertEquals(true, matchesWidgetZone(null, zone))
        assertEquals(true, matchesWidgetZone("US/Eastern", zone))
        assertEquals(false, matchesWidgetZone("America/Chicago", zone))
        assertEquals(false, matchesWidgetZone("invalid", zone))
    }

    @Test
    fun oneActiveFilterDoesNotSuppressAnIndependentCountdown() {
        val now = epoch("2034-03-23T08:00:00Z")
        val day = LocalDate.parse("2034-03-23")
        val slots = WidgetRefreshIntervals(8, day, day)
        val work = ScheduleWidgetConfigureActivity.CONTENT_WORK
        val classes = ScheduleWidgetConfigureActivity.CONTENT_CLASSES
        slots.add(now + 900_000L, now + 1_800_000L, false, false, listOf(classes))
        slots.add(now - 60_000L, now + 1_000_000L, false, false, listOf(work))
        assertEquals(now + 60_000L, slots.next(now, true, ZoneId.of("UTC")))
        assertEquals(true, preferWidgetInterval(now - 1, now + 2_000_000L, now, now + 1, now + 2))
        assertEquals(false, preferWidgetInterval(now + 1, now + 2, now, now - 1, now + 2_000_000L))
        assertEquals(false, preferWidgetInterval(now + 1, now + 1, now, Long.MAX_VALUE, Long.MAX_VALUE))
    }

    @Test
    fun completedAndDayOffIntervalsKeepEdgesWithoutRequestingMinuteTicks() {
        val zone = ZoneId.of("UTC")
        val now = epoch("2034-03-23T10:00:00Z")
        val start = now + 3_600_000L
        val end = start + 3_600_000L
        val day = LocalDate.parse("2034-03-23")
        val slots = WidgetRefreshIntervals(8, day, day)
        slots.add(start, end, completed = true, dayOff = false)
        assertEquals(start, slots.next(now, true, zone))
        slots.add(end, end + 3_600_000L, completed = false, dayOff = true)
        assertEquals(end, slots.next(start, true, zone))
        slots.add(start, end, completed = false, dayOff = false)
        assertEquals(now + 60_000L, slots.next(now, true, zone))
        assertEquals(start, slots.next(now, false, zone))
    }

    @Test
    fun expiredProjectionStopsAlarmsWithoutLosingSparseNextOrClockRecovery() {
        val zone = ZoneId.of("America/Toronto")
        val first = LocalDate.parse("2034-03-11")
        val last = first.plusDays(1)
        val expired = last.plusDays(1)
        fun midnight(day: LocalDate) = day.atStartOfDay(zone).toInstant().toEpochMilli()
        val now = midnight(expired) + 60_000L
        val nextStart = now + 3_600_000L
        val shortened = WidgetRefreshIntervals(8, first, last)
        // Size-limited snapshots keep nextByFilter beyond throughDate.
        shortened.add(nextStart, nextStart + 3_600_000L, completed = false, dayOff = false)
        assertNull(shortened.next(now, true, zone))
        assertNull(shortened.next(now, false, zone))
        assertEquals(midnight(expired), shortened.next(midnight(last), true, zone))
        assertEquals(midnight(first), shortened.next(midnight(first.minusDays(2)), true, zone))
        val replaced = WidgetRefreshIntervals(8, first, expired)
        replaced.add(nextStart, nextStart + 3_600_000L, completed = false, dayOff = false)
        assertEquals(now + 60_000L, replaced.next(now, true, zone))
        assertEquals(nextStart, replaced.next(now, false, zone))
        assertNull(WidgetRefreshIntervals(4, first, expired).next(midnight(last), true, zone))
        assertNull(WidgetRefreshIntervals(8, last, first).next(midnight(first), true, zone))
    }

    @Test
    fun launcherCountdownUsesElapsedTimeAndHonorsTheLocalDay() {
        val now = Instant.parse("2031-04-10T12:07:14Z").toEpochMilli()
        val start = now + 7_620_000L
        val base = launcherCountdownBase(now, 55_000L, start, ZoneId.of("UTC"))
        assertEquals(7_675_000L, base)
        // Eleven minutes without an app redraw still advances the launcher clock.
        assertEquals(6_960_000L, base!! - (55_000L + 660_000L))
        assertNull(launcherCountdownBase(now, 55_000L, now, ZoneId.of("UTC")))
        assertNull(launcherCountdownBase(now, 55_000L, start, ZoneId.of("Pacific/Noumea")))
    }

    @Test
    fun oneLauncherPayloadKeepsItsCivilDayAndTimerAcrossSizeVariants() {
        val now = Instant.parse("2032-03-15T03:59:59.999Z")
        val zone = ZoneId.of("America/New_York")
        val before = WidgetRenderTime(now, 123_456L, zone)
        val after = WidgetRenderTime(now.plusMillis(1), 123_457L, zone)
        val start = epoch("2032-03-15T04:30:00Z")
        // The earlier projection still refers to the 23-hour spring day even
        // if the launcher requests a different size after midnight.
        assertEquals(epoch("2032-03-14T05:00:00Z"), before.dayStart)
        assertEquals(epoch("2032-03-15T04:00:00Z"), before.dayEnd)
        assertEquals(before.dayEnd, after.dayStart)
        assertNull(before.countdownBase(start))
        assertEquals(1_923_457L, after.countdownBase(start))
        assertEquals("2032-03-14", before.today.toString())
    }

    @Test
    fun staticFinalMinuteWaitsForStartBoundary() {
        val now = epoch("2031-04-10T12:00:45Z")
        val start = now + 50_000L
        val zone = ZoneId.of("UTC")
        assertNull(launcherCountdownBase(now, 0L, start, zone))
        assertEquals(start, nextWidgetProjectionRefreshAt(
            listOf(start to start + 1_800_000L), now, true, zone,
        ))
    }

    @Test
    fun finalMinuteUsesTheScheduledRangeRatherThanRunningThroughZero() {
        val now = epoch("2031-04-10T12:00:00Z")
        val zone = ZoneId.of("UTC")
        fun base(remaining: Long) = launcherCountdownBase(now, 55_000L, now + remaining, zone)
        assertEquals(115_001L, base(60_001))
        assertNull(base(60_000))
        assertNull(base(1))
        assertNull(base(-1))
        // The launcher can still miss the final-minute refresh. Reserve room
        // for a signed value without promising that the start is in the future.
        assertEquals("Start timer · %s", launcherTimerFormat { true })
        assertEquals("Timer · %s", launcherTimerFormat { it.length <= "Timer · −00:00:00".length })
        assertNull(launcherTimerFormat { it.length < "Timer · −00:00:00".length })
    }

    @Test
    fun deletedNextWidgetCannotKeepAnAlarmAliveDuringLauncherRemoval() {
        fun inventory(weekIds: IntArray): List<Int> = installedWidgetTypes(
            idsForProvider = { provider ->
                when (provider) {
                    DeadlineWidgetProvider::class.java -> intArrayOf(42)
                    WeekWidgetProvider::class.java -> weekIds
                    else -> intArrayOf()
                }
            },
            savedType = { _, defaultType -> defaultType },
            deletedIds = intArrayOf(42),
        )
        assertEquals(emptyList<Int>(), inventory(intArrayOf()))
        assertEquals(listOf(ScheduleWidgetConfigureActivity.TYPE_WEEK), inventory(intArrayOf(43)))
    }

    @Test
    fun deletionDiscardsAnInFlightRenderButAllowsReuseAndSiblingUpdates() {
        val gate = WidgetPublicationGate()
        val writes = mutableListOf<String>()
        gate.publish(1, prepare = {
            gate.publish(2, prepare = {
                gate.discard(intArrayOf(1))
                "sibling"
            }, submit = { writes.add(it) })
            "removed"
        }, submit = { writes.add(it) })
        gate.publish(1, { "reused" }, { writes.add(it) })
        assertEquals(listOf("sibling", "reused"), writes)
    }

    @Test
    fun lateBackgroundRenderCannotReplaceNewerLauncherState() {
        val gate = WidgetPublicationGate()
        val writes = mutableListOf<String>()
        // Interleave a foreground save with a receiver holding an older render.
        // The other installed widget must still publish independently.
        gate.publish(2, prepare = {
            gate.publish(1, prepare = {
                gate.publish(1, { "new" }, { writes.add(it) })
                "old"
            }, submit = { writes.add(it) })
            "other"
        }, submit = { writes.add(it) })
        assertEquals(listOf("new", "other"), writes)
    }

    @Test
    fun brokenProviderLookupStillSchedulesVisibleCountdown() {
        var incomplete = false
        val types = installedWidgetTypes(
            idsForProvider = { provider ->
                when (provider) {
                    WeekWidgetProvider::class.java -> error("provider unavailable")
                    DeadlineWidgetProvider::class.java -> intArrayOf(42)
                    else -> intArrayOf()
                }
            },
            savedType = { _, defaultType -> defaultType },
            onIncomplete = { incomplete = true },
        )
        assertEquals(true, incomplete)
        val now = epoch("2034-02-01T10:30:45Z")
        assertEquals(
            now + 15_000L,
            nextWidgetRefreshAt(listOf((now + 120_000L) to (now + 240_000L)), now, hasCountdownWidget(types)),
        )
    }

    @Test
    fun incompleteNextLookupCannotPostponeCountdownWhenWeekStillLoads() {
        val now = epoch("2034-02-01T10:30:45Z")
        val event = (now + 75_000L) to (now + 195_000L)
        for (missing in listOf(ScheduleWidgetProvider::class.java, MonthWidgetProvider::class.java)) {
            val scan = WidgetScanStatus()
            val types = installedWidgetTypes(
                idsForProvider = { provider ->
                    when (provider) {
                        missing -> error("provider unavailable")
                        WeekWidgetProvider::class.java -> intArrayOf(7)
                        else -> intArrayOf()
                    }
                },
                savedType = { _, defaultType -> defaultType },
                onIncomplete = scan::missing,
            )
            assertEquals(false, scan.complete)
            assertEquals(listOf(ScheduleWidgetConfigureActivity.TYPE_WEEK), types)
            assertEquals(
                if (missing == ScheduleWidgetProvider::class.java) now + 15_000L else event.first,
                nextWidgetRefreshAt(listOf(event), now, scan.needsCountdown(types)),
            )
        }
    }

    @Test
    fun unreadableSavedTypeDoesNotHideAnotherInstalledWidget() {
        val scan = WidgetScanStatus()
        val types = installedWidgetTypes(
            idsForProvider = { if (it == ScheduleWidgetProvider::class.java) intArrayOf(1, 2) else intArrayOf() },
            savedType = { id, _ ->
                if (id == 1) error("preference unreadable")
                ScheduleWidgetConfigureActivity.TYPE_WEEK
            },
            onIncomplete = scan::missing,
        )
        assertEquals(false, scan.complete)
        assertEquals(true, scan.needsCountdown(types))
        assertEquals(listOf(ScheduleWidgetConfigureActivity.TYPE_WEEK), types)
    }

    @Test
    fun unavailableLauncherIsDistinctFromConfirmedEmptyInventory() {
        for (unavailable in listOf(true, false)) {
            var incomplete = false
            val types = installedWidgetTypes(
                idsForProvider = { if (unavailable) error("offline") else intArrayOf() },
                savedType = { _, _ -> error("no installed IDs") },
                onIncomplete = { incomplete = true },
            )
            assertEquals(emptyList<Int>(), types)
            assertEquals(unavailable, incomplete)
        }
    }

    @Test
    fun slowLauncherRedrawDoesNotSkipAStartCrossedDuringTheBatch() {
        val start = epoch("2034-03-07T09:00:00Z")
        val shift = listOf(start to (start + 3_600_000))
        var now = start - 100
        var boundary: Long? = null
        val complete = refreshWidgetBatch(
            targets = listOf({ intArrayOf(1) }),
            update = { now += 200 },
            reschedule = { reference ->
                boundary = nextWidgetProjectionRefreshAt(shift, reference, false, ZoneId.of("UTC"))
            },
            nowMillis = { now },
        )
        assertEquals(true, complete)
        assertEquals(start, boundary)
    }

    @Test
    fun aPartialHostUpdateCatchesUpSiblingsBeforeReplacingAnOverdueAlarm() {
        val start = epoch("2035-05-21T10:00:00Z")
        val end = start + 3_600_000L
        fun callback(due: Long?, now: Long, deleting: Boolean = false): List<Int> {
            val updates = mutableListOf<Int>()
            var alarm: Long? = null
            val complete = refreshWidgetBatch(
                targets = listOf({ intArrayOf(7, 8) }, { intArrayOf(9) }),
                requestedIds = if (deleting) intArrayOf() else intArrayOf(7),
                deletedIds = if (deleting) intArrayOf(7) else intArrayOf(),
                lastBoundaryMillis = due,
                nowMillis = { now },
                update = { updates.add(it) },
                reschedule = { reference ->
                    alarm = nextWidgetRefreshAt(listOf(start to end), reference)
                },
            )
            assertEquals(true, complete)
            assertEquals(if (now < start) start else end, alarm)
            return updates
        }
        assertEquals(listOf(7), callback(start, start - 1L))
        assertEquals(listOf(7, 8, 9), callback(start, start))
        assertEquals(listOf(7, 8, 9), callback(start, start + 120_000L))
        assertEquals(listOf(7, 8, 9), callback(null, start + 120_000L))
        assertEquals(listOf(8, 9), callback(start, start + 120_000L, deleting = true))
        assertEquals(emptyList<Int>(), callback(start, start - 1L, deleting = true))
    }

    @Test
    fun backwardClockCorrectionDuringRedrawDoesNotReplaceACorrectedStartWithItsEnd() {
        val start = epoch("2034-03-07T09:00:00Z")
        val shift = listOf(start to (start + 3_600_000L))
        var now = start + 120_000L
        val alarms = mutableListOf<Long>()
        fun schedule(reference: Long) {
            alarms.add(nextWidgetProjectionRefreshAt(shift, reference, false, ZoneId.of("UTC")))
        }
        val complete = refreshWidgetBatch(
            targets = listOf({ intArrayOf(1) }),
            update = {
                now = start - 30_000L
                // A time-change broadcast schedules from the corrected clock
                // before the older launcher batch finishes its redraw.
                schedule(now)
            },
            reschedule = ::schedule,
            nowMillis = { now },
        )
        assertEquals(true, complete)
        assertEquals(listOf(start, start), alarms)
    }

    @Test
    fun redrawFailureKeepsOtherInstancesAndNextBoundaryAndCanRecover() {
        val calls = mutableListOf<String>()
        var failing = true
        fun redraw() = refreshWidgetBatch(
            targets = listOf(
                { intArrayOf(1, 2) },
                { if (failing) error("unavailable provider") else intArrayOf(3) },
                { intArrayOf(4) },
            ),
            update = { id ->
                calls.add("widget $id")
                if (id == 1 && failing) error("launcher rejected one view")
            },
            reschedule = { calls.add("boundary") },
        )

        assertEquals(false, redraw())
        assertEquals(listOf("widget 1", "widget 2", "widget 4", "boundary"), calls)
        calls.clear()
        failing = false
        assertEquals(true, redraw())
        assertEquals(listOf("widget 1", "widget 2", "widget 3", "widget 4", "boundary"), calls)
    }

    @Test
    fun resizeDuringRemovalStillSchedulesAndDeletionDoesNotRedraw() {
        val submitted = mutableListOf<Int>()
        var alarmAttempts = 0
        fun refresh(ids: IntArray) = refreshWidgetBatch(
            targets = listOf({ ids }),
            update = {
                submitted.add(it)
                error("launcher removed this instance during resize")
            },
            reschedule = {
                alarmAttempts++
                if (ids.isEmpty()) error("alarm service temporarily unavailable")
            },
        )

        assertEquals(false, refresh(intArrayOf(7)))
        assertEquals(1, alarmAttempts)
        assertEquals(false, refresh(intArrayOf()))
        assertEquals(2, alarmAttempts)
        assertEquals(listOf(7), submitted)
    }

    @Test
    fun redrawReportsRejectedBoundaryWithoutRepeatingSuccessfulWrites() {
        val updated = mutableListOf<Int>()
        val complete = refreshWidgetBatch(
            targets = listOf({ intArrayOf(8) }),
            update = { updated.add(it) },
            reschedule = { error("scheduler unavailable") },
        )
        assertEquals(false, complete)
        assertEquals(listOf(8), updated)
    }

    @Test
    fun splitShiftInRepeatedHourKeepsBothStartsAndEndsBeforeLocalMidnight() {
        val zone = ZoneId.of("America/New_York")
        // Both segments are 01:15–01:45 locally, first in EDT and then in EST.
        val first = epoch("2026-11-01T05:15:00Z") to epoch("2026-11-01T05:45:00Z")
        val second = epoch("2026-11-01T06:15:00Z") to epoch("2026-11-01T06:45:00Z")
        val intervals = listOf(second, first)
        var now = epoch("2026-11-01T04:00:00Z")
        val midnight = epoch("2026-11-02T05:00:00Z")
        for (edge in listOf(first.first, first.second, second.first, second.second, midnight)) {
            assertEquals(edge, nextWidgetProjectionRefreshAt(intervals, now, false, zone))
            now = edge
        }
    }

    @Test
    fun bootReschedulesDayOffEvenWithoutTimedEvents() {
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_BOOT_COMPLETED))
        val zone = ZoneId.of("America/Barbados")
        val now = epoch("2026-12-22T03:10:00Z")
        val midnight = epoch("2026-12-22T04:00:00Z")
        assertEquals(midnight, nextWidgetProjectionRefreshAt(emptyList(), now, true, zone))
        assertEquals(
            midnight,
            nextWidgetProjectionRefreshAt(listOf((midnight + 60000) to (midnight + 120000)), now, false, zone),
        )
    }

    @Test
    fun nextWidgetSkipsMinuteTicksForStaticLabelsButKeepsTodayAndSplitCountdowns() {
        val zone = ZoneId.of("America/New_York")
        val now = epoch("2026-03-09T01:00:25Z")
        val midnight = epoch("2026-03-09T04:00:00Z")
        val active = (now - 60000L) to (now + 600000L)
        val laterBlock = (now + 900000L) to (now + 1800000L)
        val tomorrow = midnight to (midnight + 3600000L)
        fun refresh(vararg slots: Pair<Long, Long>) =
            nextWidgetProjectionRefreshAt(slots.asList(), now, true, zone)

        assertEquals(midnight, refresh(tomorrow))
        assertEquals(active.second, refresh(active))
        assertEquals(active.second, refresh(active, tomorrow))
        assertEquals(now + 35000L, refresh(laterBlock, tomorrow))
        assertEquals(now + 35000L, refresh(active, laterBlock))
        assertEquals(now + 10000L, refresh(active.first to (now + 10000L), laterBlock))
    }

    @Test
    fun civilRolloverAccountsForOffsetChangesAndRetainsEarlierShiftEnd() {
        val zone = ZoneId.of("America/New_York")
        val now = epoch("2026-03-08T05:00:00Z")
        val tomorrow = epoch("2026-03-09T04:00:00Z")
        assertEquals(tomorrow, nextWidgetProjectionRefreshAt(emptyList(), now, false, zone))
        val end = now + 30000
        assertEquals(end, nextWidgetProjectionRefreshAt(listOf((now - 1) to end), now, false, zone))
    }

    @Test
    fun overnightShiftRollsOverOnceThenRefreshesAtItsEndAndStopsCountingDown() {
        val zone = ZoneId.of("America/Barbados")
        val midnight = epoch("2026-12-22T04:00:00Z")
        val end = epoch("2026-12-22T10:00:00Z")
        val shift = listOf(epoch("2026-12-22T02:00:00Z") to end)
        assertEquals(midnight, nextWidgetProjectionRefreshAt(shift, midnight - 1, false, zone))
        assertEquals(end, nextWidgetProjectionRefreshAt(shift, midnight, false, zone))
        assertEquals(
            epoch("2026-12-23T04:00:00Z"),
            nextWidgetProjectionRefreshAt(shift, end, true, zone),
        )
    }

    @Test
    fun standaloneClassAndDeadlineWidgetsRefreshBeforeTheirStart() {
        for (provider in listOf(NextClassWidgetProvider::class.java, DeadlineWidgetProvider::class.java)) {
            val types = installedWidgetTypes(
                idsForProvider = { if (it == provider) intArrayOf(17) else intArrayOf() },
                savedType = { _, defaultType -> defaultType },
            )
            val now = epoch("2026-12-27T13:07:45Z")
            assertEquals(
                now + 15_000L,
                nextWidgetRefreshAt(listOf((now + 600_000L) to (now + 900_000L)), now, hasCountdownWidget(types)),
            )
        }
    }

    @Test
    fun savedLayoutOverridesGenericProviderDefault() {
        val types = installedWidgetTypes(
            idsForProvider = { if (it == ScheduleWidgetProvider::class.java) intArrayOf(9) else intArrayOf() },
            savedType = { _, _ -> ScheduleWidgetConfigureActivity.TYPE_TODAY },
        )
        assertEquals(listOf(ScheduleWidgetConfigureActivity.TYPE_TODAY), types)
        assertEquals(false, hasCountdownWidget(types))
    }

    @Test
    fun reusedIdsCannotChangeTheAdvertisedFamilyOrItsRefreshSchedule() {
        for (provider in ScheduleWidgetProvider.widgetProviders) {
            if (provider == ScheduleWidgetProvider::class.java) continue
            val advertised = ScheduleWidgetProvider.defaultType(provider.name)
            val stale = if (advertised == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT)
                ScheduleWidgetConfigureActivity.TYPE_TODAY else ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT
            val types = installedWidgetTypes(
                idsForProvider = { if (it == provider) intArrayOf(41) else intArrayOf() },
                savedType = { _, _ -> stale },
            )
            assertEquals(provider.name, listOf(advertised), types)
            assertEquals(advertised == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT, hasCountdownWidget(types))
        }
    }

    @Test
    fun countdownRefreshRequirementTracksWidgetLayoutChanges() {
        assertEquals(false, hasCountdownWidget(emptyList()))
        assertEquals(false, hasCountdownWidget(listOf(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            ScheduleWidgetConfigureActivity.TYPE_WEEK,
        )))
        assertEquals(true, hasCountdownWidget(listOf(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
        )))
    }

    @Test
    fun requestsWidgetRefreshAfterTheAppPackageIsReplaced() {
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_MY_PACKAGE_REPLACED))
    }

    @Test
    fun refreshesAllWidgetsOnceForSystemTimeAndConfigurationChanges() {
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_DATE_CHANGED))
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_TIME_CHANGED))
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_TIMEZONE_CHANGED))
        assertEquals(true, shouldRefreshAllWidgets(Intent.ACTION_CONFIGURATION_CHANGED))
    }

    @Test
    fun selectsTheNextStartOrEndBoundary() {
        val now = 1_000L

        assertEquals(
            1_200L,
            nextWidgetRefreshAt(
                intervals = listOf(900L to 1_200L, 1_500L to 2_000L),
                nowMillis = now,
            ),
        )
    }

    @Test
    fun schedulesMinuteTicksForAVisibleNextEventCountdown() {
        assertEquals(
            60_000L,
            nextWidgetRefreshAt(
                intervals = listOf(120_000L to 180_000L),
                nowMillis = 1_000L,
                refreshCountdown = true,
            ),
        )
    }

    @Test
    fun keepsAnEventBoundaryEarlierThanTheNextCountdownTick() {
        assertEquals(
            30_000L,
            nextWidgetRefreshAt(
                intervals = listOf(30_000L to 180_000L),
                nowMillis = 1_000L,
                refreshCountdown = true,
            ),
        )
    }

    @Test
    fun doesNotAddMinuteTicksWhenOnlyNonCountdownWidgetsAreInstalled() {
        assertEquals(
            120_000L,
            nextWidgetRefreshAt(
                intervals = listOf(120_000L to 180_000L),
                nowMillis = 1_000L,
            ),
        )
    }

    @Test
    fun returnsNullWhenNoFutureBoundaryExists() {
        assertNull(
            nextWidgetRefreshAt(
                intervals = listOf(100L to 200L),
                nowMillis = 200L,
            ),
        )
    }
}

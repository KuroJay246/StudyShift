package app.shiftstudy.mobile

import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetSnapshotAcceptanceTest {
    private fun accepts(
        schema: Any? = 8,
        generated: Any? = "2030-12-31T23:59:59.123456Z",
        start: Any? = "2030-12-31",
        end: Any? = "2031-01-30",
        arrays: Set<String> = setOf("today", "upcoming", "week", "monthDays", "actualWorkSessions"),
    ) = acceptsWidgetSnapshot(schema, generated, start, end, arrays::contains)

    @Test
    fun explicitCoverageNoticeAllowsNoPartialProjections() {
        val marker = mapOf(
            "coverageIncomplete" to true, "generatedAtUtc" to "2030-12-31T23:59:59Z",
            "localDate" to "2030-12-31", "deviceTimeZoneId" to "UTC",
        )
        assertTrue(acceptsWidgetCoverageNotice(marker))
        assertTrue(acceptsWidgetCoverageNotice(marker - "deviceTimeZoneId"))
        assertFalse(acceptsWidgetCoverageNotice(marker + ("today" to listOf("partial"))))
        assertFalse(acceptsWidgetCoverageNotice(marker + ("localDate" to "2030-02-30")))
        assertFalse(acceptsWidgetCoverageNotice(marker - "generatedAtUtc"))
        assertFalse(acceptsWidgetCoverageNotice(marker + ("coverageIncomplete" to "true")))
    }

    @Test
    fun pendingSnapshotsCoalesceAndQueuedWritesCannotCrossReset() {
        val tasks = mutableListOf<() -> Unit>()
        val saved = mutableListOf<String>()
        val replies = mutableListOf<WidgetSaveOutcome>()
        var renders = 0
        val publisher = WidgetSnapshotPublisher({ tasks.add(it) }, { saved.add(it) }, { renders++; true })
        publisher.enqueue("old") { replies.add(it) }
        publisher.enqueue("new") { replies.add(it) }
        assertEquals(0, saved.size)
        tasks.single()()
        assertEquals(listOf("new"), saved)
        assertEquals(1, renders)
        assertEquals(listOf(WidgetSaveOutcome.SAVED, WidgetSaveOutcome.SAVED), replies)
        publisher.enqueue("abandoned") { replies.add(it) }
        publisher.invalidateBeforeReset()
        publisher.enqueue("empty") { replies.add(it) }
        tasks[1]()
        tasks[2]()
        assertEquals(listOf("new", "empty"), saved)
        assertEquals(listOf(WidgetSaveOutcome.RESET, WidgetSaveOutcome.SAVED), replies.takeLast(2))
    }

    @Test
    fun failedPersistenceSkipsRedrawWhileFailedLauncherPreservesCommit() {
        val replies = mutableListOf<WidgetSaveOutcome>()
        var draws = 0
        val publisher = WidgetSnapshotPublisher({ it() }, { it == "valid" }, { draws++; error("launcher") })
        publisher.enqueue("bad") { replies.add(it) }
        publisher.enqueue("valid") { replies.add(it) }
        assertEquals(1, draws)
        assertEquals(listOf(WidgetSaveOutcome.WRITE_FAILED, WidgetSaveOutcome.REDRAW_FAILED), replies)
    }

    @Test
    fun validCurrentAndLegacyEnvelopesAllowShortenedCoverageAndClockChanges() {
        assertTrue(accepts())
        assertTrue(accepts(end = "2030-12-31"))
        assertTrue(accepts(generated = "2029-01-01T12:00:00Z"))
        for (version in 4..7) {
            assertTrue(accepts(schema = version, arrays = setOf("today", "upcoming")))
        }
    }

    @Test
    fun rejectUnusableCoverageBeforeReplacingSavedSnapshot() {
        assertFalse(accepts(schema = 9))
        assertFalse(accepts(schema = 8.9))
        assertFalse(accepts(generated = null))
        assertFalse(accepts(generated = "broken"))
        assertFalse(accepts(start = "2030-02-29"))
        assertFalse(accepts(end = "2030-12-30"))
        assertFalse(accepts(end = null))
    }

    @Test
    fun missingProjectionsAreDifferentFromPresentEmptyLists() {
        assertFalse(accepts(arrays = setOf("today")))
        assertFalse(accepts(arrays = setOf("today", "upcoming")))
        assertFalse(accepts(schema = 7, arrays = setOf("upcoming")))
    }
}

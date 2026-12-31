package app.shiftstudy.mobile

import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MonthWidgetProjectionTest {
    @Test
    fun savedMonthExpiresEvenWhenAgendaStillCoversTheNextMonth() {
        val saved = LocalDate.of(2032, 12, 30)
        val tomorrow = saved.plusDays(1)
        val january = saved.plusDays(2)
        fun stale(type: Int, day: LocalDate) =
            isWidgetSnapshotStale(type, 8, day, saved, saved.plusDays(30))

        assertEquals(false, stale(ScheduleWidgetConfigureActivity.TYPE_MONTH, tomorrow))
        assertEquals(true, stale(ScheduleWidgetConfigureActivity.TYPE_MONTH, january))
        assertEquals(false, stale(ScheduleWidgetConfigureActivity.TYPE_TODAY, january))
    }

    @Test
    fun monthGridStartsOnMondayAndPadsOutsideDates() {
        val cells = monthWidgetCells(2026, 3)
        assertEquals(42, cells.size)
        assertEquals(LocalDate.of(2026, 3, 1), cells[6])
        assertEquals(LocalDate.of(2026, 3, 31), cells[36])
        assertNull(cells[0])
        assertNull(cells[41])
    }

    @Test
    fun monthGridHandlesLeapMonthAndFebruaryStartingTuesday() {
        val cells = monthWidgetCells(2028, 2)
        assertEquals(LocalDate.of(2028, 2, 1), cells[1])
        assertEquals(LocalDate.of(2028, 2, 29), cells[29])
        assertNull(cells[0])
    }

    @Test
    fun monthAndWorkSummaryAreSelectableWidgetLayouts() {
        assertEquals(240, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_MONTH))
        assertEquals(176, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY))
        assertEquals(ScheduleWidgetConfigureActivity.TYPE_MONTH, ScheduleWidgetProvider.defaultType(MonthWidgetProvider::class.java.name))
        assertEquals(ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY, ScheduleWidgetProvider.defaultType(WorkSummaryWidgetProvider::class.java.name))
        assertEquals(true, isSupportedWidgetSnapshotSchema(8))
    }

    @Test
    fun monthIndicatorsRespectTheSelectedEventCategory() {
        val counts = mapOf("work" to 2, "classSession" to 2, "deadline" to 1)

        assertEquals(5, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_ALL))
        assertEquals(2, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_WORK))
        assertEquals(3, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_STUDY))
        assertEquals(2, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_CLASSES))
        assertEquals(1, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_DEADLINES))
    }

    @Test
    fun todayHighlightComesFromTheCurrentDateNotAStaleProjectionFlag() {
        val today = LocalDate.of(2026, 12, 3)
        assertEquals(true, isMonthWidgetToday(today, today))
        assertEquals(false, isMonthWidgetToday(today.minusDays(1), today))
    }
}

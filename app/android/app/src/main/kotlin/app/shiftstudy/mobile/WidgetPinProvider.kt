package app.shiftstudy.mobile

internal object WidgetPinProvider {
    data class Target(val packageName: String, val className: String)

    fun className(family: String): String = when (family) {
        "nextEvent" -> "app.shiftstudy.mobile.ScheduleWidgetProvider"
        "today" -> "app.shiftstudy.mobile.TodayWidgetProvider"
        "expandedToday" -> "app.shiftstudy.mobile.ExpandedTodayWidgetProvider"
        "week" -> "app.shiftstudy.mobile.WeekWidgetProvider"
        "nextClass" -> "app.shiftstudy.mobile.NextClassWidgetProvider"
        "upcomingDeadline" -> "app.shiftstudy.mobile.DeadlineWidgetProvider"
        "monthCalendar" -> "app.shiftstudy.mobile.MonthWidgetProvider"
        "workSummary" -> "app.shiftstudy.mobile.WorkSummaryWidgetProvider"
        else -> throw IllegalArgumentException("Unknown widget family")
    }

    fun target(packageName: String, family: String) = Target(packageName, className(family))
}

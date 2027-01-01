package app.shiftstudy.mobile

/** Copy for the dedicated family widgets whose compact layout cannot be changed. */
internal fun widgetFixedFamilyLayoutMessage(
    content: Int,
    type: Int = ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
): String = when (type) {
    ScheduleWidgetConfigureActivity.TYPE_MONTH ->
        "This widget shows your month calendar. Resize it on your Home screen."
    ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY ->
        "This widget shows your work summary. Resize it on your Home screen."
    ScheduleWidgetConfigureActivity.TYPE_TODAY ->
        "This widget shows today’s schedule. Resize it on your Home screen."
    ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY ->
        "This widget shows more of today’s schedule. Resize it on your Home screen."
    ScheduleWidgetConfigureActivity.TYPE_WEEK ->
        "This widget shows your week at a glance. Resize it on your Home screen."
    else -> when (content) {
    ScheduleWidgetConfigureActivity.CONTENT_CLASSES ->
        "This widget shows your next class. Resize it on your Home screen."
    ScheduleWidgetConfigureActivity.CONTENT_DEADLINES ->
        "This widget shows your next deadline. Resize it on your Home screen."
    else -> "This widget shows your next event. Resize it on your Home screen."
    }
}

/** Short explanation for the fixed content scope used by dedicated widget families. */
internal fun widgetFixedFamilyContentMessage(content: Int): String = when (content) {
    ScheduleWidgetConfigureActivity.CONTENT_WORK ->
        "This widget always shows your work hours."
    ScheduleWidgetConfigureActivity.CONTENT_CLASSES ->
        "This widget always shows the next class."
    ScheduleWidgetConfigureActivity.CONTENT_DEADLINES ->
        "This widget always shows the next deadline."
    else -> "This widget includes all schedule categories."
}

/** The family name stays accurate even though class/deadline cards share the next-event layout. */
internal fun widgetConfigurationTypeLabel(type: Int, content: Int, fallback: String): String =
    if (type == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) {
        when (content) {
            ScheduleWidgetConfigureActivity.CONTENT_CLASSES -> "Next class · 2 × 2"
            ScheduleWidgetConfigureActivity.CONTENT_DEADLINES -> "Upcoming deadline · 2 × 2"
            ScheduleWidgetConfigureActivity.CONTENT_PLANS -> "Next plan · 2 × 2"
            ScheduleWidgetConfigureActivity.CONTENT_WORK -> "Next shift · 2 × 2"
            else -> fallback
        }
    } else fallback

/** Short explanation shown under each selectable layout in widget setup. */
internal fun widgetConfigurationTypeExplanation(type: Int): String = when (type) {
    ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT -> "One clear look at the next event"
    ScheduleWidgetConfigureActivity.TYPE_TODAY -> "Your next items for today"
    ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY -> "More of today’s schedule"
    ScheduleWidgetConfigureActivity.TYPE_WEEK -> "A clear overview of the whole week"
    ScheduleWidgetConfigureActivity.TYPE_MONTH -> "See dates and events across the month"
    ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> "A quick view of your work hours"
    else -> "A compact StudyShift schedule summary"
}

/** New generic Schedule widgets offer the two schedule views in the owner spec.
 * Keep a previously saved legacy layout selectable so editing stays reversible.
 */
internal fun widgetLayoutChoices(providerKey: String, selectedType: Int): List<Int> =
    if (providerKey != "schedule") {
        emptyList()
    } else {
        (listOf(
            ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
        ) + listOf(selectedType).filter { it !in 0..1 }).distinct()
    }

/**
 * State for background-preset controls that cannot affect glass or transparent widgets.
 * Keep the disabled reason available to TalkBack as well as visible in the UI.
 */
internal data class WidgetBackgroundChoiceState(
    val enabled: Boolean,
    val alpha: Float,
    val contentDescription: String,
)

internal fun widgetBackgroundChoiceState(
    label: String,
    appearance: Int,
    selected: Boolean = false,
): WidgetBackgroundChoiceState {
    val selectedLabel = if (selected) "$label, selected" else label
    val appearanceLabel = when (appearance) {
        ScheduleWidgetConfigureActivity.APPEARANCE_GLASS -> "Glass"
        ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT -> "Transparent"
        else -> null
    }
    return if (appearanceLabel == null) {
        WidgetBackgroundChoiceState(true, 1f, selectedLabel)
    } else {
        WidgetBackgroundChoiceState(
            enabled = false,
            alpha = 0.45f,
            contentDescription = "$selectedLabel, unavailable with $appearanceLabel appearance",
        )
    }
}

/** Concise detail copy for the setup preview, including its empty state. */
internal fun widgetFixedFamilyPreviewDetail(content: Int, hasEvent: Boolean): String = when (content) {
    ScheduleWidgetConfigureActivity.CONTENT_CLASSES ->
        if (hasEvent) "Next class" else "Add a class to see the next one here."
    ScheduleWidgetConfigureActivity.CONTENT_DEADLINES ->
        if (hasEvent) "Upcoming deadline" else "Add a deadline to see it here."
    else -> if (hasEvent) "Your next schedule event" else "Nothing scheduled yet"
}

// Reserve space for system bars, actions and at least three settings rows.
internal fun pinWidgetPreview(heightDp: Int, fontScale: Float, allocatedHeightDp: Int): Boolean =
    fontScale <= 1.3f && heightDp >= 680 && allocatedHeightDp.coerceAtLeast(240) <= heightDp - 420

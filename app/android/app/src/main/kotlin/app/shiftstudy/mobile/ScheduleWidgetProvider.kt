package app.shiftstudy.mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.text.format.DateFormat
import android.util.SizeF
import android.view.View
import android.view.Gravity
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Base64
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal fun widgetTimeFormatter(use24Hour: Boolean): DateTimeFormatter =
    DateTimeFormatter.ofPattern(if (use24Hour) "HH:mm" else "h:mm a")

internal fun widgetTapDestination(tab: String, row: Pair<String, String>?, privacy: Boolean): String {
    if (privacy || row == null) return tab
    val (id, date) = row
    if (id.isBlank() || id.any { it.code < 32 } || runCatching { LocalDate.parse(date) }.isFailure) return tab
    return "event/$tab/$date/$id"
}

// Android ignores extras when comparing PendingIntents. Keep an older
// launcher frame tied to its original row without putting IDs into a URI.
internal fun widgetTapIdentity(target: String): String =
    "app.shiftstudy.widget." + Base64.getUrlEncoder().withoutPadding().encodeToString(
        MessageDigest.getInstance("SHA-256").digest(target.toByteArray(Charsets.UTF_8)),
    )

internal fun nextProjectionKey(contentFilter: Int): String = when (contentFilter) {
    ScheduleWidgetConfigureActivity.CONTENT_WORK -> "work"
    ScheduleWidgetConfigureActivity.CONTENT_STUDY -> "study"
    ScheduleWidgetConfigureActivity.CONTENT_CLASSES -> "class"
    ScheduleWidgetConfigureActivity.CONTENT_DEADLINES -> "deadline"
    ScheduleWidgetConfigureActivity.CONTENT_PLANS -> "personal"
    else -> "all"
}

internal fun matchesWidgetContentFilter(contentFilter: Int, kind: String): Boolean = when (contentFilter) {
    ScheduleWidgetConfigureActivity.CONTENT_WORK -> kind == "work"
    ScheduleWidgetConfigureActivity.CONTENT_STUDY -> kind == "classSession" || kind == "deadline"
    ScheduleWidgetConfigureActivity.CONTENT_CLASSES -> kind == "classSession"
    ScheduleWidgetConfigureActivity.CONTENT_DEADLINES -> kind == "deadline"
    ScheduleWidgetConfigureActivity.CONTENT_PLANS -> kind == "personal"
    else -> true
}

internal fun monthWidgetEventCount(
    eventCounts: Map<String, Int>,
    contentFilter: Int,
): Int {
    val work = (eventCounts["work"] ?: 0).coerceAtLeast(0)
    val classes = (eventCounts["classSession"] ?: 0).coerceAtLeast(0)
    val deadlines = (eventCounts["deadline"] ?: 0).coerceAtLeast(0)
    val plans = (eventCounts["personal"] ?: 0).coerceAtLeast(0)
    return when (contentFilter) {
        ScheduleWidgetConfigureActivity.CONTENT_WORK -> work
        ScheduleWidgetConfigureActivity.CONTENT_STUDY -> classes + deadlines
        ScheduleWidgetConfigureActivity.CONTENT_CLASSES -> classes
        ScheduleWidgetConfigureActivity.CONTENT_DEADLINES -> deadlines
        ScheduleWidgetConfigureActivity.CONTENT_PLANS -> plans
        else -> work + classes + deadlines + plans
    }
}

internal fun isMonthWidgetToday(date: LocalDate, today: LocalDate): Boolean =
    date == today

internal fun isSupportedWidgetSnapshotSchema(version: Int): Boolean = version in 4..8

internal fun isWidgetSnapshotStale(
    widgetType: Int,
    schemaVersion: Int,
    today: LocalDate,
    coverageStart: LocalDate,
    coverageEnd: LocalDate,
): Boolean =
    today.isBefore(coverageStart) || today.isAfter(coverageEnd) ||
        (schemaVersion < 5 && today != coverageStart) ||
        // The rolling agenda can extend beyond the one calendar grid and
        // the one Monday-to-Sunday work summary published by Dart.
        (widgetType == ScheduleWidgetConfigureActivity.TYPE_MONTH &&
            java.time.YearMonth.from(today) != java.time.YearMonth.from(coverageStart)) ||
        (widgetType == ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY &&
            today.isAfter(coverageStart.plusDays(7L - coverageStart.dayOfWeek.value)))

internal fun monthWidgetCells(year: Int, month: Int): List<LocalDate?> {
    val first = LocalDate.of(year, month, 1)
    val leading = first.dayOfWeek.value - 1
    return List(42) { index ->
        val date = first.plusDays((index - leading).toLong())
        date.takeIf { it.monthValue == month }
    }
}

// A launcher can reuse a removed widget's numerical ID. Only the original
// generic provider allows a saved layout to override its advertised family.
internal fun widgetTypeForProvider(providerClassName: String, savedType: Int): Int {
    val valid = savedType in ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT..ScheduleWidgetConfigureActivity.TYPE_LAST
    if (providerClassName.isBlank() && valid) return savedType
    return ScheduleWidgetProvider.fixedConfigurationType(providerClassName, hasSavedType = valid)
        ?: savedType
}

internal fun widgetContentForProvider(providerClassName: String, savedContent: Int?): Int =
    ScheduleWidgetProvider.fixedContent(providerClassName)
        ?: savedContent
        ?: ScheduleWidgetConfigureActivity.CONTENT_ALL

internal object WidgetBackgroundPreset {
    const val THEME = 0
    const val WHITE = 1
    const val NAVY = 2
    const val BLUE = 3
    const val TEAL = 4
    const val VIOLET = 5
    const val AMBER = 6
    const val LAST = AMBER
}

internal const val WIDGET_BACKGROUND_MIN_OPACITY = 50
internal const val WIDGET_BACKGROUND_MAX_OPACITY = 100

internal data class WidgetTextPalette(val primary: Int, val secondary: Int)

internal data class WidgetConfigurationPreview(
    val type: Int,
    val content: Int,
    val appearance: Int,
    val background: Int,
    val opacity: Int,
    val privacy: Boolean = false,
)

internal fun widgetConfigurationPreviewHeightDp(type: Int): Int = when (type) {
    ScheduleWidgetConfigureActivity.TYPE_TODAY,
    ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> 176
    ScheduleWidgetConfigureActivity.TYPE_WEEK -> 240
    ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY -> 200
    ScheduleWidgetConfigureActivity.TYPE_MONTH -> 240
    else -> 160
}

/** Aspect ratio used to preview the selected launcher layout without stretching it across the settings page. */
internal fun widgetConfigurationPreviewBounds(type: Int, maxWidthDp: Float = Float.MAX_VALUE): ScheduleWidgetPreviewBounds {
    val safeWidth = maxWidthDp.takeIf { it.isFinite() && it > 0f } ?: 110f
    val aspectRatio = when (type) {
        ScheduleWidgetConfigureActivity.TYPE_TODAY,
        ScheduleWidgetConfigureActivity.TYPE_WEEK,
        ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> 2f
        ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY -> 4f / 3f
        else -> 1f
    }
    val height = minOf(widgetConfigurationPreviewHeightDp(type).toFloat(), safeWidth / aspectRatio)
    return ScheduleWidgetPreviewBounds(widthDp = height * aspectRatio, heightDp = height)
}

internal fun clampWidgetBackgroundOpacity(opacityPercent: Int): Int =
    opacityPercent.coerceIn(WIDGET_BACKGROUND_MIN_OPACITY, WIDGET_BACKGROUND_MAX_OPACITY)

internal fun widgetBackgroundPresetColor(preset: Int): Int = when (preset) {
    WidgetBackgroundPreset.WHITE -> 0xFFFFFFFF.toInt()
    WidgetBackgroundPreset.NAVY -> 0xFF0B1F5B.toInt()
    WidgetBackgroundPreset.BLUE -> 0xFF0D5BFF.toInt()
    WidgetBackgroundPreset.TEAL -> 0xFF00796B.toInt()
    WidgetBackgroundPreset.VIOLET -> 0xFF6D28D9.toInt()
    WidgetBackgroundPreset.AMBER -> 0xFF9A5B00.toInt()
    else -> 0xFF10213C.toInt()
}

internal fun widgetBackgroundPresetDrawable(preset: Int): Int? = when (preset) {
    WidgetBackgroundPreset.WHITE -> R.drawable.studyshift_widget_background_white
    WidgetBackgroundPreset.NAVY -> R.drawable.studyshift_widget_background_navy
    WidgetBackgroundPreset.BLUE -> R.drawable.studyshift_widget_background_blue
    WidgetBackgroundPreset.TEAL -> R.drawable.studyshift_widget_background_teal
    WidgetBackgroundPreset.VIOLET -> R.drawable.studyshift_widget_background_violet
    WidgetBackgroundPreset.AMBER -> R.drawable.studyshift_widget_background_amber
    else -> null
}

internal fun widgetTextPaletteForBackground(preset: Int): WidgetTextPalette =
    if (preset == WidgetBackgroundPreset.WHITE) {
        WidgetTextPalette(primary = 0xFF0F172A.toInt(), secondary = 0xFF475569.toInt())
    } else {
        WidgetTextPalette(primary = 0xFFF8FAFF.toInt(), secondary = 0xFFE2E8F0.toInt())
    }

/** Category labels need darker ink on light widget surfaces to remain legible. */
internal fun widgetCategoryColor(kind: String, onLightSurface: Boolean): Int = when (kind) {
    "work" -> if (onLightSurface) 0xFF1D4ED8.toInt() else 0xFF93C5FD.toInt()
    "classSession" -> if (onLightSurface) 0xFF6D28D9.toInt() else 0xFFC4B5FD.toInt()
    "personal" -> if (onLightSurface) 0xFF0F766E.toInt() else 0xFF5EEAD4.toInt()
    "deadline" -> if (onLightSurface) 0xFF92400E.toInt() else 0xFFFBBF24.toInt()
    else -> if (onLightSurface) 0xFF475569.toInt() else 0xFFE2E8F0.toInt()
}

open class ScheduleWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        ScheduleWidgetRefreshScheduler.refreshAndReschedule(context, appWidgetIds)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: android.os.Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, manager, appWidgetId, newOptions)
        // A resize can race with launcher removal. Keep the next boundary
        // even when this instance no longer accepts a view.
        ScheduleWidgetRefreshScheduler.refreshAndReschedule(context, intArrayOf(appWidgetId))
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        ScheduleWidgetViews.discard(appWidgetIds)
        val preferences = context.getSharedPreferences(
            ScheduleWidgetConfigureActivity.PREFERENCES,
            Context.MODE_PRIVATE,
        )
        preferences.edit().also { editor ->
            appWidgetIds.forEach { widgetId ->
                editor.remove(ScheduleWidgetConfigureActivity.contentKey(widgetId))
                editor.remove(ScheduleWidgetConfigureActivity.privacyKey(widgetId))
                editor.remove(ScheduleWidgetConfigureActivity.appearanceKey(widgetId))
                editor.remove(ScheduleWidgetConfigureActivity.backgroundKey(widgetId))
                editor.remove(ScheduleWidgetConfigureActivity.backgroundOpacityKey(widgetId))
                editor.remove(ScheduleWidgetConfigureActivity.typeKey(widgetId))
            }
        }.apply()
        // Re-evaluate the shared alarm without redrawing deleted IDs or
        // allowing a rejected alarm request to escape the receiver.
        ScheduleWidgetRefreshScheduler.refreshAndReschedule(context, intArrayOf(), deletedIds = appWidgetIds)
        super.onDeleted(context, appWidgetIds)
    }

    companion object {
        fun defaultType(providerClassName: String): Int = when (providerClassName) {
            TodayWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.TYPE_TODAY
            ExpandedTodayWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY
            WeekWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.TYPE_WEEK
            MonthWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.TYPE_MONTH
            WorkSummaryWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY
            else -> ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT
        }

        fun defaultContent(providerClassName: String): Int = when (providerClassName) {
            NextClassWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_CLASSES
            DeadlineWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_DEADLINES
            WorkSummaryWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_WORK
            else -> ScheduleWidgetConfigureActivity.CONTENT_ALL
        }

        fun fixedContent(providerClassName: String): Int? = when (providerClassName) {
            NextClassWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_CLASSES
            DeadlineWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_DEADLINES
            WorkSummaryWidgetProvider::class.java.name -> ScheduleWidgetConfigureActivity.CONTENT_WORK
            else -> null
        }

        /** New launcher entries stay aligned with their advertised family and size. */
        fun fixedConfigurationType(providerClassName: String, hasSavedType: Boolean): Int? =
            if (providerClassName == ScheduleWidgetProvider::class.java.name && hasSavedType) {
                null // Existing generic widgets keep their previously configurable layout.
            } else {
                defaultType(providerClassName)
            }

        val widgetProviders = listOf(
            ScheduleWidgetProvider::class.java,
            TodayWidgetProvider::class.java,
            ExpandedTodayWidgetProvider::class.java,
            WeekWidgetProvider::class.java,
            NextClassWidgetProvider::class.java,
            DeadlineWidgetProvider::class.java,
            MonthWidgetProvider::class.java,
            WorkSummaryWidgetProvider::class.java,
        )
    }
}

class TodayWidgetProvider : ScheduleWidgetProvider()

class ExpandedTodayWidgetProvider : ScheduleWidgetProvider()

class WeekWidgetProvider : ScheduleWidgetProvider()

class NextClassWidgetProvider : ScheduleWidgetProvider()

class DeadlineWidgetProvider : ScheduleWidgetProvider()

class MonthWidgetProvider : ScheduleWidgetProvider()

class WorkSummaryWidgetProvider : ScheduleWidgetProvider()

internal fun launcherWidgetBounds(context: Context, options: Bundle): ScheduleWidgetPreviewBounds {
    val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    val legacy = widgetOrientationBounds(
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH),
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH),
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT),
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT),
        landscape,
    )
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return legacy
    @Suppress("DEPRECATION")
    val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
    return closestWidgetAllocation(legacy, sizes.orEmpty().map {
        ScheduleWidgetPreviewBounds(it.width, it.height)
    }, landscape)
}

internal object ScheduleWidgetViews {
    private val dateFormatter = DateTimeFormatter.ofPattern("EEE, MMM d")
    private fun timeFormatter(context: Context): DateTimeFormatter =
        widgetTimeFormatter(DateFormat.is24HourFormat(context))

    private val publications = WidgetPublicationGate()

    fun discard(ids: IntArray) = publications.discard(ids)

    fun update(context: Context, manager: AppWidgetManager, widgetId: Int) =
        publications.publish(
            widgetId,
            prepare = { prepareUpdate(context, manager, widgetId) },
            submit = { manager.updateAppWidget(widgetId, it()) },
        )

    private fun readSnapshot(context: Context): String? =
        context.getSharedPreferences("shift_study_widget", Context.MODE_PRIVATE)
            .getString("schedule_snapshot_v1", null)

    private fun renderTime() = WidgetRenderTime(
        Instant.now(), SystemClock.elapsedRealtime(), ZoneId.systemDefault(),
    )

    private fun prepareUpdate(
        context: Context,
        manager: AppWidgetManager,
        widgetId: Int,
    ): () -> RemoteViews {
        val options = manager.getAppWidgetOptions(widgetId)
        // All size variants in one launcher payload use the same saved data and clock.
        val snapshot = readSnapshot(context)
        val time = renderTime()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) {
                val layouts = sizes.associateWith { size ->
                    prepareRender(context, widgetId, size.width, size.height, snapshot, time)
                }
                return { RemoteViews(layouts.mapValues { it.value() }) }
            }
        }

        val allocation = launcherWidgetBounds(context, options)
        val (width, height) = scheduleWidgetPreviewBounds(
            allocation.widthDp, allocation.heightDp, 110f, 110f,
        )
        return prepareRender(context, widgetId, width, height, snapshot, time)
    }

    fun renderConfigurationPreview(
        context: Context,
        widgetId: Int,
        widthDp: Float,
        heightDp: Float,
        preview: WidgetConfigurationPreview,
    ): RemoteViews = prepareRender(context, widgetId, widthDp, heightDp, readSnapshot(context), renderTime(), preview)()

    private fun prepareRender(
        context: Context,
        widgetId: Int,
        widthDp: Float,
        heightDp: Float,
        snapshot: String?,
        time: WidgetRenderTime,
        preview: WidgetConfigurationPreview? = null,
    ): () -> RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.schedule_widget)
        val instancePreferences = context.getSharedPreferences(
            ScheduleWidgetConfigureActivity.PREFERENCES,
            Context.MODE_PRIVATE,
        )
        val appWidgetManager = AppWidgetManager.getInstance(context)
        val providerClassName = appWidgetManager.getAppWidgetInfo(widgetId)?.provider?.className.orEmpty()
        val contentKey = ScheduleWidgetConfigureActivity.contentKey(widgetId)
        val savedContent = if (instancePreferences.contains(contentKey)) {
            instancePreferences.getInt(contentKey, ScheduleWidgetConfigureActivity.CONTENT_ALL)
        } else {
            null
        }
        val contentFilter = widgetContentForProvider(providerClassName, preview?.content ?: savedContent)
        val privacy = preview?.privacy ?: instancePreferences.getBoolean(
            ScheduleWidgetConfigureActivity.privacyKey(widgetId), false,
        )
        val widgetType = preview?.type ?: widgetTypeForProvider(
            providerClassName,
            instancePreferences.getInt(
                ScheduleWidgetConfigureActivity.typeKey(widgetId),
                ScheduleWidgetProvider.defaultType(providerClassName),
            ),
        )
        val appearance = preview?.appearance ?: instancePreferences.getInt(
            ScheduleWidgetConfigureActivity.appearanceKey(widgetId),
            ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM,
        )
        val backgroundPreset = (preview?.background ?: instancePreferences.getInt(
            ScheduleWidgetConfigureActivity.backgroundKey(widgetId),
            WidgetBackgroundPreset.THEME,
        )).coerceIn(WidgetBackgroundPreset.THEME..WidgetBackgroundPreset.LAST)
        val backgroundOpacity = clampWidgetBackgroundOpacity(
            preview?.opacity ?: instancePreferences.getInt(
                    ScheduleWidgetConfigureActivity.backgroundOpacityKey(widgetId),
                    ScheduleWidgetConfigureActivity.DEFAULT_WIDGET_BACKGROUND_OPACITY,
                ),
        )
        val customTextPalette = if (
            backgroundPreset != WidgetBackgroundPreset.THEME &&
            appearance != ScheduleWidgetConfigureActivity.APPEARANCE_GLASS &&
            appearance != ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT
        ) widgetTextPaletteForBackground(backgroundPreset) else null
        val systemThemeAdaptiveText = appearance == ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM &&
            backgroundPreset == WidgetBackgroundPreset.THEME
        // Use the launcher's measured bounds. Samsung's 4x2 widget is only
        // about 179dp tall; a 220dp cutoff incorrectly made it look compact.
        val layout = scheduleWidgetLayoutForType(
            widgetType, widthDp, heightDp, context.resources.configuration.fontScale,
        )
        val compact = layout == ScheduleWidgetLayout.COMPACT
        val shortWide = layout == ScheduleWidgetLayout.SHORT_WIDE
        val tallNarrow = layout == ScheduleWidgetLayout.TALL_NARROW
        var textScale = scheduleWidgetTextScaleForType(widgetType, layout)
        val shortEmptyCopy = scheduleWidgetUsesCompactEmptyCopy(widthDp, layout)
        val paddingDp = if (scheduleWidgetShowsSecondTodayEvent(widgetType, layout)) 12 else when (layout) {
            ScheduleWidgetLayout.COMPACT, ScheduleWidgetLayout.SHORT_WIDE -> 10
            ScheduleWidgetLayout.TALL_NARROW -> 12
            ScheduleWidgetLayout.EXPANDED -> 16
            ScheduleWidgetLayout.TALL_EXPANDED -> 12
        }
        val paddingPx = (paddingDp * context.resources.displayMetrics.density).toInt()
        views.setViewPadding(R.id.widget_card, paddingPx, paddingPx, paddingPx, paddingPx)

        val systemDark = (context.resources.configuration.uiMode and
            android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        val onLightSurface = when {
            customTextPalette != null -> backgroundPreset == WidgetBackgroundPreset.WHITE
            appearance == ScheduleWidgetConfigureActivity.APPEARANCE_LIGHT -> true
            appearance == ScheduleWidgetConfigureActivity.APPEARANCE_DARK -> false
            else -> !systemDark
        }
        // Saturated custom cards keep their high-contrast neutral label ink.
        val categoryOverrideColor = if (customTextPalette != null &&
            backgroundPreset != WidgetBackgroundPreset.WHITE
        ) customTextPalette.secondary else null
        when (appearance) {
            ScheduleWidgetConfigureActivity.APPEARANCE_LIGHT -> {
                views.setInt(R.id.widget_card_background, "setBackgroundResource", R.drawable.studyshift_widget_light_background)
                setTextColors(views, Color.rgb(15, 23, 42), Color.rgb(71, 85, 105))
            }
            ScheduleWidgetConfigureActivity.APPEARANCE_DARK -> {
                views.setInt(R.id.widget_card_background, "setBackgroundResource", R.drawable.studyshift_widget_dark_background)
                setTextColors(views, Color.rgb(248, 250, 255), Color.rgb(184, 198, 222))
            }
            ScheduleWidgetConfigureActivity.APPEARANCE_GLASS -> {
                views.setInt(
                    R.id.widget_card_background,
                    "setBackgroundResource",
                    if (systemDark) R.drawable.studyshift_widget_glass_dark_background
                    else R.drawable.studyshift_widget_glass_light_background,
                )
                if (systemDark) setTextColors(views, Color.WHITE, Color.rgb(226, 232, 240))
                else setTextColors(views, Color.rgb(15, 23, 42), Color.rgb(51, 65, 85))
            }
            ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT -> {
                views.setInt(R.id.widget_card_background, "setBackgroundColor", Color.TRANSPARENT)
                val savedTheme = context.getSharedPreferences("startup_appearance", Context.MODE_PRIVATE)
                    .getString("theme", "system") ?: "system"
                val darkTextBackground = when (savedTheme) {
                    "dark" -> true
                    "light" -> false
                    else -> systemDark
                }
                if (darkTextBackground) {
                    setTextColors(views, Color.WHITE, Color.rgb(226, 232, 240))
                } else {
                    setTextColors(views, Color.rgb(15, 23, 42), Color.rgb(51, 65, 85))
                }
            }
        }
        if (appearance != ScheduleWidgetConfigureActivity.APPEARANCE_GLASS &&
            appearance != ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT
        ) {
            widgetBackgroundPresetDrawable(backgroundPreset)?.let { drawable ->
                views.setInt(R.id.widget_card_background, "setBackgroundResource", drawable)
                customTextPalette?.let { setTextColors(views, it.primary, it.secondary) }
            }
        }
        views.setFloat(
            R.id.widget_card_background,
            "setAlpha",
            if (appearance == ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT) 1f
            else backgroundOpacity / 100f,
        )

        val content = runCatching { snapshot.takeUnless { privacy }?.let(::JSONObject) }
            .getOrNull()
            ?.takeIf { isSupportedWidgetSnapshotSchema(it.optInt("schemaVersion")) || it.isWidgetCoverageNotice() }
        val generatedAt = content?.optString("generatedAtUtc")
            ?.let { runCatching { Instant.parse(it) }.getOrNull() }
        val unavailable = content == null || generatedAt == null
        val today = time.today
        val zone = time.zone
        val coverageStart = content?.optString("localDate")
            ?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        val coverageEnd = content?.optString("throughDate")
            ?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        val schemaVersion = content?.optInt("schemaVersion") ?: 0
        // Version 5 and later carry each occurrence's local date, so a native refresh
        // can move through the saved 30-day projection after midnight without
        // displaying yesterday's count or next event. Older projections only
        // describe today's list and must not be guessed across a date change.
        val incomplete = content?.optBoolean("coverageIncomplete") == true
        val stale = incomplete || !matchesWidgetZone(content?.optString("deviceTimeZoneId"), zone) ||
            coverageStart == null || coverageEnd == null ||
            isWidgetSnapshotStale(widgetType, schemaVersion, today, coverageStart, coverageEnd)
        val nowMillis = time.nowMillis
        val weekProjection = content?.optJSONArray("week")
        val dayStart = time.dayStart
        val dayEnd = time.dayEnd
        val upcoming = content?.optJSONArray("upcoming")
        val projectedEvents = buildList {
            projectedWidgetEventLists.forEach { key ->
                val events = content?.optJSONArray(key) ?: return@forEach
                for (index in 0 until events.length()) {
                    events.optJSONObject(index)?.let { add(it) }
                }
            }
        }
        val openSessionDates = content?.optJSONObject("openSessionDates")
        val unscheduledActualEvents = content?.optJSONArray("actualWorkSessions")
            ?.let { sessions ->
                (0 until sessions.length()).mapNotNull { index ->
                    val session = sessions.optJSONObject(index) ?: return@mapNotNull null
                    val actualWork = parseActualWork(session) ?: return@mapNotNull null
                    if (!actualWork.unscheduled) return@mapNotNull null
                    widgetStandaloneEvent(
                        index, actualWork, today, openSessionDates?.optString(index.toString()),
                    )
                }
            }.orEmpty()
        val projectedSchedule = projectedEvents.mapNotNull(::parseWidgetEvent)
        fun weekEvents() = weekProjection?.let { history ->
            (0 until history.length()).mapNotNull { index ->
                history.optJSONObject(index)?.let(::parseWidgetEvent)
            }
        }.orEmpty()
        val remainingToday = todayWidgetEvents(
            events = projectedSchedule + unscheduledActualEvents,
            today = today,
            nowMillis = nowMillis,
            dayStartMillis = dayStart,
            dayEndMillis = dayEnd,
            contentFilter = contentFilter,
            limit = if (isTodayScheduleWidgetType(widgetType) ||
                widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT
            ) {
                // Count the full agenda and keep a day-off fallback alongside all-day deadlines.
                Int.MAX_VALUE
            } else {
                1
            },
        )
        val todayEvents = if (isTodayScheduleWidgetType(widgetType)) {
            withCompletedToday(remainingToday, projectedSchedule + weekEvents(), today, contentFilter)
        } else remainingToday
        // Completed standalone sessions have a stable ID and civil date in
        // weekly history. The active-session projection may omit both.
        val completedToday = if (isTodayScheduleWidgetType(widgetType) && todayEvents.isEmpty()) {
            completedTodayCount(projectedSchedule, today, contentFilter, weekEvents())
        } else 0
        views.setInt(
            R.id.widget_card,
            "setGravity",
            when (scheduleWidgetContentAlignment(widgetType, todayEvents.isNotEmpty(), layout)) {
                ScheduleWidgetContentAlignment.CENTER_VERTICAL -> Gravity.CENTER_VERTICAL
                ScheduleWidgetContentAlignment.TOP -> Gravity.TOP
            },
        )
        fun matchesFilter(event: JSONObject): Boolean =
            matchesWidgetContentFilter(contentFilter, event.optString("kind"))
        var todayCount = content?.optJSONArray("today")?.let { events ->
            todayWidgetEventCount(
                events = (0 until events.length()).mapNotNull { index ->
                    events.optJSONObject(index)?.let(::parseWidgetEvent)
                },
                today = today,
                contentFilter = contentFilter,
            )
        } ?: 0
        var next: JSONObject? = null
        var nextStart = Long.MAX_VALUE
        var nextEnd = Long.MAX_VALUE
        var ongoing = false
        if (upcoming != null && !stale) {
            // The snapshot's `today` list includes earlier events from its
            // original date. `upcoming` is for projecting a later date after
            // midnight and may omit already-ended work from the same day.
            if (schemaVersion >= 5 && today != coverageStart) {
                todayCount = todayWidgetEventCount(
                    events = (0 until upcoming.length()).mapNotNull { index ->
                        upcoming.optJSONObject(index)?.let(::parseWidgetEvent)
                    },
                    today = today,
                    contentFilter = contentFilter,
                )
            }
            for (index in 0 until upcoming.length()) {
                val event = upcoming.optJSONObject(index) ?: continue
                if (event.optBoolean("isCompleted")) continue
                if (!matchesFilter(event)) continue
                // An all-day day off is useful in Today's list, but it is not
                // a timed event that should hide the next upcoming shift.
                if (event.optBoolean("isDayOff")) continue
                val intervals = event.optJSONArray("intervals") ?: continue
                for (intervalIndex in 0 until intervals.length()) {
                    val interval = intervals.optJSONObject(intervalIndex) ?: continue
                    val start = interval.optLong("startEpochMillis", 0L)
                    val end = interval.optLong("endEpochMillis", 0L)
                    if (preferWidgetInterval(start, end, nowMillis, nextStart, nextEnd)) {
                        next = event
                        nextStart = start
                        nextEnd = end
                        ongoing = start <= nowMillis
                    }
                }
            }
        }
        // The visible projection is deliberately bounded to 30 days. Keep a
        // separately queried next event so a sparse schedule beyond that
        // window still appears in the Next Event widget and filtered variants.
        if (next == null && !stale) {
            val fallback = content?.optJSONObject("nextByFilter")
                ?.optJSONObject(nextProjectionKey(contentFilter))
            val interval = fallback?.optJSONArray("intervals")?.optJSONObject(0)
            if (fallback != null && !fallback.optBoolean("isCompleted") && interval != null) {
                val slot = nextWidgetFallbackInterval(
                    interval.optLong("startEpochMillis"), interval.optLong("endEpochMillis"), nowMillis,
                )
                if (slot != null) {
                    next = fallback
                    nextStart = slot.startMillis
                    nextEnd = slot.endMillis
                    ongoing = nextStart <= nowMillis
                }
            }
        }
        if (contentFilter == ScheduleWidgetConfigureActivity.CONTENT_DEADLINES &&
            upcoming != null && !stale
        ) {
            val events = (0 until upcoming.length()).mapNotNull { index ->
                upcoming.optJSONObject(index)?.let(::parseWidgetEvent)
            }
            val extendedDeadline = content.optJSONObject("nextAllDayByFilter")
                ?.optJSONObject(nextProjectionKey(contentFilter))
            val extendedEvent = extendedDeadline?.let(::parseWidgetEvent)
            // Preserve a timed event on the same date. A later timed event
            // must not displace an earlier date-only deadline.
            val timedDate = next?.let {
                Instant.ofEpochMilli(nextStart).atZone(zone).toLocalDate()
            }
            val selected = nextAllDayDeadline(events, today, extendedEvent, beforeDate = timedDate)
            if (selected != null) {
                val candidates = (0 until upcoming.length()).mapNotNull(upcoming::optJSONObject) +
                    listOfNotNull(extendedDeadline)
                next = candidates.firstOrNull { event ->
                    event.optString("kind") == "deadline" &&
                        event.optString("id") == selected.id &&
                        event.optString("localDate") == selected.localDate.toString() &&
                        event.optJSONArray("intervals")?.length() == 0
                }
                if (next != null) {
                    val dueDate = selected.localDate
                    nextStart = dueDate.atStartOfDay(zone).toInstant().toEpochMilli()
                    nextEnd = dueDate.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
                }
            }
        }

        views.setTextViewText(R.id.widget_date, today.format(dateFormatter))
        views.setViewVisibility(
            R.id.widget_date,
            if (compact || (shortWide && widgetType != ScheduleWidgetConfigureActivity.TYPE_WEEK)) {
                View.GONE
            } else {
                View.VISIBLE
            },
        )
        // Launcher hosts reapply RemoteViews in place after a day off or layout switch.
        views.setViewVisibility(R.id.widget_heading, View.VISIBLE)
        views.setViewVisibility(R.id.widget_detail, View.VISIBLE)
        for (id in listOf(R.id.widget_heading, R.id.widget_second_heading, R.id.widget_third_heading)) {
            views.setFloat(id, "setAlpha", 1f)
        }
        // The host may reuse the previous layout across a new event or type.
        views.setChronometer(R.id.widget_start_clock, 0L, null, false)
        views.setViewVisibility(R.id.widget_start_clock, View.GONE)
        views.setViewVisibility(R.id.widget_today_count, View.GONE)
        views.setViewVisibility(R.id.widget_category, View.GONE)
        views.setViewVisibility(R.id.widget_second_category, View.GONE)
        views.setViewVisibility(R.id.widget_second_heading, View.GONE)
        views.setViewVisibility(R.id.widget_second_detail, View.GONE)
        views.setViewVisibility(R.id.widget_third_category, View.GONE)
        views.setViewVisibility(R.id.widget_third_heading, View.GONE)
        views.setViewVisibility(R.id.widget_third_detail, View.GONE)
        views.setViewVisibility(R.id.widget_today_more, View.GONE)
        views.setViewVisibility(R.id.widget_month_content, View.GONE)
        views.setViewVisibility(R.id.widget_week_content, View.GONE)
        views.setViewVisibility(R.id.widget_week_strip, View.GONE)
        views.setViewVisibility(R.id.widget_week_agenda, View.GONE)
        val clickRows = mutableListOf<Pair<String, String>?>()
        val weekRows = mutableListOf<Pair<RemoteViews, Pair<String, String>?>>()
        when {
            privacy -> {
                views.setTextViewText(R.id.widget_heading, "Details hidden")
                views.setTextViewText(R.id.widget_detail, context.getString(R.string.schedule_widget_open_app))
            }
            unavailable || (upcoming == null && !incomplete) -> {
                views.setTextViewText(R.id.widget_heading, context.getString(R.string.schedule_widget_unavailable))
                views.setTextViewText(R.id.widget_detail, context.getString(R.string.schedule_widget_open_app))
            }
            stale -> {
                val message = if (incomplete) "Open for full schedule" else context.getString(R.string.schedule_widget_stale)
                views.setTextViewText(R.id.widget_heading, message)
                views.setTextViewText(R.id.widget_detail, context.getString(R.string.schedule_widget_open_app))
            }
            widgetType == ScheduleWidgetConfigureActivity.TYPE_WEEK &&
                (weekProjection == null ||
                    coverageEnd.isBefore(today.plusDays(7L - today.dayOfWeek.value))) -> {
                views.setTextViewText(R.id.widget_heading, "Weekly view unavailable")
                views.setTextViewText(R.id.widget_detail, "Refresh StudyShift to load this week's plan")
            }
            widgetType == ScheduleWidgetConfigureActivity.TYPE_MONTH -> {
                val savedTheme = context.getSharedPreferences("startup_appearance", Context.MODE_PRIVATE)
                    .getString("theme", "system") ?: "system"
                val monthPalette = customTextPalette ?: monthWidgetTextPalette(
                    appearance = appearance,
                    systemDark = systemDark,
                    savedTheme = savedTheme,
                )
                renderMonth(context, views, content, today, monthPalette, contentFilter, systemThemeAdaptiveText)
            }
            widgetType == ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> {
                renderWorkSummary(context, views, content, layout)
            }
            widgetType == ScheduleWidgetConfigureActivity.TYPE_WEEK -> {
                renderWeek(
                    context = context,
                    views = views,
                    events = weekEvents(),
                    projectedEvents = projectedSchedule,
                    today = today,
                    nowMillis = nowMillis,
                    contentFilter = contentFilter,
                    expanded = weekWidgetShowsExpandedAgenda(layout),
                    weekRows = weekRows,
                    primaryColor = customTextPalette?.primary,
                    secondaryColor = customTextPalette?.secondary,
                )
            }
            isTodayScheduleWidgetType(widgetType) && todayEvents.isNotEmpty() -> {
                val agenda = todayWidgetAgenda(todayEvents, layout)
                if (todayEvents.size > 1 || todayEvents.first().separateSession) {
                    views.setTextViewText(R.id.widget_date, agenda.heading)
                }
                val snapshotTime = widgetSnapshotTime(
                    generatedAt, time.instant, zone, timeFormatter(context),
                )
                agenda.rows.forEachIndexed { index, event ->
                    clickRows.add(event.event.takeIf { it.hasKnownDate && it.actualWork?.unscheduled != true }
                        ?.let { it.id to it.localDate.toString() })
                    writeTodayEventLine(
                        context, views, event, zone, position = index, onLightSurface = onLightSurface,
                        categoryOverrideColor = categoryOverrideColor, snapshotTime = snapshotTime,
                    )
                }
                val moreCount = agenda.overflow
                if (moreCount > 0) {
                    views.setTextViewText(
                        R.id.widget_today_more,
                        context.getString(R.string.schedule_widget_more_events, moreCount),
                    )
                    views.setViewVisibility(R.id.widget_today_more, View.VISIBLE)
                }
            }
            completedToday > 0 && todayCount == 0 -> {
                views.setTextViewText(R.id.widget_heading, "$completedToday completed")
                views.setTextViewText(R.id.widget_detail, "Nothing else today")
            }
            isTodayScheduleWidgetType(widgetType) &&
                next != null && next.optString("localDate") != today.toString() &&
                !(nextStart < dayEnd && nextEnd > nowMillis) -> {
                val heading = if (todayCount > 0) {
                    context.resources.getQuantityString(
                        R.plurals.schedule_widget_today_count,
                        todayCount,
                        todayCount,
                    )
                } else {
                    context.getString(R.string.schedule_widget_no_events)
                }
                views.setTextViewText(R.id.widget_heading, heading)
                val hint = if (todayCount > 0) {
                    scheduleWidgetEmptyHintResource(
                        contentFilter = contentFilter,
                        compact = shortEmptyCopy,
                        hasTodayItems = true,
                    )
                } else {
                    R.string.schedule_widget_no_upcoming
                }
                views.setTextViewText(R.id.widget_detail, context.getString(hint))
            }
            next == null -> {
                val dayOff = if (widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) {
                    nextEventDayOffFallback(todayEvents)
                } else {
                    null
                }
                if (dayOff != null) {
                    writeTodayEventLine(
                        context = context,
                        views = views,
                        line = dayOff,
                        zone = zone,
                        snapshotTime = null,
                        position = 0,
                        onLightSurface = onLightSurface,
                        categoryOverrideColor = categoryOverrideColor,
                    )
                } else {
                    val emptyCopy = scheduleWidgetEmptyResources(contentFilter, shortEmptyCopy)
                    val emptyTitle = if (todayCount > 0) {
                        context.resources.getQuantityString(
                            R.plurals.schedule_widget_today_count,
                            todayCount,
                            todayCount,
                        )
                    } else {
                        context.getString(emptyCopy.first)
                    }
                    views.setTextViewText(R.id.widget_heading, emptyTitle)
                    val emptyHint = scheduleWidgetEmptyHintResource(
                        contentFilter = contentFilter,
                        compact = shortEmptyCopy,
                        hasTodayItems = todayCount > 0,
                    )
                    views.setTextViewText(R.id.widget_detail, context.getString(emptyHint))
                }
            }
            else -> {
                clickRows.add(next.optString("id") to next.optString("localDate"))
                val selected = parseWidgetEvent(next)
                val splitLabel = selected?.let { widgetSplitLabel(it, nowMillis) }
                if (!compact && !shortWide) {
                    var launcherClock: Long? = null
                    var timerFormat: String? = null
                    val summary = if (widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) {
                        if (next.optString("kind") == "deadline" &&
                            next.optJSONArray("intervals")?.length() == 0
                        ) {
                            context.getString(R.string.schedule_widget_all_day_deadline)
                        } else {
                            val metrics = context.resources.displayMetrics
                            val scale = singleWidgetTextScale(
                                widthDp, heightDp, context.resources.configuration.fontScale,
                                dayOff = false, showCountdown = true,
                            )
                            val paint = android.text.TextPaint().apply {
                                textSize = android.util.TypedValue.applyDimension(
                                    android.util.TypedValue.COMPLEX_UNIT_SP, scale.countSp, metrics,
                                )
                                isFakeBoldText = true
                            }
                            fun fits(label: String) = paint.measureText(label) <=
                                (widthDp - 2 * paddingDp) * metrics.density
                            // A launcher-owned clock keeps moving during delayed alarm delivery.
                            // Preview views and constrained hosts retain the dated fallback.
                            if (preview == null) {
                                timerFormat = when {
                                    ongoing -> "End timer · %s".takeIf { fits(it.replace("%s", "−00:00:00")) }
                                    splitLabel != null -> "Next block · %s".takeIf { fits(it.replace("%s", "−00:00:00")) }
                                    else -> launcherTimerFormat(::fits)
                                }
                            }
                            if (timerFormat != null) {
                                launcherClock = if (ongoing) time.endCountdownBase(nextEnd) else time.countdownBase(nextStart)
                            }
                            if (ongoing) "Scheduled interval"
                            else nextEventTiming(nowMillis, nextStart, zone, timeFormatter(context), ::fits)
                        }
                    } else {
                        context.resources.getQuantityString(
                            R.plurals.schedule_widget_today_count,
                            todayCount,
                            todayCount,
                        )
                    }
                    if (launcherClock != null) {
                        views.setChronometerCountDown(R.id.widget_start_clock, true)
                        views.setChronometer(R.id.widget_start_clock, launcherClock, timerFormat, true)
                        views.setViewVisibility(R.id.widget_start_clock, View.VISIBLE)
                    } else {
                        views.setTextViewText(R.id.widget_today_count, summary)
                        views.setViewVisibility(R.id.widget_today_count, View.VISIBLE)
                    }
                }
                val title = next.optString("title").ifBlank {
                    context.getString(R.string.schedule_widget_event)
                }
                val (category, categoryColor) = when (next.optString("kind")) {
                    "work" -> context.getString(R.string.schedule_widget_work) to widgetCategoryColor("work", onLightSurface)
                    "classSession" -> context.getString(R.string.schedule_widget_study) to widgetCategoryColor("classSession", onLightSurface)
                    "personal" -> context.getString(R.string.schedule_widget_personal) to widgetCategoryColor("personal", onLightSurface)
                    "deadline" -> context.getString(R.string.schedule_widget_deadline) to widgetCategoryColor("deadline", onLightSurface)
                    else -> context.getString(R.string.schedule_widget_event) to widgetCategoryColor("event", onLightSurface)
                }
                val status = when {
                    ongoing -> widgetOngoingLabel(next.optString("kind"), selected?.actualWork)
                    splitLabel != null -> splitLabel
                    else -> null
                }
                views.setTextViewText(R.id.widget_category, status?.let { "$category · $it" } ?: category)
                views.setTextColor(R.id.widget_category, categoryOverrideColor ?: categoryColor)
                views.setViewVisibility(R.id.widget_category, View.VISIBLE)
                val startTime = Instant.ofEpochMilli(nextStart).atZone(zone)
                val endTime = Instant.ofEpochMilli(nextEnd).atZone(zone)
                val formattedTime = startTime.format(timeFormatter(context))
                if (widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT && !compact && !shortWide) {
                    views.setTextViewText(R.id.widget_date, startTime.format(dateFormatter))
                }
                views.setTextViewText(
                    R.id.widget_heading,
                    title,
                )
                val detail = if (next.optString("kind") == "deadline" &&
                    next.optJSONArray("intervals")?.length() == 0
                ) {
                    context.getString(R.string.schedule_widget_due_on, startTime.format(dateFormatter))
                } else if (ongoing) {
                    val endsAt = if (endTime.toLocalDate() != today) {
                        "${endTime.format(dateFormatter)} ${endTime.format(timeFormatter(context))}"
                    } else endTime.format(timeFormatter(context))
                    val end = context.getString(R.string.schedule_widget_ends_at, endsAt)
                    if (widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT) {
                        end
                    } else {
                        val label = widgetOngoingLabel(next.optString("kind"), parseActualWork(next.optJSONObject("actualWork")))
                        "$label · $end"
                    }
                } else if (startTime.toLocalDate() == endTime.toLocalDate()) {
                    "$formattedTime – ${endTime.format(timeFormatter(context))}"
                } else {
                    "$formattedTime – ${endTime.format(dateFormatter)} ${endTime.format(timeFormatter(context))}"
                }
                views.setTextViewText(R.id.widget_detail, detail)
            }
        }

        val singleToday = isTodayScheduleWidgetType(widgetType) && todayEvents.size == 1
        val singleNext = widgetType == ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT &&
            (next != null || nextEventDayOffFallback(todayEvents) != null)
        if (!unavailable && upcoming != null && !stale && (singleToday || singleNext)) {
            val singleLine = when {
                singleToday -> todayEvents.single()
                next == null -> nextEventDayOffFallback(todayEvents)
                else -> null
            }
            val dayOff = singleLine?.let {
                it.event.isDayOff && it.event.actualWork == null && it.startMillis == null
            } == true
            views.setInt(R.id.widget_card, "setGravity", Gravity.CENTER_VERTICAL)
            if (dayOff || (!compact && !shortWide)) {
                textScale = singleWidgetTextScale(
                    widthDp, heightDp, context.resources.configuration.fontScale, dayOff,
                    showCountdown = singleNext,
                )
                if (!dayOff && textScale.headingSp >= 22f && textScale.detailMaxLines == 1) {
                    val vertical = (8f * context.resources.displayMetrics.density).toInt()
                    views.setViewPadding(R.id.widget_card, paddingPx, vertical, paddingPx, vertical)
                }
            }
            if (dayOff) {
                views.setViewVisibility(R.id.widget_date, View.VISIBLE)
                views.setViewVisibility(R.id.widget_category, View.GONE)
                views.setViewVisibility(R.id.widget_detail, View.GONE)
            }
        }

        views.setTextViewTextSize(
            R.id.widget_start_clock,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.countSp,
        )
        views.setTextViewTextSize(
            R.id.widget_today_count,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.countSp,
        )
        views.setTextViewTextSize(
            R.id.widget_category,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.categorySp,
        )
        views.setTextViewTextSize(
            R.id.widget_heading,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.headingSp,
        )
        views.setTextViewTextSize(
            R.id.widget_detail,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.detailSp,
        )
        views.setTextViewTextSize(
            R.id.widget_date,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            textScale.dateSp,
        )
        views.setTextViewTextSize(
            R.id.widget_second_category,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            maxOf(9f, textScale.categorySp - 1f),
        )
        views.setTextViewTextSize(
            R.id.widget_second_heading,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            maxOf(13f, textScale.headingSp - 3f),
        )
        views.setTextViewTextSize(
            R.id.widget_second_detail,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            maxOf(10f, textScale.detailSp - 3f),
        )
        views.setTextViewTextSize(
            R.id.widget_third_category,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            9f,
        )
        views.setTextViewTextSize(
            R.id.widget_third_heading,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            14f,
        )
        views.setTextViewTextSize(
            R.id.widget_third_detail,
            android.util.TypedValue.COMPLEX_UNIT_SP,
            10f,
        )
        views.setInt(
            R.id.widget_heading,
            "setMaxLines",
            scheduleWidgetHeadingMaxLines(
                widgetType = widgetType,
                layout = layout,
                defaultMaxLines = textScale.headingMaxLines,
            ),
        )
        views.setInt(R.id.widget_detail, "setMaxLines", textScale.detailMaxLines)
        views.setInt(R.id.widget_second_heading, "setMaxLines", 1)
        views.setInt(R.id.widget_second_detail, "setMaxLines", 1)
        views.setInt(R.id.widget_third_heading, "setMaxLines", 1)
        views.setInt(R.id.widget_third_detail, "setMaxLines", 1)
        // Never bind a draft preview or a render superseded before submission.
        val launch = if (preview == null) {
            context.packageManager.getLaunchIntentForPackage(context.packageName)
        } else null
        if (launch == null) return {
            weekRows.forEach { (row, _) -> views.addView(R.id.widget_week_agenda, row) }
            views
        }
        val destination = when {
            widgetType == ScheduleWidgetConfigureActivity.TYPE_MONTH -> "week"
            widgetType == ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> "work"
            contentFilter == ScheduleWidgetConfigureActivity.CONTENT_PLANS -> "plans"
            contentFilter == ScheduleWidgetConfigureActivity.CONTENT_WORK -> "work"
            contentFilter in setOf(
                ScheduleWidgetConfigureActivity.CONTENT_STUDY,
                ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
                ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
            ) -> "study"
            widgetType == ScheduleWidgetConfigureActivity.TYPE_WEEK -> "week"
            else -> "today"
        }
        // Keep the Flutter task and its editor stack alive on a warm tap.
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        fun pending(target: String): PendingIntent {
            val intent = Intent(launch)
                .addCategory(widgetTapIdentity(target))
                .putExtra(MainActivity.EXTRA_SCHEDULE_DESTINATION, target)
            return PendingIntent.getActivity(context, widgetId, intent, PendingIntent.FLAG_IMMUTABLE)
        }
        return {
            val general = pending(destination)
            views.setOnClickPendingIntent(R.id.widget_root, general)
            // Rebind every field even on empty, redacted and aggregate views.
            // Hosts reapply RemoteViews and can otherwise retain old actions.
            listOf(
                intArrayOf(R.id.widget_category, R.id.widget_heading, R.id.widget_detail),
                intArrayOf(R.id.widget_second_category, R.id.widget_second_heading, R.id.widget_second_detail),
                intArrayOf(R.id.widget_third_category, R.id.widget_third_heading, R.id.widget_third_detail),
            ).forEachIndexed { index, ids ->
                val target = widgetTapDestination(destination, clickRows.getOrNull(index), privacy)
                val action = if (target == destination) general else pending(target)
                ids.forEach { views.setOnClickPendingIntent(it, action) }
            }
            for ((row, event) in weekRows) {
                if (event != null) {
                    val target = widgetTapDestination(destination, event, privacy)
                    row.setOnClickPendingIntent(R.id.week_agenda_summary, pending(target))
                }
                views.addView(R.id.widget_week_agenda, row)
            }
            views
        }
    }

    private fun setTextColors(views: RemoteViews, primary: Int, secondary: Int) {
        views.setTextColor(R.id.widget_heading, primary)
        views.setTextColor(R.id.widget_date, secondary)
        views.setTextColor(R.id.widget_today_count, secondary)
        views.setTextColor(R.id.widget_start_clock, secondary)
        views.setTextColor(R.id.widget_detail, secondary)
        views.setTextColor(R.id.widget_second_heading, primary)
        views.setTextColor(R.id.widget_second_detail, secondary)
        views.setTextColor(R.id.widget_third_heading, primary)
        views.setTextColor(R.id.widget_third_detail, secondary)
        views.setTextColor(R.id.widget_today_more, secondary)
    }

    private fun renderWeek(
        context: Context,
        views: RemoteViews,
        events: List<ScheduleWidgetEvent>,
        projectedEvents: List<ScheduleWidgetEvent>,
        today: LocalDate,
        nowMillis: Long,
        contentFilter: Int,
        expanded: Boolean,
        weekRows: MutableList<Pair<RemoteViews, Pair<String, String>?>>,
        primaryColor: Int?,
        secondaryColor: Int?,
    ) {
        val days = weekWidgetDays(events, today, nowMillis, contentFilter, projectedEvents)
        val monday = days.first().date
        val sunday = days.last().date
        val locale = context.resources.configuration.locales[0]
        val rangeFormatter = DateTimeFormatter.ofPattern("MMM d", locale)
        val dayFormatter = DateTimeFormatter.ofPattern("EEE", locale)
        val range = "${monday.format(rangeFormatter)} – ${sunday.format(rangeFormatter)}"

        listOf(
            R.id.widget_date,
            R.id.widget_today_count,
            R.id.widget_category,
            R.id.widget_heading,
            R.id.widget_detail,
            R.id.widget_second_category,
            R.id.widget_second_heading,
            R.id.widget_second_detail,
            R.id.widget_third_category,
            R.id.widget_third_heading,
            R.id.widget_third_detail,
            R.id.widget_today_more,
        ).forEach { views.setViewVisibility(it, View.GONE) }
        views.setViewVisibility(R.id.widget_week_content, View.VISIBLE)
        views.setTextViewText(R.id.widget_week_range, range)
        views.setTextViewText(
            R.id.widget_week_today_count,
            "Today · ${weekWidgetTodayCount(days, today)}",
        )
        views.setTextViewText(R.id.widget_week_total, weekWidgetTotalCount(days))
        views.setViewVisibility(
            R.id.widget_week_strip,
            if (expanded) View.GONE else View.VISIBLE,
        )
        views.setViewVisibility(
            R.id.widget_week_agenda,
            if (expanded) View.VISIBLE else View.GONE,
        )

        if (expanded) {
            views.removeAllViews(R.id.widget_week_agenda)
            days.forEach { day ->
                val row = RemoteViews(context.packageName, R.layout.schedule_widget_week_agenda_row)
                val label = if (day.date == today) "Today"
                    else "${day.date.format(dayFormatter)} ${day.date.dayOfMonth}"
                row.setTextViewText(R.id.week_agenda_day, label)
                row.setTextViewText(R.id.week_agenda_summary, weekWidgetDaySummary(day))
                val target = day.events.singleOrNull()?.event
                    ?.takeIf { it.hasKnownDate && it.actualWork?.unscheduled != true }
                    ?.let { it.id to it.localDate.toString() }
                (if (day.date == today) primaryColor else secondaryColor)?.let {
                    row.setTextColor(R.id.week_agenda_day, it)
                }
                primaryColor?.let { row.setTextColor(R.id.week_agenda_summary, it) }
                weekRows.add(row to target)
            }
        } else {
            views.removeAllViews(R.id.widget_week_strip)
            days.forEach { day ->
                val cell = RemoteViews(context.packageName, R.layout.schedule_widget_week_day)
                val label = day.date.format(dayFormatter)
                val number = day.date.dayOfMonth.toString()
                val eventCount = day.events.size
                cell.setTextViewText(R.id.week_day_label, label)
                cell.setTextViewText(R.id.week_day_number, number)
                cell.setTextViewText(R.id.week_day_indicator, if (eventCount > 0) "•" else "")
                val description = buildString {
                    append(day.date.format(DateTimeFormatter.ofPattern("EEEE, MMMM d", locale)))
                    append(": ")
                    append(weekWidgetDaySummary(day))
                }
                cell.setContentDescription(R.id.week_day_cell_root, description)
                if (day.date == today) {
                    primaryColor?.let {
                        cell.setTextColor(R.id.week_day_number, it)
                        cell.setTextColor(R.id.week_day_indicator, it)
                    }
                } else {
                    secondaryColor?.let { cell.setTextColor(R.id.week_day_label, it) }
                }
                views.addView(R.id.widget_week_strip, cell)
            }
        }
    }

    private fun renderMonth(
        context: Context,
        views: RemoteViews,
        content: JSONObject?,
        today: LocalDate,
        textPalette: WidgetTextPalette,
        contentFilter: Int,
        systemThemeAdaptiveText: Boolean,
    ) {
        val monthDays = content?.optJSONArray("monthDays") ?: JSONArray()
        val monthValue = content?.optString("month").orEmpty()
        val month = runCatching { java.time.YearMonth.parse(monthValue) }.getOrNull()
            ?: java.time.YearMonth.from(today)
        val gridDates = monthWidgetCells(month.year, month.monthValue)
        val primary = textPalette.primary
        val secondary = textPalette.secondary
        views.setViewVisibility(R.id.widget_month_content, View.VISIBLE)
        views.setViewVisibility(R.id.widget_date, View.GONE)
        views.setViewVisibility(R.id.widget_today_count, View.GONE)
        views.setViewVisibility(R.id.widget_category, View.GONE)
        views.setViewVisibility(R.id.widget_heading, View.GONE)
        views.setViewVisibility(R.id.widget_detail, View.GONE)
        views.setTextViewText(R.id.widget_month_title, month.format(DateTimeFormatter.ofPattern("MMMM yyyy")))
        setMonthTextColor(views, R.id.widget_month_title, primary, systemThemeAdaptiveText)
        views.removeAllViews(R.id.widget_month_grid)
        val dayLabels = listOf("M", "T", "W", "T", "F", "S", "S")
        dayLabels.forEach { label ->
            val cell = RemoteViews(context.packageName, R.layout.widget_month_day)
            cell.setTextViewText(R.id.widget_month_day_text, label)
            setMonthTextColor(cell, R.id.widget_month_day_text, secondary, systemThemeAdaptiveText, secondary = true)
            views.addView(R.id.widget_month_grid, cell)
        }
        for (index in 0 until 42) {
            val day = monthDays.optJSONObject(index)
            val date = gridDates[index]
            val cell = RemoteViews(context.packageName, R.layout.widget_month_day)
            if (day == null || date == null) {
                cell.setTextViewText(R.id.widget_month_day_text, "")
                cell.setContentDescription(R.id.widget_month_day_text, "")
            } else {
                val projectedDate = runCatching { LocalDate.parse(day.optString("date")) }.getOrNull()
                val eventCounts = day.optJSONObject("eventCounts")
                val count = if (projectedDate == date && eventCounts != null) {
                    monthWidgetEventCount(
                        mapOf(
                            "work" to eventCounts.optInt("work", 0),
                            "classSession" to eventCounts.optInt("classSession", 0),
                            "deadline" to eventCounts.optInt("deadline", 0),
                            "personal" to eventCounts.optInt("personal", 0),
                        ),
                        contentFilter,
                    )
                } else if (projectedDate == date && contentFilter == ScheduleWidgetConfigureActivity.CONTENT_ALL) {
                    day.optInt("eventCount", 0).coerceAtLeast(0)
                } else {
                    0
                }
                val label = date.dayOfMonth.toString() + if (count > 0) " ·" else ""
                cell.setTextViewText(R.id.widget_month_day_text, label)
                val isToday = isMonthWidgetToday(date, today)
                setMonthTextColor(
                    cell,
                    R.id.widget_month_day_text,
                    if (isToday) 0xFF0D5BFF.toInt() else primary,
                    systemThemeAdaptiveText && !isToday,
                )
                cell.setContentDescription(R.id.widget_month_day_text, buildString {
                    append(date.format(DateTimeFormatter.ofPattern("EEEE, MMMM d")))
                    if (count > 0) append(", $count ${if (count == 1) "event" else "events"}")
                })
            }
            views.addView(R.id.widget_month_grid, cell)
        }
    }

    private fun setMonthTextColor(
        views: RemoteViews,
        viewId: Int,
        color: Int,
        systemThemeAdaptive: Boolean,
        secondary: Boolean = false,
    ) {
        if (systemThemeAdaptive && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColorInt(
                viewId,
                "setTextColor",
                monthWidgetSystemTextColor(systemDark = false, secondary = secondary),
                monthWidgetSystemTextColor(systemDark = true, secondary = secondary),
            )
        } else {
            views.setTextColor(viewId, color)
        }
    }

    private fun renderWorkSummary(
        context: Context,
        views: RemoteViews,
        content: JSONObject?,
        layout: ScheduleWidgetLayout,
    ) {
        val summary = content?.optJSONObject("workSummary")
        if (summary == null) {
            views.setTextViewText(R.id.widget_heading, context.getString(R.string.schedule_widget_unavailable))
            views.setTextViewText(R.id.widget_detail, context.getString(R.string.schedule_widget_open_app))
            return
        }
        val workedShiftCount = summary.optInt("workedShiftCount", 0).coerceAtLeast(0)
        val actualTrackedMinutes = summary.optInt("actualTrackedMinutes", 0).coerceAtLeast(0)
        val unscheduledActualMinutes = summary.optInt("unscheduledActualMinutes", 0).coerceAtLeast(0)
        if (summary.has("scheduledMinutes")) {
            val labels = workWidgetHourLabels(
                // Legacy recordedMinutes includes roster estimates for untracked completions.
                scheduled = summary.optInt("scheduledMinutes", -1),
                recorded = summary.optInt("actualTrackedMinutes", -1),
                overtime = summary.optInt("premiumEligibleMinutes", -1),
                estimated = summary.optInt("recordedMinutes", -1),
            )
            views.setTextViewText(R.id.widget_date, context.getString(R.string.schedule_widget_work_week))
            views.setTextViewText(R.id.widget_today_count, labels.scheduled)
            views.setTextViewText(R.id.widget_heading, labels.recorded)
            views.setTextViewText(R.id.widget_detail, labels.overtime)
            views.setViewVisibility(R.id.widget_today_count, View.VISIBLE)
            if (layout == ScheduleWidgetLayout.TALL_EXPANDED) {
                views.setTextViewText(R.id.widget_second_detail, labels.estimated)
                views.setViewVisibility(R.id.widget_second_detail, View.VISIBLE)
            }
            return
        }
        if (workedShiftCount == 0 && actualTrackedMinutes == 0) {
            views.setTextViewText(R.id.widget_date, context.getString(R.string.schedule_widget_work_week))
            views.setTextViewText(R.id.widget_today_count, context.getString(R.string.schedule_widget_work_summary_empty_count))
            views.setTextViewText(R.id.widget_heading, context.getString(R.string.schedule_widget_work_summary_empty_value))
            views.setTextViewText(R.id.widget_detail, context.getString(R.string.schedule_widget_work_summary_empty_detail))
            views.setTextViewTextSize(
                R.id.widget_heading,
                android.util.TypedValue.COMPLEX_UNIT_SP,
                workSummaryEmptyValueTextSizeSp(layout),
            )
            views.setViewVisibility(R.id.widget_today_count, View.VISIBLE)
            views.setInt(R.id.widget_card, "setGravity", Gravity.CENTER_VERTICAL)
            views.setViewVisibility(R.id.widget_second_category, View.GONE)
            views.setViewVisibility(R.id.widget_second_heading, View.GONE)
            views.setViewVisibility(R.id.widget_second_detail, View.GONE)
            views.setViewVisibility(R.id.widget_third_category, View.GONE)
            views.setViewVisibility(R.id.widget_third_heading, View.GONE)
            views.setViewVisibility(R.id.widget_third_detail, View.GONE)
            views.setViewVisibility(R.id.widget_date, View.VISIBLE)
            views.setViewVisibility(R.id.widget_heading, View.VISIBLE)
            views.setViewVisibility(R.id.widget_detail, View.VISIBLE)
            return
        }
        fun hours(key: String): String {
            val minutes = summary.optInt(key, 0).coerceAtLeast(0)
            return formatWidgetTrackedDuration(minutes)
        }
        if (workedShiftCount == 0) {
            views.setTextViewText(R.id.widget_date, context.getString(R.string.schedule_widget_work_week))
            views.setTextViewText(
                R.id.widget_heading,
                context.getString(R.string.schedule_widget_actual_only, hours("actualTrackedMinutes")),
            )
            views.setTextViewText(
                R.id.widget_detail,
                if (unscheduledActualMinutes > 0) {
                    context.getString(R.string.schedule_widget_unscheduled_actual, hours("unscheduledActualMinutes"))
                } else {
                    context.getString(R.string.schedule_widget_actual_session_time)
                },
            )
            views.setViewVisibility(R.id.widget_second_category, View.GONE)
            views.setViewVisibility(R.id.widget_second_heading, View.GONE)
            views.setViewVisibility(R.id.widget_second_detail, View.GONE)
            views.setViewVisibility(R.id.widget_third_category, View.GONE)
            views.setViewVisibility(R.id.widget_third_heading, View.GONE)
            views.setViewVisibility(R.id.widget_third_detail, View.GONE)
            views.setViewVisibility(R.id.widget_date, View.VISIBLE)
            views.setViewVisibility(R.id.widget_heading, View.VISIBLE)
            views.setViewVisibility(R.id.widget_detail, View.VISIBLE)
            return
        }
        views.setTextViewText(R.id.widget_date, context.getString(R.string.schedule_widget_work_week))
        views.setTextViewText(
            R.id.widget_heading,
            if (workedShiftCount > 0) {
                context.getString(R.string.schedule_widget_worked, hours("recordedMinutes"))
            } else {
                context.getString(R.string.schedule_widget_actual_only, hours("actualTrackedMinutes"))
            },
        )
        views.setTextViewText(R.id.widget_detail, context.getString(
            R.string.schedule_widget_extra_hours,
            hours("regularMinutes"),
            hours("actualAdditionalMinutes"),
            hours("creditedAdditionalMinutes"),
        ))
        views.setTextViewText(R.id.widget_second_category, context.getString(R.string.schedule_widget_standard_top_up, hours("standardRateTopUpMinutes")))
        views.setTextViewText(R.id.widget_second_heading, context.getString(R.string.schedule_widget_premium_hours, hours("premiumEligibleMinutes")))
        views.setTextViewText(R.id.widget_second_detail, context.resources.getQuantityString(R.plurals.schedule_widget_worked_shifts, workedShiftCount, workedShiftCount))
        views.setViewVisibility(R.id.widget_second_category, View.VISIBLE)
        views.setViewVisibility(R.id.widget_second_heading, View.VISIBLE)
        views.setViewVisibility(R.id.widget_second_detail, View.VISIBLE)
        if (actualTrackedMinutes > 0) {
            views.setTextViewText(R.id.widget_third_category, context.getString(R.string.schedule_widget_actual_time_tracked))
            views.setTextViewText(R.id.widget_third_heading, hours("actualTrackedMinutes"))
            views.setTextViewText(
                R.id.widget_third_detail,
                if (unscheduledActualMinutes > 0) {
                    context.getString(R.string.schedule_widget_unscheduled_actual, hours("unscheduledActualMinutes"))
                } else {
                    context.getString(R.string.schedule_widget_actual_session_time)
                },
            )
            views.setViewVisibility(R.id.widget_third_category, View.VISIBLE)
            views.setViewVisibility(R.id.widget_third_heading, View.VISIBLE)
            views.setViewVisibility(R.id.widget_third_detail, View.VISIBLE)
        } else {
            views.setViewVisibility(R.id.widget_third_category, View.GONE)
            views.setViewVisibility(R.id.widget_third_heading, View.GONE)
            views.setViewVisibility(R.id.widget_third_detail, View.GONE)
        }
        views.setViewVisibility(R.id.widget_date, View.VISIBLE)
        views.setViewVisibility(R.id.widget_heading, View.VISIBLE)
        views.setViewVisibility(R.id.widget_detail, View.VISIBLE)
    }

    private fun parseWidgetEvent(event: JSONObject): ScheduleWidgetEvent? {
        val localDate = event.optString("localDate").let {
            runCatching { LocalDate.parse(it) }.getOrNull()
        } ?: return null
        val rawIntervals = event.optJSONArray("intervals")
        val intervals = rawIntervals ?: JSONArray()
        return ScheduleWidgetEvent(
            id = event.optString("id"),
            kind = event.optString("kind"),
            title = event.optString("title"),
            localDate = localDate,
            isDayOff = event.optBoolean("isDayOff"),
            isUntimed = intervals.length() == 0 && rawIntervals != null &&
                (event.optJSONArray("timeIssues")?.length() ?: 0) == 0 &&
                (event.optString("kind") == "personal" || event.optString("workCategory") in setOf("leave", "restDay")),
            isCompleted = event.optBoolean("isCompleted"),
            actualWork = parseActualWork(event.optJSONObject("actualWork")),
            hasTimeIssues = rawIntervals == null || (event.optJSONArray("timeIssues")?.length() ?: 0) > 0,
            intervals = (0 until intervals.length()).mapNotNull { index ->
                intervals.optJSONObject(index)?.let { interval ->
                    ScheduleWidgetInterval(
                        interval.optLong("startEpochMillis", Long.MIN_VALUE),
                        interval.optLong("endEpochMillis", Long.MIN_VALUE),
                    )
                }
            },
        )
    }

    private fun parseActualWork(value: JSONObject?): WidgetActualWork? {
        value ?: return null
        if (!value.has("actualMinutes")) return null
        val state = value.optString("state")
        if (state !in setOf("active", "paused", "completed")) return null
        return WidgetActualWork(
            actualMinutes = value.optInt("actualMinutes", 0).coerceAtLeast(0),
            state = state,
            unscheduled = value.optBoolean("unscheduled", false),
        )
    }

    private fun writeTodayEventLine(
        context: Context,
        views: RemoteViews,
        line: ScheduleWidgetEventLine,
        zone: ZoneId,
        snapshotTime: String?,
        position: Int,
        onLightSurface: Boolean,
        categoryOverrideColor: Int?,
    ) {
        val (categoryId, headingId, detailId) = when (position) {
            0 -> Triple(R.id.widget_category, R.id.widget_heading, R.id.widget_detail)
            1 -> Triple(
                R.id.widget_second_category,
                R.id.widget_second_heading,
                R.id.widget_second_detail,
            )
            2 -> Triple(
                R.id.widget_third_category,
                R.id.widget_third_heading,
                R.id.widget_third_detail,
            )
            else -> return
        }
        val (category, color) = when (line.event.kind) {
            "work" -> context.getString(R.string.schedule_widget_work) to widgetCategoryColor("work", onLightSurface)
            "classSession" -> context.getString(R.string.schedule_widget_study) to widgetCategoryColor("classSession", onLightSurface)
            "personal" -> context.getString(R.string.schedule_widget_personal) to widgetCategoryColor("personal", onLightSurface)
            "deadline" -> context.getString(R.string.schedule_widget_deadline) to widgetCategoryColor("deadline", onLightSurface)
            else -> context.getString(R.string.schedule_widget_event) to widgetCategoryColor("event", onLightSurface)
        }
        val finished = line.event.weekCompleted
        val label = widgetTodayLineCategory(line, category)
        views.setTextViewText(categoryId, if (finished) "Completed · $label" else label)
        views.setFloat(headingId, "setAlpha", if (finished) 0.8f else 1f)
        views.setTextColor(categoryId, categoryOverrideColor ?: color)
        views.setViewVisibility(categoryId, View.VISIBLE)
        views.setTextViewText(
            headingId,
            widgetTodayLineTitle(line).ifBlank { context.getString(R.string.schedule_widget_event) },
        )
        views.setViewVisibility(headingId, View.VISIBLE)
        val splitTimes = widgetSplitTimes(line.event, zone, timeFormatter(context))
        val scheduleDetail = if (splitTimes != null) {
            splitTimes
        } else if (line.event.actualWork != null && line.startMillis == null) {
            null
        } else if (line.event.isDateOnlyDeadline) {
            context.getString(R.string.schedule_widget_due_on, line.event.localDate.format(dateFormatter))
        } else if (line.startMillis == null || line.endMillis == null) {
            context.getString(R.string.schedule_widget_all_day)
        } else if (line.ongoing) {
            val end = Instant.ofEpochMilli(line.endMillis).atZone(zone).format(timeFormatter(context))
            val label = widgetOngoingLabel(line.event.kind, line.event.actualWork)
            // Paused/finished state is already included beside the tracked duration.
            val endsAt = context.getString(R.string.schedule_widget_ends_at, end)
            if (line.event.actualWork?.state in setOf("paused", "completed")) endsAt
            else "$label · $endsAt"
        } else {
            val start = Instant.ofEpochMilli(line.startMillis).atZone(zone)
            val end = Instant.ofEpochMilli(line.endMillis).atZone(zone)
            if (start.toLocalDate() == end.toLocalDate()) {
                "${start.format(timeFormatter(context))} – ${end.format(timeFormatter(context))}"
            } else {
                "${start.format(timeFormatter(context))} – ${end.format(dateFormatter)} ${end.format(timeFormatter(context))}"
            }
        }
        val detail = widgetTodayLineDetail(scheduleDetail, line.event.actualWork, line.ongoing && splitTimes == null, snapshotTime)
        views.setTextViewText(detailId, detail)
        views.setViewVisibility(detailId, View.VISIBLE)
    }
}

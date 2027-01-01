package app.shiftstudy.mobile

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Reusable widget settings intentionally keyed by family, never launcher ID. */
internal data class WidgetConfigurationProfile(
    val provider: String,
    val type: Int,
    val content: Int,
    val appearance: Int,
    val background: Int,
    val opacity: Int,
    val privacy: Boolean = false,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "provider" to provider,
        "type" to type,
        "content" to content,
        "appearance" to appearance,
        "background" to background,
        "opacity" to opacity,
        "privacy" to privacy,
    )

    fun label(): String {
        val layout = when (type) {
            ScheduleWidgetConfigureActivity.TYPE_TODAY -> "Today’s schedule"
            ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY -> "Today’s schedule · expanded"
            ScheduleWidgetConfigureActivity.TYPE_WEEK -> "Week overview"
            ScheduleWidgetConfigureActivity.TYPE_MONTH -> "Month calendar"
            ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY -> "Work summary"
            else -> "Next event"
        }
        val scope = when (content) {
            ScheduleWidgetConfigureActivity.CONTENT_WORK -> "Work"
            ScheduleWidgetConfigureActivity.CONTENT_STUDY -> "Study schedule"
            ScheduleWidgetConfigureActivity.CONTENT_CLASSES -> "Classes"
            ScheduleWidgetConfigureActivity.CONTENT_DEADLINES -> "Deadlines"
            ScheduleWidgetConfigureActivity.CONTENT_PLANS -> "Plans"
            else -> "All schedules"
        }
        return "$layout · $scope" + if (privacy) " · Private" else ""
    }

    companion object {
        private val providers = setOf("schedule", "today", "today_expanded", "week", "month", "work_summary", "next_class", "deadline")

        fun fromMap(value: Map<*, *>): WidgetConfigurationProfile? {
            val provider = value["provider"] as? String ?: return null
            val type = value["type"] as? Int ?: return null
            val content = value["content"] as? Int ?: return null
            val appearance = value["appearance"] as? Int ?: return null
            val background = value["background"] as? Int ?: return null
            val opacity = value["opacity"] as? Int ?: return null
            val privacy = if (value.containsKey("privacy")) value["privacy"] as? Boolean ?: return null else false
            if (provider !in providers || type !in 0..ScheduleWidgetConfigureActivity.TYPE_LAST ||
                content !in 0..ScheduleWidgetConfigureActivity.CONTENT_PLANS ||
                appearance !in 0..4 || background !in 0..6 || opacity !in 50..100
            ) return null
            return WidgetConfigurationProfile(provider, type, content, appearance, background, opacity, privacy)
        }
    }
}

internal data class WidgetConfigurationSelection(
    val type: Int,
    val content: Int,
    val appearance: Int,
    val background: Int,
    val opacity: Int,
    val privacy: Boolean = false,
)

internal object WidgetConfigurationProfileStore {
    const val PREFERENCE_FILE = "shift_study_widget_profiles"
    private const val KEY_PROFILES = "profiles_v1"
    private const val MAX_PROFILES = 1000

    fun exported(context: Context): List<WidgetConfigurationProfile> {
        val manager = AppWidgetManager.getInstance(context)
        val settings = context.getSharedPreferences(
            ScheduleWidgetConfigureActivity.PREFERENCES,
            Context.MODE_PRIVATE,
        )
        val found = linkedSetOf<WidgetConfigurationProfile>()
        ScheduleWidgetProvider.widgetProviders.forEach { providerClass ->
            val providerName = providerClass.name
            val family = providerKey(providerName) ?: return@forEach
            val ids = manager.getAppWidgetIds(ComponentName(context, providerClass))
            ids.forEach { id ->
                found += WidgetConfigurationProfile(
                    provider = family,
                    type = widgetTypeForProvider(
                        providerName,
                        settings.getInt(
                            ScheduleWidgetConfigureActivity.typeKey(id),
                            ScheduleWidgetProvider.defaultType(providerName),
                        ),
                    ),
                    content = settings.getInt(
                        ScheduleWidgetConfigureActivity.contentKey(id),
                        ScheduleWidgetProvider.defaultContent(providerName),
                    ).coerceIn(0, ScheduleWidgetConfigureActivity.CONTENT_PLANS),
                    privacy = settings.getBoolean(ScheduleWidgetConfigureActivity.privacyKey(id), false),
                    appearance = settings.getInt(
                        ScheduleWidgetConfigureActivity.appearanceKey(id),
                        ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM,
                    ).coerceIn(0, 4),
                    background = settings.getInt(
                        ScheduleWidgetConfigureActivity.backgroundKey(id),
                        WidgetBackgroundPreset.THEME,
                    ).coerceIn(0, 6),
                    opacity = clampWidgetBackgroundOpacity(
                        settings.getInt(
                            ScheduleWidgetConfigureActivity.backgroundOpacityKey(id),
                            ScheduleWidgetConfigureActivity.DEFAULT_WIDGET_BACKGROUND_OPACITY,
                        ),
                    ),
                )
            }
        }
        found.addAll(load(context))
        return found.toList()
    }

    fun load(context: Context): List<WidgetConfigurationProfile> {
        val raw = context.getSharedPreferences(PREFERENCE_FILE, Context.MODE_PRIVATE)
            .getString(KEY_PROFILES, null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            buildList {
                for (index in 0 until array.length()) {
                    val value = array.optJSONObject(index) ?: continue
                    val fields = buildMap<String, Any?> {
                        val keys = value.keys()
                        while (keys.hasNext()) {
                            val key = keys.next()
                            put(key, value.get(key))
                        }
                    }
                    WidgetConfigurationProfile.fromMap(fields)?.let(::add)
                }
            }.distinct()
        }.getOrDefault(emptyList())
    }

    fun store(
        context: Context,
        incoming: List<WidgetConfigurationProfile>,
        replace: Boolean,
    ): Boolean {
        if (incoming.size > MAX_PROFILES || incoming.any {
                WidgetConfigurationProfile.fromMap(it.toMap()) != it
            }
        ) return false
        val profiles = mergeProfiles(load(context), incoming, replace) ?: return false
        val array = JSONArray().apply { profiles.forEach { put(JSONObject(it.toMap())) } }
        return context.getSharedPreferences(PREFERENCE_FILE, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_PROFILES, array.toString())
            .commit()
    }

    fun decodeArgument(value: Any?): List<WidgetConfigurationProfile>? {
        if (value !is List<*> || value.size > MAX_PROFILES) return null
        val profiles = mutableListOf<WidgetConfigurationProfile>()
        for (entry in value) {
            val profile = when (entry) {
                is Map<*, *> -> WidgetConfigurationProfile.fromMap(entry)
                else -> null
            } ?: return null
            profiles += profile
        }
        return profiles.distinct()
    }

    fun mergeProfiles(
        existing: List<WidgetConfigurationProfile>,
        incoming: List<WidgetConfigurationProfile>,
        replace: Boolean,
    ): List<WidgetConfigurationProfile>? {
        val profiles = (if (replace) incoming else existing + incoming).distinct()
        return profiles.takeIf { it.size <= MAX_PROFILES }
    }

    fun profilesForProvider(
        profiles: List<WidgetConfigurationProfile>,
        provider: String,
    ): List<WidgetConfigurationProfile> = profiles.filter { it.provider == provider }

    fun applyToNewWidget(
        profile: WidgetConfigurationProfile,
        fixedType: Int?,
        fixedContent: Int?,
    ) = WidgetConfigurationSelection(
        type = fixedType ?: profile.type,
        content = fixedContent ?: profile.content,
        privacy = profile.privacy,
        appearance = profile.appearance,
        background = profile.background,
        opacity = clampWidgetBackgroundOpacity(profile.opacity),
    )

    fun providerKey(providerClassName: String): String? = when (providerClassName) {
        ScheduleWidgetProvider::class.java.name -> "schedule"
        TodayWidgetProvider::class.java.name -> "today"
        ExpandedTodayWidgetProvider::class.java.name -> "today_expanded"
        WeekWidgetProvider::class.java.name -> "week"
        MonthWidgetProvider::class.java.name -> "month"
        WorkSummaryWidgetProvider::class.java.name -> "work_summary"
        NextClassWidgetProvider::class.java.name -> "next_class"
        DeadlineWidgetProvider::class.java.name -> "deadline"
        else -> null
    }
}

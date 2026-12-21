package app.shiftstudy.mobile

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.pow

class WidgetFamilyConfigurationTest {
    @Test
    fun previewStaysVisibleOnlyWhenSettingsRemainReachable() {
        assertTrue(pinWidgetPreview(832, 1f, 179))
        assertFalse(pinWidgetPreview(384, 1f, 179))
        assertFalse(pinWidgetPreview(832, 1.75f, 179))
        assertFalse(pinWidgetPreview(832, 1f, 520))
    }

    @Test
    fun launcherWorkSummaryPreviewDoesNotShowInventedHours() {
        val preview = File("src/main/res/layout/work_summary_widget_preview.xml").readText()

        assertFalse(preview.contains("36h"))
        assertFalse(preview.contains("3h credited"))
        assertTrue(preview.contains("Your work hours appear here"))
        assertTrue(preview.contains("Scheduled and extra hours are shown separately"))
    }

    @Test
    fun backgroundChoicesShowWhenTheyAreUnavailableForAppearance() {
        val glass = widgetBackgroundChoiceState(
            "Color",
            ScheduleWidgetConfigureActivity.APPEARANCE_GLASS,
        )
        val transparent = widgetBackgroundChoiceState(
            "Color",
            ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT,
        )
        val system = widgetBackgroundChoiceState(
            "Color",
            ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM,
        )

        assertFalse(glass.enabled)
        assertEquals("Color, unavailable with Glass appearance", glass.contentDescription)
        assertEquals(0.45f, glass.alpha)
        assertFalse(transparent.enabled)
        assertEquals("Color, unavailable with Transparent appearance", transparent.contentDescription)
        assertEquals(0.45f, transparent.alpha)
        assertTrue(system.enabled)
        assertEquals("Color", system.contentDescription)
        assertEquals(1f, system.alpha)
    }

    @Test
    fun everyWidgetLayoutChoiceHasAConfigurationExplanation() {
        val explanations = (ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT..ScheduleWidgetConfigureActivity.TYPE_LAST)
            .map(::widgetConfigurationTypeExplanation)

        assertEquals(6, explanations.size)
        explanations.forEach { explanation ->
            assertEquals(false, explanation.isBlank())
        }
        assertEquals(
            "See dates and events across the month",
            widgetConfigurationTypeExplanation(ScheduleWidgetConfigureActivity.TYPE_MONTH),
        )
        assertEquals(
            "A quick view of your work hours",
            widgetConfigurationTypeExplanation(ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY),
        )
        assertEquals(
            "More of today’s schedule",
            widgetConfigurationTypeExplanation(ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY),
        )
    }

    @Test
    fun scheduleWidgetOffersTheTwoSupportedViewsAndKeepsLegacyChoices() {
        assertEquals(
            listOf(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
            ),
            widgetLayoutChoices("schedule", ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT),
        )
        assertEquals(
            listOf(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetConfigureActivity.TYPE_TODAY,
                ScheduleWidgetConfigureActivity.TYPE_MONTH,
            ),
            widgetLayoutChoices("schedule", ScheduleWidgetConfigureActivity.TYPE_MONTH),
        )
        assertTrue(widgetLayoutChoices("today", ScheduleWidgetConfigureActivity.TYPE_TODAY).isEmpty())
    }

    @Test
    fun configurationPreviewUsesSpaceForEachWidgetFamily() {
        assertEquals(160, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT))
        assertEquals(176, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_TODAY))
        assertEquals(240, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_WEEK))
        assertEquals(240, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_MONTH))
        assertEquals(176, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_WORK_SUMMARY))
        assertEquals(200, widgetConfigurationPreviewHeightDp(ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY))
    }

    @Test
    fun nextClassAndDeadlineConfigurationUseTheirOwnFamilyLabels() {
        assertEquals(
            "This widget shows your next class. Resize it on your Home screen.",
            widgetFixedFamilyLayoutMessage(ScheduleWidgetConfigureActivity.CONTENT_CLASSES),
        )
        assertEquals(
            "This widget shows your next deadline. Resize it on your Home screen.",
            widgetFixedFamilyLayoutMessage(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES),
        )
    }

    @Test
    fun fixedWidgetContentCopyMatchesWorkClassAndDeadlineFamilies() {
        assertEquals(
            "This widget always shows your work hours.",
            widgetFixedFamilyContentMessage(ScheduleWidgetConfigureActivity.CONTENT_WORK),
        )
        assertEquals(
            "This widget always shows the next class.",
            widgetFixedFamilyContentMessage(ScheduleWidgetConfigureActivity.CONTENT_CLASSES),
        )
        assertEquals(
            "This widget always shows the next deadline.",
            widgetFixedFamilyContentMessage(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES),
        )
        assertEquals(
            "This widget includes all schedule categories.",
            widgetFixedFamilyContentMessage(ScheduleWidgetConfigureActivity.CONTENT_ALL),
        )
    }

    @Test
    fun nextClassAndDeadlinePreviewsUseFamilySpecificDetails() {
        assertEquals(
            "Next class",
            widgetFixedFamilyPreviewDetail(ScheduleWidgetConfigureActivity.CONTENT_CLASSES, hasEvent = true),
        )
        assertEquals(
            "Add a class to see the next one here.",
            widgetFixedFamilyPreviewDetail(ScheduleWidgetConfigureActivity.CONTENT_CLASSES, hasEvent = false),
        )
        assertEquals(
            "Upcoming deadline",
            widgetFixedFamilyPreviewDetail(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES, hasEvent = true),
        )
        assertEquals(
            "Add a deadline to see it here.",
            widgetFixedFamilyPreviewDetail(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES, hasEvent = false),
        )
    }

    @Test
    fun nextClassAndDeadlineLayoutLabelsUseTheirOwnWidgetFamilyNames() {
        assertEquals(
            "Next class · 2 × 2",
            widgetConfigurationTypeLabel(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
                "Next event · 2 × 2",
            ),
        )
        assertEquals(
            "Upcoming deadline · 2 × 2",
            widgetConfigurationTypeLabel(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
                "Next event · 2 × 2",
            ),
        )
        assertEquals(
            "Next event · 2 × 2",
            widgetConfigurationTypeLabel(
                ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
                "Next event · 2 × 2",
            ),
        )
    }

    @Test
    fun contentFiltersSelectDedicatedClassAndDeadlineProjections() {
        assertEquals("all", nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_ALL))
        assertEquals("work", nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_WORK))
        assertEquals("study", nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_STUDY))
        assertEquals("class", nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_CLASSES))
        assertEquals("deadline", nextProjectionKey(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES))
        assertEquals(
            true,
            matchesWidgetContentFilter(ScheduleWidgetConfigureActivity.CONTENT_CLASSES, "classSession"),
        )
        assertEquals(
            false,
            matchesWidgetContentFilter(ScheduleWidgetConfigureActivity.CONTENT_CLASSES, "deadline"),
        )
        assertEquals(
            true,
            matchesWidgetContentFilter(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES, "deadline"),
        )
        assertEquals(
            false,
            matchesWidgetContentFilter(ScheduleWidgetConfigureActivity.CONTENT_DEADLINES, "classSession"),
        )
    }

    @Test
    fun widgetBackgroundOpacityIsClampedToReadablePresetRange() {
        assertEquals(WIDGET_BACKGROUND_MIN_OPACITY, clampWidgetBackgroundOpacity(Int.MIN_VALUE))
        assertEquals(72, clampWidgetBackgroundOpacity(72))
        assertEquals(WIDGET_BACKGROUND_MAX_OPACITY, clampWidgetBackgroundOpacity(Int.MAX_VALUE))
    }

    @Test
    fun widgetBackgroundPresetSuppliesContrastingTextPalette() {
        assertEquals(
            WidgetTextPalette(primary = 0xFF0F172A.toInt(), secondary = 0xFF475569.toInt()),
            widgetTextPaletteForBackground(WidgetBackgroundPreset.WHITE),
        )
        assertEquals(
            WidgetTextPalette(primary = 0xFFF8FAFF.toInt(), secondary = 0xFFE2E8F0.toInt()),
            widgetTextPaletteForBackground(WidgetBackgroundPreset.NAVY),
        )
        assertEquals(
            WidgetTextPalette(primary = 0xFFF8FAFF.toInt(), secondary = 0xFFE2E8F0.toInt()),
            widgetTextPaletteForBackground(WidgetBackgroundPreset.TEAL),
        )
    }

    @Test
    fun categoryLabelsRemainReadableOnLightAndDarkWidgetCards() {
        fun luminance(color: Int): Double {
            fun channel(shift: Int): Double {
                val value = ((color ushr shift) and 0xff) / 255.0
                return if (value <= 0.04045) value / 12.92
                else ((value + 0.055) / 1.055).pow(2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        for (kind in listOf("work", "classSession", "personal", "deadline", "event")) {
            val lightInk = luminance(widgetCategoryColor(kind, onLightSurface = true))
            val darkInk = luminance(widgetCategoryColor(kind, onLightSurface = false))
            assertTrue("$kind on white", 1.05 / (lightInk + 0.05) >= 4.5)
            assertTrue("$kind on navy", (darkInk + 0.05) / (luminance(0xFF0F172A.toInt()) + 0.05) >= 4.5)
        }
    }

    @Test
    fun widgetBackgroundPresetsHaveRenderResourcesAndKeepExistingAppearanceChoices() {
        assertNull(widgetBackgroundPresetDrawable(WidgetBackgroundPreset.THEME))
        listOf(
            WidgetBackgroundPreset.WHITE,
            WidgetBackgroundPreset.NAVY,
            WidgetBackgroundPreset.BLUE,
            WidgetBackgroundPreset.TEAL,
            WidgetBackgroundPreset.VIOLET,
            WidgetBackgroundPreset.AMBER,
        ).forEach { preset -> assertNotNull(widgetBackgroundPresetDrawable(preset)) }
        assertEquals(0, ScheduleWidgetConfigureActivity.APPEARANCE_SYSTEM)
        assertEquals(1, ScheduleWidgetConfigureActivity.APPEARANCE_LIGHT)
        assertEquals(2, ScheduleWidgetConfigureActivity.APPEARANCE_DARK)
        assertEquals(3, ScheduleWidgetConfigureActivity.APPEARANCE_GLASS)
        assertEquals(4, ScheduleWidgetConfigureActivity.APPEARANCE_TRANSPARENT)
    }

    @Test
    fun todayWidgetPreviewUsesScheduleItemWording() {
        assertEquals("Today · 1 schedule item", todayWidgetEventCountLabel(1))
        assertEquals("Today · 0 schedule items", todayWidgetEventCountLabel(0))
        assertEquals("Today · 3 schedule items", todayWidgetEventCountLabel(3))
    }

    @Test
    fun pinRequestSelectsTheRequestedWidgetProvider() {
        assertEquals(
            "app.shiftstudy.mobile.ScheduleWidgetProvider",
            WidgetPinProvider.className("nextEvent"),
        )
        assertEquals(
            "app.shiftstudy.mobile.TodayWidgetProvider",
            WidgetPinProvider.className("today"),
        )
        assertEquals(
            "app.shiftstudy.mobile.ExpandedTodayWidgetProvider",
            WidgetPinProvider.className("expandedToday"),
        )
        assertEquals(
            "app.shiftstudy.mobile.ExpandedTodayWidgetProvider",
            WidgetPinProvider.className("expandedToday"),
        )
        assertEquals(
            "app.shiftstudy.mobile.WeekWidgetProvider",
            WidgetPinProvider.className("week"),
        )
        assertEquals(
            "app.shiftstudy.mobile.NextClassWidgetProvider",
            WidgetPinProvider.className("nextClass"),
        )
        assertEquals(
            "app.shiftstudy.mobile.DeadlineWidgetProvider",
            WidgetPinProvider.className("upcomingDeadline"),
        )
    }

    @Test
    fun pinRequestUsesTheInstallingFlavorPackage() {
        val target = WidgetPinProvider.target("app.shiftstudy.mobile.visualreview", "nextEvent")

        assertEquals("app.shiftstudy.mobile.visualreview", target.packageName)
        assertEquals("app.shiftstudy.mobile.ScheduleWidgetProvider", target.className)
    }

    @Test(expected = IllegalArgumentException::class)
    fun pinRequestRejectsUnknownWidgetProvider() {
        WidgetPinProvider.className("other")
    }

    @Test
    fun launcherPreviewCatalogCoversEveryWidgetFamilyAndRepublishesExistingInstalls() {
        val previews = WidgetPickerPreviewCatalog.entries()

        assertEquals(
            setOf(
                ScheduleWidgetProvider::class.java,
                TodayWidgetProvider::class.java,
                ExpandedTodayWidgetProvider::class.java,
                WeekWidgetProvider::class.java,
                NextClassWidgetProvider::class.java,
                DeadlineWidgetProvider::class.java,
                MonthWidgetProvider::class.java,
                WorkSummaryWidgetProvider::class.java,
            ),
            previews.map { it.providerClass }.toSet(),
        )
        assertEquals(
            setOf(
                R.layout.schedule_widget_preview,
                R.layout.today_widget_preview,
                R.layout.expanded_today_widget_preview,
                R.layout.week_widget_preview,
                R.layout.next_class_widget_preview,
                R.layout.deadline_widget_preview,
                R.layout.month_widget_preview,
                R.layout.work_summary_widget_preview,
            ),
            previews.map { it.layoutResource }.toSet(),
        )
        assertEquals(6, WidgetPickerPreviewCatalog.version)
        assertEquals(
            ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY,
            ScheduleWidgetProvider.defaultType(ExpandedTodayWidgetProvider::class.java.name),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.TYPE_EXPANDED_TODAY,
            ScheduleWidgetProvider.fixedConfigurationType(ExpandedTodayWidgetProvider::class.java.name, false),
        )
        assertEquals("today_expanded", WidgetConfigurationProfileStore.providerKey(ExpandedTodayWidgetProvider::class.java.name))

        val expandedInfo = File("src/main/res/xml/expanded_today_widget_info.xml").readText()
        assertTrue(expandedInfo.contains("android:targetCellWidth=\"4\""))
        assertTrue(expandedInfo.contains("android:targetCellHeight=\"3\""))
        val weekInfo = File("src/main/res/xml/week_widget_info.xml").readText()
        assertTrue(weekInfo.contains("android:targetCellWidth=\"4\""))
        assertTrue(weekInfo.contains("android:targetCellHeight=\"2\""))
        assertTrue(weekInfo.contains("android:maxResizeHeight=\"250dp\""))
        val manifest = File("src/main/AndroidManifest.xml").readText()
        assertTrue(manifest.contains(".ExpandedTodayWidgetProvider"))
    }

    @Test
    fun dedicatedFamiliesKeepTheirContentFilter() {
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
            ScheduleWidgetProvider.defaultContent("app.shiftstudy.mobile.NextClassWidgetProvider"),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
            ScheduleWidgetProvider.defaultContent("app.shiftstudy.mobile.DeadlineWidgetProvider"),
        )
    }

    @Test
    fun newProviderInstancesKeepTheirPresetLayout() {
        assertEquals(
            ScheduleWidgetConfigureActivity.TYPE_NEXT_EVENT,
            ScheduleWidgetProvider.fixedConfigurationType(
                ScheduleWidgetProvider::class.java.name,
                hasSavedType = false,
            ),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.TYPE_TODAY,
            ScheduleWidgetProvider.fixedConfigurationType(
                TodayWidgetProvider::class.java.name,
                hasSavedType = false,
            ),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.TYPE_WEEK,
            ScheduleWidgetProvider.fixedConfigurationType(
                WeekWidgetProvider::class.java.name,
                hasSavedType = false,
            ),
        )
    }

    @Test
    fun savedLegacyScheduleWidgetKeepsItsExistingCustomizableLayout() {
        assertNull(
            ScheduleWidgetProvider.fixedConfigurationType(
                ScheduleWidgetProvider::class.java.name,
                hasSavedType = true,
            ),
        )
    }

    @Test
    fun fixedWidgetFamiliesUseTheirOwnProjectionWithoutSavedSettings() {
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
            widgetContentForProvider(NextClassWidgetProvider::class.java.name, null),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
            widgetContentForProvider(
                NextClassWidgetProvider::class.java.name,
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
            ),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
            widgetContentForProvider(DeadlineWidgetProvider::class.java.name, null),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_WORK,
            widgetContentForProvider(
                ScheduleWidgetProvider::class.java.name,
                ScheduleWidgetConfigureActivity.CONTENT_WORK,
            ),
        )
        assertEquals(
            ScheduleWidgetConfigureActivity.CONTENT_ALL,
            widgetContentForProvider(ScheduleWidgetProvider::class.java.name, null),
        )
    }

    @Test
    fun narrowEmptyWidgetsUseConciseCopyForEachFixedCategory() {
        assertEquals(
            R.string.schedule_widget_empty_classes_compact to R.string.schedule_widget_empty_hint_compact,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
                compact = true,
            ),
        )
        assertEquals(
            R.string.schedule_widget_empty_deadlines_compact to R.string.schedule_widget_empty_hint_compact,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
                compact = true,
            ),
        )
        assertEquals(
            R.string.schedule_widget_empty_work_compact to R.string.schedule_widget_empty_hint_compact,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_WORK,
                compact = true,
            ),
        )
    }

    @Test
    fun expandedEmptyWidgetsUseConciseActionsForTheirSelectedContent() {
        assertEquals(
            R.string.schedule_widget_empty_classes to R.string.schedule_widget_empty_hint_classes,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_CLASSES,
                compact = false,
            ),
        )
        assertEquals(
            R.string.schedule_widget_empty_study to R.string.schedule_widget_empty_hint_study,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_STUDY,
                compact = false,
            ),
        )
        assertEquals(
            R.string.schedule_widget_empty_deadlines to R.string.schedule_widget_empty_hint_deadlines,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_DEADLINES,
                compact = false,
            ),
        )
        assertEquals(
            R.string.schedule_widget_no_events to R.string.schedule_widget_empty_hint_all,
            scheduleWidgetEmptyResources(
                ScheduleWidgetConfigureActivity.CONTENT_ALL,
                compact = false,
            ),
        )
    }

    @Test
    fun tallNarrowTwoByTwoWidgetUsesReadableSingleLineContent() {
        assertEquals(
            ScheduleWidgetLayout.TALL_NARROW,
            scheduleWidgetLayout(widthDp = 196f, heightDp = 272f),
        )
        assertEquals(
            ScheduleWidgetTextScale.TALL_NARROW,
            scheduleWidgetTextScale(ScheduleWidgetLayout.TALL_NARROW),
        )
        assertEquals(
            ScheduleWidgetLayout.COMPACT,
            scheduleWidgetLayout(widthDp = 175f, heightDp = 106f),
        )
        assertEquals(
            ScheduleWidgetLayout.SHORT_WIDE,
            scheduleWidgetLayout(widthDp = 360f, heightDp = 106f),
        )
    }

    @Test
    fun narrowWidgetKeepsEmptyStateCopyShortEvenWhenTall() {
        assertEquals(
            true,
            scheduleWidgetUsesCompactEmptyCopy(
                widthDp = 196f,
                layout = ScheduleWidgetLayout.TALL_NARROW,
            ),
        )
        assertEquals(
            false,
            scheduleWidgetUsesCompactEmptyCopy(
                widthDp = 360f,
                layout = ScheduleWidgetLayout.EXPANDED,
            ),
        )
    }
}

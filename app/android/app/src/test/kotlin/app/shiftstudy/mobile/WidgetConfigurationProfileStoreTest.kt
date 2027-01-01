package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetConfigurationProfileStoreTest {
    @Test
    fun privatePlansRoundTripWithoutChangingExistingWidgetIdsOrLegacyDefaults() {
        val profile = WidgetConfigurationProfile("today", 1, 5, 2, 0, 100, privacy = true)
        assertEquals(profile, WidgetConfigurationProfile.fromMap(profile.toMap()))
        assertEquals(false, WidgetConfigurationProfile.fromMap(profile.toMap() - "privacy")?.privacy)
        assertNull(WidgetConfigurationProfile.fromMap(profile.toMap() + ("privacy" to "yes")))
        assertNull(WidgetConfigurationProfile.fromMap(profile.toMap() + ("content" to 6)))
        val chosen = WidgetConfigurationProfileStore.applyToNewWidget(profile, null, null)
        assertTrue(chosen.privacy)
        assertEquals(ScheduleWidgetConfigureActivity.CONTENT_PLANS, chosen.content)
        assertEquals("personal", nextProjectionKey(chosen.content))
        assertTrue(matchesWidgetContentFilter(chosen.content, "personal"))
        assertFalse(matchesWidgetContentFilter(chosen.content, "work"))
        val counts = mapOf("personal" to 2, "work" to 3)
        assertEquals(2, monthWidgetEventCount(counts, chosen.content))
        assertEquals(5, monthWidgetEventCount(counts, ScheduleWidgetConfigureActivity.CONTENT_ALL))
    }

    @Test
    fun profileSerializationNeverContainsLauncherWidgetId() {
        val profile = WidgetConfigurationProfile("today", 1, 3, 3, 4, 78)

        val restored = WidgetConfigurationProfile.fromMap(profile.toMap())

        assertEquals(profile, restored)
        assertFalse(profile.toMap().containsKey("widgetId"))
        assertEquals("Today’s schedule · Classes", profile.label())
    }

    @Test
    fun mergeRetainsExistingProfilesAndAddsOnlyNewReusableSetups() {
        val current = WidgetConfigurationProfile("today", 1, 1, 0, 0, 100)
        val next = WidgetConfigurationProfile("week", 2, 0, 2, 3, 75)

        assertEquals(
            listOf(current, next),
            WidgetConfigurationProfileStore.mergeProfiles(
                listOf(current),
                listOf(current, next),
                replace = false,
            ),
        )
        assertEquals(
            listOf(next),
            WidgetConfigurationProfileStore.mergeProfiles(
                listOf(current),
                listOf(next),
                replace = true,
            ),
        )
    }

    @Test
    fun mergeRejectsProfilesWhenCombinedListExceedsLimit() {
        val existing = (0 until 1000).map(::profileFor)
        val incoming = listOf(profileFor(1000))

        assertNull(
            WidgetConfigurationProfileStore.mergeProfiles(
                existing,
                incoming,
                replace = false,
            ),
        )
        assertEquals(
            incoming,
            WidgetConfigurationProfileStore.mergeProfiles(
                existing,
                incoming,
                replace = true,
            ),
        )
    }

    @Test
    fun restoredProfileIsOfferedToItsWidgetFamilyAndAppliedToANewWidget() {
        val todayProfile = WidgetConfigurationProfile("today", 1, 1, 2, 3, 80)
        val weekProfile = WidgetConfigurationProfile("week", 2, 0, 1, 4, 65)
        val restored = checkNotNull(
            WidgetConfigurationProfileStore.mergeProfiles(
                emptyList(),
                listOf(todayProfile, weekProfile),
                replace = false,
            ),
        )

        assertEquals(
            listOf(todayProfile),
            WidgetConfigurationProfileStore.profilesForProvider(restored, "today"),
        )
        assertEquals(
            WidgetConfigurationSelection(1, 1, 2, 3, 80),
            WidgetConfigurationProfileStore.applyToNewWidget(
                todayProfile,
                fixedType = null,
                fixedContent = null,
            ),
        )
        assertEquals(
            WidgetConfigurationSelection(0, 3, 2, 3, 80),
            WidgetConfigurationProfileStore.applyToNewWidget(
                todayProfile,
                fixedType = 0,
                fixedContent = 3,
            ),
        )
    }

    @Test
    fun profileValidationRejectsUnknownProviderAndOutOfRangeSettings() {
        assertNull(WidgetConfigurationProfile.fromMap(mapOf(
            "provider" to "unknown",
            "type" to 0,
            "content" to 0,
            "appearance" to 0,
            "background" to 0,
            "opacity" to 100,
        )))
        val month = WidgetConfigurationProfile("month", 3, 0, 0, 0, 100)
        assertEquals(month, WidgetConfigurationProfile.fromMap(month.toMap()))
        val workSummary = WidgetConfigurationProfile("work_summary", 4, 1, 2, 3, 85)
        assertEquals(workSummary, WidgetConfigurationProfile.fromMap(workSummary.toMap()))
        val expandedToday = WidgetConfigurationProfile("today_expanded", 5, 0, 0, 0, 100)
        assertEquals(expandedToday, WidgetConfigurationProfile.fromMap(expandedToday.toMap()))
        assertNull(WidgetConfigurationProfile.fromMap(mapOf(
            "provider" to "today",
            "type" to 0,
            "content" to 0,
            "appearance" to 0,
            "background" to 0,
            "opacity" to 101,
        )))
        assertTrue(
            WidgetConfigurationProfileStore.mergeProfiles(
                emptyList(),
                emptyList(),
                replace = false,
            )?.isEmpty() == true,
        )
    }

    private fun profileFor(index: Int) = WidgetConfigurationProfile(
        provider = listOf("schedule", "today", "week", "month", "work_summary", "next_class", "deadline")[index % 7],
        type = index / 7 % 5,
        content = index / 15 % 5,
        appearance = index / 75 % 5,
        background = index / 375 % 7,
        opacity = 50 + index / 2625 % 51,
    )
}

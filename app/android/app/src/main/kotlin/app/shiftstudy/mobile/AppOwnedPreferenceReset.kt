package app.shiftstudy.mobile

internal enum class AppOwnedPreferenceResetResult {
    CLEARED,
    FAILED_AND_RESTORED,
    RESTORE_FAILED,
}

/** Preference files that contain user-facing StudyShift settings or cached data. */
internal object AppOwnedPreferenceReset {
    // Widget picker previews are derived from packaged layouts, not user state,
    // so they are intentionally preserved across an in-app data reset.
    val preferenceFileNames = listOf(
        "startup_appearance",
        "studyshift_permissions",
        "studyshift_security",
        "shift_study_widget",
        "shift_study_widget_instances",
        WidgetConfigurationProfileStore.PREFERENCE_FILE,
        "studyshift_import_draft",
    )

    /** Clears all files, restoring their saved values if any clear fails. */
    fun clearPreferenceFiles(
        snapshot: (String) -> Map<String, Any?>,
        clear: (String) -> Boolean,
        restore: (String, Map<String, Any?>) -> Boolean,
    ): AppOwnedPreferenceResetResult {
        val snapshots = preferenceFileNames.associateWith { name ->
            snapshot(name).mapValues { (_, value) -> if (value is Set<*>) value.toSet() else value }
        }
        var clearedAll = true
        for (name in preferenceFileNames) {
            val cleared = try {
                clear(name)
            } catch (_: Exception) {
                false
            }
            if (!cleared) clearedAll = false
        }
        if (clearedAll) return AppOwnedPreferenceResetResult.CLEARED

        var restoredAll = true
        for (name in preferenceFileNames.asReversed()) {
            val restored = try {
                restore(name, snapshots.getValue(name))
            } catch (_: Exception) {
                false
            }
            if (!restored) restoredAll = false
        }
        return if (restoredAll) {
            AppOwnedPreferenceResetResult.FAILED_AND_RESTORED
        } else {
            AppOwnedPreferenceResetResult.RESTORE_FAILED
        }
    }
}

package app.shiftstudy.mobile

/** Initial location for Android's save picker; the user can still choose another folder. */
internal fun backupSaveInitialUri(): String =
    "content://com.android.externalstorage.documents/document/primary%3ADownload"

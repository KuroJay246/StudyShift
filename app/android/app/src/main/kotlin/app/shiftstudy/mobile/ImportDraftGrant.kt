package app.shiftstudy.mobile

/** A picker result is temporary. Only a resumable column mapping needs a durable grant. */
internal fun <T : Any> commitImportDraft(
    previous: T?,
    next: T?,
    offered: T?,
    retain: (T) -> Boolean,
    commit: () -> Boolean,
    release: (T) -> Unit,
): Boolean {
    if (previous == next) return commit()
    if (next != null && (next != offered || !retain(next))) return false
    var saved = false
    try {
        saved = commit()
        return saved
    } finally {
        (if (saved) previous else next)?.let(release)
    }
}

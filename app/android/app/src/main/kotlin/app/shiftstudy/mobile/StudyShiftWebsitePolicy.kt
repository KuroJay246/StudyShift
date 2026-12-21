package app.shiftstudy.mobile

import java.net.URI

/** Allowlist for the two public StudyShift website destinations exposed in About. */
internal object StudyShiftWebsitePolicy {
    fun isAllowed(value: String?): Boolean {
        if (value.isNullOrBlank()) return false
        val uri = runCatching { URI(value) }.getOrNull() ?: return false
        return uri.scheme == "https" &&
            uri.host == "kurojay246.github.io" &&
            (uri.port == -1 || uri.port == 443) &&
            uri.userInfo == null &&
            uri.path == "/StudyShift/" &&
            uri.query == null &&
            (uri.fragment.isNullOrEmpty() || uri.fragment == "release-notes")
    }
}

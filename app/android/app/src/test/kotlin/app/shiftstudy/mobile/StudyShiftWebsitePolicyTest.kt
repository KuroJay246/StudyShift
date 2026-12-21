package app.shiftstudy.mobile

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StudyShiftWebsitePolicyTest {
    @Test
    fun allowsOnlyTheOfficialStudyShiftPageAndReleaseNotes() {
        assertTrue(StudyShiftWebsitePolicy.isAllowed("https://kurojay246.github.io/StudyShift/"))
        assertTrue(StudyShiftWebsitePolicy.isAllowed("https://kurojay246.github.io/StudyShift/#release-notes"))
        assertTrue(StudyShiftWebsitePolicy.isAllowed("https://kurojay246.github.io:443/StudyShift/"))
    }

    @Test
    fun rejectsOtherHostsPathsAndUrlFeatures() {
        listOf(
            null,
            "http://kurojay246.github.io/StudyShift/",
            "https://kurojay246.github.io.evil.test/StudyShift/",
            "https://user@kurojay246.github.io/StudyShift/",
            "https://kurojay246.github.io/other/",
            "https://kurojay246.github.io/StudyShift/?redirect=example",
            "https://kurojay246.github.io/StudyShift/#private",
        ).forEach { assertFalse("Rejected: $it", StudyShiftWebsitePolicy.isAllowed(it)) }
    }
}

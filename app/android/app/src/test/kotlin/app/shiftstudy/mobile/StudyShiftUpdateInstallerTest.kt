package app.shiftstudy.mobile

import android.content.pm.Signature
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StudyShiftUpdateInstallerTest {
    @Test
    fun onlySealedSelfUpdatesBlockAnotherSubmission() {
        val pkg = "app.shiftstudy.mobile"
        assertTrue(StudyShiftUpdateInstaller.isPendingSelfUpdate(pkg, pkg, true))
        assertTrue(!StudyShiftUpdateInstaller.isPendingSelfUpdate(pkg, pkg, false))
        assertTrue(!StudyShiftUpdateInstaller.isPendingSelfUpdate(pkg, null, true))
        assertTrue(!StudyShiftUpdateInstaller.isPendingSelfUpdate(pkg, "$pkg.review", true))
    }

    @get:Rule
    val temporaryFolder = TemporaryFolder()

    @Test
    fun createsTheSingleNativeOwnedUpdatesFolderUnderAppCache() {
        val cache = temporaryFolder.newFolder("app-cache")

        val updateDirectory = StudyShiftUpdateInstaller.updateDirectory(cache)

        assertEquals(File(cache, "updates").canonicalFile, updateDirectory)
        assertTrue(updateDirectory.isDirectory)
    }
    @Test
    fun returnsNullWhenSigningCertificateIsAbsent() {
        assertNull(StudyShiftUpdateInstaller.signingCertificateSha256(null))
        assertNull(StudyShiftUpdateInstaller.signingCertificateSha256(emptyArray<Signature>()))
    }

    @Test
    fun acceptsOnlyTheInstalledProductionPackageAndSigner() {
        StudyShiftUpdateInstaller.validateUpdateIdentity(
            activityPackageName = "app.shiftstudy.mobile",
            requestedPackageName = "app.shiftstudy.mobile",
            archivePackageName = "app.shiftstudy.mobile",
            installedSignerSha256 = "A".repeat(64),
            requestedSignerSha256 = "a".repeat(64),
            archiveSignerSha256 = "A".repeat(64),
        )
    }

    @Test
    fun rejectsReviewPackageEvenWhenFlutterRequestsIt() {
        val error = assertThrows(IllegalArgumentException::class.java) {
            StudyShiftUpdateInstaller.validateUpdateIdentity(
                activityPackageName = "app.shiftstudy.mobile.review",
                requestedPackageName = "app.shiftstudy.mobile.review",
                archivePackageName = "app.shiftstudy.mobile.review",
                installedSignerSha256 = "A".repeat(64),
                requestedSignerSha256 = "A".repeat(64),
                archiveSignerSha256 = "A".repeat(64),
            )
        }
        assertEquals("Updates are supported only by the StudyShift app.", error.message)
    }

    @Test
    fun rejectsFlutterSuppliedSignerThatDiffersFromInstalledSigner() {
        assertThrows(IllegalArgumentException::class.java) {
            StudyShiftUpdateInstaller.validateUpdateIdentity(
                activityPackageName = "app.shiftstudy.mobile",
                requestedPackageName = "app.shiftstudy.mobile",
                archivePackageName = "app.shiftstudy.mobile",
                installedSignerSha256 = "A".repeat(64),
                requestedSignerSha256 = "B".repeat(64),
                archiveSignerSha256 = "A".repeat(64),
            )
        }
    }

    @Test
    fun rejectsArchiveSignerThatDiffersFromInstalledSigner() {
        assertThrows(IllegalArgumentException::class.java) {
            StudyShiftUpdateInstaller.validateUpdateIdentity(
                activityPackageName = "app.shiftstudy.mobile",
                requestedPackageName = "app.shiftstudy.mobile",
                archivePackageName = "app.shiftstudy.mobile",
                installedSignerSha256 = "A".repeat(64),
                requestedSignerSha256 = "A".repeat(64),
                archiveSignerSha256 = "B".repeat(64),
            )
        }
    }
}

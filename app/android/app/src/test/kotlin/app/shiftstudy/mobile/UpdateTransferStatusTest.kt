package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateTransferStatusTest {
    @Test
    fun reportsMeasuredProgressWithoutClaimingInstallationAtFullDownload() {
        assertEquals("Starting download…", updateTransferStatus(0))
        assertEquals("Downloading 1%", updateTransferStatus(1))
        assertEquals("Downloading 99%", updateTransferStatus(99))
        assertEquals("Verifying download…", updateTransferStatus(100))
    }
}

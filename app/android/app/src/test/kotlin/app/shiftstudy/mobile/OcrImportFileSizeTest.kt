package app.shiftstudy.mobile

import java.io.ByteArrayInputStream
import java.io.IOException
import org.junit.Assert.fail
import org.junit.Assert.assertThrows
import org.junit.Test

class OcrImportFileSizeTest {
    @Test
    fun acceptsAnUnknownSizeStreamWithinTheOcrLimit() {
        try {
            requireOcrFileWithinLimit(-1, ByteArrayInputStream(byteArrayOf(1, 2, 3)), 3)
        } catch (error: IOException) {
            fail("A stream at the byte limit should be accepted: ${error.message}")
        }
    }

    @Test
    fun rejectsAnUnknownSizeStreamOverTheOcrLimit() {
        assertThrows(IOException::class.java) {
            requireOcrFileWithinLimit(-1, ByteArrayInputStream(byteArrayOf(1, 2, 3, 4)), 3)
        }
    }
}

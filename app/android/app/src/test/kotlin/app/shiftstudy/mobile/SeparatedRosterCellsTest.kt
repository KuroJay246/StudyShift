package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SeparatedRosterCellsTest {
    @Test fun splitOnWideGuttersOnly() {
        val ink = BooleanArray(74) { it in 2..10 || it in 14..23 || it in 60..70 }
        assertEquals(listOf(2..23, 60..70), separatedInk(ink, 14))
        assertTrue(separatedInk(BooleanArray(80), 14).isEmpty())
    }

    @Test fun neverFillMissingDates() {
        assertTrue(isOrderedDateRow((1..15).toList()))
        assertTrue(isOrderedDateRow((16..31).toList()))
        for (bad in listOf(0, 9, 11, 14, 32)) {
            assertFalse(isOrderedDateRow((1..15).map { if (it == 10) bad else it }))
        }
        assertFalse(isOrderedDateRow((1..15).filter { it != 10 }))
    }
}

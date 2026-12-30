package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ImportDraftGrantTest {
    private val calls = mutableListOf<String>()

    private fun save(previous: String?, next: String?, allowed: Boolean = true, saved: Boolean = true) =
        commitImportDraft(
            previous, next, offered = "picked",
            retain = { calls += "retain $it"; allowed },
            commit = { calls += "save"; saved },
            release = { calls += "release $it" },
        )

    @Test
    fun parsedPreviewNeedsNoPersistentSource() {
        assertTrue(save(null, null))
        assertEquals(listOf("save"), calls)
    }

    @Test
    fun onlyCurrentSelectionCanReplaceDraftAndOldGrantSurvivesUntilCommit() {
        assertFalse(save("old", "unrelated"))
        assertTrue(calls.isEmpty())
        assertTrue(save("old", "picked"))
        assertEquals(listOf("retain picked", "save", "release old"), calls)
        calls.clear()
        assertTrue(save("picked", "picked"))
        assertTrue(save("picked", null))
        assertEquals(listOf("save", "save", "release picked"), calls)
    }

    @Test
    fun failedWriteDropsOnlyNewAccessAndDeniedReadCannotReplaceSavedMapping() {
        assertFalse(save("old", "picked", saved = false))
        assertEquals(listOf("retain picked", "save", "release picked"), calls)
        calls.clear()
        assertFalse(save("old", "picked", allowed = false))
        assertEquals(listOf("retain picked"), calls)
    }
}

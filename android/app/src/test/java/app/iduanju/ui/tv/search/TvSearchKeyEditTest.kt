package app.iduanju.ui.tv.search

import org.junit.Assert.assertEquals
import org.junit.Test

class TvSearchKeyEditTest {
    @Test
    fun appendsLettersAndDigits() {
        assertEquals("中文A0", applySearchKey(applySearchKey("中文", "A"), "0"))
    }

    @Test
    fun stopsAppendingAtPrototypeLimit() {
        val query = "1234567890123456"
        assertEquals(query, applySearchKey(query, "A"))
    }

    @Test
    fun backspaceDeletesOneCodePointAndWorksOnEmptyQuery() {
        assertEquals("中文", applySearchKey("中文😀", SEARCH_BACKSPACE))
        assertEquals("中", applySearchKey("中文", SEARCH_BACKSPACE))
        assertEquals("", applySearchKey("", SEARCH_BACKSPACE))
    }

    @Test
    fun clearsQueryFromAnyInputMethod() {
        assertEquals("", applySearchKey("中文A0", SEARCH_CLEAR))
    }
}

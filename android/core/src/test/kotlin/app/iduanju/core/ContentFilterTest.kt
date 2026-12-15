package app.iduanju.core

import app.iduanju.core.util.ContentFilter
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 词表现由用户维护：默认种子仍然是同一份，可增删，空表不得让过滤器命中一切。 */
class ContentFilterTest {
    @After fun restoreDefaults() = ContentFilter.update(ContentFilter.defaultCjk, ContentFilter.defaultLatin)

    @Test fun shippedDefaultsStillBlockMinors() {
        assertTrue(ContentFilter.isBlocked(listOf("Loli Collection")))
        assertTrue(ContentFilter.isBlocked(listOf("萝莉")))
        assertFalse(ContentFilter.isBlocked(listOf("Secret Class")))
    }

    @Test fun userWordsApplyImmediatelyAndCanBeRemoved() {
        ContentFilter.update(listOf("自定义中文词"), listOf("customword"))
        assertTrue(ContentFilter.isBlocked(listOf("这是自定义中文词标题")))
        assertTrue(ContentFilter.isBlocked(listOf("a customword b")))

        ContentFilter.update(ContentFilter.defaultCjk, ContentFilter.defaultLatin)
        assertFalse(ContentFilter.isBlocked(listOf("这是自定义中文词标题")))
        assertFalse(ContentFilter.isBlocked(listOf("a customword b")))
        assertTrue(ContentFilter.isBlocked(listOf("萝莉")))
    }

    @Test fun emptyListsDoNotMatchEverything() {
        ContentFilter.update(emptyList(), emptyList())
        assertFalse(ContentFilter.isBlocked(listOf("任何标题 / Anything")))
        assertTrue(ContentFilter.cjk.isEmpty())
    }

    @Test fun parseAcceptsLinesAndCommas() {
        assertEquals(listOf("loli", "正太", "joshi kousei"),
            ContentFilter.parse("loli\n正太，joshi kousei\n\n"))
        // 去重（忽略大小写）但保留首次出现的写法与顺序。
        assertEquals(listOf("JK制服", "jk"), ContentFilter.parse("JK制服\njk\nJK制服"))
    }

    @Test fun latinMatchesWholeWordsOnly() {
        ContentFilter.update(emptyList(), listOf("jk"))
        assertTrue(ContentFilter.isBlocked(listOf("JK 制服少女")))
        assertFalse(ContentFilter.isBlocked(listOf("jkl")))
    }
}

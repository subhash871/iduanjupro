package app.iduanju.core.sync

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SyncBaselineTest {
    private val doc = SyncDocument(
        groups = mapOf("prefs" to SyncGroup(true, mapOf("speed" to "2"))),
        collections = mapOf("cmsSites" to mapOf("a" to mapOf("name" to "\"A\""))),
        tombstones = mapOf("cmsSites" to mapOf("b" to TOMBSTONE_AT)),
    )

    @Test
    fun targetMismatchMeansNoBaseline() {
        val text = SyncBaseline.encode(SyncBaseline.hash(doc), "https://a/|u1")
        assertNull(SyncBaseline.decode(text, "https://a/|u2"))
        assertNull(SyncBaseline.decode("{broken", "https://a/|u1"))
    }

    @Test
    fun baselineKeepsHashesAndTombstones() {
        val hashed = SyncBaseline.hash(doc)
        val restored = SyncBaseline.decode(SyncBaseline.encode(hashed, TARGET), TARGET)
        assertEquals(hashed, restored)
        assertEquals(CanonicalJson.sha256("\"A\""), restored?.item("cmsSites", "a")?.get("name"))
        assertEquals(TOMBSTONE_AT, restored?.tombstone("cmsSites", "b"))
    }

    @Test
    fun canonicalFormIgnoresKeyOrderAndNumberSpelling() {
        val left = JSONObject("""{"b":2.0,"a":{"y":[1,"x"],"x":null}}""")
        val right = JSONObject("""{"a":{"x":null,"y":[1.00,"x"]},"b":2}""")
        assertEquals(CanonicalJson.of(left), CanonicalJson.of(right))
        assertEquals("""{"a":{"x":null,"y":[1,"x"]},"b":2}""", CanonicalJson.of(left))
        assertNotEquals(CanonicalJson.ofString("1"), CanonicalJson.of(JSONObject("""{"v":1}""")))
    }

    private companion object {
        const val TARGET = "https://dav.example.com/iDuanJu/|demo"
        const val TOMBSTONE_AT = 1_799_000_000_000L
    }
}

package app.iduanju.core.sync

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** 规范化 JSON（规格「规范化 JSON」）：键序、数字写法、转义与非法数值。 */
class SyncV2CanonicalTest {

    @Test
    fun keysSortByUtf8BytesNotUtf16Units() {
        // U+1F600 的 UTF-16 首单元 D83D 小于 U+E000，UTF-8 首字节 F0 却大于 EE：顺序相反才能证明按 UTF-8 排序。
        val privateUse = "\uE000"
        val emoji = "\uD83D\uDE00"
        val obj = JSONObject().put(privateUse, 1).put(emoji, 2).put("a", 3)
        assertEquals("""{"a":3,"$privateUse":1,"$emoji":2}""", SyncV2Canonical.of(obj))
    }

    @Test
    fun numbersDropFractionAndNormalizeNegativeZero() {
        assertEquals("2", SyncV2Canonical.of(2.0))
        assertEquals("0", SyncV2Canonical.of(-0.0))
        assertEquals("0", SyncV2Canonical.of(0))
        assertEquals("1.5", SyncV2Canonical.of(1.5))
        assertEquals("100000000000000000000", SyncV2Canonical.of(1.0E20))
        assertEquals("0.0000001", SyncV2Canonical.of(1.0E-7))
    }

    @Test
    fun nonFiniteNumbersAreRejected() {
        assertThrows(SyncV2FormatException::class.java) { SyncV2Canonical.of(Double.NaN) }
        assertThrows(SyncV2FormatException::class.java) { SyncV2Canonical.of(Double.POSITIVE_INFINITY) }
    }

    @Test
    fun stringsUseStandardJsonEscapes() {
        assertEquals("\"a\\\"b\\\\c\\nd\\te\\u0001\"", SyncV2Canonical.of("a\"b\\c\nd\te\u0001"))
    }

    @Test
    fun arraysKeepOrderAndNoWhitespace() {
        val obj = JSONObject().put("b", JSONArray().put(2).put(1)).put("a", JSONObject().put("y", JSONArray().put("x")))
        assertEquals("""{"a":{"y":["x"]},"b":[2,1]}""", SyncV2Canonical.of(obj))
    }

    @Test
    fun goldenCanonicalOutputIsExact() {
        val golden = mapOf<Any, String>(
            0 to "0",
            -0.0 to "0",
            2.0 to "2",
            1.5 to "1.5",
            1.0E20 to "100000000000000000000",
            1.0E-7 to "0.0000001",
            -2.5 to "-2.5",
            java.math.BigDecimal("3.1400") to "3.14",
            "a\"b\\c\nd\te\u0001" to "\"a\\\"b\\\\c\\nd\\te\\u0001\"",
        )
        golden.forEach { (value, expected) -> assertEquals("$value", expected, SyncV2Canonical.of(value)) }
        assertEquals("""{"a":1,"b":[true,false,null],"z":"中"}""", SyncV2Canonical.of(JSONObject("""{"z":"中","b":[true,false,null],"a":1}""")))
    }

    @Test
    fun canonicalTextRoundTripsThroughOrgJson() {
        val text = SyncV2Canonical.of(JSONObject("""{"n":2,"o":{"z":[1,"q"],"a":null},"s":"中"}"""))
        assertEquals("""{"n":2,"o":{"a":null,"z":[1,"q"]},"s":"中"}""", text)
        assertEquals(text, SyncV2Canonical.of(JSONObject(text)))
    }
}

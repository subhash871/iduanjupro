package app.iduanju.core.sync

import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal

/** 同步 v2 的规范化 JSON（规格 `shared/sync/sync-v2.md`「规范化 JSON」）。 */
object SyncV2Canonical {
    private const val QUOTE = '"'
    private const val BACKSLASH = '\\'
    private const val LAST_PRINTABLE_CONTROL = 0x20
    private const val HEX_ESCAPE = "\\u"

    fun of(value: Any?): String = StringBuilder().also { write(it, value) }.toString()

    fun ofObject(obj: JSONObject): String = of(obj)

    fun ofArray(array: JSONArray): String = of(array)

    fun ofString(text: String): String = of(text)

    /** 键按 UTF-8 字节升序比较；同一台设备与各端都必须得到同一顺序。 */
    internal val utf8Order: Comparator<String> = Comparator { left, right ->
        val a = left.toByteArray(Charsets.UTF_8)
        val b = right.toByteArray(Charsets.UTF_8)
        val shared = minOf(a.size, b.size)
        for (index in 0 until shared) {
            val diff = (a[index].toInt() and BYTE_MASK) - (b[index].toInt() and BYTE_MASK)
            if (diff != 0) return@Comparator diff
        }
        a.size - b.size
    }

    private const val BYTE_MASK = 0xFF

    private fun write(out: StringBuilder, value: Any?) {
        when (value) {
            null, JSONObject.NULL -> out.append("null")
            is JSONObject -> writeObject(out, value)
            is JSONArray -> writeArray(out, value)
            is String -> writeString(out, value)
            is Boolean -> out.append(value)
            is Number -> out.append(number(value))
            else -> throw SyncV2FormatException("规范化 JSON 不支持的值类型：${value.javaClass.name}")
        }
    }

    private fun writeObject(out: StringBuilder, obj: JSONObject) {
        out.append('{')
        obj.keys().asSequence().sortedWith(utf8Order).forEachIndexed { index, key ->
            if (index > 0) out.append(',')
            writeString(out, key)
            out.append(':')
            write(out, obj.opt(key))
        }
        out.append('}')
    }

    private fun writeArray(out: StringBuilder, array: JSONArray) {
        out.append('[')
        for (index in 0 until array.length()) {
            if (index > 0) out.append(',')
            write(out, array.opt(index))
        }
        out.append(']')
    }

    private fun writeString(out: StringBuilder, text: String) {
        out.append(QUOTE)
        for (ch in text) {
            when {
                ch == QUOTE -> out.append(BACKSLASH).append(QUOTE)
                ch == BACKSLASH -> out.append(BACKSLASH).append(BACKSLASH)
                ch == '\b' -> out.append("\\b")
                ch == '\u000C' -> out.append("\\f")
                ch == '\n' -> out.append("\\n")
                ch == '\r' -> out.append("\\r")
                ch == '\t' -> out.append("\\t")
                ch.code < LAST_PRINTABLE_CONTROL -> out.append(HEX_ESCAPE).append(hex4(ch.code))
                else -> out.append(ch)
            }
        }
        out.append(QUOTE)
    }

    /** 整数不带 `.0`，`-0` 归为 `0`，其他有限数值取最短可往返的十进制；非有限数值非法。 */
    private fun number(value: Number): String {
        if (value is Int || value is Long || value is Short || value is Byte) return value.toString()
        val decimal = when (value) {
            is BigDecimal -> value
            else -> BigDecimal(value.toDouble().takeIf { it.isFinite() }?.toString() ?: throw SyncV2FormatException("规范化 JSON 不接受非有限数值：$value"))
        }
        if (decimal.signum() == 0) return "0"
        val stripped = decimal.stripTrailingZeros()
        return if (stripped.scale() <= 0) stripped.toBigIntegerExact().toString() else stripped.toPlainString()
    }

    private fun hex4(code: Int): String = code.toString(16).padStart(4, '0')
}

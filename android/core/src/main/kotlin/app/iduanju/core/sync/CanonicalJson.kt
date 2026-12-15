package app.iduanju.core.sync

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.math.BigDecimal
import java.security.MessageDigest
import java.util.Locale

/**
 * 规范化 JSON：对象键排序、不含空白，数字统一成最短的十进制写法（2.0 与 2 相同）。
 * 只在本机比较（本机值对基线哈希），不要求与其他平台逐字节一致，但同一台设备上必须稳定。
 */
object CanonicalJson {
    private const val HEX_DIGITS = "0123456789abcdef"
    private const val NIBBLE_BITS = 4
    private const val NIBBLE_MASK = 0x0F
    private const val FIRST_PRINTABLE = 0x20
    private const val NULL_TEXT = "null"

    /** [container] 中 [key] 对应值的规范化文本；键不存在时返回 null。 */
    fun field(container: JSONObject, key: String): String? =
        if (container.has(key)) StringBuilder().also { write(it, container.opt(key)) }.toString() else null

    fun of(obj: JSONObject): String = StringBuilder().also { writeObject(it, obj) }.toString()

    fun of(arr: JSONArray): String = StringBuilder().also { writeArray(it, arr) }.toString()

    fun ofString(text: String): String = StringBuilder().also { writeString(it, text) }.toString()

    /** 把规范化文本解析回 org.json 的值，写进 [target] 的 [key]。 */
    fun putInto(target: JSONObject, key: String, canonical: String) {
        target.put(key, JSONTokener(canonical).nextValue())
    }

    /** 把规范化文本解析回 org.json 的值，追加到 [target]。 */
    fun appendTo(target: JSONArray, canonical: String) {
        target.put(JSONTokener(canonical).nextValue())
    }

    /** 解析规范化文本得到对象；不是对象时返回 null。 */
    fun objectOf(canonical: String): JSONObject? = JSONTokener(canonical).nextValue() as? JSONObject

    fun sha256(text: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
        val out = StringBuilder(digest.size * 2)
        for (byte in digest) {
            val unsigned = byte.toInt()
            out.append(HEX_DIGITS[(unsigned shr NIBBLE_BITS) and NIBBLE_MASK]).append(HEX_DIGITS[unsigned and NIBBLE_MASK])
        }
        return out.toString()
    }

    private fun write(sb: StringBuilder, value: Any?) {
        when (value) {
            null, JSONObject.NULL -> sb.append(NULL_TEXT)
            is JSONObject -> writeObject(sb, value)
            is JSONArray -> writeArray(sb, value)
            is String -> writeString(sb, value)
            is Boolean -> sb.append(value)
            is Number -> sb.append(numberText(value))
            else -> writeString(sb, value.toString())
        }
    }

    private fun writeObject(sb: StringBuilder, obj: JSONObject) {
        sb.append('{')
        obj.keys().asSequence().toList().sorted().forEachIndexed { index, key ->
            if (index > 0) sb.append(',')
            writeString(sb, key)
            sb.append(':')
            write(sb, obj.opt(key))
        }
        sb.append('}')
    }

    private fun writeArray(sb: StringBuilder, arr: JSONArray) {
        sb.append('[')
        for (index in 0 until arr.length()) {
            if (index > 0) sb.append(',')
            write(sb, arr.opt(index))
        }
        sb.append(']')
    }

    private fun writeString(sb: StringBuilder, text: String) {
        sb.append('"')
        for (ch in text) {
            when {
                ch == '"' -> sb.append("\\\"")
                ch == '\\' -> sb.append("\\\\")
                ch.code < FIRST_PRINTABLE -> sb.append("\\u").append(String.format(Locale.ROOT, "%04x", ch.code))
                else -> sb.append(ch)
            }
        }
        sb.append('"')
    }

    /** 各 org.json 实现对 2.0 的解析结果不同（Double、BigDecimal），统一成去掉尾零的十进制。 */
    private fun numberText(value: Number): String {
        val asDouble = value.toDouble()
        if (asDouble.isNaN() || asDouble.isInfinite()) return NULL_TEXT
        val decimal = if (value is BigDecimal) value else BigDecimal(value.toString())
        if (decimal.signum() == 0) return "0"
        return decimal.stripTrailingZeros().toPlainString()
    }
}

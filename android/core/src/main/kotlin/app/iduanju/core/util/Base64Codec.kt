package app.iduanju.core.util

/**
 * 纯 Kotlin 实现的 RFC 4648 Base64，替代 java.util.Base64（API 26 才提供，App minSdk 21 不能依赖）。
 * 行为与 java.util.Base64 对齐：
 * - [encode] 用标准字母表并带 "=" padding；[encodeUrlNoPadding] 用 URL-safe 字母表且不带 padding。
 * - 解码时 padding 可选（"QQ"、"QQ=="、"QQQ"、"QQQ=" 都合法），但 "=" 之后只能再跟 "="，
 *   且 padding 个数必须与前面的数据长度匹配；出现字母表以外的字符、padding 多余或错位、
 *   或数据长度对 4 取模等于 1（有效位不足一个字节）时抛 [IllegalArgumentException]，不会返回半截结果。
 */
object Base64Codec {
    private const val STANDARD_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    private const val URL_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    private const val PAD_CHAR = '='
    private const val ASCII_TABLE_SIZE = 128
    private const val BITS_PER_CHAR = 6
    private const val BITS_PER_BYTE = 8
    private const val CHARS_PER_QUANTUM = 4
    private const val BYTES_PER_QUANTUM = 3
    private const val CHAR_VALUE_MASK = 0x3F
    private const val BYTE_MASK = 0xFF
    private const val NOT_IN_ALPHABET = -1

    private val standardTable = decodeTable(STANDARD_ALPHABET)
    private val urlTable = decodeTable(URL_ALPHABET)

    fun encode(bytes: ByteArray): String = encodeWith(STANDARD_ALPHABET, bytes, isPadded = true)

    fun encodeUrlNoPadding(bytes: ByteArray): String = encodeWith(URL_ALPHABET, bytes, isPadded = false)

    /** 等价 Base64.getDecoder().decode：标准字母表，padding 可选。 */
    fun decode(text: String): ByteArray = decodeWith(standardTable, text)

    /** 等价 Base64.getUrlDecoder().decode：URL-safe 字母表，padding 可选。 */
    fun decodeUrl(text: String): ByteArray = decodeWith(urlTable, text)

    /** 等价 Base64.getMimeDecoder().decode：先丢掉换行等字母表与 "=" 以外的字符，其余规则同 [decode]。 */
    fun decodeMime(text: String): ByteArray = decodeWith(standardTable, text.filter { it == PAD_CHAR || valueOf(standardTable, it) != NOT_IN_ALPHABET })

    private fun encodeWith(alphabet: String, bytes: ByteArray, isPadded: Boolean): String {
        val out = StringBuilder((bytes.size + BYTES_PER_QUANTUM - 1) / BYTES_PER_QUANTUM * CHARS_PER_QUANTUM)
        var offset = 0
        while (offset + BYTES_PER_QUANTUM <= bytes.size) {
            appendQuantum(out, alphabet, packQuantum(bytes, offset))
            offset += BYTES_PER_QUANTUM
        }
        if (offset == bytes.size) return out.toString()
        val tail = encodeTail(alphabet, bytes, offset)
        out.append(tail)
        if (isPadded) repeat(CHARS_PER_QUANTUM - tail.length) { out.append(PAD_CHAR) }
        return out.toString()
    }

    private fun packQuantum(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and BYTE_MASK) shl (2 * BITS_PER_BYTE)) or
            ((bytes[offset + 1].toInt() and BYTE_MASK) shl BITS_PER_BYTE) or
            (bytes[offset + 2].toInt() and BYTE_MASK)

    private fun appendQuantum(out: StringBuilder, alphabet: String, packed: Int) {
        out.append(alphabet[(packed shr (3 * BITS_PER_CHAR)) and CHAR_VALUE_MASK])
        out.append(alphabet[(packed shr (2 * BITS_PER_CHAR)) and CHAR_VALUE_MASK])
        out.append(alphabet[(packed shr BITS_PER_CHAR) and CHAR_VALUE_MASK])
        out.append(alphabet[packed and CHAR_VALUE_MASK])
    }

    /** 编码末尾不足 3 字节的 1 或 2 个字节，不含 padding。 */
    private fun encodeTail(alphabet: String, bytes: ByteArray, offset: Int): String {
        val first = bytes[offset].toInt() and BYTE_MASK
        val isSingleByte = offset + 1 == bytes.size
        val second = if (isSingleByte) 0 else bytes[offset + 1].toInt() and BYTE_MASK
        val secondChar = if (isSingleByte) 0 else second shr 4
        val thirdChar = if (isSingleByte) 0 else (second and 0x0F) shl 2
        val chars = charArrayOf(alphabet[first shr 2], alphabet[((first and 0x03) shl 4) or secondChar], alphabet[thirdChar])
        return if (isSingleByte) String(chars, 0, 2) else String(chars)
    }

    private fun decodeWith(table: IntArray, text: String): ByteArray {
        val dataLength = checkedDataLength(table, text)
        val out = ByteArray(dataLength * BYTES_PER_QUANTUM / CHARS_PER_QUANTUM)
        var outIndex = 0
        var bits = 0
        var bitCount = 0
        for (i in 0 until dataLength) {
            bits = (bits shl BITS_PER_CHAR) or table[text[i].code]
            bitCount += BITS_PER_CHAR
            if (bitCount < BITS_PER_BYTE) continue
            bitCount -= BITS_PER_BYTE
            out[outIndex++] = (bits shr bitCount).toByte()
            bits = bits and ((1 shl bitCount) - 1)
        }
        return out
    }

    /** 校验并返回 "=" 之前的数据字符数：数据字符必须属于字母表，"=" 之后只能再跟 "="，且 padding 个数要匹配。 */
    private fun checkedDataLength(table: IntArray, text: String): Int {
        val padStart = text.indexOf(PAD_CHAR)
        val dataLength = if (padStart < 0) text.length else padStart
        for (i in 0 until dataLength) {
            if (valueOf(table, text[i]) == NOT_IN_ALPHABET) throw IllegalArgumentException("非法 Base64 字符 U+${text[i].code.toString(16)}（位置 $i）")
        }
        for (i in dataLength until text.length) {
            if (text[i] != PAD_CHAR) throw IllegalArgumentException("Base64 数据出现在 \"=\" 之后（位置 $i）")
        }
        val padding = text.length - dataLength
        if (!isPaddingValid(dataLength % CHARS_PER_QUANTUM, padding)) throw IllegalArgumentException("Base64 结尾不完整：数据 $dataLength 字符、padding $padding 个")
        return dataLength
    }

    /** 无 padding 时末尾不能只剩 1 个字符；有 padding 时 1 个 "=" 只配 3 个数据字符，2 个只配 2 个。 */
    private fun isPaddingValid(remainder: Int, padding: Int): Boolean = when (padding) {
        0 -> remainder != 1
        1 -> remainder == 3
        2 -> remainder == 2
        else -> false
    }

    private fun decodeTable(alphabet: String): IntArray = IntArray(ASCII_TABLE_SIZE) { NOT_IN_ALPHABET }.also { table ->
        alphabet.forEachIndexed { index, c -> table[c.code] = index }
    }

    private fun valueOf(table: IntArray, c: Char): Int = if (c.code < ASCII_TABLE_SIZE) table[c.code] else NOT_IN_ALPHABET
}

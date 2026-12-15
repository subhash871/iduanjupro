package app.iduanju.core.sync

import org.json.JSONObject

/** manifest 里的一个段描述符：未压缩原始字节的 SHA-256（小写十六进制）与字节数。 */
data class SyncV2Segment(val sha256: String, val bytes: Long)

/**
 * `sync2/manifest.json`（规格「路径与兼容」）：六个段必须全部出现，禁止额外段名；
 * 版本未知或描述符非法时抛 [SyncV2FormatException]，调用方不得回退到可能过期的 v1。
 */
data class SyncV2Manifest(val segments: Map<String, SyncV2Segment>) {

    init {
        val names = segments.keys
        if (names != SEGMENT_NAMES.toSet()) {
            throw SyncV2FormatException("manifest 段名必须恰好是 $SEGMENT_NAMES，实际 $names")
        }
        for (name in SEGMENT_NAMES) {
            val segment = requireNotNull(segments[name])
            if (!SyncV2Hash.isDigest(segment.sha256)) throw SyncV2FormatException("段 $name 的 sha256 非法")
            if (segment.bytes < 0 || segment.bytes > IdjsFileSet.MAX_SEGMENT_BYTES) throw SyncV2FormatException("段 $name 的长度非法：${segment.bytes}")
        }
    }

    fun segment(name: String): SyncV2Segment = segments[name] ?: throw SyncV2FormatException("manifest 缺少段：$name")

    /** 当前 manifest 引用的全部 blob 哈希。 */
    fun blobHashes(): Set<String> = segments.values.map { it.sha256 }.toSet()

    fun encode(): ByteArray {
        val out = JSONObject()
        out.put(KEY_VERSION, VERSION)
        val body = JSONObject()
        for (name in SEGMENT_NAMES) {
            val segment = segment(name)
            body.put(name, JSONObject().put(KEY_SHA256, segment.sha256).put(KEY_BYTES, segment.bytes))
        }
        out.put(KEY_SEGMENTS, body)
        return out.toString().toByteArray(Charsets.UTF_8)
    }

    companion object {
        const val VERSION = 2
        const val MANIFEST_PATH = "sync2/manifest.json"
        const val PREVIOUS_PATH = "sync2/manifest.previous.json"
        const val BLOBS_DIR = "sync2/blobs"
        val SEGMENT_NAMES = listOf("prefs", "portable", "plugins", "tvbox", "novels", "legado")
        private const val KEY_VERSION = "version"
        private const val KEY_SEGMENTS = "segments"
        private const val KEY_SHA256 = "sha256"
        private const val KEY_BYTES = "bytes"

        fun of(segments: Map<String, SyncV2Segment>): SyncV2Manifest = SyncV2Manifest(segments)

        /** 解出 manifest；版本未知、缺段、多段、描述符非法都抛 [SyncV2FormatException]。 */
        fun decode(bytes: ByteArray): SyncV2Manifest {
            val root = runCatching { JSONObject(String(bytes, Charsets.UTF_8)) }
                .getOrElse { throw SyncV2FormatException("manifest 不是合法 JSON") }
            val version = root.optInt(KEY_VERSION, -1)
            if (version != VERSION) throw SyncV2FormatException("manifest 版本未知：$version")
            val body = root.optJSONObject(KEY_SEGMENTS) ?: throw SyncV2FormatException("manifest 缺少 segments")
            val names = body.keys().asSequence().toSet()
            if (names != SEGMENT_NAMES.toSet()) throw SyncV2FormatException("manifest 段名必须恰好是 $SEGMENT_NAMES，实际 $names")
            val segments = LinkedHashMap<String, SyncV2Segment>()
            for (name in SEGMENT_NAMES) {
                val item = body.optJSONObject(name) ?: throw SyncV2FormatException("段 $name 不是对象")
                val sha = item.optString(KEY_SHA256)
                if (!SyncV2Hash.isDigest(sha)) throw SyncV2FormatException("段 $name 的 sha256 非法")
                val length = item.optLong(KEY_BYTES, -1L)
                if (length < 0) throw SyncV2FormatException("段 $name 缺少 bytes")
                segments[name] = SyncV2Segment(sha, length)
            }
            return SyncV2Manifest(segments)
        }
    }
}

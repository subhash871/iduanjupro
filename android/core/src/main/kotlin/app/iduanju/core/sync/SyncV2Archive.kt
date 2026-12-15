package app.iduanju.core.sync

import app.iduanju.core.util.Base64Codec
import org.json.JSONObject
import org.json.JSONTokener

/**
 * v1 归档（`sync.idjbackup` 解压后的 JSON 对象）与 v2 六段的互相映射（规格「段映射」）。
 * 只有还原归档供既有恢复层使用时，才把文件内容编码回 base64；网络与缓存里一律是原始字节。
 */
object SyncV2Archive {
    const val KEY_PORTABLE = "portable"
    const val KEY_PLUGIN_FILES = "pluginFiles"
    const val KEY_TVBOX_FILES = "tvboxFiles"
    const val KEY_NOVEL_FILES = "novelFiles"
    const val KEY_LEGADO = "legadoSourcesBase64"
    const val KEY_MAGIC = "magic"
    /** `novels` 段默认排除的根路径文件（规格「默认不同步大文件」）。 */
    const val EXCLUDED_NOVEL_PATH = "novel-local.txt"
    private const val JAR_SUFFIX = ".jar"
    private const val NULL_TEXT = "null"

    private val nonPrefsKeys = setOf(KEY_PORTABLE, KEY_PLUGIN_FILES, KEY_TVBOX_FILES, KEY_NOVEL_FILES, KEY_LEGADO)

    /** 按 [SyncV2Manifest.SEGMENT_NAMES] 顺序把归档切成六段未压缩字节。 */
    fun split(archive: JSONObject): LinkedHashMap<String, ByteArray> = LinkedHashMap<String, ByteArray>().apply {
        put("prefs", prefsOf(archive))
        put("portable", portableOf(archive))
        put("plugins", pluginFilesOf(archive))
        put("tvbox", tvboxOf(archive))
        put("novels", novelsOf(archive))
        put("legado", legadoOf(archive))
    }

    /** 六段必须齐全才允许还原；缺段说明下载/校验不完整，绝不拼出半份归档。 */
    fun join(segments: Map<String, ByteArray>): JSONObject {
        val missing = SyncV2Manifest.SEGMENT_NAMES.filterNot { segments.containsKey(it) }
        if (missing.isNotEmpty()) throw SyncV2FormatException("缺少同步段：$missing")
        val prefs = requireNotNull(segments["prefs"])
        val root = runCatching { JSONObject(String(prefs, Charsets.UTF_8)) }
            .getOrElse { throw SyncV2FormatException("prefs 段不是合法 JSON 对象") }
        if (!root.has(KEY_MAGIC)) throw SyncV2FormatException("prefs 段缺少 magic")
        decodeValue(requireNotNull(segments["portable"])).let { if (it != JSONObject.NULL) root.put(KEY_PORTABLE, it) }
        root.put(KEY_PLUGIN_FILES, nestedFilesOf(requireNotNull(segments["plugins"])))
        root.put(KEY_TVBOX_FILES, flatFilesOf(requireNotNull(segments["tvbox"])))
        root.put(KEY_NOVEL_FILES, flatFilesOf(requireNotNull(segments["novels"])))
        val legado = requireNotNull(segments["legado"])
        if (legado.isNotEmpty()) root.put(KEY_LEGADO, Base64Codec.encode(legado))
        return root
    }

    fun describe(segments: Map<String, ByteArray>): SyncV2Manifest =
        SyncV2Manifest(SyncV2Manifest.SEGMENT_NAMES.associateWith { SyncV2Hash.describe(requireNotNull(segments[it]) { "缺少段：$it" }) })

    /** `tvbox` 段默认排除所有 `.jar`（不区分大小写），包括 spider jar。 */
    fun isExcludedTvboxPath(path: String): Boolean = path.lowercase().endsWith(JAR_SUFFIX)

    private fun prefsOf(archive: JSONObject): ByteArray {
        // Shallow-copy only non-segment top-level keys; never call `archive.toString()` on multi-MB Base64 blobs.
        val copy = JSONObject()
        val keys = archive.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            if (key !in nonPrefsKeys) copy.put(key, archive.opt(key))
        }
        return SyncV2Canonical.of(copy).toByteArray(Charsets.UTF_8)
    }

    private fun portableOf(archive: JSONObject): ByteArray =
        (if (archive.has(KEY_PORTABLE)) SyncV2Canonical.of(archive.opt(KEY_PORTABLE)) else NULL_TEXT).toByteArray(Charsets.UTF_8)

    /** `pluginFiles` 严格两层：目录对象 + 文件名 → base64 字符串；更深嵌套、null 或非字符串都报错。 */
    private fun pluginFilesOf(archive: JSONObject): ByteArray {
        val files = LinkedHashMap<String, ByteArray>()
        val dirs = archive.opt(KEY_PLUGIN_FILES) ?: return IdjsFileSet.encode(files)
        if (dirs !is JSONObject) throw SyncV2FormatException("pluginFiles 必须是对象")
        dirs.keys().forEach { dir ->
            if (!IdjsFileSet.isSafeRelativePath(dir) || dir.contains('/')) throw SyncV2FormatException("非法插件目录名：$dir")
            val entries = dirs.opt(dir)
            if (entries !is JSONObject) throw SyncV2FormatException("插件目录 $dir 必须是对象")
            entries.keys().forEach { name ->
                if (name.isEmpty() || name.contains('/')) throw SyncV2FormatException("非法插件文件名：$name")
                addFile(files, "$dir/$name", entries.opt(name))
            }
        }
        return IdjsFileSet.encode(files)
    }

    private fun tvboxOf(archive: JSONObject): ByteArray = fileSetOf(archive, KEY_TVBOX_FILES) { !isExcludedTvboxPath(it) }

    private fun novelsOf(archive: JSONObject): ByteArray = fileSetOf(archive, KEY_NOVEL_FILES) { it != EXCLUDED_NOVEL_PATH }

    private fun fileSetOf(archive: JSONObject, key: String, keep: (String) -> Boolean): ByteArray {
        val files = LinkedHashMap<String, ByteArray>()
        val source = archive.opt(key) ?: return IdjsFileSet.encode(files)
        if (source !is JSONObject) throw SyncV2FormatException("$key 必须是对象")
        source.keys().forEach { path -> if (keep(path)) addFile(files, path, source.opt(path)) }
        return IdjsFileSet.encode(files)
    }

    /** 空文件是合法内容必须保留；只为字符串的 base64；非法路径、null、对象或非法 base64 都直接失败，不静默丢数据。 */
    private fun addFile(files: MutableMap<String, ByteArray>, path: String, value: Any?) {
        if (!IdjsFileSet.isSafeRelativePath(path)) throw SyncV2FormatException("非法同步文件路径：$path")
        val base64 = value as? String ?: throw SyncV2FormatException("同步文件内容必须是 base64 字符串：$path")
        files[path] = runCatching { Base64Codec.decodeMime(base64) }
            .getOrElse { throw SyncV2FormatException("同步文件内容不是合法 Base64：$path") }
    }

    private fun legadoOf(archive: JSONObject): ByteArray {
        val encoded = (archive.opt(KEY_LEGADO) ?: return ByteArray(0)) as? String
            ?: throw SyncV2FormatException("legadoSourcesBase64 必须是 base64 字符串")
        if (encoded.isEmpty()) return ByteArray(0)
        return runCatching { Base64Codec.decodeMime(encoded) }.getOrElse { throw SyncV2FormatException("legadoSourcesBase64 不是合法 Base64") }
    }

    private fun decodeValue(bytes: ByteArray): Any? =
        runCatching { JSONTokener(String(bytes, Charsets.UTF_8)).nextValue() }
            .getOrElse { throw SyncV2FormatException("portable 段不是合法 JSON") }

    private fun nestedFilesOf(bytes: ByteArray): JSONObject {
        val out = JSONObject()
        IdjsFileSet.decode(bytes).forEach { (path, content) ->
            val slash = path.indexOf('/')
            if (slash <= 0) throw SyncV2FormatException("插件文件路径必须含目录：$path")
            val dir = path.substring(0, slash)
            val name = path.substring(slash + 1)
            if (name.isEmpty() || name.contains('/')) throw SyncV2FormatException("插件文件路径必须是两层：$path")
            val entries = out.optJSONObject(dir) ?: JSONObject().also { out.put(dir, it) }
            entries.put(name, Base64Codec.encode(content))
        }
        return out
    }

    private fun flatFilesOf(bytes: ByteArray): JSONObject {
        val out = JSONObject()
        IdjsFileSet.decode(bytes).forEach { (path, content) -> out.put(path, Base64Codec.encode(content)) }
        return out
    }
}

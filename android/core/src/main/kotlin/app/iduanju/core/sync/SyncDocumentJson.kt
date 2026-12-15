package app.iduanju.core.sync

import org.json.JSONObject

/** 文档值在 JSON 里的读写方式：本机 / 云端文档存任意 JSON 值，基线存哈希字符串。 */
internal interface ValueCodec {
    fun read(container: JSONObject, key: String): String?
    fun write(container: JSONObject, key: String, value: String)
}

private object CanonicalValues : ValueCodec {
    override fun read(container: JSONObject, key: String): String? = CanonicalJson.field(container, key)
    override fun write(container: JSONObject, key: String, value: String) = CanonicalJson.putInto(container, key, value)
}

private object PlainValues : ValueCodec {
    override fun read(container: JSONObject, key: String): String? = container.opt(key) as? String
    override fun write(container: JSONObject, key: String, value: String) {
        container.put(key, value)
    }
}

/** 文档模型 ⇄ JSON：`{"groups":{g:{"complete":b,"values":{}}},"collections":{c:{id:{}}},"tombstones":{c:{id:ms}}}`。 */
internal class DocumentCodec(private val values: ValueCodec) {

    fun read(obj: JSONObject): SyncDocument = SyncDocument(
        groups = mapEach(obj.optJSONObject(KEY_GROUPS)) { group ->
            SyncGroup(group.optBoolean(KEY_COMPLETE, false), readValues(group.optJSONObject(KEY_VALUES)))
        },
        collections = mapEach(obj.optJSONObject(KEY_COLLECTIONS)) { items -> mapEach(items) { readValues(it) } },
        tombstones = mapEach(obj.optJSONObject(KEY_TOMBSTONES)) { entries -> readTimes(entries) },
    )

    fun write(doc: SyncDocument): JSONObject {
        val groups = JSONObject()
        doc.groups.forEach { (name, group) ->
            groups.put(name, JSONObject().put(KEY_COMPLETE, group.isComplete).put(KEY_VALUES, writeValues(group.values)))
        }
        val collections = JSONObject()
        doc.collections.forEach { (name, items) ->
            collections.put(name, JSONObject().apply { items.forEach { (id, item) -> put(id, writeValues(item)) } })
        }
        return JSONObject().put(KEY_GROUPS, groups).put(KEY_COLLECTIONS, collections).put(KEY_TOMBSTONES, writeTombstones(doc.tombstones))
    }

    fun readValues(obj: JSONObject?): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        obj?.keys()?.forEach { key -> values.read(obj, key)?.let { out[key] = it } }
        return out
    }

    fun writeValues(map: Map<String, String>): JSONObject =
        JSONObject().apply { map.forEach { (key, value) -> values.write(this, key, value) } }

    private fun <T> mapEach(obj: JSONObject?, convert: (JSONObject) -> T): Map<String, T> {
        val out = LinkedHashMap<String, T>()
        obj?.keys()?.forEach { key -> obj.optJSONObject(key)?.let { out[key] = convert(it) } }
        return out
    }

    companion object {
        private const val KEY_GROUPS = "groups"
        private const val KEY_COLLECTIONS = "collections"
        private const val KEY_TOMBSTONES = "tombstones"
        private const val KEY_COMPLETE = "complete"
        private const val KEY_VALUES = "values"

        fun readTimes(obj: JSONObject?): Map<String, Long> {
            val out = LinkedHashMap<String, Long>()
            obj?.keys()?.forEach { id -> obj.optLong(id, 0L).takeIf { it > 0L }?.let { out[id] = it } }
            return out
        }

        fun writeTombstones(tombstones: Map<String, Map<String, Long>>): JSONObject = JSONObject().apply {
            tombstones.forEach { (name, entries) -> put(name, JSONObject().apply { entries.forEach { (id, at) -> put(id, at) } }) }
        }
    }
}

/** 本机 / 云端文档的 JSON 读写（值为任意 JSON），用于用例与调试。 */
object SyncDocumentJson {
    private val codec = DocumentCodec(CanonicalValues)

    fun parse(obj: JSONObject): SyncDocument = codec.read(obj)

    fun toJson(doc: SyncDocument): JSONObject = codec.write(doc)

    /** 删除记录 `{集合:{id:毫秒}}`，即归档里 `portable.configTombstones` 的格式。 */
    fun parseTombstones(obj: JSONObject?): Map<String, Map<String, Long>> {
        val out = LinkedHashMap<String, Map<String, Long>>()
        obj?.keys()?.forEach { name -> DocumentCodec.readTimes(obj.optJSONObject(name)).takeIf { it.isNotEmpty() }?.let { out[name] = it } }
        return out
    }

    fun tombstonesToJson(tombstones: Map<String, Map<String, Long>>): JSONObject = DocumentCodec.writeTombstones(tombstones)
}

/** 本地基线 `sync-base.json`：值替换成规范化 JSON 的 SHA-256，带版本和同步目标。 */
object SyncBaseline {
    const val VERSION = 1
    const val SYNC_FORMAT_V2 = 2
    private const val KEY_VERSION = "version"
    private const val KEY_TARGET = "target"
    private const val KEY_SYNC_FORMAT = "syncFormat"
    private const val KEY_DOCUMENT = "document"
    private val codec = DocumentCodec(PlainValues)

    /** 把文档的每个值替换成规范化文本的 SHA-256，删除记录原样保留。 */
    fun hash(doc: SyncDocument): SyncDocument = doc.copy(
        groups = doc.groups.mapValues { (_, group) -> group.copy(values = hashValues(group.values)) },
        collections = doc.collections.mapValues { (_, items) -> items.mapValues { (_, item) -> hashValues(item) } },
    )

    fun encode(hashed: SyncDocument, target: String): String =
        JSONObject()
            .put(KEY_VERSION, VERSION)
            .put(KEY_TARGET, target)
            .put(KEY_SYNC_FORMAT, SYNC_FORMAT_V2)
            .put(KEY_DOCUMENT, codec.write(hashed))
            .toString()

    /** 版本或目标不一致、内容损坏时返回 null，即视为没有基线；`requireV2` 为真时忽略旧版 v1 客户端写入的基线。 */
    fun decode(text: String, target: String, requireV2: Boolean = false): SyncDocument? {
        val root = runCatching { JSONObject(text) }.getOrNull() ?: return null
        if (root.optInt(KEY_VERSION) != VERSION || root.optString(KEY_TARGET) != target) return null
        if (requireV2 && root.optInt(KEY_SYNC_FORMAT, 1) < SYNC_FORMAT_V2) return null
        return root.optJSONObject(KEY_DOCUMENT)?.let(codec::read)
    }

    private fun hashValues(values: Map<String, String>): Map<String, String> = values.mapValues { (_, value) -> CanonicalJson.sha256(value) }
}

package app.iduanju.core.sync

/** 条目：字段名 → 字段值的规范化 JSON 文本（基线里是该文本的 SHA-256）。 */
typealias SyncItem = Map<String, String>

/**
 * 一组标量设置。[isComplete] 为 true 时表示完整快照：云端缺少某个键代表它被删除了。
 * [values] 的值是规范化 JSON 文本（基线里是该文本的 SHA-256）。
 */
data class SyncGroup(
    val isComplete: Boolean,
    val values: Map<String, String>,
)

/**
 * 三方合并的统一文档模型（规格见 shared/sync/README.md「文档模型」）。
 * 本机、云端文档的值是规范化 JSON 文本；基线文档由 [SyncBaseline.hash] 生成，值是 SHA-256。
 */
data class SyncDocument(
    val groups: Map<String, SyncGroup> = emptyMap(),
    val collections: Map<String, Map<String, SyncItem>> = emptyMap(),
    val tombstones: Map<String, Map<String, Long>> = emptyMap(),
) {
    fun item(collection: String, id: String): SyncItem? = collections[collection]?.get(id)

    fun tombstone(collection: String, id: String): Long? = tombstones[collection]?.get(id)
}

/** 删除记录的保留策略：超过 [ttlMs] 的清掉，每个集合最多保留最新的 [limit] 条。 */
data class TombstonePolicy(
    val ttlMs: Long = DEFAULT_TTL_MS,
    val limit: Int = DEFAULT_LIMIT,
) {
    companion object {
        private const val DAYS_TO_KEEP = 180L
        private const val MS_PER_DAY = 24L * 60 * 60 * 1000
        const val DEFAULT_TTL_MS = DAYS_TO_KEEP * MS_PER_DAY
        const val DEFAULT_LIMIT = 500
    }
}

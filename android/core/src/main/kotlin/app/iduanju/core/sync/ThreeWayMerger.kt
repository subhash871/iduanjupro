package app.iduanju.core.sync

/**
 * 配置三方合并（规格见 shared/sync/README.md「规则」）。
 * [merge] 的 base 为 null 表示没有基线；基线文档的值是 SHA-256（由 [SyncBaseline.hash] 生成）。
 */
class ThreeWayMerger(private val policy: TombstonePolicy = TombstonePolicy()) {

    fun merge(local: SyncDocument, base: SyncDocument?, remote: SyncDocument, nowMs: Long): SyncDocument {
        val comparator = BaseComparator()
        val groups = ScalarMerge(comparator).merge(local, base, remote)
        val itemMerge = CollectionMerge(comparator, nowMs)
        val collections = itemMerge.merge(local, base, remote)
        val sources = listOfNotNull(base?.tombstones, remote.tombstones, itemMerge.newTombstones)
        val tombstones = TombstoneMerge(policy).merge(sources, collections, nowMs)
        return SyncDocument(groups, collections, tombstones)
    }
}

/** 同一个键在本机、基线、云端的三个版本；⊥ 用 null 表示。 */
internal data class Versions(val local: String?, val base: String?, val remote: String?)

/** 把本机的规范化文本与基线里的哈希比较；同一轮合并里对同一文本只算一次哈希。 */
internal class BaseComparator {
    private val hashes = HashMap<String, String>()

    fun same(local: String?, baseHash: String?): Boolean {
        if (local == null || baseHash == null) return local == null && baseHash == null
        return hashes.getOrPut(local) { CanonicalJson.sha256(local) } == baseHash
    }

    fun sameItem(local: SyncItem, base: SyncItem): Boolean =
        local.keys == base.keys && local.all { (field, value) -> same(value, base[field]) }
}

/** 按出现顺序合并多个键集合，保证输出顺序稳定（本机在前）。 */
internal fun orderedUnion(vararg keySets: Collection<String>): Set<String> =
    LinkedHashSet<String>().apply { keySets.forEach { addAll(it) } }

private class ScalarMerge(private val comparator: BaseComparator) {

    fun merge(local: SyncDocument, base: SyncDocument?, remote: SyncDocument): Map<String, SyncGroup> {
        val names = orderedUnion(local.groups.keys, remote.groups.keys, base?.groups?.keys.orEmpty())
        val out = LinkedHashMap<String, SyncGroup>()
        for (name in names) {
            val baseValues = base?.let { it.groups[name]?.values.orEmpty() }
            val group = mergeGroup(local.groups[name], baseValues, remote.groups[name])
            if (group.values.isNotEmpty()) out[name] = group
        }
        return out
    }

    private fun mergeGroup(local: SyncGroup?, base: Map<String, String>?, remote: SyncGroup?): SyncGroup {
        val localValues = local?.values.orEmpty()
        val remoteValues = remote?.values.orEmpty()
        val isRemoteComplete = remote?.isComplete == true
        val out = LinkedHashMap<String, String>()
        for (key in orderedUnion(localValues.keys, remoteValues.keys, base?.keys.orEmpty())) {
            val versions = Versions(localValues[key], base?.get(key), remoteValues[key])
            pick(versions, hasBase = base != null, isRemoteComplete = isRemoteComplete)?.let { out[key] = it }
        }
        return SyncGroup(local?.isComplete ?: isRemoteComplete, out)
    }

    private fun pick(versions: Versions, hasBase: Boolean, isRemoteComplete: Boolean): String? = when {
        !hasBase -> versions.remote ?: versions.local
        !comparator.same(versions.local, versions.base) -> versions.local
        versions.remote != null -> versions.remote
        isRemoteComplete -> null
        else -> versions.local
    }
}

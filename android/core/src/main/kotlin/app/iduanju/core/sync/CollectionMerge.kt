package app.iduanju.core.sync

/** 一个条目在三方的版本，以及云端是否带着它的删除记录。 */
private data class ItemSlot(
    val collection: String,
    val id: String,
    val local: SyncItem?,
    val base: SyncItem?,
    val remote: SyncItem?,
    val isRemoteDeleted: Boolean,
)

/** 条目级合并：按 id 决定保留、删除或按字段合并；本机删除时记下新的删除记录。 */
internal class CollectionMerge(private val comparator: BaseComparator, private val nowMs: Long) {
    val newTombstones = LinkedHashMap<String, MutableMap<String, Long>>()

    fun merge(local: SyncDocument, base: SyncDocument?, remote: SyncDocument): Map<String, Map<String, SyncItem>> {
        val names = orderedUnion(local.collections.keys, remote.collections.keys, base?.collections?.keys.orEmpty())
        val out = LinkedHashMap<String, Map<String, SyncItem>>()
        for (name in names) {
            val items = mergeCollection(name, local, base, remote)
            if (items.isNotEmpty()) out[name] = items
        }
        return out
    }

    private fun mergeCollection(name: String, local: SyncDocument, base: SyncDocument?, remote: SyncDocument): Map<String, SyncItem> {
        val localItems = local.collections[name].orEmpty()
        val remoteItems = remote.collections[name].orEmpty()
        val baseItems = base?.collections?.get(name).orEmpty()
        val out = LinkedHashMap<String, SyncItem>()
        for (id in orderedUnion(localItems.keys, remoteItems.keys, baseItems.keys)) {
            val isRemoteDeleted = remote.tombstone(name, id) != null
            val slot = ItemSlot(name, id, localItems[id], baseItems[id], remoteItems[id], isRemoteDeleted)
            resolve(slot, hasBase = base != null)?.let { out[id] = it }
        }
        return out
    }

    private fun resolve(slot: ItemSlot, hasBase: Boolean): SyncItem? {
        if (!hasBase) return slot.remote ?: slot.local.takeUnless { slot.isRemoteDeleted }
        val base = slot.base ?: return resolveUnbased(slot)
        return resolveBased(slot, base)
    }

    /** 基线里没有这个条目：两端新增的都保留，同时新增时按字段合并。 */
    private fun resolveUnbased(slot: ItemSlot): SyncItem? {
        val local = slot.local ?: return slot.remote
        val remote = slot.remote ?: return local
        return mergeFields(local, null, remote)
    }

    private fun resolveBased(slot: ItemSlot, base: SyncItem): SyncItem? {
        val local = slot.local
        if (local == null) {
            newTombstones.getOrPut(slot.collection) { LinkedHashMap() }[slot.id] = nowMs
            return null
        }
        slot.remote?.let { return mergeFields(local, base, it) }
        if (slot.isRemoteDeleted && comparator.sameItem(local, base)) return null
        return local
    }

    private fun mergeFields(local: SyncItem, base: SyncItem?, remote: SyncItem): SyncItem {
        val out = LinkedHashMap<String, String>()
        for (field in orderedUnion(local.keys, remote.keys, base?.keys.orEmpty())) {
            val localValue = local[field]
            val isLocalChanged = !comparator.same(localValue, base?.get(field))
            val picked = if (isLocalChanged) localValue else remote[field] ?: localValue
            picked?.let { out[field] = it }
        }
        return out
    }
}

/** 删除记录：合并三方、去掉仍存在的条目、按保留期和条数裁剪。 */
internal class TombstoneMerge(private val policy: TombstonePolicy) {

    fun merge(
        sources: List<Map<String, Map<String, Long>>>,
        live: Map<String, Map<String, SyncItem>>,
        nowMs: Long,
    ): Map<String, Map<String, Long>> {
        val cutoff = nowMs - policy.ttlMs
        val out = LinkedHashMap<String, Map<String, Long>>()
        for ((name, entries) in combine(sources)) {
            val liveItems = live[name].orEmpty()
            val kept = entries.entries
                .filter { (id, deletedAt) -> id !in liveItems && deletedAt >= cutoff }
                .sortedByDescending { it.value }
                .take(policy.limit)
                .associate { it.key to it.value }
            if (kept.isNotEmpty()) out[name] = kept
        }
        return out
    }

    /** 同一条删除记录取较新的时间。 */
    private fun combine(sources: List<Map<String, Map<String, Long>>>): Map<String, Map<String, Long>> {
        val out = LinkedHashMap<String, MutableMap<String, Long>>()
        for ((name, entries) in sources.flatMap { it.entries }) {
            val target = out.getOrPut(name) { LinkedHashMap() }
            entries.forEach { (id, deletedAt) -> target[id] = maxOf(deletedAt, target[id] ?: deletedAt) }
        }
        return out
    }
}

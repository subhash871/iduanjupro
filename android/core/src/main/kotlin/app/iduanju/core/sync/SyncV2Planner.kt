package app.iduanju.core.sync

/** 一轮 v2 传输的规划结果（规格「读取与增量下载」「写入与增量上传」「两代保留与清理」）。 */
data class SyncV2Plan(
    /** 缓存缺失、需要 GET 的段。 */
    val downloads: List<String>,
    /** 哈希与云端不同、需要 PUT 的段。 */
    val uploads: List<String>,
    /** 是否需要提交新的 `manifest.json`；六段全部相同则为 false（本轮零 PUT）。 */
    val putManifest: Boolean,
    /** 提交成功后可以 DELETE 的旧 blob（前一代引用、新当前与旧当前都不再引用）。 */
    val obsoleteBlobs: Set<String>,
)

/**
 * 纯规划：只比较描述符与缓存，不做 I/O。
 * 云端没有 manifest（首次创建或从 v1 迁移）时六段全传，且必须提交 manifest。
 */
object SyncV2Planner {

    fun plan(
        remote: SyncV2Manifest?,
        previous: SyncV2Manifest?,
        local: SyncV2Manifest,
        cachedHashes: Set<String>,
    ): SyncV2Plan {
        val names = SyncV2Manifest.SEGMENT_NAMES
        if (remote == null) {
            return SyncV2Plan(
                downloads = emptyList(),
                uploads = names,
                putManifest = true,
                obsoleteBlobs = obsolete(previous, current = null, uploaded = local),
            )
        }
        val downloads = names.filter { remote.segment(it).sha256 !in cachedHashes }
        val uploads = names.filter { remote.segment(it).sha256 != local.segment(it).sha256 }
        val putManifest = uploads.isNotEmpty()
        return SyncV2Plan(
            downloads = downloads,
            uploads = uploads,
            putManifest = putManifest,
            obsoleteBlobs = if (putManifest) obsolete(previous, remote, local) else emptySet(),
        )
    }

    /**
     * 保留「新当前 N + 旧当前 C」，删掉只被前一代 P 引用、且 N/C 都不再引用的 blob。
     * 没有任何 manifest 提交时不做清理（不 commit 不删）。
     */
    private fun obsolete(previous: SyncV2Manifest?, current: SyncV2Manifest?, uploaded: SyncV2Manifest): Set<String> {
        val previousHashes = previous?.blobHashes().orEmpty()
        if (previousHashes.isEmpty()) return emptySet()
        val kept = current?.blobHashes().orEmpty() + uploaded.blobHashes()
        return previousHashes - kept
    }
}

package app.iduanju.data

import app.iduanju.core.sync.SyncDocument
import org.json.JSONObject

/**
 * v2 传输与平台归档层之间的接缝：传输只管清单/blob，归档导出、恢复、基线与三方合并由实现方提供。
 * Android 实现在 [SyncMergeSession]；JVM 测试用内存假实现，两者跑同一套 [SyncV2Flow]。
 */
internal interface SyncV2Gateway {
    /** 本机当前归档对应的三方合并文档（`L`）。 */
    suspend fun localDoc(): SyncDocument

    /** 归档 JSON 的三方合并文档（云端 `R`、上传前 `L`）。 */
    suspend fun docOf(root: JSONObject): SyncDocument

    /** 本地基线（`B`）；没有基线返回 null。 */
    suspend fun baseDoc(requireV2: Boolean = false): SyncDocument?

    suspend fun merge(local: SyncDocument, base: SyncDocument?, remote: SyncDocument): SyncDocument

    /** 把合并结果写回云端归档 R'、对齐本机并恢复。 */
    suspend fun applyMerged(remoteRoot: JSONObject, local: SyncDocument, merged: SyncDocument): AppBackup.RestoreSummary

    /** 上传前写删除记录，返回（上传归档的三方合并文档，保留下来的删除记录）。 */
    suspend fun stampTombstones(root: JSONObject, tombstones: Map<String, Map<String, Long>>): Pair<SyncDocument, Map<String, Map<String, Long>>>

    suspend fun saveBase(doc: SyncDocument, tombstones: Map<String, Map<String, Long>>)

    /** 本机导出归档；[carryover] 保留对端平台的同场景数据。 */
    suspend fun export(carryover: AppBackup.RemoteCarryover?): JSONObject

    /** 归档是否带 v1 magic（只读兼容判断）。 */
    fun isBackupArchive(bytes: ByteArray): Boolean

    fun parseArchive(bytes: ByteArray): JSONObject
}

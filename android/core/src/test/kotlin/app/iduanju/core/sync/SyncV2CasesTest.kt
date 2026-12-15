package app.iduanju.core.sync

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.io.File

/**
 * 跨端共用传输规划用例 `shared/sync/sync-v2-cases.json`。
 * 适配器把哈希 token 映射成 token 的 SHA-256、bytes 固定为 token 的 UTF-8 长度。
 */
@RunWith(Parameterized::class)
class SyncV2CasesTest(private val name: String, private val case: JSONObject) {

    @Test
    fun planMatchesSharedCases() {
        if (case.has("tvboxPaths")) return exclusionsMatch()
        val plannerPlan = SyncV2Planner.plan(remote = remote(), previous = previous(), local = local(), cachedHashes = cachedHashes())
        case.optJSONArray("expectedDownload")?.let { assertEquals("用例 $name：下载段", tokens(it), plannerPlan.downloads) }
        case.optJSONArray("expectedUpload")?.let { assertEquals("用例 $name：上传段", tokens(it), plannerPlan.uploads) }
        if (case.has("expectedManifestPut")) {
            assertEquals("用例 $name：是否提交 manifest", case.optBoolean("expectedManifestPut"), plannerPlan.putManifest)
        }
        assertCleanup(plannerPlan)
    }

    /** 默认排除 jar 与 novel-local.txt（规格「默认不同步大文件」）。 */
    private fun exclusionsMatch() {
        val archive = JSONObject()
            .put("magic", "idjbackup-v1")
            .put("tvboxFiles", filesOf(case.getJSONArray("tvboxPaths")))
            .put("novelFiles", filesOf(case.getJSONArray("novelPaths")))
        val segments = SyncV2Archive.split(archive)
        assertEquals(tokens(case.optJSONArray("expectedTvboxPaths")).toSet(), paths(segments.getValue("tvbox")).toSet())
        assertEquals(tokens(case.optJSONArray("expectedNovelPaths")).toSet(), paths(segments.getValue("novels")).toSet())
    }

    /** v1 回退用例：manifest 404 时读 v1，并把六段全部上传、创建 manifest。 */
    private fun remote(): SyncV2Manifest? {
        if (case.optInt("manifestStatus", 200) == 404) {
            assertEquals("v1", case.optString("expectedRead"))
            return null
        }
        return manifestOf(case.getJSONObject("remote"))
    }

    private fun previous(): SyncV2Manifest? = case.optJSONObject("previous")?.let(::manifestOf)

    private fun local(): SyncV2Manifest =
        case.optJSONObject("local")?.let(::manifestOf)
            ?: case.optJSONObject("remote")?.let(::manifestOf)
            ?: manifestOf(JSONObject().apply { SyncV2Manifest.SEGMENT_NAMES.forEach { put(it, "local-$it") } })

    /** 没有 `cached` 字段时按「云端各段都已缓存」处理（用例只关心下载/上传差异）。 */
    private fun cachedHashes(): Set<String> =
        case.optJSONArray("cached")?.let { tokens(it).map { token -> SyncV2Hash.of(token.toByteArray()) }.toSet() }
            ?: remote()?.blobHashes().orEmpty()

    /** 两代清理：删除集合与保留集合都按规格精确比对，不接受「多删/少删」的宽松适配。 */
    private fun assertCleanup(plan: SyncV2Plan) {
        val deleted = case.optJSONArray("expectedDeletedTokens") ?: return
        val retained = case.optJSONArray("expectedRetainedTokens") ?: return
        val deletedHashes = tokens(deleted).map { SyncV2Hash.of(it.toByteArray()) }.toSet()
        val retainedHashes = tokens(retained).map { SyncV2Hash.of(it.toByteArray()) }.toSet()
        assertEquals("用例 $name：应删除的 blob", deletedHashes, plan.obsoleteBlobs)
        assertEquals("用例 $name：保留集合应等于当前与新当前引用并集", retainedHashes, remote()!!.blobHashes() + local().blobHashes())
        assertTrue("用例 $name：保留集合不得出现在删除结果里", retainedHashes.none { it in plan.obsoleteBlobs })
    }

    private fun manifestOf(tokens: JSONObject): SyncV2Manifest =
        SyncV2Manifest(SyncV2Manifest.SEGMENT_NAMES.associateWith { name ->
            val token = tokens.getString(name)
            SyncV2Segment(SyncV2Hash.of(token.toByteArray()), token.toByteArray().size.toLong())
        })

    private fun filesOf(paths: JSONArray): JSONObject = JSONObject().apply {
        tokens(paths).forEach { path ->
            put(path, java.util.Base64.getEncoder().encodeToString(path.toByteArray(Charsets.UTF_8)))
        }
    }

    private fun paths(bytes: ByteArray): List<String> = IdjsFileSet.decode(bytes).keys.toList()

    private fun tokens(array: JSONArray?): List<String> =
        (0 until (array?.length() ?: 0)).map { requireNotNull(array).optString(it) }

    companion object {
        private const val CASES_PATH = "shared/sync/sync-v2-cases.json"

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> {
            val root = JSONObject(locateCases().readText())
            val array = root.getJSONArray("cases")
            return (0 until array.length()).map { index ->
                val case = array.getJSONObject(index)
                arrayOf<Any>(case.getString("name"), case)
            }
        }

        /** 从测试工作目录逐级向上找 shared/sync，避免依赖 Gradle 的工作目录。 */
        private fun locateCases(): File {
            var dir: File? = File("").absoluteFile
            while (dir != null) {
                val candidate = File(dir, CASES_PATH)
                if (candidate.isFile) return candidate
                dir = dir.parentFile
            }
            throw IllegalStateException("找不到 $CASES_PATH")
        }
    }
}

package app.iduanju.core.sync

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.io.File

/**
 * 三端共用的合并用例 shared/sync/three-way-cases.json：每条用例单独报告名称。
 * 基线按真实流程先哈希、写成 sync-base.json 文本再读回，再参与合并。
 */
@RunWith(Parameterized::class)
class ThreeWayCasesTest(private val name: String, private val case: JSONObject) {

    @Test
    fun mergeMatchesExpected() {
        val local = SyncDocumentJson.parse(case.optJSONObject("local") ?: JSONObject())
        val remote = SyncDocumentJson.parse(case.optJSONObject("remote") ?: JSONObject())
        val base = case.optJSONObject("base")?.let(::storedBaseline)
        val merged = merger.merge(local, base, remote, suite.getLong("nowMs"))
        val expected = CanonicalJson.of(case.getJSONObject("expected"))
        assertEquals("用例 $name：${case.optString("description")}", expected, CanonicalJson.of(expectedShape(merged)))
    }

    /** 模拟落盘：哈希 → 编码成 sync-base.json → 读回。 */
    private fun storedBaseline(raw: JSONObject): SyncDocument {
        val text = SyncBaseline.encode(SyncBaseline.hash(SyncDocumentJson.parse(raw)), TARGET)
        return requireNotNull(SyncBaseline.decode(text, TARGET)) { "基线读回失败" }
    }

    /** 用例里 expected 的形状：分组只列值，集合与删除记录同文档模型。 */
    private fun expectedShape(doc: SyncDocument): JSONObject {
        val full = SyncDocumentJson.toJson(doc)
        val groups = JSONObject()
        full.getJSONObject("groups").let { all -> all.keys().forEach { groups.put(it, all.getJSONObject(it).getJSONObject("values")) } }
        return JSONObject().put("groups", groups).put("collections", full.getJSONObject("collections")).put("tombstones", full.getJSONObject("tombstones"))
    }

    companion object {
        private const val TARGET = "https://dav.example.com/iDuanJu/|demo"
        private const val CASES_PATH = "shared/sync/three-way-cases.json"
        private val suite: JSONObject by lazy { JSONObject(locateCases().readText()) }
        private val merger: ThreeWayMerger by lazy {
            ThreeWayMerger(TombstonePolicy(suite.getLong("tombstoneTtlMs"), suite.getInt("tombstoneLimit")))
        }

        /** 从测试工作目录逐级向上找 shared/sync，避免依赖 Gradle 的工作目录。 */
        private fun locateCases(): File {
            var dir: File? = File(System.getProperty("user.dir")).absoluteFile
            while (dir != null) {
                val candidate = File(dir, CASES_PATH)
                if (candidate.isFile) return candidate
                dir = dir.parentFile
            }
            error("找不到 $CASES_PATH（起点 ${System.getProperty("user.dir")}）")
        }

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> {
            val cases = suite.getJSONArray("cases")
            return (0 until cases.length()).map { index ->
                val case = cases.getJSONObject(index)
                arrayOf(case.getString("name"), case)
            }
        }
    }
}

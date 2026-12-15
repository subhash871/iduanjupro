package app.iduanju.core.sync

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** 跨端共用的规范化 JSON golden 用例（`shared/sync/sync-v2-cases.json` 的 `canonicalCases`）。 */
class SyncV2CanonicalCasesTest {

    @Test
    fun sharedGoldenCasesMatchExactly() {
        val cases = suite.getJSONArray("canonicalCases")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            assertEquals(case.getString("name"), case.getString("expected"), SyncV2Canonical.of(case.get("value")))
        }
    }

    private companion object {
        private const val CASES_PATH = "shared/sync/sync-v2-cases.json"
        private val suite: JSONObject by lazy { JSONObject(locateCases().readText()) }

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

package app.iduanju.core.sync

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** v1 归档 ⇄ v2 六段的映射与键形状（规格「段映射」「默认不同步大文件」）。 */
class SyncV2ArchiveTest {

    @Test
    fun splitAndJoinIsStableAcrossRounds() {
        val segments = SyncV2Archive.split(archive())
        assertEquals(SyncV2Manifest.SEGMENT_NAMES, segments.keys.toList())

        val rejoined = SyncV2Archive.split(SyncV2Archive.join(segments))
        segments.forEach { (name, bytes) -> assertArrayEquals(bytes, rejoined.getValue(name)) }
    }

    @Test
    fun splitIsDeterministic() {
        val first = SyncV2Archive.split(archive())
        val second = SyncV2Archive.split(archive())
        first.forEach { (name, bytes) -> assertArrayEquals(bytes, second.getValue(name)) }
    }

    @Test
    fun pluginFilesStayNestedWhileTvboxAndNovelsStayFlat() {
        val joined = SyncV2Archive.join(SyncV2Archive.split(archive()))

        val plugins = joined.getJSONObject("pluginFiles")
        assertEquals(setOf("demo"), plugins.keys().asSequence().toSet())
        assertEquals(setOf("bundle.idjplugin", "storage.json"), plugins.getJSONObject("demo").keys().asSequence().toSet())

        val tvbox = joined.getJSONObject("tvboxFiles")
        assertEquals(setOf("tvbox_store_v2.json", "repos/main.json", "local/config.json"), tvbox.keys().asSequence().toSet())
        assertTrue("扁平 key 仍是完整相对路径", tvbox.has("repos/main.json"))
        assertFalse(tvbox.has("repos"))

        val novels = joined.getJSONObject("novelFiles")
        assertEquals(setOf("android-books/a/book.json", "ios/book.epub"), novels.keys().asSequence().toSet())
        assertTrue(novels.has("android-books/a/book.json"))
        assertFalse(novels.has("android-books"))
    }

    @Test
    fun defaultExclusionsDropJarAndLocalNovelText() {
        val joined = SyncV2Archive.join(SyncV2Archive.split(archive()))
        val tvbox = joined.getJSONObject("tvboxFiles")
        assertFalse("jar 不同步", tvbox.has("local/spider.jar"))
        assertFalse("大写扩展名同样不同步", tvbox.has("local/SPIDER.JAR"))
        assertFalse("novel-local.txt 不同步", joined.getJSONObject("novelFiles").has("novel-local.txt"))
    }

    @Test
    fun legadoKeepsRawBytesAndDisappearsWhenEmpty() {
        val joined = SyncV2Archive.join(SyncV2Archive.split(archive()))
        assertEquals(LEGADO_TEXT, String(java.util.Base64.getDecoder().decode(joined.getString("legadoSourcesBase64")), Charsets.UTF_8))

        val withoutSources = JSONObject(archive().toString())
        withoutSources.remove("legadoSourcesBase64")
        val empty = SyncV2Archive.join(SyncV2Archive.split(withoutSources))
        assertFalse(empty.has("legadoSourcesBase64"))
    }

    @Test
    fun missingPortableSegmentMeansNoPortableField() {
        val withoutPortable = JSONObject(archive().toString())
        withoutPortable.remove("portable")
        val segments = SyncV2Archive.split(withoutPortable)
        assertEquals("null", String(segments.getValue("portable"), Charsets.UTF_8))
        assertFalse(SyncV2Archive.join(segments).has("portable"))
    }

    @Test
    fun prefsSegmentCarriesEverythingElseAndPreservesCreatedAt() {
        val segments = SyncV2Archive.split(archive())
        val prefs = JSONObject(String(segments.getValue("prefs"), Charsets.UTF_8))
        assertEquals(SyncV2Canonical.of(archive().opt("createdAt")), SyncV2Canonical.of(prefs.opt("createdAt")))
        assertEquals("idjbackup-v1", prefs.optString("magic"))
        assertTrue(prefs.has("androidPrefsBase64"))
        assertTrue(prefs.has("defaultsPlistBase64"))
        assertFalse(prefs.has("portable"))
        assertFalse(prefs.has("legadoSourcesBase64"))
    }

    @Test
    fun malformedFileValuesFailInsteadOfDropping() {
        val objectValue = JSONObject(archive().toString())
        objectValue.getJSONObject("tvboxFiles").put("repos/bad.json", JSONObject().put("x", 1))
        assertThrowsFormat { SyncV2Archive.split(objectValue) }

        val nullValue = JSONObject(archive().toString())
        nullValue.getJSONObject("novelFiles").put("ios/nil.epub", JSONObject.NULL)
        assertThrowsFormat { SyncV2Archive.split(nullValue) }

        val nested = JSONObject(archive().toString())
        nested.getJSONObject("pluginFiles").put("demo2", JSONObject().put("deep", JSONObject().put("x", b64("y"))))
        assertThrowsFormat { SyncV2Archive.split(nested) }

        val pluginObjectDir = JSONObject(archive().toString())
        pluginObjectDir.getJSONObject("pluginFiles").put("demo3", "not-an-object")
        assertThrowsFormat { SyncV2Archive.split(pluginObjectDir) }

        val legadoObject = JSONObject(archive().toString())
        legadoObject.put("legadoSourcesBase64", JSONObject().put("x", 1))
        assertThrowsFormat { SyncV2Archive.split(legadoObject) }
    }

    @Test
    fun joinRequiresAllSixSegments() {
        val segments = SyncV2Archive.split(archive())
        SyncV2Manifest.SEGMENT_NAMES.forEach { missing ->
            val partial = LinkedHashMap(segments).apply { remove(missing) }
            assertThrowsFormat { SyncV2Archive.join(partial) }
        }
    }

    @Test
    fun emptyFileContentIsKept() {
        val withEmpty = JSONObject(archive().toString())
        withEmpty.getJSONObject("pluginFiles").getJSONObject("demo").put("empty.js", "")
        val joined = SyncV2Archive.join(SyncV2Archive.split(withEmpty))
        assertTrue(joined.getJSONObject("pluginFiles").getJSONObject("demo").has("empty.js"))
        assertEquals("", joined.getJSONObject("pluginFiles").getJSONObject("demo").getString("empty.js"))
    }

    @Test
    fun invalidBase64OrUnsafePathFailsInsteadOfDroppingFiles() {
        val badBase64 = JSONObject(archive().toString())
        badBase64.getJSONObject("tvboxFiles").put("repos/bad.json", "!!!not-base64")
        assertThrowsFormat { SyncV2Archive.split(badBase64) }

        val unsafe = JSONObject(archive().toString())
        unsafe.getJSONObject("novelFiles").put("../escape.json", b64("x"))
        assertThrowsFormat { SyncV2Archive.split(unsafe) }
    }

    @Test
    fun joinRejectsPluginPathsDeeperThanTwoLevels() {
        val segments = SyncV2Archive.split(archive()).toMutableMap()
        val deep = java.util.TreeMap<String, ByteArray>()
        deep["p1/lib/a.js"] = "x".toByteArray()
        segments["plugins"] = app.iduanju.core.sync.IdjsFileSet.encode(deep)
        assertThrowsFormat { SyncV2Archive.join(segments) }
    }

    @Test
    fun joinRejectsPrefsWithoutMagic() {
        val segments = SyncV2Archive.split(archive()).toMutableMap()
        segments["prefs"] = JSONObject().put("version", 1).toString().toByteArray()
        assertThrowsFormat { SyncV2Archive.join(segments) }
    }

    @Test
    fun joinRejectsCorruptPortableSegment() {
        val segments = SyncV2Archive.split(archive()).toMutableMap()
        segments["portable"] = "{oops".toByteArray()
        assertThrowsFormat { SyncV2Archive.join(segments) }
    }

    @Test
    fun describeMatchesSegmentBytes() {
        val segments = SyncV2Archive.split(archive())
        val manifest = SyncV2Archive.describe(segments)
        segments.forEach { (name, bytes) ->
            assertEquals(bytes.size.toLong(), manifest.segment(name).bytes)
            assertEquals(SyncV2Hash.of(bytes), manifest.segment(name).sha256)
        }
    }

    @Test
    fun deflateRoundTripsAndRejectsCorruptPayload() {
        val raw = SyncV2Archive.split(archive()).getValue("portable")
        assertArrayEquals(raw, SyncV2Deflate.inflate(SyncV2Deflate.deflate(raw)))
        assertThrowsFormat { SyncV2Deflate.inflate(byteArrayOf(1, 2, 3, 4)) }
    }

    @Test
    fun splitLargeArchiveDoesNotMutateAndMatchesSmallPrefsBytes() {
        val baselinePrefs = SyncV2Archive.split(archive()).getValue("prefs")
        val bigPayload = ByteArray(6 shl 20) { (it % 97).toByte() }
        val bigBase64 = java.util.Base64.getEncoder().encodeToString(bigPayload)
        val bigArchive = archive().apply {
            put("legadoSourcesBase64", bigBase64)
            getJSONObject("pluginFiles").getJSONObject("demo").put("bundle.idjplugin", bigBase64)
        }
        val segments = SyncV2Archive.split(bigArchive)
        assertArrayEquals("大附件不得影响 prefs 段输出", baselinePrefs, segments.getValue("prefs"))
        assertArrayEquals("legado 段原始字节应精确还原", bigPayload, segments.getValue("legado"))
        val decodedPlugins = IdjsFileSet.decode(segments.getValue("plugins"))
        assertArrayEquals("IdjsFileSet 精确预分配编码必须无损还原", bigPayload, decodedPlugins.getValue("demo/bundle.idjplugin"))
        assertTrue("split 不得修改输入归档对象", bigArchive.has("legadoSourcesBase64") && bigArchive.has("portable"))
    }

    private fun assertThrowsFormat(block: () -> Unit) {
        val thrown = runCatching(block).exceptionOrNull()
        assertTrue("应抛 SyncV2FormatException，实际 $thrown", thrown is SyncV2FormatException)
    }

    private fun archive(): JSONObject {
        val pluginFiles = JSONObject().put(
            "demo",
            JSONObject()
                .put("bundle.idjplugin", b64("{\"id\":\"demo\"}"))
                .put("storage.json", b64("{}")),
        )
        val tvboxFiles = JSONObject()
            .put("tvbox_store_v2.json", b64("{\"repos\":[]}"))
            .put("repos/main.json", b64("{\"name\":\"main\"}"))
            .put("local/config.json", b64("{}"))
            .put("local/spider.jar", b64("jar"))
            .put("local/SPIDER.JAR", b64("jar"))
        val novelFiles = JSONObject()
            .put("novel-local.txt", b64("local text"))
            .put("android-books/a/book.json", b64("{\"title\":\"A\"}"))
            .put("ios/book.epub", b64("epub"))
        return JSONObject()
            .put("magic", "idjbackup-v1")
            .put("version", 1)
            .put("createdAt", 700000000.5)
            .put("appVersion", "1.6")
            .put("portable", JSONObject().put("adultUnlocked", false).put("progress", org.json.JSONArray()))
            .put("defaultsPlistBase64", b64("plist"))
            .put("androidPrefsBase64", b64("{\"idj\":{}}"))
            .put("pluginFiles", pluginFiles)
            .put("tvboxFiles", tvboxFiles)
            .put("novelFiles", novelFiles)
            .put("legadoSourcesBase64", b64(LEGADO_TEXT))
    }

    private fun b64(text: String): String = java.util.Base64.getEncoder().encodeToString(text.toByteArray(Charsets.UTF_8))

    private companion object {
        const val LEGADO_TEXT = "[{\"bookSourceUrl\":\"https://a\"}]"
    }
}

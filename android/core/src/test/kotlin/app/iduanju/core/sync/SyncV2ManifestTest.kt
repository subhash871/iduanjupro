package app.iduanju.core.sync

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** manifest 编解码与严格校验（规格「路径与兼容」）。 */
class SyncV2ManifestTest {

    private fun manifestOf(vararg hashes: String): SyncV2Manifest = SyncV2Manifest(
        SyncV2Manifest.SEGMENT_NAMES.mapIndexed { index, name -> name to SyncV2Segment(hash(hashes.getOrElse(index) { "s$index" }), 1L) }.toMap(),
    )

    @Test
    fun roundTripsAllSixSegments() {
        val manifest = manifestOf()
        val decoded = SyncV2Manifest.decode(manifest.encode())
        assertEquals(manifest, decoded)
        assertEquals(SyncV2Manifest.SEGMENT_NAMES, decoded.segments.keys.toList())
    }

    @Test
    fun encodingIsDeterministicAndUncompressed() {
        val bytes = manifestOf().encode()
        assertArrayEquals(bytes, manifestOf().encode())
        assertEquals('{'.code.toByte(), bytes[0])
        val decoded = org.json.JSONObject(String(bytes, Charsets.UTF_8))
        assertEquals(2, decoded.getInt("version"))
        assertEquals(6, decoded.getJSONObject("segments").length())
    }

    @Test
    fun rejectsUnknownVersion() {
        val text = """{"version":3,"segments":{}}""".toByteArray()
        assertThrows(SyncV2FormatException::class.java) { SyncV2Manifest.decode(text) }
    }

    @Test
    fun rejectsMissingOrExtraSegments() {
        val json = String(manifestOf().encode(), Charsets.UTF_8)
        val withoutLegado = json.replace(Regex(""","legado":\{[^}]*}"""), "")
        assertThrows(SyncV2FormatException::class.java) { SyncV2Manifest.decode(withoutLegado.toByteArray()) }
        val withExtra = json.replace(""""segments":{""", """"segments":{"extra":{"sha256":"${hash("x")}","bytes":1},""")
        assertThrows(SyncV2FormatException::class.java) { SyncV2Manifest.decode(withExtra.toByteArray()) }
    }

    @Test
    fun rejectsBadDigestAndNegativeBytes() {
        val json = String(manifestOf().encode(), Charsets.UTF_8)
        assertThrows(SyncV2FormatException::class.java) { SyncV2Manifest.decode(json.replace(hash("s0"), "ABC").toByteArray()) }
        assertThrows(SyncV2FormatException::class.java) { SyncV2Manifest.decode(json.replace("\"bytes\":1", "\"bytes\":-1").toByteArray()) }
    }

    @Test
    fun blobHashesCoverAllSegments() {
        assertEquals(6, manifestOf().blobHashes().size)
    }

    private fun hash(token: String): String = SyncV2Hash.of(token.toByteArray())
}

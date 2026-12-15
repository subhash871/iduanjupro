package app.iduanju.tv

import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.core.sync.SyncV2Deflate
import org.junit.Assert.assertArrayEquals
import org.junit.Test
import org.junit.runner.RunWith

/** Android 运行时与 JVM 的 zlib 实现都必须按 RFC1951 原始 deflate 往返。 */
@RunWith(AndroidJUnit4::class)
class TvSyncV2DeflateTest {
    @Test fun rawDeflateRoundTripsOnDevice() {
        val samples = listOf(ByteArray(0), "[]".toByteArray(), "{\"a\":1}".toByteArray(), ByteArray(8192) { it.toByte() })
        samples.forEach { raw ->
            val blob = SyncV2Deflate.deflate(raw)
            assertArrayEquals(raw, SyncV2Deflate.inflate(blob))
        }
    }
}

@file:androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)

package app.iduanju.tg

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import app.iduanju.IdjApp
import app.iduanju.core.tg.TDFileRef
import app.iduanju.core.tg.TDStreamSession
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import java.io.IOException

/**
 * Native Media3 `DataSource` for `tdfile://<fileId>` URIs.
 * Streams byte ranges directly from TDLib (`TDStreamSession`) with read-ahead and instant seek (`moov` at tail works
 * natively), requiring zero loopback sockets or background TCP listener maintenance.
 */
class TDLibDataSource : BaseDataSource(/* isNetwork = */ true) {
    private var openedUri: Uri? = null
    private var session: TDStreamSession? = null
    private var totalLength: Long = 0L
    private var position: Long = 0L
    private var bytesRemaining: Long = 0L

    private var buf: ByteArray? = null
    private var bufPos: Int = 0
    private var bufLen: Int = 0

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        val uri = dataSpec.uri
        val ref = TDFileRef.parse(uri.toString()) ?: throw IOException("无效的 TDLib 视频地址：$uri")
        val s = try {
            runBlocking(Dispatchers.IO) {
                val src = IdjApp.instance.tdlib.streamSource()
                TDStreamSession(
                    ref = ref,
                    source = src,
                    chunkBytes = CHUNK_BYTES,
                    readAheadBytes = READ_AHEAD_BYTES,
                )
            }
        } catch (e: CancellationException) {
            throw IOException("TDLib 播放已取消", e)
        } catch (e: IOException) {
            throw e
        } catch (t: Throwable) {
            throw IOException(t.message ?: "无法连接 TDLib", t)
        }

        val total = try {
            runBlocking(Dispatchers.IO) { s.totalLength() }
        } catch (e: IOException) {
            throw e
        } catch (t: Throwable) {
            throw IOException(t.message ?: "无法读取 TDLib 文件信息", t)
        }

        if (dataSpec.position > total) {
            throw IOException("Range 超出文件长度 (${dataSpec.position} > $total)")
        }
        openedUri = uri
        session = s
        totalLength = total
        position = dataSpec.position
        bytesRemaining = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            minOf(dataSpec.length, total - position)
        } else {
            total - position
        }
        buf = null
        bufPos = 0
        bufLen = 0
        transferStarted(dataSpec)
        return bytesRemaining
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (bytesRemaining <= 0L) return C.RESULT_END_OF_INPUT
        val active = session ?: return C.RESULT_END_OF_INPUT

        val cached = buf
        if (cached != null && bufPos < bufLen) {
            val take = minOf(length.toLong(), bytesRemaining, (bufLen - bufPos).toLong()).toInt()
            System.arraycopy(cached, bufPos, buffer, offset, take)
            bufPos += take
            position += take
            bytesRemaining -= take
            bytesTransferred(take)
            return take
        }

        val chunkOffset = (position % active.chunk).toInt()
        val toRead = minOf((active.chunk - chunkOffset).toLong(), bytesRemaining).toInt().coerceAtLeast(1)
        val data = try {
            runBlocking(Dispatchers.IO) { active.read(position, toRead) }
        } catch (e: CancellationException) {
            throw IOException("TDLib 读取已取消", e)
        } catch (e: IOException) {
            throw e
        } catch (t: Throwable) {
            throw IOException(t.message ?: "TDLib 读取失败", t)
        }
        if (data.isEmpty()) return C.RESULT_END_OF_INPUT

        val take = minOf(length, data.size)
        System.arraycopy(data, 0, buffer, offset, take)
        if (take < data.size) {
            buf = data
            bufPos = take
            bufLen = data.size
        } else {
            buf = null
            bufPos = 0
            bufLen = 0
        }
        position += take
        bytesRemaining -= take
        bytesTransferred(take)
        return take
    }

    override fun getUri(): Uri? = openedUri

    override fun close() {
        val active = session
        session = null
        buf = null
        bufPos = 0
        bufLen = 0
        val hadUri = openedUri != null
        openedUri = null
        if (active != null) {
            runCatching { runBlocking(Dispatchers.IO) { active.cancel() } }
        }
        if (hadUri) transferEnded()
    }

    companion object {
        private const val CHUNK_BYTES = 512 * 1024
        private const val READ_AHEAD_BYTES = 16 * 1024 * 1024
    }
}

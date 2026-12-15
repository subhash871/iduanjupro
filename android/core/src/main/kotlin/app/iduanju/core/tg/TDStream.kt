package app.iduanju.core.tg

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * `tdfile://<file id>[?mime=...&s=0|1&size=...]` — a TDLib file reference carried in posts & streams,
 * identical to iOS `TDFileRef`.
 */
data class TDFileRef(
    val id: Int,
    val mime: String = "video/mp4",
    val streaming: Boolean = true,
    val size: Long = 0L,
) {
    fun toUriString(): String {
        val m = URLEncoder.encode(mime.ifBlank { "video/mp4" }, "UTF-8")
        return "$SCHEME://$id?mime=$m&s=${if (streaming) 1 else 0}&size=$size"
    }

    companion object {
        const val SCHEME = "tdfile"

        fun parse(raw: String?): TDFileRef? {
            if (raw.isNullOrBlank() || !raw.startsWith("$SCHEME://", ignoreCase = true)) return null
            val body = raw.substring(SCHEME.length + 3)
            val idPart = body.substringBefore('?').substringBefore('/').trim()
            val id = idPart.toIntOrNull() ?: return null
            var mime = "video/mp4"
            var streaming = true
            var size = 0L
            val q = body.substringAfter('?', "")
            if (q.isNotEmpty()) {
                for (pair in q.split('&')) {
                    val idx = pair.indexOf('=')
                    if (idx <= 0) continue
                    val k = pair.substring(0, idx)
                    val v = runCatching { URLDecoder.decode(pair.substring(idx + 1), "UTF-8") }.getOrElse { pair.substring(idx + 1) }
                    when (k) {
                        "mime" -> if (v.isNotBlank()) mime = v
                        "s" -> streaming = v != "0"
                        "size" -> size = v.toLongOrNull() ?: 0L
                    }
                }
            }
            return TDFileRef(id = id, mime = mime, streaming = streaming, size = size)
        }
    }
}

data class TDFileState(
    val size: Long,
    val expectedSize: Long,
    val completed: Boolean,
    val path: String,
)

/** TDLib primitives required for progressive byte-range streaming (matches iOS `TDFileStreamSource`). */
interface TDFileStreamSource {
    suspend fun fileState(fileId: Int): TDFileState
    suspend fun requestDownload(fileId: Int, offset: Long, limit: Long, priority: Int)
    suspend fun downloadedPrefix(fileId: Int, offset: Long): Long
    suspend fun readPart(fileId: Int, offset: Long, count: Int): ByteArray
    suspend fun cancelDownload(fileId: Int)
}

/** Tracks files currently undergoing explicit full downloads so streaming never cancels or retargets them. */
object TDFullDownloads {
    private val counts = ConcurrentHashMap<Int, AtomicInteger>()

    fun begin(fileId: Int) {
        counts.computeIfAbsent(fileId) { AtomicInteger(0) }.incrementAndGet()
    }

    fun end(fileId: Int) {
        counts[fileId]?.let { c ->
            if (c.decrementAndGet() <= 0) counts.remove(fileId, c)
        }
    }

    fun contains(fileId: Int): Boolean = (counts[fileId]?.get() ?: 0) > 0
}

sealed class TDStreamException(message: String) : java.io.IOException(message) {
    class UnknownSize : TDStreamException("TDLib 文件大小未知")
    class Timeout(offset: Long) : TDStreamException("TDLib 下载超时（offset $offset）")
}

/**
 * Windowed progressive reader over a TDLib file (port of iOS `TDStreamSession`).
 * Player byte-range reads become waiters; TDLib downloads one moving window per file with read-ahead.
 */
class TDStreamSession(
    val ref: TDFileRef,
    val source: TDFileStreamSource,
    chunkBytes: Int = 512 * 1024,
    readAheadBytes: Int = 16 * 1024 * 1024,
    val priority: Int = 32,
    var pollMs: Long = 60L,
    var stallTimeoutMs: Long = 45_000L,
    private val isPinned: () -> Boolean = { TDFullDownloads.contains(ref.id) },
) {
    val chunk: Int = maxOf(16 * 1024, chunkBytes)
    val readAhead: Long = maxOf(readAheadBytes.toLong(), 4L * chunk)

    private data class Waiter(val id: Int, val lo: Long, val n: Int)
    private data class Window(val offset: Long, val limit: Long)

    private val lock = Any()
    private var length: Long? = null
    private var window: Window? = null
    private val waiters = ArrayList<Waiter>()
    private var nextWaiterId = 0
    private val requests = ArrayList<Pair<Long, Long>>()
    private var lastServedEnd = 0L

    val mime: String get() = playableMime(ref.mime)

    val requestLog: List<Pair<Long, Long>> get() = synchronized(lock) { requests.toList() }

    suspend fun totalLength(): Long {
        synchronized(lock) { length }?.let { return it }
        val st = source.fileState(ref.id)
        val n = when {
            st.size > 0L -> st.size
            st.expectedSize > 0L -> st.expectedSize
            ref.size > 0L -> ref.size
            else -> throw TDStreamException.UnknownSize()
        }
        synchronized(lock) { length = n }
        return n
    }

    /** Reads `[lo, lo + count)` (clipped to EOF), blocking/suspending until TDLib downloads that window. */
    suspend fun read(lo: Long, count: Int): ByteArray {
        val total = totalLength()
        if (lo < 0L || lo >= total || count <= 0) return ByteArray(0)
        val n = minOf(count.toLong(), total - lo).toInt()
        val wid = synchronized(lock) {
            val id = ++nextWaiterId
            waiters.add(Waiter(id, lo, n))
            id
        }
        try {
            var best = -1L
            var lastProgress = System.currentTimeMillis()
            while (true) {
                val have = source.downloadedPrefix(ref.id, lo)
                if (have >= n) {
                    val data = source.readPart(ref.id, lo, n)
                    if (data.size >= n) {
                        return if (data.size == n) data else data.copyOf(n)
                    }
                }
                if (have > best) {
                    best = have
                    lastProgress = System.currentTimeMillis()
                }
                if (System.currentTimeMillis() - lastProgress > stallTimeoutMs) {
                    throw TDStreamException.Timeout(lo)
                }
                retarget()
                delay(pollMs)
            }
        } finally {
            synchronized(lock) {
                waiters.removeAll { it.id == wid }
                lastServedEnd = maxOf(lastServedEnd, lo + n)
            }
        }
    }

    suspend fun retarget() {
        if (isPinned()) return
        val snap = synchronized(lock) {
            val first = waiters.firstOrNull() ?: return
            Triple(first, window, length ?: Long.MAX_VALUE)
        }
        val (w, active, total) = snap
        if (active != null) {
            val end = if (active.limit == 0L) total else active.offset + active.limit
            if (w.lo >= active.offset && w.lo + w.n <= end) {
                val prefix = runCatching { source.downloadedPrefix(ref.id, active.offset) }.getOrDefault(0L)
                val frontier = active.offset + prefix
                if (w.lo <= frontier + 2L * chunk) return
            }
        }
        val span = minOf(maxOf(readAhead, w.n.toLong()), (total - w.lo).coerceAtLeast(1L))
        request(w.lo, span)
    }

    suspend fun seek(fraction: Double) {
        if (isPinned()) return
        val total = runCatching { totalLength() }.getOrNull() ?: return
        val clamped = fraction.coerceIn(0.0, 1.0)
        val o = ((total * clamped).toLong() / chunk) * chunk
        val busy = synchronized(lock) { waiters.isNotEmpty() }
        if (busy || o >= total) return
        runCatching { request(o, minOf(readAhead, total - o)) }
    }

    private suspend fun request(offset: Long, limit: Long) {
        synchronized(lock) {
            window = Window(offset, limit)
            requests.add(offset to limit)
        }
        source.requestDownload(ref.id, offset, limit, priority)
    }

    suspend fun cancel() {
        if (isPinned()) return
        try {
            source.cancelDownload(ref.id)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
        }
    }

    companion object {
        fun playableMime(raw: String): String {
            val m = raw.trim().lowercase()
            return if (m in setOf("video/mp4", "video/quicktime", "video/x-m4v", "video/x-matroska", "video/webm", "audio/mp4")) m else "video/mp4"
        }
    }
}

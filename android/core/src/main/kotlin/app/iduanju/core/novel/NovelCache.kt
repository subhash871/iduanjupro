package app.iduanju.core.novel

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/** Source + book + chapter URL keys survive TOC reordering without mixing books or sources. */
class NovelCache(private val root: File) {
    data class Saved(
        val source: String,
        val book: NovelHit,
        val chapters: List<NovelChapter>,
        val details: NovelBookDetails? = null,
        val addedAt: Long = 0,
        /** 插件书架元数据（云端 `accountBookshelf` 的 groupName / pinned / sortOrder）。 */
        val groupName: String? = null,
        val pinned: Boolean = false,
        val sortOrder: Int? = null,
    )
    // Fixed stripes bound memory while sharing foreground/download/speculative fetches.
    private val chapterLocks = Array(64) { java.util.concurrent.locks.ReentrantLock() }
    fun load(source: String, book: String, url: String, checkActive: () -> Unit = {}, fetch: () -> String): String {
        val lock = chapterLocks[((source + "\n" + book + "\n" + url).hashCode() and Int.MAX_VALUE) % chapterLocks.size]
        checkActive()
        lock.lock()
        try {
            checkActive()
            return read(source, book, url) ?: fetch().also { checkActive(); save(source, book, url, it) }
        } finally { lock.unlock() }
    }
    private fun hash(value: String): String {
        val bytes=MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
        val digits="0123456789abcdef"
        return String(CharArray(bytes.size*2){i->val b=bytes[i/2].toInt() and 255;digits[if(i%2==0)b ushr 4 else b and 15]})
    }
    private fun dir(source: String, book: String) = File(root, hash(source + "\n" + book))
    private fun chapter(source: String, book: String, url: String) = File(dir(source,book), hash(url) + ".txt")
    fun read(source: String, book: String, url: String): String? = chapter(source,book,url).takeIf { it.isFile && it.length() > 0 }?.readText()
    fun count(source: String, book: String, toc: List<NovelChapter>): Int {
        // One directory scan, not 1694 repeated book hashes and filesystem stats per page turn.
        val files=dir(source,book).listFiles().orEmpty().filter{it.isFile && it.name.endsWith(".txt") && it.length()>0}.map{it.name}.toHashSet()
        if(files.isEmpty())return 0
        return toc.count{hash(it.url)+".txt" in files}
    }
    private fun atomic(file: File, text: String) {
        file.parentFile!!.mkdirs()
        val tmp = File.createTempFile("chapter-", ".part", file.parentFile)
        try { tmp.writeText(text); Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING) } finally { tmp.delete() }
    }
    @Synchronized fun save(source: String, book: String, url: String, text: String) {
        require(text.isNotBlank()) { "正文为空，未写入缓存" }
        atomic(chapter(source,book,url),text)
    }
    @Synchronized fun saveBook(source: String, book: NovelHit, chapters: List<NovelChapter>, details: NovelBookDetails? = null, addedAtMs: Long? = null) {
        val json = JSONObject().put("source",source).put("name",book.name).put("author",book.author).put("url",book.url).put("cover",book.cover)
            .put("chapters",JSONArray(chapters.map { JSONObject().put("title",it.title).put("url",it.url) }))
        val file=File(dir(source,book.url),"book.json")
        val previous=runCatching{JSONObject(file.readText())}.getOrNull()
        val prevAdded = previous?.optLong("addedAt", 0L)?.takeIf { it > 0L }
        json.put("addedAt", maxOf(prevAdded ?: 0L, addedAtMs ?: 0L).takeIf { it > 0L } ?: System.currentTimeMillis())
        val info=details?.let{JSONObject().put("name",it.name).put("author",it.author).put("intro",it.intro).put("cover",it.cover).put("kind",it.kind).put("latest",it.latest)}
            ?: previous?.optJSONObject("info")
        if(info!=null)json.put("info",info)
        if (previous != null) {
            previous.optString("group").takeIf { it.isNotBlank() }?.let { json.put("group", it) }
            if (previous.has("pinned")) json.put("pinned", previous.optBoolean("pinned", false))
            if (previous.has("sortOrder")) json.put("sortOrder", previous.optInt("sortOrder"))
        }
        atomic(file,json.toString())
    }

    /** Returns `(dirName, bookJsonFile)` for every saved shelf book (for AppBackup export). */
    fun listBookJsonFiles(): List<Pair<String, File>> = root.listFiles().orEmpty()
        .filter { it.isDirectory }
        .mapNotNull { d -> File(d, "book.json").takeIf { it.isFile && it.length() > 0L }?.let { d.name to it } }

    /** Smart-merges an incoming `book.json` payload without clobbering richer local chapters/metadata. */
    @Synchronized fun mergeBookJson(rawJson: String): Boolean {
        val inc = runCatching { JSONObject(rawJson) }.getOrNull() ?: return false
        val src = inc.optString("source").trim()
        val url = inc.optString("url").trim()
        val name = inc.optString("name").trim()
        if (src.isEmpty() || url.isEmpty() || name.isEmpty()) return false
        val file = File(dir(src, url), "book.json")
        val cur = runCatching { JSONObject(file.readText()) }.getOrNull()
        if (cur == null) {
            atomic(file, inc.toString())
            return true
        }
        val curCh = cur.optJSONArray("chapters") ?: JSONArray()
        val incCh = inc.optJSONArray("chapters") ?: JSONArray()
        val winner = if (incCh.length() > curCh.length()) JSONObject(inc.toString()) else JSONObject(cur.toString())
        val mergedAdded = maxOf(cur.optLong("addedAt", 0L), inc.optLong("addedAt", 0L))
        if (mergedAdded > 0L) winner.put("addedAt", mergedAdded)
        if (winner.optString("cover").isBlank() && inc.optString("cover").isNotBlank()) winner.put("cover", inc.optString("cover"))
        if (winner.optString("author").isBlank() && inc.optString("author").isNotBlank()) winner.put("author", inc.optString("author"))
        if (winner.optJSONObject("info") == null) inc.optJSONObject("info")?.let { winner.put("info", it) }
        atomic(file, winner.toString())
        return true
    }
    data class SearchHit(val chapter:Int,val offset:Int,val snippet:String)
    /** Search real cached text only; opening a TOC must never download the entire book. */
    fun search(source:String,book:String,toc:List<NovelChapter>,query:String,limit:Int=200):List<SearchHit> {
        val q=query.trim();if(q.isEmpty())return emptyList()
        val out=ArrayList<SearchHit>()
        for((i,ch) in toc.withIndex()) {
            val text=read(source,book,ch.url)?.lineSequence()?.map{it.trim()}?.filter{it.isNotBlank()}?.joinToString("\n")?:continue
            var at=0
            while(out.size<limit){val found=text.indexOf(q,at,ignoreCase=true);if(found<0)break
                val start=(found-16).coerceAtLeast(0);out+=SearchHit(i,found,text.substring(start,minOf(text.length,start+60)).replace('\n',' '));at=found+q.length
            }
            if(out.size>=limit)break
        }
        return out
    }
    fun books(): List<Saved> = root.listFiles().orEmpty().filter { it.isDirectory }.mapNotNull { directory ->
        runCatching { val j=JSONObject(File(directory,"book.json").readText());val a=j.getJSONArray("chapters")
            val toc=(0 until a.length()).map { a.getJSONObject(it).let { c -> NovelChapter(c.getString("title"),c.getString("url"),it) } }
            val info=j.optJSONObject("info")?.let{NovelBookDetails(it.optString("name"),it.optString("author"),it.optString("intro"),it.optString("cover"),it.optString("kind"),it.optString("latest"),toc)}
            Saved(
                j.getString("source"),
                NovelHit(j.getString("name"),j.optString("author"),j.getString("url"),j.optString("cover")),
                toc,
                info,
                j.optLong("addedAt",0),
                j.optString("group").takeIf { it.isNotBlank() },
                j.optBoolean("pinned", false),
                if (j.has("sortOrder")) j.optInt("sortOrder") else null,
            )
        }.getOrNull()
    }
    /** 写入插件书架的 pinned / sortOrder / 分组（云端 `accountBookshelf` 的元数据）。 */
    @Synchronized fun updateShelfMeta(source: String, book: String, group: String? = null, pinned: Boolean? = null, sortOrder: Int? = null) {
        val file = File(dir(source, book), "book.json")
        val cur = runCatching { JSONObject(file.readText()) }.getOrNull() ?: return
        if (group != null) cur.put("group", group)
        if (pinned != null) cur.put("pinned", pinned)
        if (sortOrder != null) cur.put("sortOrder", sortOrder)
        atomic(file, cur.toString())
    }

    @Synchronized fun removeBook(source: String, book: String) {
        dir(source, book).deleteRecursively()
    }
}

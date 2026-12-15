package app.iduanju.core.novel

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/**
 * Multi-book local TXT library stored under `<filesDir>/local-novels/<id>/`.
 * Each book keeps normalized UTF-8 `book.txt` + `meta.json` (title, author, chapter ranges, addedAt)
 * so importing a new TXT file never overwrites previously imported books.
 */
class LocalNovelLibrary(private val root: File) {
    data class Entry(
        val id: String,
        val title: String,
        val author: String,
        val chapters: List<NovelParsed.Chapter>,
        val addedAt: Long,
    )

    data class Loaded(
        val entry: Entry,
        val text: String,
    )

    data class SavedPos(
        val chapter: Int,
        val offset: Int,
        val updatedAt: Long,
    )

    @Synchronized
    fun import(bytes: ByteArray, fileName: String, nowMs: Long = System.currentTimeMillis()): Loaded {
        val parsed = NovelImport.parse(bytes, fileName)
        return saveNormalized(
            title = parsed.title,
            author = parsed.author.orEmpty(),
            normalizedText = parsed.text,
            chapters = parsed.chapters,
            nowMs = nowMs,
        )
    }

    /**
     * Migrates the legacy single-slot `novel-local.txt` file into `local-novels/` and removes the legacy file
     * so multiple books and shelf deletion behave consistently.
     */
    @Synchronized
    fun migrateLegacy(
        legacyFile: File,
        title: String,
        author: String,
        nowMs: Long = System.currentTimeMillis(),
    ): Entry? {
        if (!legacyFile.isFile) return null
        val raw = runCatching { legacyFile.readText(Charsets.UTF_8) }.getOrNull().orEmpty()
        if (raw.isBlank()) {
            legacyFile.delete()
            return null
        }
        val normalized = NovelImport.normalize(raw)
        if (normalized.isBlank()) {
            legacyFile.delete()
            return null
        }
        val chapters = NovelImport.splitChapters(normalized)
        val loaded = saveNormalized(
            title = title.ifBlank { "本地小说" },
            author = author,
            normalizedText = normalized,
            chapters = chapters,
            nowMs = nowMs,
        )
        legacyFile.delete()
        return loaded.entry
    }

    @Synchronized
    fun list(): List<Entry> {
        if (!root.isDirectory) return emptyList()
        return root.listFiles().orEmpty()
            .filter { it.isDirectory && isSafeId(it.name) }
            .mapNotNull { dir ->
                val textFile = File(dir, "book.txt")
                val metaFile = File(dir, "meta.json")
                if (!textFile.isFile || !metaFile.isFile) return@mapNotNull null
                parseEntry(dir.name, metaFile, textFile)
            }
            .sortedByDescending { it.addedAt }
    }

    @Synchronized
    fun load(id: String): Loaded? {
        if (!isSafeId(id)) return null
        val dir = File(root, id)
        val textFile = File(dir, "book.txt")
        val metaFile = File(dir, "meta.json")
        if (!textFile.isFile) return null
        val text = runCatching { textFile.readText(Charsets.UTF_8) }.getOrNull() ?: return null
        if (text.isBlank()) return null
        val entry = (if (metaFile.isFile) parseEntry(id, metaFile, textFile) else null)
            ?: Entry(id, "本地小说", "", NovelImport.splitChapters(text), textFile.lastModified())
        val validChapters = entry.chapters.takeIf { it.isNotEmpty() } ?: NovelImport.splitChapters(text)
        return Loaded(entry.copy(chapters = validChapters), text)
    }

    @Synchronized
    fun remove(id: String): Boolean {
        if (!isSafeId(id)) return false
        val dir = File(root, id)
        if (!dir.exists()) return false
        return dir.deleteRecursively()
    }

    private fun saveNormalized(
        title: String,
        author: String,
        normalizedText: String,
        chapters: List<NovelParsed.Chapter>,
        nowMs: Long,
    ): Loaded {
        val id = bookId(title, normalizedText)
        val dir = File(root, id)
        val textFile = File(dir, "book.txt")
        val metaFile = File(dir, "meta.json")
        val existingAddedAt = if (metaFile.isFile) {
            runCatching { JSONObject(metaFile.readText(Charsets.UTF_8)).optLong("addedAt", 0L) }
                .getOrDefault(0L)
                .takeIf { it > 0L }
        } else {
            null
        }
        val addedAt = existingAddedAt ?: nowMs
        if (!textFile.isFile) {
            atomicWrite(textFile, normalizedText)
        }
        val meta = JSONObject()
            .put("id", id)
            .put("title", title)
            .put("author", author)
            .put("addedAt", addedAt)
            .put(
                "chapters",
                JSONArray().apply {
                    chapters.forEach { c ->
                        put(JSONObject().put("title", c.title).put("start", c.start).put("end", c.end))
                    }
                },
            )
        atomicWrite(metaFile, meta.toString())
        return Loaded(Entry(id, title, author, chapters, addedAt), normalizedText)
    }

    private fun parseEntry(id: String, metaFile: File, textFile: File): Entry? = runCatching {
        val obj = JSONObject(metaFile.readText(Charsets.UTF_8))
        val title = obj.optString("title").ifBlank { "本地小说" }
        val author = obj.optString("author")
        val addedAt = obj.optLong("addedAt", textFile.lastModified())
        val chArr = obj.optJSONArray("chapters")
        val chapters = if (chArr != null && chArr.length() > 0) {
            buildList(chArr.length()) {
                for (i in 0 until chArr.length()) {
                    val c = chArr.optJSONObject(i) ?: continue
                    val start = c.optInt("start", -1)
                    val end = c.optInt("end", -1)
                    if (start >= 0 && end >= start) {
                        add(NovelParsed.Chapter(c.optString("title"), start, end))
                    }
                }
            }
        } else {
            emptyList()
        }
        val resolvedChapters = chapters.ifEmpty {
            NovelImport.splitChapters(textFile.readText(Charsets.UTF_8))
        }
        Entry(id, title, author, resolvedChapters, addedAt)
    }.getOrNull()

    private fun atomicWrite(file: File, text: String) {
        file.parentFile!!.mkdirs()
        val tmp = File.createTempFile("local-", ".part", file.parentFile)
        try {
            tmp.writeText(text, Charsets.UTF_8)
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
        } finally {
            tmp.delete()
        }
    }

    companion object {
        private val safeIdPattern = Regex("^[a-f0-9]{16,64}$")

        fun isSafeId(id: String): Boolean = safeIdPattern.matches(id)

        fun bookId(title: String, normalizedText: String): String {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest("$title\u0000$normalizedText".toByteArray(Charsets.UTF_8))
            val digits = "0123456789abcdef"
            return buildString(24) {
                for (i in 0 until 12) {
                    val b = digest[i].toInt() and 255
                    append(digits[b ushr 4])
                    append(digits[b and 15])
                }
            }
        }

        /**
         * Resolves the `(chapterIndex, offset)` to reopen for a local book.
         * Prefers the per-book [byBookId] record; falls back to [byTitle] (only if [bookAddedAt] <= [SavedPos.updatedAt]
         * to prevent a newly imported homonym book from inheriting an older book's progress), [byLegacy], or [lastChapter].
         */
        fun resolveProgress(
            byBookId: SavedPos?,
            byTitle: SavedPos?,
            byLegacy: SavedPos?,
            lastChapter: Int,
            chapterCount: Int,
            bookAddedAt: Long = 0L,
        ): Pair<Int, Int>? {
            if (chapterCount <= 0) return null
            val chosen = byBookId
                ?: byTitle?.takeIf { bookAddedAt <= 0L || it.updatedAt >= bookAddedAt }
                ?: byLegacy
            if (chosen != null) {
                val ch = chosen.chapter.coerceIn(0, chapterCount - 1)
                val off = if (ch == chosen.chapter) chosen.offset.coerceAtLeast(0) else 0
                return ch to off
            }
            if (lastChapter >= 0) {
                return lastChapter.coerceIn(0, chapterCount - 1) to 0
            }
            return null
        }
    }
}

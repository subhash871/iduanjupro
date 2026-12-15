import Foundation
import AVFoundation

/// idj1 `type: "novel"` bridge (SPEC_ZH §6.6).
///
/// A novel plugin replaces the 书源 (Legado) protocol for sites that ship a first-party idj1 script: the plugin
/// owns discovery / TOC / chapter bodies, while the app keeps the reader, the App-private chapter cache, the
/// shelf (LWW tombstones) and the cloud bookshelf merge. Shelf books served by a plugin are stored with
/// `sourceURL = "plugin:<pluginId>"` and `chapterURLs = [<chapterId>…]`, so nothing else in NovelStore changes.
enum PluginNovelSource {
    static let prefix = "plugin:"

    static func key(_ pluginID: String) -> String { prefix + pluginID }

    /// `nil` for 书源 / local books.
    static func pluginID(from sourceURL: String?) -> String? {
        guard let raw = sourceURL, raw.hasPrefix(prefix) else { return nil }
        let id = String(raw.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}

// MARK: - Value types

struct PluginNovelItem: Hashable {
    var id: String
    var title: String
    var author: String = ""
    var cover: String = ""          // already an `idjimg://` ref (allow-listed) or empty
    var remarks: String = ""
    var desc: String = ""
    var tags: [String] = []
    var status: String = ""         // 连载中 / 已完结 / ""
    var chapterCount: Int?
    var score: String = ""
    var wordCount: String = ""
    var latestChapter: String = ""
}

struct PluginNovelChapter: Hashable {
    var id: String
    var title: String
    var index: Int
    var volume: String = ""
    var isVip: Bool = false
    var wordCount: Int?
    var updatedAtMs: Int64?
}

struct PluginNovelParagraph: Hashable {
    var index: Int
    var text: String
    var commentCount: Int = 0
}

struct PluginNovelContent: Hashable {
    var title: String = ""
    var paragraphs: [PluginNovelParagraph] = []
    var text: String = ""
    var images: [String] = []       // `idjimg://` refs
    var authorNote: String = ""
    var isEmpty: Bool { paragraphs.isEmpty && text.isEmpty && images.isEmpty }
}

struct PluginNovelReview: Hashable {
    var id: String
    var author: String
    var avatar: String
    var rating: Double?
    var content: String
    var likes: Int
    var createdAtMs: Int64
}

struct PluginNovelReviewPage: Hashable {
    var items: [PluginNovelReview] = []
    var hasMore: Bool = false
    var nextCursor: String?
}

struct PluginNovelAudioTone: Hashable {
    var id: String
    var name: String
}

struct PluginNovelAudio: Hashable {
    var url: String
    var headers: [String: String] = [:]
    var format: String = ""
    var durationMs: Int64 = 0
    var tones: [PluginNovelAudioTone] = []
}

struct PluginNovelShelfGroup: Hashable {
    var id: String
    var name: String
    var count: Int?
}

struct PluginNovelShelfItem: Hashable {
    var id: String
    var title: String
    var author: String = ""
    var cover: String = ""
    var groupID: String?
    var groupName: String?
    var pinned: Bool = false
    var sortOrder: Int?
    var latestChapter: String?
    var chapterID: String?
    var chapterIndex: Int?
    var progressRatio: Double?
    var addedAtMs: Int64 = 0
    var updatedAtMs: Int64 = 0
    var readAtMs: Int64 = 0
}

struct PluginNovelShelf: Hashable {
    var groups: [PluginNovelShelfGroup] = []
    var items: [PluginNovelShelfItem] = []
    var hasMore: Bool = false
}

// MARK: - Sanitising JSON → models (pure, unit-testable)

enum PluginNovelOut {
    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    static func int64(_ v: Any?) -> Int64? {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) }
        return nil
    }

    static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func offsetString(_ v: Any?) -> String? {
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : String(t.prefix(300))
        }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func status(_ v: Any?) -> String {
        switch PluginOut.s(v, max: 20) {
        case "completed": return "已完结"
        case "ongoing": return "连载中"
        default: return ""
        }
    }

    static func cover(_ pluginID: String, _ o: [String: Any]) -> String {
        let raw = PluginOut.url(o["cover"])
        guard !raw.isEmpty else { return "" }
        return PluginMedia.ref(plugin: pluginID, url: raw, headers: PluginOut.headers(o["coverHeaders"]))
    }

    static func item(_ pluginID: String, _ o: [String: Any]) -> PluginNovelItem? {
        let id = PluginOut.s(o["id"], max: 200)
        let title = PluginOut.s(o["title"], max: 200)
        guard !id.isEmpty, !title.isEmpty else { return nil }
        return PluginNovelItem(
            id: id,
            title: title,
            author: PluginOut.s(o["author"], max: 80),
            cover: cover(pluginID, o),
            remarks: PluginOut.s(o["remarks"], max: 40),
            desc: PluginOut.s(o["desc"] ?? o["intro"], max: 4000),
            tags: PluginOut.strings(o["tags"]),
            status: status(o["status"]),
            chapterCount: int(o["chapterCount"]),
            score: PluginOut.s(o["score"], max: 16),
            wordCount: PluginOut.s(o["wordCount"], max: 40),
            latestChapter: PluginOut.s(o["latestChapter"], max: 120)
        )
    }

    static func items(_ pluginID: String, _ v: Any?, limit: Int = 500) -> [PluginNovelItem] {
        var seen = Set<String>()
        return ((v as? [[String: Any]]) ?? []).prefix(limit).compactMap { raw in
            guard let item = item(pluginID, raw), seen.insert(item.id).inserted else { return nil }
            return item
        }
    }

    /// Old → new, gap-free indices; a row without `index` continues from the previous row.
    static func chapters(_ v: Any?, startIndex: Int = 0) -> [PluginNovelChapter] {
        let raw = ((v as? [[String: Any]]) ?? []).prefix(5000)
        var out: [PluginNovelChapter] = []
        var seen = Set<String>()
        for row in raw {
            let id = PluginOut.s(row["id"], max: 300)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            let fallback = (out.last?.index ?? (startIndex - 1)) + 1
            let index = int(row["index"]) ?? fallback
            let title = PluginOut.s(row["title"], max: 160)
            out.append(PluginNovelChapter(
                id: id,
                title: title.isEmpty ? "第\(index + 1)章" : title,
                index: index,
                volume: PluginOut.s(row["volume"], max: 80),
                isVip: (row["isVip"] as? Bool) ?? false,
                wordCount: int(row["wordCount"]),
                updatedAtMs: int64(row["updatedAtMs"])
            ))
        }
        return out
    }

    /// Paragraph indices stay gap-free: `paragraphComments(paraIndex:)` binds to them.
    static func paragraphs(_ v: Any?) -> [PluginNovelParagraph] {
        let raw = ((v as? [Any]) ?? []).prefix(5000)
        var out: [PluginNovelParagraph] = []
        for row in raw {
            let text: String
            let index: Int?
            let comments: Int
            if let s = row as? String {
                text = s.trimmingCharacters(in: .whitespacesAndNewlines)
                index = nil
                comments = 0
            } else if let o = row as? [String: Any] {
                text = PluginOut.s(o["text"], max: 20_000)
                index = int(o["index"])
                comments = int(o["commentCount"]) ?? 0
            } else {
                continue
            }
            guard !text.isEmpty else { continue }
            out.append(PluginNovelParagraph(index: index ?? out.count, text: text, commentCount: comments))
        }
        return out
    }

    static func content(_ pluginID: String, _ o: [String: Any]) -> PluginNovelContent {
        let common = PluginOut.headers(o["headers"])
        let images: [String] = ((o["images"] as? [Any]) ?? []).prefix(200).compactMap { raw in
            if let s = raw as? String {
                let u = PluginOut.url(s)
                return u.isEmpty ? nil : PluginMedia.ref(plugin: pluginID, url: u, headers: common)
            }
            guard let i = raw as? [String: Any] else { return nil }
            let u = PluginOut.url(i["url"])
            guard !u.isEmpty else { return nil }
            let h = common.merging(PluginOut.headers(i["headers"])) { _, b in b }
            return PluginMedia.ref(plugin: pluginID, url: u, headers: h)
        }
        return PluginNovelContent(
            title: PluginOut.s(o["title"], max: 200),
            paragraphs: paragraphs(o["paragraphs"]),
            text: PluginOut.s(o["text"], max: 2_000_000),
            images: images,
            authorNote: PluginOut.s(o["authorNote"], max: 2000)
        )
    }

    static func reviewPage(_ pluginID: String, _ o: [String: Any]) -> PluginNovelReviewPage {
        var items: [PluginNovelReview] = []
        for (i, raw) in ((o["items"] as? [[String: Any]]) ?? []).prefix(200).enumerated() {
            let content = PluginOut.s(raw["content"], max: 4000)
            guard !content.isEmpty else { continue }
            let id = PluginOut.s(raw["id"], max: 200)
            let rawAvatar = PluginOut.url(raw["avatar"])
            items.append(PluginNovelReview(
                id: id.isEmpty ? "\(pluginID):\(i)" : id,
                author: PluginOut.s(raw["author"], max: 80),
                avatar: rawAvatar.isEmpty ? "" : PluginMedia.ref(plugin: pluginID, url: rawAvatar),
                rating: double(raw["rating"]),
                content: content,
                likes: int(raw["likes"]) ?? 0,
                createdAtMs: int64(raw["createdAtMs"]) ?? 0
            ))
        }
        let cursor = PluginOut.s(o["nextCursor"], max: 200)
        return PluginNovelReviewPage(
            items: items,
            hasMore: ((o["hasMore"] as? Bool) ?? false) && !items.isEmpty,
            nextCursor: cursor.isEmpty ? nil : cursor
        )
    }

    static func shelf(_ pluginID: String, _ o: [String: Any]) -> PluginNovelShelf {
        let groups: [PluginNovelShelfGroup] = ((o["groups"] as? [[String: Any]]) ?? []).prefix(50).compactMap { raw in
            let id = PluginOut.s(raw["id"], max: 100)
            let name = PluginOut.s(raw["name"], max: 40)
            guard !id.isEmpty, !name.isEmpty else { return nil }
            return PluginNovelShelfGroup(id: id, name: name, count: int(raw["count"]))
        }
        var items: [PluginNovelShelfItem] = []
        var seen = Set<String>()
        for raw in ((o["items"] as? [[String: Any]]) ?? []).prefix(500) {
            let id = PluginOut.s(raw["id"], max: 200)
            let title = PluginOut.s(raw["title"], max: 200)
            guard !id.isEmpty, !title.isEmpty, seen.insert(id).inserted else { continue }
            items.append(PluginNovelShelfItem(
                id: id,
                title: title,
                author: PluginOut.s(raw["author"], max: 80),
                cover: cover(pluginID, raw),
                groupID: PluginOut.s(raw["groupId"], max: 100).nilIfEmpty,
                groupName: PluginOut.s(raw["groupName"], max: 40).nilIfEmpty,
                pinned: (raw["pinned"] as? Bool) ?? false,
                sortOrder: int(raw["sortOrder"]),
                latestChapter: PluginOut.s(raw["latestChapter"], max: 120).nilIfEmpty,
                chapterID: PluginOut.s(raw["chapterId"], max: 300).nilIfEmpty,
                chapterIndex: int(raw["chapterIndex"]),
                progressRatio: double(raw["progressRatio"]),
                addedAtMs: int64(raw["addedAtMs"]) ?? 0,
                updatedAtMs: int64(raw["updatedAtMs"]) ?? 0,
                readAtMs: int64(raw["readAtMs"]) ?? 0
            ))
        }
        return PluginNovelShelf(groups: groups, items: items, hasMore: ((o["hasMore"] as? Bool) ?? false) && !items.isEmpty)
    }
}

// MARK: - Provider

/// Runs one installed `type: "novel"` idj1 plugin inside the QuickJS sandbox and returns app models.
struct JSNovelProvider: Sendable {
    let pluginID: String

    private func call(_ fn: String, _ arg: [String: Any], timeout: Double = 25, watchdog: Bool = false) async throws -> [String: Any] {
        let raw = try await PluginRuntime.call(pluginID, fn, arg, timeout: timeout, countWatchdog: watchdog)
        guard let o = raw as? [String: Any] else { throw PluginError.runtime(code: "E_PARSE", message: "插件 \(fn) 没有返回对象") }
        return o
    }

    func supports(_ cap: String) -> Bool { PluginRuntime.supportsCapability(pluginID, cap) }

    func home() async throws -> (categories: [PluginCategory], items: [PluginNovelItem]) {
        let o = try await call("home", [:], timeout: 20)
        let cats = PluginOut.categories(o["categories"])
        if !cats.isEmpty {
            let id = pluginID
            await MainActor.run { PluginStore.shared.cacheCategories(id, cats) }
        }
        return (cats, PluginNovelOut.items(pluginID, o["items"]))
    }

    func category(id: String, page: Int, offset: String? = nil, sessionID: String? = nil) async throws -> (items: [PluginNovelItem], hasMore: Bool, nextOffset: String?, sessionID: String?) {
        var arg: [String: Any] = ["id": id, "page": max(1, page)]
        if let o = offset, !o.isEmpty {
            arg["offset"] = Int(o) ?? o
        }
        if let s = sessionID, !s.isEmpty { arg["sessionId"] = s }
        let o = try await call("category", arg, timeout: 25, watchdog: true)
        let items = PluginNovelOut.items(pluginID, o["items"])
        let next = PluginNovelOut.offsetString(o["nextOffset"])
        let session = PluginOut.s(o["sessionId"], max: 200)
        return (items, ((o["hasMore"] as? Bool) ?? false) && !items.isEmpty, next, session.isEmpty ? nil : session)
    }

    func search(_ keyword: String, page: Int) async throws -> (items: [PluginNovelItem], hasMore: Bool) {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return ([], false) }
        let o = try await call("search", ["keyword": kw, "page": max(1, page)], timeout: 25, watchdog: true)
        let items = PluginNovelOut.items(pluginID, o["items"])
        return (items, ((o["hasMore"] as? Bool) ?? false) && !items.isEmpty)
    }

    func suggestions(_ keyword: String, limit: Int = 8) async throws -> [PluginNovelItem] {
        guard supports("suggestions") else { return [] }
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        let o = try await call("suggestions", ["keyword": kw, "limit": max(1, min(20, limit))], timeout: 15)
        return PluginNovelOut.items(pluginID, o["items"], limit: 20)
    }

    /// `detail` and the first `chapters` page (the contract allows `detail` to inline chapters for short books).
    func detail(id: String) async throws -> (item: PluginNovelItem, desc: String, supportsAudio: Bool, inlineChapters: [PluginNovelChapter]) {
        var o = try await call("detail", ["id": id], timeout: 25, watchdog: true)
        if PluginOut.s(o["id"], max: 200).isEmpty { o["id"] = id }
        guard var item = PluginNovelOut.item(pluginID, o) else {
            throw PluginError.runtime(code: "E_PARSE", message: "插件没有返回书籍信息")
        }
        let title = PluginOut.s(o["title"], max: 200)
        if !title.isEmpty { item.title = title }
        item.desc = PluginOut.s(o["desc"] ?? o["intro"], max: 8000)
        item.status = PluginNovelOut.status(o["status"])
        item.chapterCount = PluginNovelOut.int(o["chapterCount"]) ?? item.chapterCount
        return (item, item.desc, (o["supportsAudio"] as? Bool) ?? false, PluginNovelOut.chapters(o["chapters"]))
    }

    func chapters(bookID: String, page: Int = 1, cursor: String? = nil, startIndex: Int = 0) async throws -> (chapters: [PluginNovelChapter], hasMore: Bool, nextCursor: String?) {
        var arg: [String: Any] = ["id": bookID, "page": max(1, page)]
        if let c = cursor, !c.isEmpty { arg["cursor"] = c }
        let o = try await call("chapters", arg, timeout: 30, watchdog: true)
        let rows = PluginNovelOut.chapters(o["chapters"], startIndex: startIndex)
        let cursorOut = PluginOut.s(o["nextCursor"], max: 200)
        return (rows, ((o["hasMore"] as? Bool) ?? false) && !rows.isEmpty, cursorOut.isEmpty ? nil : cursorOut)
    }

    /// Loads every TOC page (supporting both cursor and page-number pagination, deduplicating across pages).
    func allChapters(bookID: String, maxPages: Int = 50) async throws -> [PluginNovelChapter] {
        var all: [PluginNovelChapter] = []
        var seen = Set<String>()
        var page = 1
        var cursor: String? = nil
        var seenCursors = Set<String>()
        for _ in 0..<max(1, maxPages) {
            let startIdx = (all.last?.index ?? -1) + 1
            let res = try await chapters(bookID: bookID, page: page, cursor: cursor, startIndex: startIdx)
            var added = 0
            for ch in res.chapters where seen.insert(ch.id).inserted {
                all.append(ch)
                added += 1
            }
            guard res.hasMore, added > 0 else { break }
            if let next = res.nextCursor, !next.isEmpty {
                guard seenCursors.insert(next).inserted else { break }
                cursor = next
            } else {
                cursor = nil
            }
            page += 1
        }
        return all
    }

    func content(bookID: String, chapterID: String) async throws -> PluginNovelContent {
        let o = try await call("content", ["bookId": bookID, "chapterId": chapterID], timeout: 30, watchdog: true)
        let parsed = PluginNovelOut.content(pluginID, o)
        guard !parsed.isEmpty else { throw PluginError.runtime(code: "E_PARSE", message: "插件没有返回正文（paragraphs/text/images 都为空）") }
        return parsed
    }

    func reviews(bookID: String, page: Int = 1, cursor: String? = nil) async throws -> PluginNovelReviewPage {
        guard supports("reviews") else { return PluginNovelReviewPage() }
        var arg: [String: Any] = ["bookId": bookID, "page": max(1, page)]
        if let c = cursor, !c.isEmpty { arg["cursor"] = c }
        return PluginNovelOut.reviewPage(pluginID, try await call("reviews", arg, timeout: 20))
    }

    func paragraphComments(bookID: String, chapterID: String, paraIndex: Int, cursor: String? = nil) async throws -> PluginNovelReviewPage {
        guard supports("paragraphComments") else { return PluginNovelReviewPage() }
        var arg: [String: Any] = ["bookId": bookID, "chapterId": chapterID, "paraIndex": paraIndex]
        if let c = cursor, !c.isEmpty { arg["cursor"] = c }
        return PluginNovelOut.reviewPage(pluginID, try await call("paragraphComments", arg, timeout: 20))
    }

    func audio(bookID: String, chapterID: String, toneID: String? = nil) async throws -> PluginNovelAudio {
        var arg: [String: Any] = ["bookId": bookID, "chapterId": chapterID]
        if let t = toneID, !t.isEmpty { arg["toneId"] = t }
        let o = try await call("audioPlay", arg, timeout: 20)
        let url = PluginOut.url(o["url"])
        guard !url.isEmpty else { throw PluginError.runtime(code: "E_PARSE", message: "插件没有返回音频地址") }
        // Same SSRF/scheme guard as video `play()`: public HTTPS-443, no credentials, no IP literal, no private DNS.
        guard let parsed = URL(string: url), let host = parsed.host, parsed.scheme == "https",
              parsed.user == nil, parsed.password == nil, parsed.port == nil || parsed.port == 443,
              !NetGuard.isIPLiteral(host) else {
            throw PluginError.runtime(code: "E_PERMISSION", message: "音频地址不是可播放的公网 HTTPS 地址")
        }
        if await Task.detached(priority: .utility, operation: { NetGuard.resolvesToBlocked(host) }).value {
            throw PluginError.runtime(code: "E_PERMISSION", message: "音频地址解析到内网")
        }
        let tones: [PluginNovelAudioTone] = ((o["tones"] as? [[String: Any]]) ?? []).prefix(50).compactMap { raw in
            let id = PluginOut.s(raw["id"], max: 100)
            let name = PluginOut.s(raw["name"], max: 40)
            return id.isEmpty || name.isEmpty ? nil : PluginNovelAudioTone(id: id, name: name)
        }
        return PluginNovelAudio(url: url, headers: PluginOut.headers(o["headers"]),
                                format: PluginOut.s(o["format"], max: 20),
                                durationMs: PluginNovelOut.int64(o["durationMs"]) ?? 0, tones: tones)
    }

    func bookshelf(group: String? = nil, page: Int = 1) async throws -> PluginNovelShelf {
        var arg: [String: Any] = ["page": max(1, page)]
        if let g = group, !g.isEmpty { arg["group"] = g }
        return PluginNovelOut.shelf(pluginID, try await call("accountBookshelf", arg, timeout: 25))
    }

    func setBookshelf(bookID: String, inShelf: Bool, groupID: String? = nil) async throws -> String {
        var arg: [String: Any] = ["bookId": bookID, "inShelf": inShelf]
        if let g = groupID, !g.isEmpty { arg["groupId"] = g }
        let o = try await call("accountSetBookshelf", arg, timeout: 20)
        guard (o["ok"] as? Bool) == true else {
            let msg = PluginOut.s(o["message"], max: 200)
            throw PluginError.runtime(code: "E_UNSUPPORTED", message: msg.isEmpty ? "云端书架未生效" : msg)
        }
        return PluginOut.s(o["message"], max: 200)
    }

    func reportProgress(bookID: String, chapterID: String, chapterIndex: Int, ratio: Double, readAtMs: Int64) async throws -> String {
        let o = try await call("accountReportNovelProgress", [
            "bookId": bookID,
            "chapterId": chapterID,
            "chapterIndex": chapterIndex,
            "progressRatio": min(1, max(0, ratio)),
            "readAtMs": readAtMs,
        ], timeout: 15)
        guard (o["ok"] as? Bool) == true else {
            let msg = PluginOut.s(o["message"], max: 200)
            throw PluginError.runtime(code: "E_UNSUPPORTED", message: msg.isEmpty ? "阅读进度未同步" : msg)
        }
        return PluginOut.s(o["message"], max: 200)
    }
}

/// AVPlayer needs the plugin-declared request headers (Referer/UA) for hot-link protected audio.
enum PluginNovelAudioRequest {
    /// Maps the plugin-declared `format` (or the URL extension) to a MIME type.
    /// Signed CDN audio URLs often carry no extension and answer `application/octet-stream`, which
    /// left AVFoundation stuck at 0:00 for m4a/AAC sources (#109).
    static func mimeType(format: String, url: URL) -> String? {
        switch format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "m4a", "mp4", "aac", "alac": return "audio/mp4"
        case "mp3", "mpeg": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "wav", "wave": return "audio/wav"
        case "ogg", "oga", "opus": return "audio/ogg"
        case "m4b": return "audio/mp4"
        default: break
        }
        switch url.pathExtension.lowercased() {
        case "m4a", "mp4", "aac", "m4b": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "ogg", "opus": return "audio/ogg"
        default: return nil
        }
    }

    static func asset(for audio: PluginNovelAudio) -> AVURLAsset? {
        guard let url = URL(string: audio.url) else { return nil }
        var options: [String: Any] = [:]
        if !audio.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = audio.headers }
        if #available(iOS 17.0, *), let mime = mimeType(format: audio.format, url: url) {
            options[AVURLAssetOverrideMIMETypeKey] = mime
        }
        return AVURLAsset(url: url, options: options.isEmpty ? nil : options)
    }
}

/// Extracted chapter body as the reader expects it: heading first, paragraphs, then inline illustrations as
/// `<img src="idjimg://…">` (the plugin reader renders those through `PluginNovelImageView`), then the note.
enum PluginNovelText {
    static func body(_ c: PluginNovelContent, fallbackTitle: String) -> String {
        let heading = c.title.isEmpty ? fallbackTitle : c.title
        var lines: [String] = []
        if !c.paragraphs.isEmpty {
            lines = c.paragraphs.map(\.text)
        } else if !c.text.isEmpty {
            lines = c.text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        for image in c.images { lines.append("<img src=\"\(image)\"/>") }
        if !c.authorNote.isEmpty { lines.append("作者的话：" + c.authorNote) }
        var body = lines.joined(separator: "\n\n")
        if !heading.isEmpty && !body.hasPrefix(heading) { body = heading + "\n" + body }
        return body
    }
}

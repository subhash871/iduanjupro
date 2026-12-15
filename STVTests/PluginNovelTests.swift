import XCTest
@testable import STV

/// idj1 `type: "novel"` contract (SPEC_ZH §6.6): manifest gating, shelf key, JSON → model mapping and the
/// reader-text shape. No QuickJS here — the provider's JSON handling is what the UI depends on.
final class PluginNovelTests: XCTestCase {
    private func manifest(_ type: String, caps: [String]) throws -> PluginManifest {
        let o: [String: Any] = [
            "schema": 1, "id": "com.test.novel", "name": "N", "version": "1.0.0", "author": ["name": "t"],
            "type": type, "adult": false, "minAppVersion": "1.6.50", "entry": "main.js",
            "permissions": ["http": ["books.example.com"]], "capabilities": caps,
        ]
        return try PluginManifest.decode(try JSONSerialization.data(withJSONObject: o))
    }

    func testNovelTypeRequiresDetailChaptersAndContent() throws {
        XCTAssertEqual(try manifest("novel", caps: ["detail", "chapters", "content"]).problems(), [])
        XCTAssertEqual(try manifest("novel", caps: ["detail", "chapters", "content"]).type, .novel)
        XCTAssertEqual(PluginType.novel.label, "小说")
        XCTAssertTrue(try manifest("novel", caps: ["detail", "content"]).problems(appVersion: "1.6.50").contains { $0.contains("chapters") })
        XCTAssertTrue(try manifest("novel", caps: ["detail", "chapters"]).problems(appVersion: "1.6.50").contains { $0.contains("content") })
        // Other types keep their own required set (novel caps do not leak into them).
        XCTAssertEqual(try manifest("comic", caps: ["detail", "pages"]).problems(appVersion: "1.6.50"), [])
    }

    func testPluginShelfKeyMatchesLocalShelfCanonicalKey() {
        let source = PluginNovelSource.key("com.test.novel")
        XCTAssertEqual(source, "plugin:com.test.novel")
        XCTAssertEqual(PluginNovelSource.pluginID(from: source), "com.test.novel")
        XCTAssertNil(PluginNovelSource.pluginID(from: "https://books.example.com"))
        XCTAssertNil(PluginNovelSource.pluginID(from: "plugin:"))
        XCTAssertNil(PluginNovelSource.pluginID(from: nil))
        // Same key NovelStore.mergeState / tombstones already use for 书源 books.
        let book = NovelBook(id: "x", title: "江湖行", author: "某人", format: "web", chapters: [], hasCover: false,
                             addedAt: Date(), sourceURL: source, bookURL: "b1", tocURL: "b1", coverURL: nil, chapterURLs: ["c1"])
        XCTAssertEqual(NovelStore.canonicalKey(for: book), "web|plugin:com.test.novel|b1")
    }

    func testItemsAreSanitisedAndDeduped() {
        let rows: [[String: Any]] = [
            ["id": "b1", "title": "江湖行", "author": "某人", "tags": ["武侠", "武侠"], "status": "ongoing",
             "chapterCount": 2, "cover": "https://cdn.example.com/1.jpg", "latestChapter": "第二章"],
            ["id": "b1", "title": "重复"],
            ["id": "", "title": "没有 id"],
            ["id": "b2"],
        ]
        let items = PluginNovelOut.items("com.test.novel", rows)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "江湖行")
        XCTAssertEqual(items[0].tags, ["武侠"])
        XCTAssertEqual(items[0].status, "连载中")
        XCTAssertEqual(items[0].chapterCount, 2)
        XCTAssertEqual(items[0].latestChapter, "第二章")
        XCTAssertEqual(PluginNovelOut.item("com.test.novel", ["id": "b3", "title": "无封面", "cover": "javascript:alert(1)"])?.cover, "")
    }

    func testChaptersKeepOrderAndFallbackIndices() {
        let rows: [[String: Any]] = [
            ["id": "c1", "title": "第一回", "index": 0],
            ["id": "c2"],
            ["id": "c1", "title": "重复"],
            ["id": "c3", "index": 2, "isVip": true],
        ]
        let chapters = PluginNovelOut.chapters(rows)
        XCTAssertEqual(chapters.map(\.id), ["c1", "c2", "c3"])
        XCTAssertEqual(chapters.map(\.index), [0, 1, 2])
        XCTAssertEqual(chapters[1].title, "第2章")
        XCTAssertTrue(chapters[2].isVip)

        // Multi-page continuation keeps indices monotonic across pages, and cursor offsets preserve strings.
        let page2 = PluginNovelOut.chapters([["id": "c4"], ["id": "c5"]], startIndex: 3)
        XCTAssertEqual(page2.map(\.index), [3, 4])
        XCTAssertEqual(PluginNovelOut.offsetString("page|abc|123"), "page|abc|123")
        XCTAssertEqual(PluginNovelOut.offsetString(40), "40")
        XCTAssertNil(PluginNovelOut.offsetString("   "))
    }

    func testContentAndReaderText() {
        let raw: [String: Any] = [
            "title": "第一章 出山",
            "paragraphs": [["text": "少年提剑下山。", "commentCount": 2], "风很冷。"],
            "images": [["url": "https://cdn.example.com/p.jpg"]],
            "authorNote": "求收藏",
        ]
        let content = PluginNovelOut.content("com.test.novel", raw)
        XCTAssertEqual(content.paragraphs.map(\.text), ["少年提剑下山。", "风很冷。"])
        XCTAssertEqual(content.paragraphs.first?.commentCount, 2)
        XCTAssertEqual(content.images.count, 1)
        XCTAssertTrue(content.images[0].hasPrefix(PluginMedia.scheme))
        let text = PluginNovelText.body(content, fallbackTitle: "第一章 出山")
        XCTAssertTrue(text.hasPrefix("第一章 出山"))
        XCTAssertTrue(text.contains("少年提剑下山。\n\n风很冷。"))
        // 插图以 `idjimg://` 标签内联，阅读器用 PluginNovelImageView 渲染（媒体白名单在校验里）。
        XCTAssertTrue(text.contains("<img src=\"idjimg://"))
        XCTAssertTrue(text.contains("作者的话：求收藏"))

        let textOnly = PluginNovelOut.content("com.test.novel", ["text": "第一段\n第二段"])
        XCTAssertEqual(PluginNovelText.body(textOnly, fallbackTitle: ""), "第一段\n\n第二段")
        XCTAssertTrue(PluginNovelOut.content("com.test.novel", [:]).isEmpty)
    }

    func testShelfMappingAndProgressRatio() {
        let raw: [String: Any] = [
            "groups": [["id": "g1", "name": "在读", "count": 1]],
            "items": [[
                "id": "b1", "title": "江湖行", "author": "某人", "groupId": "g1", "groupName": "在读",
                "pinned": true, "chapterId": "c2", "chapterIndex": 1, "progressRatio": 0.5,
                "addedAtMs": 1_700_000_000_000, "updatedAtMs": 1_700_000_100_000, "readAtMs": 1_700_000_100_000,
            ]],
            "hasMore": false,
        ]
        let shelf = PluginNovelOut.shelf("com.test.novel", raw)
        XCTAssertEqual(shelf.groups.first?.name, "在读")
        XCTAssertEqual(shelf.items.count, 1)
        XCTAssertEqual(shelf.items[0].chapterID, "c2")
        XCTAssertEqual(shelf.items[0].chapterIndex, 1)
        XCTAssertEqual(shelf.items[0].progressRatio ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertTrue(shelf.items[0].pinned)
        XCTAssertEqual(shelf.items[0].readAtMs, 1_700_000_100_000)
    }

    @MainActor func testShelfHonoursPinnedSortOrderAndGroups() {
        let store = NovelStore.shared
        store.reloadFromDefaults()
        let pluginID = "com.test.novel.order"
        let suffix = UUID().uuidString.prefix(6)
        let a = store.addPluginBook(pluginID: pluginID, item: PluginNovelItem(id: "a-\(suffix)", title: "置顶书"),
                                    chapters: [PluginNovelChapter(id: "a1", title: "第一章", index: 0)],
                                    group: "在读", pinned: true, sortOrder: 9)
        let b = store.addPluginBook(pluginID: pluginID, item: PluginNovelItem(id: "b-\(suffix)", title: "顺序书"),
                                    chapters: [PluginNovelChapter(id: "b1", title: "第一章", index: 0)],
                                    group: "在读", pinned: false, sortOrder: 1)
        let c = store.addPluginBook(pluginID: pluginID, item: PluginNovelItem(id: "c-\(suffix)", title: "普通书"),
                                    chapters: [PluginNovelChapter(id: "c1", title: "第一章", index: 0)])
        XCTAssertEqual(store.book(a.id)?.pluginPinned, true)
        XCTAssertEqual(store.book(b.id)?.pluginSortOrder, 1)
        XCTAssertEqual(store.book(a.id)?.pluginGroup, "在读")

        // 置顶优先；其余按 sortOrder（有值在前）；最后一个没有 sortOrder。
        let ids = store.shelf.map(\.id)
        XCTAssertLessThan(ids.firstIndex(of: a.id)!, ids.firstIndex(of: b.id)!)
        XCTAssertLessThan(ids.firstIndex(of: b.id)!, ids.firstIndex(of: c.id)!)

        let groups = store.shelfGroups
        XCTAssertEqual(groups.first?.name, "书架")
        let reading = groups.first { $0.name == "在读" }
        XCTAssertEqual(Set(reading?.books.map(\.id) ?? []), Set([a.id, b.id]))
        for id in [a.id, b.id, c.id] { store.remove(store.book(id)!) }
        store.reloadFromDefaults()
    }

    @MainActor func testCloudShelfMergeRespectsTombstones() {
        let store = NovelStore.shared
        store.reloadFromDefaults()
        let pluginID = "com.test.novel.merge"
        let item = PluginNovelItem(id: "merge-book-\(UUID().uuidString)", title: "云端书", author: "某人", cover: "")
        let ch1 = PluginNovelChapter(id: "mc1", title: "第一章", index: 0)
        let ch2 = PluginNovelChapter(id: "mc2", title: "第二章", index: 1)
        let book = store.addPluginBook(pluginID: pluginID, item: item, chapters: [ch1, ch2])
        XCTAssertEqual(book.sourceURL, "plugin:\(pluginID)")
        XCTAssertEqual(store.webBook(source: "plugin:\(pluginID)", url: item.id)?.id, book.id)

        // A cloud row newer than the local progress wins (including chapterID fallback & shelf metadata sync)…
        let row = PluginNovelShelfItem(id: item.id, title: item.title, groupName: "追更", pinned: true, sortOrder: 2,
                                       chapterID: "mc2", chapterIndex: nil,
                                       readAtMs: Int64(Date().timeIntervalSince1970 * 1000) + 60_000)
        XCTAssertEqual(store.mergeCloudShelf(pluginID: pluginID, items: [row]), 1)
        XCTAssertEqual(store.progress[book.id]?.chapter, 1)
        XCTAssertEqual(store.book(book.id)?.pluginGroup, "追更")
        XCTAssertEqual(store.book(book.id)?.pluginPinned, true)
        XCTAssertEqual(store.book(book.id)?.pluginSortOrder, 2)

        // …but a local deletion tombstone beats an older cloud row.
        let future = Int64(Date().timeIntervalSince1970 * 1000) + 120_000
        store.remove(store.book(book.id)!)
        let stale = PluginNovelShelfItem(id: item.id, title: item.title, chapterID: "mc1", chapterIndex: 0, readAtMs: future - 60_000)
        XCTAssertEqual(store.mergeCloudShelf(pluginID: pluginID, items: [stale]), 0)
        XCTAssertNil(store.webBook(source: "plugin:\(pluginID)", url: item.id))
        store.reloadFromDefaults()
    }
}

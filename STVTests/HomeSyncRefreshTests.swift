import XCTest
@testable import STV

/// 同步恢复后首页状态的回归测试：备份内容没有实际变化时首页原样保留，真改动了才换缓存并重新加载。
@MainActor
final class HomeSyncRefreshTests: XCTestCase {
    private static let configKey = "stv.synctest.homeRefresh"
    private static let pluginDir = "sync-refresh-test-plugin"

    private var savedConfig: String?
    private var savedPluginIndex: Data?

    /// 用站点分类做缓存键：测试只关心 `BoardCache` 的实例身份，不会真的发起网络请求。
    private var board: BoardSpec {
        BoardSpec(kind: .site(.hongguo, SiteCategory(id: "sync-refresh", title: "同步刷新", path: "sync-refresh")))
    }

    override func setUp() async throws {
        savedConfig = UserDefaults.standard.string(forKey: Self.configKey)
        savedPluginIndex = try? Data(contentsOf: pluginIndexURL)
        try? FileManager.default.removeItem(at: pluginDirURL)
        // 测试专用复位：修订号归零，用例之间不会互相推进刷新信号。
        BoardCache.shared.resetForTests()
    }

    override func tearDown() async throws {
        if let savedConfig {
            UserDefaults.standard.set(savedConfig, forKey: Self.configKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.configKey)
        }
        try? FileManager.default.removeItem(at: pluginDirURL)
        if let savedPluginIndex { try? savedPluginIndex.write(to: pluginIndexURL, options: .atomic) }
        BoardCache.shared.resetForTests()
    }

    /// 恢复与本机完全一致的备份：首页必须继续用同一个 `BoardFeed`，已加载的内容和修订号都不能动。
    func testRestoreWithoutActualChangeKeepsBoardFeeds() async throws {
        UserDefaults.standard.set("same", forKey: Self.configKey)
        let data = try await AppBackup.createBackupData()
        let feed = loadedFeed()

        _ = try await AppBackup.restore(from: data)

        XCTAssertEqual(BoardCache.shared.revision, 0, "备份内容与本机一致时不得推进榜单缓存修订号")
        XCTAssertTrue(BoardCache.shared.feed(board) === feed, "备份内容与本机一致时首页必须继续用原来的榜单缓存")
        XCTAssertEqual(BoardCache.shared.feed(board).items.count, 1, "无实际变化不得清空首页已加载的榜单内容")
    }

    /// 恢复与本机不同的内容：首页必须换掉旧榜单缓存（视图里持有的是旧 `BoardFeed`），并推进修订号触发重载。
    func testRestoreWithActualChangeReloadsHomeBoards() async throws {
        UserDefaults.standard.set("cloud", forKey: Self.configKey)
        let data = try await AppBackup.createBackupData()
        UserDefaults.standard.set("local-newer", forKey: Self.configKey)
        let feed = loadedFeed()

        _ = try await AppBackup.restore(from: data)

        XCTAssertEqual(UserDefaults.standard.string(forKey: Self.configKey), "cloud", "恢复必须真的写回备份里的内容")
        XCTAssertEqual(BoardCache.shared.revision, 1, "恢复改动了本机数据时必须推进修订号，让首页重载")
        XCTAssertFalse(BoardCache.shared.feed(board) === feed, "有实际变化时首页不能继续显示旧榜单缓存")
        XCTAssertTrue(BoardCache.shared.feed(board).items.isEmpty, "新榜单缓存要回到待加载状态，而不是旧内容")
        XCTAssertNil(BoardCache.shared.feed(board).error, "新榜单缓存不能带着旧的失败状态")
    }

    /// 恢复后的新榜单缓存必须能重新加载内容：它处于待加载状态，可以重新填充。
    func testFreshBoardFeedAcceptsReloadAfterChange() async throws {
        UserDefaults.standard.set("cloud", forKey: Self.configKey)
        let data = try await AppBackup.createBackupData()
        UserDefaults.standard.set("local-newer", forKey: Self.configKey)
        _ = loadedFeed()

        _ = try await AppBackup.restore(from: data)

        let fresh = BoardCache.shared.feed(board)
        fresh.seed([HGSeries(seriesId: "sync-refresh-2", title: "刷新后内容", cover: "")])
        XCTAssertEqual(fresh.items.first?.title, "刷新后内容", "恢复后的新 feed 必须处于待加载状态，能接收重新加载的内容")
    }

    /// `DynamicSiteFeed` 在 `BoardCache.revision` 变化时调用 `refresh()`，走的就是这次 `Pager.reset`：
    /// 旧列表、错误与加载中标记都要清掉，并重新拉取第一页。
    func testPagerResetClearsStaleStateForSyncRefresh() async throws {
        let pager = Pager()
        pager.items = [HGSeries(seriesId: "sync-refresh-3", title: "旧列表", cover: "")]
        pager.error = URLError(.timedOut)
        pager.isLoading = true
        let fetched = expectation(description: "重新拉取第一页")

        pager.reset { _, _ in
            fetched.fulfill()
            return HGPage(items: [], hasMore: false, nextOffset: nil)
        }

        XCTAssertTrue(pager.items.isEmpty, "重置后不能继续显示旧列表")
        XCTAssertNil(pager.error, "重置后错误状态必须复位")
        await fulfillment(of: [fetched], timeout: 2)
        for _ in 0..<20 where pager.isLoading { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(pager.isLoading, "重置后加载中标记必须复位")
    }

    /// 同版本插件被整体替换（`index.json` 不变、脚本内容变了）也必须算作实际变化：首页要刷新。
    func testRestoreDetectsReplacedPluginScriptWithUnchangedIndex() async throws {
        try FileManager.default.createDirectory(at: pluginDirURL, withIntermediateDirectories: true)
        try Data(#"var entry = "v1""#.utf8).write(to: pluginScriptURL, options: .atomic)
        let data = try await AppBackup.createBackupData()
        try Data(#"var entry = "v2""#.utf8).write(to: pluginScriptURL, options: .atomic)
        let feed = loadedFeed()

        _ = try await AppBackup.restore(from: data)

        let restored = try String(contentsOf: pluginScriptURL, encoding: .utf8)
        XCTAssertEqual(restored, #"var entry = "v1""#, "恢复必须写回备份里的脚本内容")
        XCTAssertEqual(BoardCache.shared.revision, 1, "插件脚本内容变了必须让首页刷新")
        XCTAssertFalse(BoardCache.shared.feed(board) === feed, "插件内容有实际变化时首页不能继续用旧榜单缓存")
    }

    func testCloudWatchHistoryWithoutTimestampsPreservesCloudOrderAndLocalNewest() {
        let src = DramaSource.plugin("com.iduanju.hongguo")
        let localNewest = WatchProgress(
            series: HGSeries(source: src, seriesId: "900099", title: "刚看的最新短剧", cover: ""),
            episodeIndex: 2,
            episodeNumber: 3,
            seconds: 18,
            duration: 60,
            updatedAt: Date(timeIntervalSince1970: 1_765_000_500)
        )
        let total = 12
        var incoming: [String: WatchProgress] = [:]
        for idx in 0..<total {
            let sid = String(format: "8000%02d", idx)
            let s = HGSeries(source: src, seriesId: sid, title: "云端短剧#\(idx)", cover: "")
            let p = WatchProgress(
                series: s,
                episodeIndex: 0,
                episodeNumber: 1,
                seconds: 10,
                duration: 60,
                updatedAt: LibraryStore.cloudHistoryDate(rawUpdatedAtMs: 0, index: idx, total: total)
            )
            incoming[s.id] = p
        }
        let (merged, _) = LibraryStore.mergeWatchHistory(
            localItems: [localNewest.series.id: localNewest],
            localMeta: WatchHistoryMeta(),
            incomingItems: incoming,
            incomingMeta: WatchHistoryMeta(),
            preferIncomingSyntheticOrder: true
        )
        let ordered = merged.values.sorted { $0.updatedAt > $1.updatedAt }.map { $0.series.seriesId }
        XCTAssertEqual(ordered.first, "900099", "本机刚看的记录必须排在最前")
        let expectedCloud = (0..<total).map { String(format: "8000%02d", $0) }
        XCTAssertEqual(Array(ordered.dropFirst()), expectedCloud, "无时间戳云端历史不得发生顺序反转")
    }

    func testManualCloudSyncRestoresClearedHistoryAndSurvivesWebDavMerge() {
        let src = DramaSource.plugin("com.iduanju.hongguo")
        let clearTs: Int64 = 1_765_001_000_000
        let s1 = HGSeries(source: src, seriesId: "71001", title: "剧甲", cover: "https://img.example.com/1.jpg")
        let s2 = HGSeries(source: src, seriesId: "71002", title: "剧乙", cover: "https://img.example.com/2.jpg")
        let clearedMeta = WatchHistoryMeta(
            deleted: [
                LibraryStore.portableSid(for: s1): clearTs,
                LibraryStore.portableSid(for: s2): clearTs,
            ],
            clearedAt: clearTs
        )
        let incoming: [String: WatchProgress] = [
            s1.id: WatchProgress(series: s1, episodeIndex: 35, episodeNumber: 36, seconds: 18, duration: 60, updatedAt: Date(timeIntervalSince1970: 1_765_000_800)),
            s2.id: WatchProgress(series: s2, episodeIndex: 46, episodeNumber: 47, seconds: 25, duration: 60, updatedAt: Date(timeIntervalSince1970: 1_765_000_500)),
        ]

        // Passive sync keeps local clear tombstone
        let (passive, _) = LibraryStore.mergeWatchHistory(
            localItems: [:],
            localMeta: clearedMeta,
            incomingItems: incoming,
            incomingMeta: WatchHistoryMeta(),
            preferIncomingSyntheticOrder: true,
            restoreCleared: false
        )
        XCTAssertTrue(passive.isEmpty)

        // Manual sync restores cleared cloud items with exact episode numbers & order
        let (restored, restoredMeta) = LibraryStore.mergeWatchHistory(
            localItems: [:],
            localMeta: clearedMeta,
            incomingItems: incoming,
            incomingMeta: WatchHistoryMeta(),
            preferIncomingSyntheticOrder: true,
            restoreCleared: true
        )
        let ordered = restored.values.sorted { $0.updatedAt > $1.updatedAt }
        XCTAssertEqual(ordered.map { $0.series.seriesId }, ["71001", "71002"])
        XCTAssertEqual(ordered.map { $0.episodeNumber }, [36, 47])

        // Subsequent WebDAV merge with old clearTs must NOT wipe restored records
        let (afterWebDav, _) = LibraryStore.mergeWatchHistory(
            localItems: restored,
            localMeta: restoredMeta,
            incomingItems: [:],
            incomingMeta: WatchHistoryMeta(clearedAt: clearTs)
        )
        XCTAssertEqual(afterWebDav.count, 2)
        XCTAssertEqual(afterWebDav[s1.id]?.episodeNumber, 36)
        XCTAssertEqual(afterWebDav[s2.id]?.episodeNumber, 47)
    }

    private var pluginIndexURL: URL {
        PluginPaths.root.appendingPathComponent("index.json")
    }

    private var pluginDirURL: URL {
        PluginPaths.root.appendingPathComponent(Self.pluginDir, isDirectory: true)
    }

    private var pluginScriptURL: URL {
        pluginDirURL.appendingPathComponent("entry.js")
    }

    private func loadedFeed() -> BoardFeed {
        let feed = BoardCache.shared.feed(board)
        feed.seed([HGSeries(seriesId: "sync-refresh-1", title: "已加载", cover: "")])
        return feed
    }
}

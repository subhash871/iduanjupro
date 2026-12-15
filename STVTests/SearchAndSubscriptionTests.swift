import XCTest
@testable import STV

final class SearchAndSubscriptionTests: XCTestCase {

    // MARK: helpers

    private func series(_ id: String, _ title: String, source: DramaSource = .hongguo,
                        episodes: Int = 0, onlineTime: Int = 0) -> HGSeries {
        HGSeries(source: source, seriesId: id, title: title, cover: "", episodeCount: episodes, onlineTime: onlineTime)
    }

    private func detail(_ item: HGSeries, count: Int, lastID: String? = nil, label: String = "") -> HGSeriesDetail {
        let episodes = (0..<count).map { index in
            let number = index + 1
            let id = number == count ? lastID : nil
            return HGEpisode(ep: number, vid: id ?? "v\(number)", duration: 60, title: "第\(number)集")
        }
        return HGSeriesDetail(source: item.source, seriesId: item.seriesId, title: item.title,
                              author: nil, actors: [], onlineTime: item.onlineTime, totalEps: item.episodeCount,
                              episodes: episodes, episodeLabel: label)
    }

    // MARK: search

    func testTraditionalTitlesHaveTheSameSimplifiedCanonicalKey() {
        for (traditional, simplified) in [
            ("霸道總裁愛上我", "霸道总裁爱上我"),
            ("戰神歸來", "战神归来"),
            ("絕世醫聖", "绝世医圣")
        ] {
            XCTAssertEqual(TraditionalChineseNormalizer.toSimplified(traditional), simplified)
            XCTAssertEqual(SmartSearchRanker.canonicalKey(traditional), SmartSearchRanker.canonicalKey(simplified), traditional)
        }
    }

    func testTitleSimilarityDistinguishesATypoFromAnUnrelatedTitle() {
        let title = "穿越千年只为再次遇见你"
        let typo = "穿越千年只为再次遇见妳"
        XCTAssertEqual(SmartSearchRanker.editDistance(title, title), 0)
        XCTAssertEqual(SmartSearchRanker.editDistance(title, typo), 1)
        XCTAssertGreaterThan(SmartSearchRanker.trigramSimilarity(title, typo),
                             SmartSearchRanker.trigramSimilarity(title, "战神归来"))
    }

    func testExactTitleOutranksPartialAndFuzzyMatches() throws {
        let query = "战神归来"
        let exact = series("exact", query)
        let partial = series("partial", "战神归来之巅峰对决")
        let fuzzy = series("fuzzy", "战魂归来")
        let groups = SmartSearchRanker.groupAndRank([partial, fuzzy, exact], query: query)
        XCTAssertEqual(groups.count, 3)
        let first = try XCTUnwrap(groups.first)
        XCTAssertEqual(first.primary, exact)
        let nearMatch = try XCTUnwrap(groups.first { $0.primary == fuzzy })
        XCTAssertTrue(nearMatch.matchHighlights.contains("模糊匹配"))
        for group in groups.dropFirst() {
            XCTAssertGreaterThan(first.relevanceScore, group.relevanceScore)
        }
    }

    func testDistinctSourcesAddResonanceAndDuplicateResultsAreIgnored() throws {
        let a = series("one", "霸道总裁爱上我")
        let b = series("two", "霸道總裁愛上我", source: .huangguo)
        let single = try XCTUnwrap(SmartSearchRanker.groupAndRank([a], query: a.title).first)
        let groups = SmartSearchRanker.groupAndRank([a, b, a], query: a.title)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.sourceCount, 2)
        XCTAssertEqual(Set(group.items), [a, b])
        XCTAssertFalse(single.matchHighlights.contains("多源共振"))
        XCTAssertTrue(group.matchHighlights.contains("多源共振"))
        XCTAssertGreaterThan(group.relevanceScore, single.relevanceScore)
    }

    @MainActor func testFullSourceSearchRanksEveryDistinctProvider() async throws {
        let sources = (0..<32).map { DramaSource.cms("offline-\($0)") }
        let session = StreamingSearchSession(registry: SourceHealthRegistry()) { source, query, _, _ in
            let item = HGSeries(source: source, seriesId: "same", title: query, cover: "")
            return HGPage(items: [item, item], hasMore: false)
        }
        defer { session.clear() }
        session.start(query: "全源搜索", sources: sources + [sources[0]], scopeKey: UUID().uuidString,
                      forceRefresh: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while session.isSearching && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(session.isSearching)
        XCTAssertEqual(session.completedCount, sources.count)
        XCTAssertEqual(session.sourceStatuses.map(\.source), sources)
        XCTAssertEqual(session.groups.count, 1)
        let group = try XCTUnwrap(session.groups.first)
        XCTAssertEqual(group.sourceCount, sources.count)
        XCTAssertEqual(group.items.count, sources.count)
        XCTAssertTrue(group.matchHighlights.contains("多源共振"))
        XCTAssertEqual(Set(session.flatItems.map(\.source)), Set(sources))
    }

    @MainActor func testStopSearchingKeepsPublishedResultsAndCancelsPendingSources() async throws {
        let fast = DramaSource.cms("offline-fast")
        let slow = DramaSource.cms("offline-slow")
        let session = StreamingSearchSession(registry: SourceHealthRegistry()) { source, query, _, _ in
            if source == slow { try await Task.sleep(for: .seconds(30)) }
            let item = HGSeries(source: source, seriesId: "one", title: query, cover: "")
            return HGPage(items: [item], hasMore: true)
        }
        defer { session.clear() }
        session.start(query: "停止搜索", sources: [fast, slow], scopeKey: UUID().uuidString,
                      perSourceTimeout: 20, forceRefresh: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while session.groups.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(session.isSearching)
        let groups = session.groups
        let flat = session.flatItems
        let local = session.localHits
        let completed = session.sourceStatuses.first
        XCTAssertEqual(flat.map(\.source), [fast])
        session.loadMore() // Queue a page while the slow source is still pending.
        session.stopSearching()
        await Task.yield()
        XCTAssertFalse(session.isSearching)
        XCTAssertFalse(session.isLoadingMore)
        XCTAssertEqual(session.groups, groups)
        XCTAssertEqual(session.flatItems, flat)
        XCTAssertEqual(session.localHits, local)
        XCTAssertEqual(session.sourceStatuses.first, completed)
        XCTAssertEqual(session.sourceStatuses.count, 2)
        XCTAssertFalse(session.sourceStatuses.contains { $0.state == .pending })
        XCTAssertEqual(session.completedCount, 1)
    }

    func testSimilarSeasonTitlesStaySeparate() {
        let base = "我穿越千年只为再次遇见最初的你"
        let first = series("one", base + "第一季")
        let second = series("two", base + "第二季", source: .huangguo)
        let firstKey = SmartSearchRanker.canonicalKey(first.title)
        let secondKey = SmartSearchRanker.canonicalKey(second.title)
        XCTAssertNotEqual(firstKey, secondKey)
        XCTAssertGreaterThan(SmartSearchRanker.trigramSimilarity(firstKey, secondKey), 0.84)
        let groups = SmartSearchRanker.groupAndRank([first, second], query: base)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(Set(groups.map(\.primary)), [first, second])
    }

    func testFuzzyGroupingMergesOneTypoButKeepsUnrelatedSeries() throws {
        let title = "穿越千年只为再次遇见你"
        let original = series("a", title)
        let typo = series("b", "穿越千年只为再次遇见妳", source: .huangguo)
        let unrelated = series("c", "战神归来")
        XCTAssertNotEqual(SmartSearchRanker.canonicalKey(title), SmartSearchRanker.canonicalKey(typo.title))
        let groups = SmartSearchRanker.groupAndRank([original, unrelated, typo], query: title)
        XCTAssertEqual(groups.count, 2)
        let merged = try XCTUnwrap(groups.first { $0.items.contains(original) })
        XCTAssertEqual(Set(merged.items), [original, typo])
        XCTAssertTrue(groups.contains { $0.items == [unrelated] })
    }

    func testSortModesChooseDifferentLeaders() {
        let query = "归来"
        let exact = series("exact", query, episodes: 10, onlineTime: 100)
        let popular = series("a", "战神归来", episodes: 20, onlineTime: 200)
        let mirror = series("b", popular.title, source: .huangguo, episodes: 20, onlineTime: 200)
        let longest = series("long", "归来仍是少年", episodes: 90, onlineTime: 300)
        let newest = series("new", "千金归来复仇记", episodes: 30, onlineTime: 400)
        let items = [longest, newest, popular, mirror, exact]
        func titles(_ sort: SearchSortMode) -> [String] {
            SmartSearchRanker.groupAndRank(items, query: query, sort: sort).map(\.primary.title)
        }
        XCTAssertEqual(titles(.relevance).first, exact.title)
        XCTAssertEqual(titles(.sources).first, popular.title)
        XCTAssertEqual(titles(.episodes), [longest.title, newest.title, popular.title, exact.title])
        XCTAssertEqual(titles(.newest), [newest.title, longest.title, popular.title, exact.title])
    }

    func testTypeFilterAppliesBeforeGroupingSources() {
        let title = "战神归来"
        let short = series("a", title)
        let video = series("b", title, source: .telegram)
        let cms = series("c", title, source: .cms("test"))
        func matches(_ filter: SearchTypeFilter) -> Set<HGSeries> {
            let groups = SmartSearchRanker.groupAndRank([video, cms, short], query: title, typeFilter: filter)
            return Set(groups.flatMap(\.items))
        }
        XCTAssertEqual(matches(.all), [short, video, cms])
        XCTAssertEqual(matches(.shortDrama), [short])
        XCTAssertEqual(matches(.longVideo), [video, cms])
        XCTAssertEqual(matches(.cms), [cms])
    }

    func testPinAndHealthBreakTiesBetweenEquivalentSources() {
        let a = series("a", "战神归来")
        let b = series("b", a.title, source: .huangguo)
        let baseline = SmartSearchRanker.relevanceScore(item: b, query: a.title, pinned: [], healthScore: 0)
        let pinned = SmartSearchRanker.groupAndRank([a, b], query: a.title, pinnedSourceRawValues: [b.source.rawValue])
        let healthy = SmartSearchRanker.groupAndRank([b, a], query: a.title, healthScores: [b.source.rawValue: 90])
        XCTAssertEqual(pinned.first?.primary, b)
        XCTAssertEqual(healthy.first?.primary, b)
        let boosted = SmartSearchRanker.relevanceScore(item: b, query: a.title, pinned: [], healthScore: 90)
        XCTAssertGreaterThan(boosted.score, baseline.score)
    }

    func testSearchCacheRoundTripExpiryAndClear() async throws {
        let cache = SearchResultCache()
        let item = series("cached", "战神归来")
        let status = SourceSearchStatus(source: item.source, state: .success(count: 1, latencyMs: 20))
        // Keep the two timestamps far from the expiry boundary without sleeping.
        let fresh = SearchResultCache.CachedEntry(items: [item], statuses: [status], hasMore: true, savedAt: .distantFuture)
        let stale = SearchResultCache.CachedEntry(items: [item], statuses: [status], hasMore: false, savedAt: .distantPast)
        await cache.put(key: "fresh", entry: fresh)
        await cache.put(key: "stale", entry: stale)
        let hit = await cache.get(key: "fresh")
        let restored = try XCTUnwrap(hit)
        XCTAssertEqual(restored.items, [item])
        XCTAssertEqual(restored.statuses, [status])
        XCTAssertTrue(restored.hasMore)
        XCTAssertEqual(restored.savedAt, fresh.savedAt)
        let expired = await cache.get(key: "stale")
        XCTAssertNil(expired)
        await cache.clear()
        let cleared = await cache.get(key: "fresh")
        XCTAssertNil(cleared)
    }

    // MARK: drama updates

    func testNewEpisodesUsePlayableCountEvenWhenFinalTotalIsAdvertised() {
        let item = series("new", "战神归来", episodes: 80)
        let previous = TrackedDrama(series: item, knownEpisodeCount: 40, latestEpisodeID: "v40")
        let diff = DramaUpdateDiff.detect(previous: previous, detail: detail(item, count: 45))
        XCTAssertTrue(diff.hasUpdate)
        XCTAssertEqual(diff.newCount, 45)
        XCTAssertEqual(diff.latestID, "v45")
        XCTAssertEqual(diff.latestTitle, "第45集")
        XCTAssertFalse(diff.isCompleted)
    }

    func testRollingEpisodeIDTriggersUpdateAtSameCount() {
        let item = series("rolling", "绝世医圣", episodes: 40)
        let previous = TrackedDrama(series: item, knownEpisodeCount: 40, latestEpisodeID: "v40")
        let diff = DramaUpdateDiff.detect(previous: previous, detail: detail(item, count: 40, lastID: "v41"))
        XCTAssertTrue(diff.hasUpdate)
        XCTAssertEqual(diff.newCount, 40)
        XCTAssertEqual(diff.latestID, "v41")
    }

    func testUnchangedEpisodesAndInitialIDDiscoveryDoNotTriggerUpdates() {
        let item = series("same", "绝世医圣", episodes: 40)
        let current = detail(item, count: 40, label: "未完结")
        for id in ["v40", ""] {
            let previous = TrackedDrama(series: item, knownEpisodeCount: 40, latestEpisodeID: id)
            let diff = DramaUpdateDiff.detect(previous: previous, detail: current)
            XCTAssertFalse(diff.hasUpdate, id)
            XCTAssertFalse(diff.isCompleted, id)
            XCTAssertEqual(diff.newCount, 40)
        }
    }

    func testCompletionLabelsDoNotInventNewEpisodes() {
        let item = series("complete", "霸道总裁爱上我", episodes: 80)
        let previous = TrackedDrama(series: item, knownEpisodeCount: 80, latestEpisodeID: "v80")
        for label in ["已完结", "全80集"] {
            let diff = DramaUpdateDiff.detect(previous: previous, detail: detail(item, count: 80, label: label))
            XCTAssertTrue(diff.isCompleted, label)
            XCTAssertFalse(diff.hasUpdate, label)
        }
    }

    // MARK: tracking

    @MainActor func testTrackingLifecycleAndFavoriteSync() async throws {
        let suite = "SearchAndSubscriptionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = RealtimeSubscriptionEngine(defaults: defaults)
        let item = series("tracked", "战神归来", episodes: 80)
        let favorite = series("favorite", "绝世医圣", episodes: 20)

        engine.track(item, knownEpisodes: 40, latestTitle: "第40集")
        engine.track(item)
        XCTAssertTrue(engine.isTracking(item))
        XCTAssertEqual(engine.trackedDramas.count, 1)
        XCTAssertEqual(engine.tracked(for: item.id)?.knownEpisodeCount, 40)
        XCTAssertEqual(engine.tracked(for: item.id)?.latestEpisodeTitle, "第40集")
        engine.setCadence(item.id, cadence: .paused)
        XCTAssertEqual(engine.tracked(for: item.id)?.cadence, .paused)
        XCTAssertEqual(RealtimeSubscriptionEngine(defaults: defaults).tracked(for: item.id)?.cadence, .paused)

        engine.autoTrackFavorites = false
        engine.syncWithFavorites([favorite])
        XCTAssertFalse(engine.isTracking(favorite))
        engine.autoTrackFavorites = true
        engine.syncWithFavorites([item, favorite, favorite])
        XCTAssertEqual(engine.trackedDramas.count, 2)
        XCTAssertEqual(engine.tracked(for: favorite.id)?.knownEpisodeCount, 20)
        XCTAssertEqual(engine.tracked(for: item.id)?.cadence, .paused)

        engine.untrack(item.id)
        XCTAssertFalse(engine.isTracking(item))
        XCTAssertTrue(engine.isTracking(favorite))
        XCTAssertFalse(engine.toggleTracking(favorite))
        XCTAssertTrue(engine.toggleTracking(item))
        XCTAssertEqual(RealtimeSubscriptionEngine(defaults: defaults).trackedDramas.map(\.id), [item.id])
    }

    @MainActor func testMarkReadOnlyClearsMatchingDramaAndPersistsFeed() async throws {
        let suite = "SearchAndSubscriptionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Seed the persisted state so no provider refresh or background task is needed.
        let a = series("same", "战神归来", episodes: 45)
        let b = series("same", "战神归来", source: .huangguo, episodes: 42)
        let dramas = [a, b].map {
            TrackedDrama(series: $0, knownEpisodeCount: $0.episodeCount, unreadNewEpisodes: $0.episodeCount - 40)
        }
        let events = [a, b].map {
            DramaUpdateEvent(id: UUID(), series: $0, previousCount: 40, newCount: $0.episodeCount,
                             latestEpisodeTitle: "第\($0.episodeCount)集", detectedAt: Date(timeIntervalSince1970: 100), isRead: false)
        }
        defaults.set(try JSONEncoder().encode(dramas), forKey: "stv.realtime.trackedDramas.v1")
        defaults.set(try JSONEncoder().encode(events), forKey: "stv.realtime.updateFeed.v1")
        let engine = RealtimeSubscriptionEngine(defaults: defaults)
        XCTAssertEqual(engine.totalUnreadCount, 7)
        engine.markRead(a.id)
        XCTAssertEqual(engine.tracked(for: a.id)?.unreadNewEpisodes, 0)
        XCTAssertEqual(engine.tracked(for: b.id)?.unreadNewEpisodes, 2)
        XCTAssertEqual(engine.totalUnreadCount, 2)
        let restored = RealtimeSubscriptionEngine(defaults: defaults)
        XCTAssertEqual(restored.totalUnreadCount, 2)
        XCTAssertEqual(restored.updateFeed.map(\.isRead), [true, false])
        restored.markAllRead()
        XCTAssertEqual(restored.totalUnreadCount, 0)
        XCTAssertEqual(restored.updateFeed.map(\.isRead), [true, true])
    }

    // MARK: persisted plugin subscriptions

    func testLegacySubscriptionDecodesWithoutRefreshMetadata() throws {
        let json = """
        {
            "url": "https://example.invalid/list.json", "name": "旧订阅", "fetchedAt": 123,
            "plugins": [{"id": "com.test.catalog", "name": "剧集", "manifest": "catalog.json", "version": "1.0.0"}],
            "cms": [{"name": "片库", "api": "https://example.invalid/api"}]
        }
        """
        let sub = try JSONDecoder().decode(PluginSubscription.self, from: Data(json.utf8))
        XCTAssertEqual(sub.url, "https://example.invalid/list.json")
        XCTAssertEqual(sub.name, "旧订阅")
        XCTAssertEqual(sub.fetchedAt, Date(timeIntervalSinceReferenceDate: 123))
        XCTAssertEqual(sub.plugins.first?.id, "com.test.catalog")
        XCTAssertEqual(sub.plugins.first?.version, "1.0.0")
        XCTAssertEqual(sub.cms.first?.api, "https://example.invalid/api")
        XCTAssertNil(sub.etag)
        XCTAssertNil(sub.lastModified)
        XCTAssertNil(sub.contentSHA256)
        XCTAssertNil(sub.lastLatencyMs)
        XCTAssertNil(sub.lastDiffSummary)
        XCTAssertNil(sub.refreshIntervalMinutes)
    }

    func testSubscriptionDecodesAndPreservesRefreshMetadata() throws {
        let json = """
        {
            "url": "https://example.invalid/list.json", "name": "新订阅", "plugins": [], "cms": [],
            "etag": "rev-2", "lastModified": "Wed, 21 Oct 2015 07:28:00 GMT",
            "contentSHA256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
            "lastLatencyMs": 120, "lastDiffSummary": "新增 2 个插件", "refreshIntervalMinutes": 60
        }
        """
        let decoder = JSONDecoder()
        let sub = try decoder.decode(PluginSubscription.self, from: Data(json.utf8))
        XCTAssertEqual(sub.etag, "rev-2")
        XCTAssertEqual(sub.lastModified, "Wed, 21 Oct 2015 07:28:00 GMT")
        XCTAssertEqual(sub.contentSHA256, String(repeating: "0123456789abcdef", count: 4))
        XCTAssertEqual(sub.lastLatencyMs, 120)
        XCTAssertEqual(sub.lastDiffSummary, "新增 2 个插件")
        XCTAssertEqual(sub.refreshIntervalMinutes, 60)
        XCTAssertEqual(try decoder.decode(PluginSubscription.self, from: JSONEncoder().encode(sub)), sub)
    }
}

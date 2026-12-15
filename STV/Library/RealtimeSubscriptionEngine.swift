import BackgroundTasks
import Combine
import Foundation
import UserNotifications

struct SubscriptionChangeEvent: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let subscriptionName: String
    let url: String
    let addedPlugins: [String]
    let updatedPlugins: [String]
    let removedPlugins: [String]
    let unchanged304: Bool
    let occurredAt: Date

    var summaryText: String {
        if unchanged304 { return "无变更 (304)" }
        var parts: [String] = []
        if !addedPlugins.isEmpty { parts.append("+\(addedPlugins.count) 新增") }
        if !updatedPlugins.isEmpty { parts.append("↑\(updatedPlugins.count) 升级") }
        if !removedPlugins.isEmpty { parts.append("-\(removedPlugins.count) 移除") }
        return parts.isEmpty ? "无变更" : parts.joined(separator: " · ")
    }
}

enum TrackingCadence: String, Codable, CaseIterable, Identifiable, Sendable {
    case realtime, standard, relaxed, paused

    var id: String { rawValue }
    var label: String {
        switch self {
        case .realtime: "高频 · 15分"
        case .standard: "标准 · 1小时"
        case .relaxed: "省电 · 6小时"
        case .paused: "暂停追更"
        }
    }
    var intervalSeconds: TimeInterval {
        switch self {
        case .realtime: 900
        case .standard: 3600
        case .relaxed: 21600
        case .paused: 0
        }
    }
}

struct TrackedDrama: Codable, Hashable, Identifiable, Sendable {
    var series: HGSeries
    var knownEpisodeCount: Int = 0
    var latestEpisodeTitle: String = ""
    var latestEpisodeID: String = ""
    var unreadNewEpisodes: Int = 0
    var isCompleted: Bool = false
    var cadence: TrackingCadence = .standard
    var autoPrefetchNewEpisodes: Bool = true
    var lastCheckedAt: Date?
    var lastUpdatedAt: Date?
    var lastError: String?
    var id: String { series.id }
}

struct DramaUpdateEvent: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let series: HGSeries
    let previousCount: Int
    let newCount: Int
    let latestEpisodeTitle: String
    let detectedAt: Date
    var isRead: Bool
    var deltaCount: Int { max(0, newCount - previousCount) }
}

enum DramaUpdateDiff {
    static func detect(previous: TrackedDrama, detail: HGSeriesDetail) -> (
        hasUpdate: Bool, newCount: Int, latestTitle: String, latestID: String, isCompleted: Bool
    ) {
        let last = detail.episodes.last
        // Some providers advertise the final season length before all episodes are playable.
        let count = detail.episodes.count
        let latestID = last?.id ?? ""
        let title = last?.title ?? ""
        let rolled = count == previous.knownEpisodeCount && !previous.latestEpisodeID.isEmpty
            && !latestID.isEmpty && latestID != previous.latestEpisodeID
        let labels = [detail.episodeLabel, detail.title, title, detail.desc] + detail.tags
        let completed = labels.contains {
            $0.range(of: "(?<!未)完结|全\\s*\\d+\\s*集", options: .regularExpression) != nil
        }
        return (count > previous.knownEpisodeCount || rolled, count, title, latestID, completed)
    }
}

@MainActor
final class RealtimeSubscriptionEngine: ObservableObject {
    static let shared = RealtimeSubscriptionEngine()
    nonisolated static let bgTaskIdentifier = "com.local.STV.refresh.subscriptions"

    private enum Key {
        static let dramas = "stv.realtime.trackedDramas.v1"
        static let feed = "stv.realtime.updateFeed.v1"
        static let excludedFavorites = "stv.realtime.excludedFavoriteIDs.v1"
        static let checked = "stv.realtime.lastFullCheckAt"
        static let notifications = "stv.realtime.notificationsEnabled"
        static let favorites = "stv.realtime.autoTrackFavorites"
        static let prefetch = "stv.realtime.autoPrefetchOnUpdate"
        static let poll = "stv.realtime.foregroundPollMinutes"
    }

    @Published private(set) var trackedDramas: [TrackedDrama] = []
    @Published private(set) var updateFeed: [DramaUpdateEvent] = []
    @Published private(set) var isCheckingUpdates: Bool = false
    @Published private(set) var lastFullCheckAt: Date?
    @Published private(set) var pendingNotificationRoute: Route?
    @Published var notificationsEnabled: Bool = false {
        didSet { defaults.set(notificationsEnabled, forKey: Key.notifications) }
    }
    @Published var autoTrackFavorites: Bool = true {
        didSet { defaults.set(autoTrackFavorites, forKey: Key.favorites) }
    }
    @Published var autoPrefetchOnUpdate: Bool = true {
        didSet { defaults.set(autoPrefetchOnUpdate, forKey: Key.prefetch) }
    }
    @Published var foregroundPollMinutes: Int = 15 {
        didSet {
            if foregroundPollMinutes < 1 { foregroundPollMinutes = 15 }
            defaults.set(foregroundPollMinutes, forKey: Key.poll)
            if foregroundTask != nil { stopForegroundTimer(); startForegroundTimer() }
        }
    }

    var totalUnreadCount: Int { trackedDramas.reduce(0) { $0 + $1.unreadNewEpisodes } }

    /// Hidden-source-aware views used by UI, badges, and background notifications.
    var visibleTrackedDramas: [TrackedDrama] {
        trackedDramas.filter { SourceGate.shared.isVisible($0.series) }
    }

    var visibleUpdateFeed: [DramaUpdateEvent] {
        updateFeed.filter { SourceGate.shared.isVisible($0.series) }
    }

    var visibleTotalUnreadCount: Int {
        visibleTrackedDramas.reduce(0) { $0 + $1.unreadNewEpisodes }
    }

    private let defaults: UserDefaults
    private var excludedFavoriteIDs: Set<String> = []
    private var foregroundTask: Task<Void, Never>?
    private static var registered = false
    private static let feedLimit = 100

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: Key.dramas),
           let dramas = try? decoder.decode([TrackedDrama].self, from: data) {
            trackedDramas = dramas
        }
        if let data = defaults.data(forKey: Key.feed),
           let feed = try? decoder.decode([DramaUpdateEvent].self, from: data) {
            updateFeed = Array(feed.prefix(Self.feedLimit))
        }
        if let excluded = defaults.stringArray(forKey: Key.excludedFavorites) {
            excludedFavoriteIDs = Set(excluded)
        }
        lastFullCheckAt = defaults.object(forKey: Key.checked) as? Date
        notificationsEnabled = defaults.bool(forKey: Key.notifications)
        autoTrackFavorites = defaults.object(forKey: Key.favorites) as? Bool ?? true
        autoPrefetchOnUpdate = defaults.object(forKey: Key.prefetch) as? Bool ?? true
        let interval = defaults.integer(forKey: Key.poll)
        foregroundPollMinutes = interval > 0 ? interval : 15
    }

    private func saveDramas() {
        if let data = try? JSONEncoder().encode(trackedDramas) { defaults.set(data, forKey: Key.dramas) }
    }

    private func saveFeed() {
        if let data = try? JSONEncoder().encode(updateFeed) { defaults.set(data, forKey: Key.feed) }
    }

    private func saveExcludedFavorites() {
        defaults.set(Array(excludedFavoriteIDs).sorted(), forKey: Key.excludedFavorites)
    }

    func isTracking(_ series: HGSeries) -> Bool { tracked(for: series.id) != nil }

    func tracked(for seriesID: String) -> TrackedDrama? {
        trackedDramas.first { $0.id == seriesID }
    }

    func track(_ series: HGSeries, knownEpisodes: Int? = nil, latestTitle: String? = nil, latestID: String? = nil) {
        if excludedFavoriteIDs.remove(series.id) != nil { saveExcludedFavorites() }
        guard !isTracking(series) else { return }
        trackedDramas.append(TrackedDrama(series: series, knownEpisodeCount: max(0, knownEpisodes ?? series.episodeCount),
                                         latestEpisodeTitle: latestTitle ?? "", latestEpisodeID: latestID ?? ""))
        saveDramas()
    }

    func untrack(_ seriesID: String) {
        trackedDramas.removeAll { $0.id == seriesID }
        if excludedFavoriteIDs.insert(seriesID).inserted { saveExcludedFavorites() }
        saveDramas()
    }

    @discardableResult
    func toggleTracking(_ series: HGSeries, knownEpisodes: Int? = nil, latestTitle: String? = nil, latestID: String? = nil) -> Bool {
        if isTracking(series) { untrack(series.id); return false }
        track(series, knownEpisodes: knownEpisodes, latestTitle: latestTitle, latestID: latestID)
        return true
    }

    func setCadence(_ seriesID: String, cadence: TrackingCadence) {
        guard let index = trackedDramas.firstIndex(where: { $0.id == seriesID }) else { return }
        trackedDramas[index].cadence = cadence
        saveDramas()
    }

    func setAutoPrefetch(_ seriesID: String, enabled: Bool) {
        guard let index = trackedDramas.firstIndex(where: { $0.id == seriesID }) else { return }
        trackedDramas[index].autoPrefetchNewEpisodes = enabled
        saveDramas()
    }

    func markRead(_ seriesID: String) {
        if let index = trackedDramas.firstIndex(where: { $0.id == seriesID && $0.unreadNewEpisodes > 0 }) {
            trackedDramas[index].unreadNewEpisodes = 0
            saveDramas()
        }
        guard updateFeed.contains(where: { $0.series.id == seriesID && !$0.isRead }) else { return }
        for i in updateFeed.indices where updateFeed[i].series.id == seriesID { updateFeed[i].isRead = true }
        saveFeed()
    }

    func markAllRead() {
        for i in trackedDramas.indices { trackedDramas[i].unreadNewEpisodes = 0 }
        for i in updateFeed.indices { updateFeed[i].isRead = true }
        saveDramas()
        saveFeed()
    }

    func clearFeed() {
        updateFeed.removeAll()
        saveFeed()
    }

    func syncWithFavorites(_ favorites: [HGSeries], includeExcluded: Bool = false) {
        guard autoTrackFavorites || includeExcluded else { return }
        if includeExcluded {
            var changed = false
            for fav in favorites where excludedFavoriteIDs.remove(fav.id) != nil { changed = true }
            if changed { saveExcludedFavorites() }
        }
        var ids = Set(trackedDramas.map(\.id))
        let additions = favorites.filter { fav in
            guard SourceGate.shared.isVisible(fav) else { return false }
            guard includeExcluded || !excludedFavoriteIDs.contains(fav.id) else { return false }
            return (fav.episodeCount > 1 || !fav.source.isLongVideo) && ids.insert(fav.id).inserted
        }
        guard !additions.isEmpty else { return }
        trackedDramas += additions.map { TrackedDrama(series: $0, knownEpisodeCount: max(0, $0.episodeCount)) }
        saveDramas()
    }

    /// Deep-link entrypoint called by `UNUserNotificationCenterDelegate` when the user taps an update alert.
    func handleNotificationResponse(userInfo: [AnyHashable: Any]) {
        guard let seriesID = userInfo["seriesID"] as? String, !seriesID.isEmpty,
              let drama = tracked(for: seriesID),
              SourceGate.shared.isVisible(drama.series) else { return }
        let rawIndex = (userInfo["resumeIndex"] as? Int) ?? max(0, drama.knownEpisodeCount - 1)
        let safeIndex = max(0, min(rawIndex, max(0, drama.knownEpisodeCount - 1)))
        markRead(seriesID)
        pendingNotificationRoute = .play(drama.series, safeIndex)
    }

    func consumePendingNotificationRoute() -> Route? {
        guard let route = pendingNotificationRoute else { return nil }
        pendingNotificationRoute = nil
        if case .play(let series, _) = route, !SourceGate.shared.isVisible(series) {
            return nil
        }
        return route
    }

    @discardableResult
    func checkNow(force: Bool = false) async -> Int {
        guard !isCheckingUpdates, !Task.isCancelled else { return 0 }
        if !force {
            let process = ProcessInfo.processInfo
            guard !process.isLowPowerModeEnabled,
                  process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return 0 }
        }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        // The store owns its own refresh clock and opt-out setting.
        await PluginStore.shared.autoRefreshSubscriptionsIfNeeded()
        let now = Date()
        let due = trackedDramas.filter { drama in
            guard drama.cadence != .paused, SourceGate.shared.isVisible(drama.series) else { return false }
            guard !force, let last = drama.lastCheckedAt else { return true }
            return now.timeIntervalSince(last) >= drama.cadence.intervalSeconds
        }

        let detected = await withTaskGroup(of: Int.self, returning: Int.self) { group in
            var total = 0
            for (index, drama) in due.enumerated() {
                if index >= 2, let count = await group.next() { total += count }
                if index > 0 { try? await Task.sleep(nanoseconds: 200_000_000) }
                guard !Task.isCancelled else { break }
                group.addTask { await self.check(drama) }
            }
            for await count in group { total += count }
            return total
        }
        if !due.isEmpty { saveDramas() }
        if !Task.isCancelled {
            lastFullCheckAt = Date()
            defaults.set(lastFullCheckAt, forKey: Key.checked)
        }
        return detected
    }

    private func check(_ previous: TrackedDrama) async -> Int {
        guard !Task.isCancelled, let current = tracked(for: previous.id), current.cadence != .paused else { return 0 }
        let detail: HGSeriesDetail
        do {
            // Catalog.detail repopulates the cache. Keep that fresh value for navigation.
            Catalog.invalidate(seriesID: previous.id)
            detail = try await Catalog.detail(previous.series)
        } catch {
            if !Task.isCancelled, let i = trackedDramas.firstIndex(where: { $0.id == previous.id && $0.cadence != .paused }) {
                trackedDramas[i].lastCheckedAt = Date()
                trackedDramas[i].lastError = error.localizedDescription
            }
            return 0
        }

        // Reads and preference changes made during the request must survive it.
        guard !Task.isCancelled, let i = trackedDramas.firstIndex(where: { $0.id == previous.id }),
              trackedDramas[i].cadence != .paused, trackedDramas[i].knownEpisodeCount == previous.knownEpisodeCount,
              trackedDramas[i].latestEpisodeID == previous.latestEpisodeID else { return 0 }
        var drama = trackedDramas[i]
        let diff = DramaUpdateDiff.detect(previous: previous, detail: detail)
        let now = Date()
        drama.lastCheckedAt = now
        drama.lastError = nil
        drama.isCompleted = diff.isCompleted
        // A temporarily truncated response must not make old episodes look new on recovery.
        if diff.newCount >= previous.knownEpisodeCount || (previous.latestEpisodeID.isEmpty && !diff.latestID.isEmpty) {
            drama.knownEpisodeCount = diff.newCount
            if !diff.latestTitle.isEmpty { drama.latestEpisodeTitle = diff.latestTitle }
            if !diff.latestID.isEmpty { drama.latestEpisodeID = diff.latestID }
        }
        guard diff.hasUpdate else { trackedDramas[i] = drama; return 0 }

        let event = DramaUpdateEvent(id: UUID(), series: drama.series, previousCount: previous.knownEpisodeCount,
                                     newCount: diff.newCount, latestEpisodeTitle: diff.latestTitle, detectedAt: now, isRead: false)
        drama.unreadNewEpisodes += max(1, event.deltaCount)
        drama.lastUpdatedAt = now
        trackedDramas[i] = drama
        updateFeed.insert(event, at: 0)
        if updateFeed.count > Self.feedLimit { updateFeed.removeLast(updateFeed.count - Self.feedLimit) }
        saveDramas()
        saveFeed()

        let resumeIndex = max(0, min(previous.knownEpisodeCount, max(0, diff.newCount - 1)))
        if autoPrefetchOnUpdate && drama.autoPrefetchNewEpisodes && SourceGate.shared.isVisible(drama.series) {
            DetailPrewarmEngine.shared.prewarm(series: drama.series, detail: detail, resumeIndex: resumeIndex)
        }
        if notificationsEnabled && SourceGate.shared.isVisible(drama.series) {
            let content = UNMutableNotificationContent()
            content.title = drama.series.title + " 有更新"
            content.body = diff.latestTitle.isEmpty ? "新增 \(max(1, event.deltaCount)) 集" : diff.latestTitle
            content.sound = .default
            content.userInfo = ["seriesID": drama.id, "episodeID": diff.latestID, "resumeIndex": resumeIndex]
            let request = UNNotificationRequest(identifier: event.id.uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
        return 1
    }

    func startForegroundTimer() {
        guard foregroundTask == nil else { return }
        foregroundTask = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled, let minutes = self?.foregroundPollMinutes {
                do { try await Task.sleep(for: .seconds(TimeInterval(minutes) * 60)) }
                catch { return }
                guard !Task.isCancelled else { return }
                await self?.checkNow()
            }
        }
    }

    func stopForegroundTimer() {
        foregroundTask?.cancel()
        foregroundTask = nil
    }

    /// Expiration can race the async worker. Only one path may complete a BGTask.
    private final class RefreshCompletion: @unchecked Sendable {
        private let lock = NSLock()
        private var task: BGTask?

        init(_ task: BGTask) { self.task = task }

        func finish(success: Bool) {
            let pending = lock.withLock {
                defer { task = nil }
                return task
            }
            pending?.setTaskCompleted(success: success)
        }
    }

    func registerBackgroundTask() {
        #if !targetEnvironment(simulator)
        guard !Self.registered, NSClassFromString("XCTestCase") == nil,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let ids = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String],
              ids.contains(Self.bgTaskIdentifier),
              let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String],
              modes.contains("fetch") else { return }
        Self.registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgTaskIdentifier, using: .main) { task in
            let completion = RefreshCompletion(task)
            let worker = Task { @MainActor in
                self.scheduleBackgroundRefresh()
                await self.checkNow()
                completion.finish(success: !Task.isCancelled)
            }
            task.expirationHandler = {
                worker.cancel()
                completion.finish(success: false)
            }
        }
        #endif
    }

    func scheduleBackgroundRefresh() {
        guard Self.registered else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(max(15, foregroundPollMinutes)) * 60)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { PluginLog.add("subscriptions", "后台刷新调度失败：\(error.localizedDescription)") }
    }

    @discardableResult
    func requestNotificationPermission() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationsEnabled = granted
        return granted
    }
}

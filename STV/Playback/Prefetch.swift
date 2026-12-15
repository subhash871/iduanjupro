import Foundation
import UIKit

/// Byte-budget pre-buffering for long-video (adult) sources.
/// AVPlayer's `preferredForwardBufferDuration` is time-based and capped by the system, so we pre-download
/// on our side instead: the loopback proxy (`LocalHLSProxy`) serves HLS segments / MP4 ranges from a disk
/// cache and a per-stream prefetcher fills that cache ahead of the playhead until the configured bytes.
enum BufferSettings {
    static let options = [0, 128, 256, 500, 1000]
    static let key = "stv.buffer.longVideoMB"
    /// Long-video sources default to 128 MB to keep radio / thermal draw moderate. 短剧 keep local next-episode warm-up.
    static var megabytes: Int {
        get { UserDefaults.standard.object(forKey: key) as? Int ?? 128 }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static func budget(for source: DramaSource) -> Int { source.isLongVideo ? megabytes * 1_048_576 : 0 }
    static let shortDramaOptions = [0, 16, 32, 64]
    static let shortDramaKey = "stv.buffer.shortDramaMB"
    static var shortDramaMegabytes: Int {
        get { UserDefaults.standard.object(forKey: shortDramaKey) as? Int ?? 32 }
        set { UserDefaults.standard.set(newValue, forKey: shortDramaKey) }
    }
    static func effectiveBudget(for source: DramaSource) -> Int {
        (source.isLongVideo ? megabytes : shortDramaMegabytes) * 1_048_576
    }
    static func label(_ mb: Int) -> String { mb == 0 ? "关" : "\(mb)MB" }
    /// Total on-disk cap across streams (LRU), and the free-space floor below which we stop and purge.
    static let cacheCap: Int64 = 2 * 1_073_741_824
    static let lowStorage: Int64 = 1_073_741_824
    static let concurrency = 4
    static var adaptiveConcurrency: Int { ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : concurrency }
    static let mp4Chunk = 2 * 1_048_576
}

/// One prefetchable unit: an HLS media segment, or a fixed-size byte chunk of an MP4.
struct PrefetchUnit: Hashable {
    let key: String
    let url: URL
    /// Byte range for MP4 chunks (inclusive); nil for whole HLS segments.
    let range: ClosedRange<Int>?
    let start: Double
    let duration: Double
}

enum HLSMedia {
    /// Media-playlist segments (absolute URLs) with start times; nil for a master playlist.
    static func parse(_ text: String, base: URL) -> [PrefetchUnit]? {
        var out: [PrefetchUnit] = [], pending: Double?, t = 0.0
        var byteRange: (len: Int, off: Int?)?, lastEnd: [String: Int] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.uppercased().hasPrefix("#EXTINF:") {
                let d = Double(line.dropFirst(8).split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                pending = d.isFinite ? d : 0
            } else if line.uppercased().hasPrefix("#EXT-X-BYTERANGE:") {
                let p = line.dropFirst(17).split(separator: "@")
                if let len = p.first.flatMap({ Int($0) }), len > 0 { byteRange = (len, p.count > 1 ? Int(p[1]) : nil) }
            } else if !line.isEmpty, !line.hasPrefix("#"), let d = pending,
                      let u = URL(string: line, relativeTo: base)?.absoluteURL {
                var range: ClosedRange<Int>?
                if let br = byteRange, case let off = br.off ?? lastEnd[u.absoluteString] ?? 0, off >= 0, br.len <= Int.max - off {
                    range = off...(off + br.len - 1); lastEnd[u.absoluteString] = off + br.len
                }
                out.append(PrefetchUnit(key: PrefetchStore.key(u.absoluteString + (range.map { "#\($0.lowerBound)-\($0.upperBound)" } ?? "")),
                                        url: u, range: range, start: t, duration: d))
                t += d; pending = nil; byteRange = nil
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// Pure scheduling: which units to fetch next so the bytes *ahead of the playhead* reach the budget.
enum PrefetchPlanner {
    static func startIndex(_ units: [PrefetchUnit], time: Double) -> Int {
        guard !units.isEmpty else { return 0 }
        if let i = units.lastIndex(where: { $0.start <= time + 0.001 }) { return i }
        return 0
    }

    /// - sizes: bytes of units already cached (by index). inFlight: indices being downloaded.
    /// - estimate: expected bytes for a unit not yet seen (average of known sizes, or a default).
    static func next(start: Int, count: Int, sizes: [Int: Int], inFlight: Set<Int>,
                     budget: Int, concurrency: Int, estimate: Int, skip: Set<Int> = []) -> [Int] {
        guard budget > 0, start < count else { return [] }
        var ahead = sizes.filter { $0.key >= start }.reduce(0) { $0 + $1.value }
        ahead += inFlight.filter { $0 >= start }.count * max(1, estimate)
        var slots = concurrency - inFlight.count
        var picks: [Int] = []
        var i = start
        while i < count, slots > 0, ahead < budget {
            if sizes[i] == nil, !inFlight.contains(i), !skip.contains(i) {
                picks.append(i); slots -= 1; ahead += max(1, estimate)
            }
            i += 1
        }
        return picks
    }

    /// Bytes cached at/after `start`, and the playback time reached by the contiguous cached run.
    static func status(_ units: [PrefetchUnit], start: Int, sizes: [Int: Int]) -> (bytes: Int, until: Double) {
        let bytes = sizes.filter { $0.key >= start }.reduce(0) { $0 + $1.value }
        var until = units.indices.contains(start) ? units[start].start : 0
        var i = start
        while units.indices.contains(i), sizes[i] != nil { until = units[i].start + units[i].duration; i += 1 }
        return (bytes, until)
    }
}

/// Disk cache: Caches/stv-prefetch/<token>/<key>. LRU by modification date across all streams.
final class PrefetchStore: @unchecked Sendable {
    static let shared = PrefetchStore()
    let root: URL
    private let fm = FileManager.default
    private let lock = NSLock()

    // Route IDs are single-use. Retain the most recent revocations across late writes.
    private var removedTokens: Set<String> = []
    private var removalOrder: [String] = []
    private var oldestRemoval = 0

    // Keep RAM hits independent of file I/O. The access index also lets trim honor
    // recent reads without touching the filesystem for each hit.
    private let ramCache = NSCache<NSString, NSData>()
    private let ramLock = NSLock()
    private var observers: [NSObjectProtocol] = []
    private var accesses: [String: [String: Date]] = [:]

    init(root: URL? = nil) {
        self.root = root ?? fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("stv-prefetch", isDirectory: true)
        try? fm.createDirectory(at: self.root, withIntermediateDirectories: true)
        let center = NotificationCenter.default
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.purgeMemoryCache()
            })
        }
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.updateMemoryLimit()
            })
        }
        updateMemoryLimit()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func updateMemoryLimit() {
        let process = ProcessInfo.processInfo
        let constrained = process.thermalState != .nominal || process.isLowPowerModeEnabled
        let limit = (constrained ? 8 : 24) * 1_048_576
        ramLock.withLock {
            if limit < ramCache.totalCostLimit { ramCache.removeAllObjects() }
            ramCache.totalCostLimit = limit
        }
    }

    private func purgeMemoryCache() {
        ramLock.withLock { ramCache.removeAllObjects(); accesses.removeAll() }
    }

    static func key(_ s: String) -> String {
        // FNV-1a 64 — stable, filename-safe.
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    private func file(_ token: String, _ key: String) -> URL { root.appendingPathComponent(token).appendingPathComponent(key) }

    private func hot(_ token: String, _ key: String) -> Data? {
        ramLock.withLock {
            guard let data = ramCache.object(forKey: "\(token)/\(key)" as NSString) else { return nil }
            accesses[token, default: [:]][key] = Date()
            return Data(referencing: data)
        }
    }

    private func remember(_ data: Data, token: String, key: String) {
        ramLock.withLock {
            let id = "\(token)/\(key)" as NSString
            accesses[token, default: [:]][key] = Date()
            if data.count <= ramCache.totalCostLimit {
                ramCache.setObject(data as NSData, forKey: id, cost: data.count)
            } else {
                ramCache.removeObject(forKey: id)
            }
        }
    }

    func get(_ token: String, _ key: String) -> Data? {
        if let hit = hot(token, key) { return hit }
        lock.lock(); defer { lock.unlock() }
        if let hit = hot(token, key) { return hit }
        let f = file(token, key)
        guard let d = try? Data(contentsOf: f) else { return nil }
        remember(d, token: token, key: key)
        return d
    }

    func put(_ token: String, _ key: String, _ data: Data) {
        lock.lock(); defer { lock.unlock() }
        guard !Task.isCancelled, !removedTokens.contains(token) else { return }
        let dir = root.appendingPathComponent(token)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? data.write(to: file(token, key), options: .atomic)) != nil else { return }
        remember(data, token: token, key: key)
    }

    func remove(_ token: String) {
        lock.lock(); defer { lock.unlock() }
        if removedTokens.insert(token).inserted {
            if removalOrder.count < 4096 {
                removalOrder.append(token)
            } else {
                removedTokens.remove(removalOrder[oldestRemoval])
                removalOrder[oldestRemoval] = token
                oldestRemoval = (oldestRemoval + 1) % removalOrder.count
            }
        }
        ramLock.withLock {
            if let entries = accesses.removeValue(forKey: token) {
                for key in entries.keys { ramCache.removeObject(forKey: "\(token)/\(key)" as NSString) }
            }
        }
        try? fm.removeItem(at: root.appendingPathComponent(token))
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        purgeMemoryCache()
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func files() -> [(url: URL, size: Int64, date: Date)] {
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]) else { return [] }
        var out: [(URL, Int64, Date)] = []
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            out.append((u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast))
        }
        return out
    }

    func totalBytes() -> Int64 { files().reduce(0) { $0 + $1.size } }

    /// Least-recently-used files go first until the total is under `cap`. Returns bytes removed.
    @discardableResult func trim(to cap: Int64) -> Int64 {
        // Scan and sort without blocking cache reads or atomic writes.
        let scanStart = Date()
        var all = files()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > cap else { return 0 }
        let recent = ramLock.withLock { accesses }
        for i in all.indices {
            let url = all[i].url
            if let touched = recent[url.deletingLastPathComponent().lastPathComponent]?[url.lastPathComponent] {
                all[i].date = touched
            }
        }
        all.sort { $0.date < $1.date }
        var removed: Int64 = 0
        for f in all where total > cap {
            let token = f.url.deletingLastPathComponent().lastPathComponent, key = f.url.lastPathComponent
            lock.withLock {
                // A concurrent put may have replaced the scanned entry.
                let touched = ramLock.withLock { accesses[token]?[key] }
                guard (touched ?? .distantPast) <= scanStart,
                      let attrs = try? fm.attributesOfItem(atPath: f.url.path),
                      let modified = attrs[.modificationDate] as? Date, modified <= scanStart,
                      (try? fm.removeItem(at: f.url)) != nil else { return }
                ramLock.withLock {
                    accesses[token]?[key] = nil
                    ramCache.removeObject(forKey: "\(token)/\(key)" as NSString)
                }
                total -= f.size; removed += f.size
            }
        }
        return removed
    }

    private var lastTrim = Date.distantPast
    /// `trim` walks the whole cache directory: once per finished segment was constant disk work while playing.
    func trimIfDue(to cap: Int64, every interval: TimeInterval = 20) {
        lock.lock()
        let due = Date().timeIntervalSince(lastTrim) > interval
        if due { lastTrim = Date() }
        lock.unlock()
        if due { trimLater(to: cap) }
    }

    nonisolated(unsafe) private static var freeSample: (at: Date, bytes: Int64)?
    nonisolated(unsafe) private static var sampling = false
    private static let freeLock = NSLock()
    private static let background = DispatchQueue(label: "stv.prefetch.disk", qos: .utility)
    /// `freeSpace()` with a 15 s memory. Callers may be on the main thread: the slow volume query runs behind them.
    static func recentFreeSpace() -> Int64 {
        freeLock.lock(); defer { freeLock.unlock() }
        let known = freeSample
        if !sampling, known.map({ Date().timeIntervalSince($0.at) >= 15 }) ?? true {
            sampling = true
            background.async {
                let now = freeSpace()
                freeLock.lock(); freeSample = (Date(), now); sampling = false; freeLock.unlock()
            }
        }
        return known?.bytes ?? .max
    }

    func trimLater(to cap: Int64) { Self.background.async { self.trim(to: cap) } }

    static func freeSpace() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? .max
    }
}

/// Per-stream prefetcher. Units are set when the proxy serves the media playlist (HLS) or learns the
/// MP4 length; `position` follows the playhead (seek → restart from the new unit).
final class Prefetcher: @unchecked Sendable {
    let token: String
    let budget: Int
    private let headers: [String: String]
    private let store: PrefetchStore
    private let fetch: @Sendable (PrefetchUnit, [String: String]) async throws -> Data
    /// Opens a whole-segment download that can be followed while it runs (nil: units are only served complete).
    private let open: (@Sendable (PrefetchUnit, [String: String]) -> SegmentFeed)?
    private var feeds: [String: SegmentFeed] = [:]
    private let lock = NSLock()
    private var units: [PrefetchUnit] = []
    private var index: [String: Int] = [:]
    private var sizes: [Int: Int] = [:]
    private struct Worker {
        let id: UUID
        let task: Task<Data, Error>
    }
    private var generation: UInt64 = 0
    private var inFlight: [Int: Worker] = [:]
    // Feed consumers and demand misses can outlive a speculative scheduler slot.
    private var writers: [UUID: Task<Data, Error>] = [:]
    private var start = 0
    private var stopped = false
    private var paused = false
    /// Units that failed twice are skipped (no hot retry loop on a dead CDN node).
    private var failures: [Int: Int] = [:]
    private var lowStorage = false
    private let prefetchQueue = DispatchQueue(label: "stv.prefetch.playhead", qos: .utility)
    private let statusLock = NSLock()
    private var snapshot = (bytes: 0, until: 0.0, total: 0, lowStorage: false)
    var fetchedBytes: Int { status().total }
    var cacheHits = 0

    init(token: String, budget: Int, headers: [String: String], store: PrefetchStore = .shared,
         open: (@Sendable (PrefetchUnit, [String: String]) -> SegmentFeed)? = nil,
         fetch: @escaping @Sendable (PrefetchUnit, [String: String]) async throws -> Data) {
        self.token = token; self.budget = budget; self.headers = headers; self.store = store; self.open = open; self.fetch = fetch
    }

    // Invalidate identities before cancellation can wake a waiter. Never cancel under lock.
    private struct PendingCancellation {
        var tasks: [Task<Data, Error>] = []
        var feeds: [SegmentFeed] = []

        func cancel(unreadOnly: Bool = false) {
            tasks.forEach { $0.cancel() }
            for feed in feeds {
                if unreadOnly { feed.cancelIfUnread() } else { feed.cancel() }
            }
        }
    }

    private func detachAllLocked() -> PendingCancellation {
        generation &+= 1
        let pending = PendingCancellation(tasks: inFlight.values.map { $0.task } + Array(writers.values),
                                          feeds: Array(feeds.values))
        inFlight.removeAll()
        writers.removeAll()
        feeds.removeAll()
        return pending
    }

    func setUnits(_ new: [PrefetchUnit]) {
        let pending = lock.withLock { () -> PendingCancellation? in
            guard !stopped, new != units else { return nil }
            let old = detachAllLocked()
            units = new
            index = Dictionary(new.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
            start = 0
            failures.removeAll()
            sizes.removeAll()
            publishStatusLocked()
            return old
        }
        pending?.cancel()
        pump()
    }

    private func detachSpeculationLocked(before limit: Int) -> PendingCancellation {
        var pending = PendingCancellation()
        for (i, worker) in inFlight where i < limit {
            pending.tasks.append(worker.task)
            inFlight[i] = nil
            if let feed = feeds[units[i].key] { pending.feeds.append(feed) }
        }
        return pending
    }

    func setPosition(_ seconds: Double) {
        prefetchQueue.async { [weak self] in
            guard let self else { return }
            let pending = self.lock.withLock { () -> PendingCancellation? in
                guard !self.stopped else { return nil }
                let next = PrefetchPlanner.startIndex(self.units, time: seconds)
                guard next != self.start else { return nil }
                self.start = next
                self.publishStatusLocked()
                return self.detachSpeculationLocked(before: next)
            }
            pending?.cancel(unreadOnly: true)
            self.pump()
        }
    }

    func setPaused(_ value: Bool) {
        prefetchQueue.async { [weak self] in
            guard let self else { return }
            let pending = self.lock.withLock { () -> PendingCancellation? in
                guard !self.stopped, self.paused != value else { return nil }
                self.paused = value
                return value ? self.detachSpeculationLocked(before: .max) : PendingCancellation()
            }
            guard let pending else { return }
            pending.cancel(unreadOnly: true)
            if !value { self.pump() }
        }
    }

    func stop() {
        let pending = lock.withLock {
            stopped = true
            return detachAllLocked()
        }
        pending.cancel()
    }

    /// Evicts a failed in-flight feed immediately so a retry opens a fresh upstream request instead of re-joining it.
    func dropFeed(for key: String, _ feed: SegmentFeed) {
        lock.lock()
        if feeds[key] === feed { feeds[key] = nil }
        lock.unlock()
    }

    /// Joins (or starts) the download of a whole segment so its bytes can be relayed as they arrive.
    func follow(_ unit: PrefetchUnit) -> SegmentFeed? {
        guard let open, unit.range == nil else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, !Task.isCancelled else { return nil }
        if let f = feeds[unit.key], !f.hasFailed { return f }
        let feed = open(unit, headers)
        feeds[unit.key] = feed
        _ = startWriterLocked(key: unit.key, feed: feed) {
            let response = try await feed.head()
            let data = try await feed.data()
            guard LocalHLSProxy.isCompleteSegment(data, response: response) else { throw URLError(.badServerResponse) }
            return data
        }
        return feed
    }

    private func startWriterLocked(key: String, feed: SegmentFeed? = nil,
                                   fetchData: @escaping @Sendable () async throws -> Data) -> Task<Data, Error> {
        let id = UUID(), epoch = generation
        let task = Task<Data, Error> { [weak self] in
            defer { self?.finishWriter(id, epoch: epoch, key: key, feed: feed) }
            try Task.checkCancellation()
            let data = try await fetchData()
            guard let self else { throw CancellationError() }
            try self.lock.withLock {
                guard !self.stopped, self.generation == epoch, self.writers[id] != nil,
                      !Task.isCancelled, feed == nil || self.feeds[key] === feed else { throw CancellationError() }
            }
            self.store.put(self.token, key, data)
            try self.lock.withLock {
                guard !self.stopped, self.generation == epoch, self.writers[id] != nil,
                      !Task.isCancelled, feed == nil || self.feeds[key] === feed else { throw CancellationError() }
                if let i = self.index[key] { self.recordSizeLocked(data.count, at: i) }
            }
            return data
        }
        writers[id] = task
        return task
    }

    private func finishWriter(_ id: UUID, epoch: UInt64, key: String, feed: SegmentFeed?) {
        let current = lock.withLock {
            guard generation == epoch, writers.removeValue(forKey: id) != nil else { return false }
            if let feed, feeds[key] === feed { feeds[key] = nil }
            return !stopped
        }
        if current { pump() }
    }

    private func recordSizeLocked(_ size: Int, at i: Int) {
        guard sizes[i] != size else { return }
        sizes[i] = size
        publishStatusLocked()
    }

    private func publishStatusLocked() {
        let s = PrefetchPlanner.status(units, start: start, sizes: sizes)
        let total = sizes.values.reduce(0, +)
        statusLock.withLock { snapshot = (s.bytes, s.until, total, lowStorage) }
    }

    func status() -> (bytes: Int, until: Double, total: Int, lowStorage: Bool) {
        statusLock.withLock { snapshot }
    }

    func cached(_ key: String) -> Data? {
        let epoch = lock.withLock { generation }
        guard let d = store.get(token, key) else { return nil }
        return lock.withLock {
            guard !stopped, generation == epoch else { return nil }
            if let i = index[key] { recordSizeLocked(d.count, at: i) }
            cacheHits += 1
            return d
        }
    }

    func data(for key: String, fallback: PrefetchUnit) async throws -> Data {
        try Task.checkCancellation()
        let (epoch, running) = lock.withLock { (generation, index[key].flatMap { inFlight[$0]?.task }) }
        if let d = cached(key) { return d }
        if let running {
            let result = await running.result
            if case .success(let data) = result { return data }
        }
        let writer: Task<Data, Error> = try lock.withLock {
            guard !stopped, generation == epoch, !Task.isCancelled else { throw CancellationError() }
            return startWriterLocked(key: key) { [fetch, headers] in try await fetch(fallback, headers) }
        }
        return try await withTaskCancellationHandler {
            try await writer.value
        } onCancel: { writer.cancel() }
    }

    private func pump() {
        lock.lock()
        guard !stopped, !paused, budget > 0, !units.isEmpty else { lock.unlock(); return }
        if PrefetchStore.recentFreeSpace() < BufferSettings.lowStorage {
            if !lowStorage { lowStorage = true; publishStatusLocked() }
            lock.unlock()
            store.trimLater(to: 0); return
        }
        if lowStorage { lowStorage = false; publishStatusLocked() }
        let known = sizes.values
        let estimate = known.isEmpty ? 1_500_000 : known.reduce(0, +) / known.count
        let picks = PrefetchPlanner.next(start: start, count: units.count, sizes: sizes, inFlight: Set(inFlight.keys),
                                         budget: budget, concurrency: BufferSettings.adaptiveConcurrency, estimate: estimate,
                                         skip: Set(failures.filter { $0.value >= 2 }.keys))
        for i in picks {
            let u = units[i]
            let token = self.token, store = self.store, fetch = self.fetch, headers = self.headers
            let id = UUID(), epoch = generation
            let task = Task<Data, Error> { [weak self] in
                var ok = false
                defer { self?.finish(i, id: id, epoch: epoch, ok: ok) }
                try Task.checkCancellation()
                let data: Data
                var needsWrite = false
                if let hit = store.get(token, u.key) {
                    data = hit
                } else if let feed = self?.follow(u) {
                    let response = try await feed.head()
                    data = try await feed.data()
                    guard LocalHLSProxy.isCompleteSegment(data, response: response) else {
                        throw URLError(.badServerResponse)
                    }
                } else {
                    try Task.checkCancellation()
                    data = try await fetch(u, headers)
                    needsWrite = true
                }
                guard let self else { throw CancellationError() }
                try self.lock.withLock {
                    guard !self.stopped, self.generation == epoch, self.inFlight[i]?.id == id,
                          !Task.isCancelled else { throw CancellationError() }
                }
                if needsWrite { store.put(token, u.key, data) }
                try self.lock.withLock {
                    guard !self.stopped, self.generation == epoch, self.inFlight[i]?.id == id,
                          !Task.isCancelled else { throw CancellationError() }
                    self.recordSizeLocked(data.count, at: i)
                }
                ok = true
                return data
            }
            inFlight[i] = Worker(id: id, task: task)
        }
        lock.unlock()
    }

    private func finish(_ i: Int, id: UUID, epoch: UInt64, ok: Bool) {
        let current = lock.withLock {
            guard !stopped, generation == epoch, inFlight[i]?.id == id else { return false }
            inFlight[i] = nil
            if !ok && !Task.isCancelled { failures[i, default: 0] += 1 }
            return true
        }
        guard current else { return }
        store.trimIfDue(to: BufferSettings.cacheCap)
        pump()
    }
}

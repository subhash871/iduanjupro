import Foundation

struct HostHealthMetric: Codable, Hashable, Sendable {
    var host: String
    var ewmaLatencyMs: Double = 0
    var successCount: Int = 0
    var failureCount: Int = 0
    var consecutiveFailures: Int = 0
    var lastSuccessAt: Date?
    var lastFailureAt: Date?
    var circuitOpenUntil: Date?

    fileprivate var lastUpdated: Date { max(lastSuccessAt ?? .distantPast, lastFailureAt ?? .distantPast) }

    var score: Double { score(at: Date()) }

    fileprivate func score(at now: Date) -> Double {
        if let until = circuitOpenUntil, until > now { return 0 }
        let total = Double(successCount) + Double(failureCount)
        guard total > 0 else { return 75 }
        // One neutral prior lets a host recover from a failure-only history after cooldown.
        let reliability = (Double(successCount) + 1) / (total + 1)
        let latencyBonus = successCount > 0 ? 25 / (1 + max(0, ewmaLatencyMs) / 500) : 0
        return min(100, max(0, 75 * reliability + latencyBonus))
    }
}

actor SourceHealthRegistry {
    static let shared = SourceHealthRegistry()
    private var hosts: [String: HostHealthMetric] = [:]

    private func store(_ metric: HostHealthMetric) {
        if hosts.count >= 200, hosts[metric.host] == nil,
           let oldest = hosts.values.min(by: { $0.lastUpdated < $1.lastUpdated }) {
            hosts.removeValue(forKey: oldest.host)
        }
        hosts[metric.host] = metric
    }

    func recordSuccess(host: String, latencyMs: Double) {
        let key = host.lowercased()
        guard !key.isEmpty else { return }
        var metric = hosts[key] ?? HostHealthMetric(host: key)
        let sample = latencyMs.isFinite ? max(0, latencyMs) : metric.ewmaLatencyMs
        metric.ewmaLatencyMs = metric.successCount == 0 ? sample : 0.7 * metric.ewmaLatencyMs + 0.3 * sample
        metric.successCount += 1
        metric.lastSuccessAt = Date()
        metric.consecutiveFailures = 0
        metric.circuitOpenUntil = nil
        store(metric)
    }

    func recordFailure(host: String) {
        let key = host.lowercased()
        guard !key.isEmpty else { return }
        var metric = hosts[key] ?? HostHealthMetric(host: key)
        let now = Date()
        metric.failureCount += 1
        metric.consecutiveFailures += 1
        metric.lastFailureAt = now
        if metric.consecutiveFailures >= 3 {
            let cooldowns: [TimeInterval] = [30, 60, 180]
            let cooldown = cooldowns[min(2, metric.consecutiveFailures - 3)]
            metric.circuitOpenUntil = now.addingTimeInterval(cooldown)
        }
        store(metric)
    }

    func isCircuitOpen(host: String, now: Date = Date()) -> Bool {
        (hosts[host.lowercased()]?.circuitOpenUntil ?? .distantPast) > now
    }

    func score(for host: String, now: Date = Date()) -> Double {
        hosts[host.lowercased()]?.score(at: now) ?? 75
    }

    func rankStreams(_ streams: [HGStream]) -> [HGStream] {
        let now = Date()
        let ranked = streams.enumerated().map { index, stream in
            let upstream = LocalHLSProxy.token(of: stream.url) == nil ? nil : LocalHLSProxy.upstreamURL(of: stream.url)
            let host = URL(string: upstream ?? stream.url)?.host ?? ""
            let rank = PlayerEngineSettings.resolutionRank(stream)
            let vertical = stream.quality.flatMap { Int($0.lowercased().prefix(while: { $0.isNumber })) }
            let resolution = rank > 0 ? rank : (stream.height ?? vertical ?? stream.width ?? 0)
            return (stream: stream, index: index, resolution: resolution,
                    open: isCircuitOpen(host: host, now: now), score: score(for: host, now: now))
        }
        return ranked.sorted { a, b in
            if a.open != b.open { return !a.open }
            if a.resolution != b.resolution { return a.resolution > b.resolution }
            if a.score != b.score { return a.score > b.score }
            return a.index < b.index
        }.map(\.stream)
    }

    func snapshot() -> [String: HostHealthMetric] { hosts }
    func reset() { hosts.removeAll() }
}

typealias StreamRacer = StreamURLRacer

enum StreamURLRacer {
    static func race(primary: URL, backup: URL?, headers: [String: String], direct: Bool,
                     staggerMs: UInt64 = 320) async -> URL {
        await raceFirstHealthyURL(primary: primary, backup: backup, headers: headers,
                                  direct: direct, staggerMs: staggerMs)
    }

    private enum Result { case startBackup, failed, winner(URL) }

    static func raceFirstHealthyURL(primary: URL, backup: URL?, headers: [String: String],
                                    direct: Bool, staggerMs: UInt64 = 320) async -> URL {
        guard let backup, backup != primary, !Task.isCancelled else { return primary }
        return await withTaskGroup(of: Result.self) { group in
            defer { group.cancelAll() }
            group.addTask { await probe(primary, headers: headers, direct: direct) }
            group.addTask {
                try? await Task.sleep(nanoseconds: min(staggerMs, 4_000) * 1_000_000)
                return .startBackup
            }
            var startedBackup = false, failures = 0
            while let outcome = await group.next(), !Task.isCancelled {
                switch outcome {
                case .winner(let url): return url
                case .failed:
                    failures += 1
                    if failures == 2 { return primary }
                case .startBackup: break
                }
                // A prompt rejection can skip the rest of the stagger.
                if !startedBackup {
                    startedBackup = true
                    group.addTask { await probe(backup, headers: headers, direct: direct) }
                }
            }
            return primary
        }
    }

    private static func probe(_ url: URL, headers: [String: String], direct: Bool) async -> Result {
        guard !Task.isCancelled, let host = url.host else { return .failed }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.allHTTPHeaderFields = headers
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let start = ProcessInfo.processInfo.systemUptime
        func check(_ request: URLRequest) async throws {
            // SegmentFeed.head accepts only 2xx. Stop at headers even when a CDN ignores Range.
            let feed = SegmentFeed(session: EpisodePlaybackLoader.session(direct: direct), request: request, keep: false)
            defer { feed.cancel() }
            _ = try await withTaskCancellationHandler {
                try await feed.head()
            } onCancel: { feed.cancel() }
        }
        do {
            do {
                try await check(request)
            } catch let status as SegmentFeed.Status where [400, 403, 405, 416, 501].contains(status.code) {
                try Task.checkCancellation()
                NSLog("Stream probe %@ rejected Range (HTTP %d), retrying GET", host, status.code)
                request.setValue(nil, forHTTPHeaderField: "Range")
                try await check(request)
            }
            guard !Task.isCancelled else { return .failed }
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            await SourceHealthRegistry.shared.recordSuccess(host: host, latencyMs: elapsed)
            return .winner(url)
        } catch {
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled {
                // Never log signed URLs or request headers.
                let code = (error as? SegmentFeed.Status)?.code ?? (error as NSError).code
                NSLog("Stream probe %@ failed (%@ %ld)", host, (error as NSError).domain, code)
                await SourceHealthRegistry.shared.recordFailure(host: host)
            }
            return .failed
        }
    }
}

struct PrewarmedEpisode {
    let streams: [HGStream]
    let chosen: HGStream
    let resolvedAt: Date
    let danmaku: String?
    let source: PlaybackCoordinator.Source?
    var episodeID: String = ""
    var streamID: String? = nil
}

@MainActor
final class DetailPrewarmEngine {
    static let shared = DetailPrewarmEngine()

    private final class Entry {
        let index: Int
        let episode: HGEpisode
        var requestedStreamID: String?
        var expiresAt = Date.distantFuture
        var work: Task<Void, Never>?
        var expiry: Task<Void, Never>?
        var value: PrewarmedEpisode?
        var ownedTokens: Set<String> = []

        init(index: Int, episode: HGEpisode) {
            self.index = index
            self.episode = episode
        }
    }

    private let ttl: TimeInterval = 90
    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    func prewarm(series: HGSeries, detail: HGSeriesDetail, resumeIndex: Int?,
                 episode: HGEpisode? = nil, streamID: String? = nil) {
        prewarm(series: series, detail: detail, resumeIndex: resumeIndex ?? 0,
                episode: episode, streamID: streamID)
    }

    func prewarm(series: HGSeries, detail: HGSeriesDetail, resumeIndex: Int,
                 episode: HGEpisode? = nil, streamID: String? = nil) {
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled,
              process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
        let id = series.id, index = resumeIndex
        guard !detail.isLive, index >= 0,
              let ep = episode ?? (detail.episodes.indices.contains(index) ? detail.episodes[index] : nil)
        else { invalidate(seriesID: id); return }
        let preferred = streamID ?? SitePrefs.preferredStream[id]
        if let entry = entries[id], entry.index == index, entry.episode == ep,
           entry.requestedStreamID == preferred, entry.expiresAt > Date() {
            order.removeAll { $0 == id }
            order.append(id)
            return
        }
        clear(seriesID: id)
        if order.count >= 4, let oldest = order.first { clear(seriesID: oldest) }
        let entry = Entry(index: index, episode: ep)
        entry.requestedStreamID = preferred
        order.append(id)
        entries[id] = entry
        entry.work = Task(priority: .utility) { [weak self, weak entry] in
            guard let self, let entry, !Task.isCancelled else { return }
            guard let video = try? await Catalog.resolve(series, ep) else {
                if self.entries[id] === entry { self.clear(seriesID: id) }
                return
            }
            // Providers such as SupJav allocate a fresh route for each candidate.
            let tokens = video.streams.compactMap { LocalHLSProxy.token(of: $0.url) }
            guard !Task.isCancelled, self.entries[id] === entry else {
                tokens.forEach { LocalHLSProxy.shared.release($0) }
                return
            }
            entry.ownedTokens.formUnion(tokens)
            let resolvedAt = Date()
            let ranked = await SourceHealthRegistry.shared.rankStreams(video.streams)
            guard !Task.isCancelled, self.entries[id] === entry else { return }
            let deadline = resolvedAt.addingTimeInterval(self.ttl)
            entry.expiresAt = min(deadline, video.expiresAt.map { Date(timeIntervalSince1970: Double($0) - 10) } ?? deadline)
            guard entry.expiresAt > Date(),
                  let chosen = ranked.first(where: { $0.id == preferred }) ?? (streamID == nil ? ranked.first : nil) else {
                self.clear(seriesID: id)
                return
            }
            func result(_ source: PlaybackCoordinator.Source?) -> PrewarmedEpisode {
                PrewarmedEpisode(streams: ranked, chosen: chosen, resolvedAt: resolvedAt,
                                 danmaku: video.danmaku, source: source, episodeID: ep.id, streamID: chosen.id)
            }
            entry.value = result(nil)
            let remaining = max(0, entry.expiresAt.timeIntervalSinceNow)
            entry.expiry = Task(priority: .utility) { [weak self, weak entry] in
                try? await Task.sleep(for: .seconds(remaining))
                guard !Task.isCancelled, let self, let entry, self.entries[id] === entry else { return }
                self.clear(seriesID: id)
            }

            let effective = Catalog.effectiveSource(for: series.source)
            let direct = effective == .hongguo || effective.pluginID.flatMap { PluginStore.snapshot($0) }?.manifest.prefersDirect == true
            let budget = BufferSettings.effectiveBudget(for: series.source)
            guard let url = URL(string: chosen.url), ["http", "https"].contains(url.scheme ?? "") else { return }
            switch chosen.kind {
            case .mp4Cenc, .mp4Clear:
                guard !series.source.isLongVideo, budget > 0,
                      let file = try? await EpisodePlaybackLoader.playableFile(series: series, episode: ep, stream: chosen, direct: direct),
                      !Task.isCancelled, self.entries[id] === entry else { return }
                entry.value = result(.file(file))
            case .hls, .hlsAES:
                guard budget > 0, series.source.tvboxLiveUID == nil else { return }
                let proxy = LocalHLSProxy.shared
                let address: String
                if let token = LocalHLSProxy.token(of: chosen.url), proxy.isLiveProxyURL(url) {
                    proxy.enablePrefetch(token, budget: budget)
                    address = chosen.url
                } else {
                    guard let local = await Self.registerPlaylist(chosen, budget: budget, direct: direct),
                          let token = LocalHLSProxy.token(of: local) else { return }
                    guard !Task.isCancelled, self.entries[id] === entry else { proxy.release(token); return }
                    address = local
                    entry.ownedTokens.insert(token)
                }
                guard let localURL = URL(string: address) else { return }
                entry.value = result(.direct(localURL))
                await proxy.warmPlaylistAndHeadSegments(proxiedURL: address, segmentCount: 3)
            }
        }
    }

    // Binding a loopback listener can block during a restart. Keep it off the UI actor.
    private nonisolated static func registerPlaylist(_ stream: HGStream, budget: Int, direct: Bool) async -> String? {
        guard !Task.isCancelled else { return nil }
        let key = stream.key.isEmpty ? nil : Bytes.fromHex(stream.key).map { Data($0) }
        let rebound = LocalHLSProxy.token(of: stream.url) == nil ? nil : LocalHLSProxy.upstreamURL(of: stream.url)
        return LocalHLSProxy.shared.playlistURL(rebound ?? stream.url, headers: stream.headers, strip: rebound != nil,
                                                budget: budget, hlsKey: key, lan: stream.lan,
                                                inlineManifest: stream.hlsManifest, direct: direct)
    }

    func invalidate(seriesID: String) {
        clear(seriesID: seriesID)
    }

    func takePrewarmed(seriesID: String, episodeIndex: Int,
                       episodeID: String? = nil, streamID: String? = nil) -> PrewarmedEpisode? {
        guard let entry = entries[seriesID] else { return nil }
        guard entry.index == episodeIndex, entry.expiresAt > Date(),
              episodeID == nil || episodeID == entry.episode.id,
              streamID == nil || streamID == (entry.value?.streamID ?? entry.requestedStreamID)
        else { invalidate(seriesID: seriesID); return nil }
        guard let value = entry.value else { return nil }
        entries[seriesID] = nil
        order.removeAll { $0 == seriesID }
        entry.expiry?.cancel()
        // Only the adopted route is tracked by the coordinator. Other candidates
        // retain their encoded upstream URLs and can be rebound on failover.
        defer { entry.ownedTokens.forEach { LocalHLSProxy.shared.release($0) } }
        // Hand a live route to the coordinator. If it was evicted, keep the resolved
        // streams so playback can rebuild the source without resolving again.
        switch value.source {
        case .direct(let url)? where LocalHLSProxy.shared.isLiveProxyURL(url):
            if let token = LocalHLSProxy.token(of: url.absoluteString) { entry.ownedTokens.remove(token) }
            return value
        case .file(let url)? where FileManager.default.fileExists(atPath: url.path): return value
        case nil:
            // Playback will start its own progressive route for a still-incomplete MP4.
            entry.work?.cancel()
            return value
        default:
            return PrewarmedEpisode(streams: value.streams, chosen: value.chosen, resolvedAt: value.resolvedAt,
                                    danmaku: value.danmaku, source: nil, episodeID: value.episodeID, streamID: value.streamID)
        }
    }

    func clear(seriesID: String? = nil) {
        for id in seriesID.map({ [$0] }) ?? order {
            guard let entry = entries.removeValue(forKey: id) else { continue }
            order.removeAll { $0 == id }
            entry.expiry?.cancel()
            entry.work?.cancel()
            entry.ownedTokens.forEach { LocalHLSProxy.shared.release($0) }
        }
    }
}

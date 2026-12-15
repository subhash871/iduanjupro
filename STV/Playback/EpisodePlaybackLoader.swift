import Foundation
import CryptoKit

/// Downloads a resolved hongguo MP4, decrypts CENC (AES-CTR) locally, and returns a playable file URL.
enum EpisodePlaybackLoader {
    static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("stv-playback", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileURL(_ fields: [String]) -> URL {
        // Length prefixes keep IDs containing separators unambiguous.
        let input = fields.map { "\($0.utf8.count):\($0)" }.joined()
        let digest = SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(digest + ".mp4")
    }

    private static func fileURL(series: HGSeries, episode: HGEpisode, stream: HGStream) -> URL {
        fileURL([series.source.rawValue, series.seriesId, episode.id, stream.id])
    }

    // Legacy callers have no series context. Isolate their downloads by exact media URL and key.
    private static func legacyURL(vid: String, stream: HGStream) -> URL {
        fileURL(["legacy", stream.url, stream.key, vid, stream.id])
    }

    private actor Inflight {
        private struct Entry {
            let task: Task<URL, Error>
            var readers: Set<UUID> = []
        }
        private var tasks: [String: Entry] = [:]

        func run(key: String, work: @escaping @Sendable () async throws -> URL) async throws -> URL {
            try Task.checkCancellation()
            let id = UUID()
            var entry = tasks[key] ?? Entry(task: Task { try await work() })
            entry.readers.insert(id)
            tasks[key] = entry
            defer { leave(key, id) }
            return try await withTaskCancellationHandler {
                try await entry.task.value
            } onCancel: {
                Task { await self.leave(key, id) }
            }
        }

        // Eviction may cancel a speculative download, but never one the player has joined.
        private func leave(_ key: String, _ id: UUID) {
            guard tasks[key]?.readers.remove(id) != nil, tasks[key]?.readers.isEmpty == true else { return }
            tasks.removeValue(forKey: key)?.task.cancel()
        }
    }
    private static let inflight = Inflight()

    /// Previously decrypted copy of this stream, if still on disk and non-empty.
    static func cachedFile(vid: String, stream: HGStream) -> URL? {
        cachedFile(at: legacyURL(vid: vid, stream: stream))
    }

    static func cachedFile(series: HGSeries, episode: HGEpisode, stream: HGStream) -> URL? {
        cachedFile(at: fileURL(series: series, episode: episode, stream: stream))
    }

    private static func cachedFile(at out: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: out.path) else { return nil }
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: out)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: out.path)
        return out
    }

    private static let sharedSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()

    private static let directSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 12
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "HTTPProxy": "", "HTTPSProxy": "", "SOCKSProxy": "",
        ]
        return URLSession(configuration: c)
    }()

    static func session(direct: Bool) -> URLSession { direct ? directSession : sharedSession }

    static func playableFile(vid: String, stream: HGStream, direct: Bool = false) async throws -> URL {
        try await playableFile(at: legacyURL(vid: vid, stream: stream), stream: stream, direct: direct)
    }

    static func playableFile(series: HGSeries, episode: HGEpisode, stream: HGStream, direct: Bool = false) async throws -> URL {
        try await playableFile(at: fileURL(series: series, episode: episode, stream: stream), stream: stream, direct: direct)
    }

    private static func playableFile(at out: URL, stream: HGStream, direct: Bool) async throws -> URL {
        if let existing = cachedFile(at: out) { return existing }
        return try await inflight.run(key: out.lastPathComponent) {
            if let existing = cachedFile(at: out) { return existing }
            guard let src = URL(string: stream.url) else { throw URLError(.badURL) }

            let mirror = stream.kind.isProgressiveMP4 ? stream.backupURL : nil
            let first = await StreamURLRacer.race(primary: src, backup: mirror, headers: stream.headers, direct: direct)
            try Task.checkCancellation()
            let tmp: URL
            do {
                tmp = try await download(first, headers: stream.headers, direct: direct)
            } catch {
                try Task.checkCancellation()
                guard let backup = mirror, backup != src else { throw error }
                tmp = try await download(first == src ? backup : src, headers: stream.headers, direct: direct)
            }
            defer { try? FileManager.default.removeItem(at: tmp) }
            try Task.checkCancellation()
            let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
            if stream.key.isEmpty {
                try data.write(to: out, options: .atomic)
            } else {
                var bytes = [UInt8](data)
                try CENCDecryptor.decrypt(&bytes, keyHex: stream.key)
                try Task.checkCancellation()
                try Data(bytes).write(to: out, options: .atomic)
            }
            pruneCache(keep: 24)
            return out
        }
    }

    private static func download(_ url: URL, headers: [String: String], direct: Bool = false) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.allHTTPHeaderFields = headers
        request.setValue(nil, forHTTPHeaderField: "Range")
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let (file, response) = try await session(direct: direct).download(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                try? FileManager.default.removeItem(at: file)
                throw URLError(.badServerResponse)
            }
            if let host = url.host {
                let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                await SourceHealthRegistry.shared.recordSuccess(host: host, latencyMs: elapsed)
            }
            return file
        } catch {
            if let host = url.host, !Task.isCancelled, (error as? URLError)?.code != .cancelled {
                await SourceHealthRegistry.shared.recordFailure(host: host)
            }
            throw error
        }
    }

    /// Keep only the most recent few decrypted episodes on disk.
    static func pruneCache(keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for f in sorted.dropFirst(keep) { try? fm.removeItem(at: f) }
    }
}

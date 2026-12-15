import Foundation
import CryptoKit
import Darwin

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
            if !stream.key.isEmpty {
                try decryptFile(tmp, key: stream.key)
            }
            try Task.checkCancellation()
            // Both paths are in the app sandbox. Only publish a complete file, even on replacement.
            guard rename(tmp.path, out.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            pruneCache(keep: 24)
            return out
        }
    }

    private static func decryptFile(_ url: URL, key: String) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        try file.seek(toOffset: 0)
        let chunk = 1 << 20
        var header = Data()
        while header.count < 8 * chunk {
            try Task.checkCancellation()
            guard let part = try file.read(upToCount: chunk), !part.isEmpty else { break }
            header.append(part)
            let location = CENCDecryptor.moovLocation(Array(header))
            if location == .more { continue }
            // Fragmented files and external auxiliary data require the complete sample tables.
            guard case .end(let end) = location, end >= 8, end <= 8 * chunk else { break }
            if end > header.count { continue }
            header.count = end
            guard header.range(of: Data("mvex".utf8)) == nil,
                  header.range(of: Data("saio".utf8)) == nil,
                  let plan = try CENCDecryptor.rangePlan(header: Array(header), keyHex: key) else { break }
            guard plan.validate(fileLength: length) else { throw URLError(.cannotDecodeContentData) }
            var offset: UInt64 = 0
            while offset < length {
                try Task.checkCancellation()
                try file.seek(toOffset: offset)
                guard var block = try file.read(upToCount: chunk), !block.isEmpty else {
                    throw URLError(.cannotDecodeContentData)
                }
                try plan.apply(&block, at: Int(offset))
                try file.seek(toOffset: offset)
                try file.write(contentsOf: block)
                offset += UInt64(block.count)
            }
            return
        }

        // Fragmented, tail-moov, or external-auxiliary encrypted files fall back to the full-buffer decryptor.
        try Task.checkCancellation()
        var bytes = Array(try Data(contentsOf: url, options: .alwaysMapped))
        guard try CENCDecryptor.decrypt(&bytes, keyHex: key) else { return }
        try Task.checkCancellation()
        try file.seek(toOffset: 0)
        try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let base = buffer.baseAddress else { throw URLError(.cannotDecodeContentData) }
            try file.write(contentsOf: Data(bytesNoCopy: base, count: buffer.count, deallocator: .none))
        }
    }

    private static func download(_ url: URL, headers: [String: String], direct: Bool = false) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.allHTTPHeaderFields = headers
        request.setValue(nil, forHTTPHeaderField: "Range")
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let (file, response) = try await session(direct: direct).download(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0 else {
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

import Foundation

/// Downloads a resolved hongguo MP4, decrypts CENC (AES-CTR) locally, and returns a playable file URL.
enum EpisodePlaybackLoader {
    static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("stv-playback", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileURL(vid: String, stream: HGStream) -> URL {
        let safeId = (stream.streamId ?? stream.quality ?? "default").filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return cacheDir.appendingPathComponent("\(vid)-\(safeId).mp4")
    }

    private actor Inflight {
        private var tasks: [String: Task<URL, Error>] = [:]
        func run(key: String, work: @escaping @Sendable () async throws -> URL) async throws -> URL {
            if let existing = tasks[key] { return try await existing.value }
            let task = Task { try await work() }
            tasks[key] = task
            defer { tasks[key] = nil }
            return try await task.value
        }
    }
    private static let inflight = Inflight()

    /// Previously decrypted copy of this stream, if still on disk and non-empty.
    static func cachedFile(vid: String, stream: HGStream) -> URL? {
        let out = fileURL(vid: vid, stream: stream)
        guard FileManager.default.fileExists(atPath: out.path) else { return nil }
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: out)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: out.path)
        return out
    }

    private static let directSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "HTTPProxy": "", "HTTPSProxy": "", "SOCKSProxy": "",
        ]
        return URLSession(configuration: c)
    }()

    static func playableFile(vid: String, stream: HGStream, direct: Bool = false) async throws -> URL {
        if let existing = cachedFile(vid: vid, stream: stream) {
            return existing
        }
        let out = fileURL(vid: vid, stream: stream)
        return try await inflight.run(key: out.lastPathComponent) {
            if let existing = cachedFile(vid: vid, stream: stream) { return existing }
            guard let src = URL(string: stream.url) else { throw URLError(.badURL) }

            let tmp: URL
            do {
                tmp = try await download(src, headers: stream.headers, direct: direct)
            } catch {
                try Task.checkCancellation()
                guard let backup = stream.backupURL else { throw error }
                tmp = try await download(backup, headers: stream.headers, direct: direct)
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
            pruneCache(keep: 12)
            return out
        }
    }

    private static func download(_ url: URL, headers: [String: String], direct: Bool = false) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.allHTTPHeaderFields = headers
        let session = direct ? directSession : URLSession.shared
        let (file, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: file)
            throw URLError(.badServerResponse)
        }
        return file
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

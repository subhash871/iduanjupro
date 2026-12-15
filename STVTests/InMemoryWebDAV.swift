import Foundation
@testable import STV

/// 内存 WebDAV：按路径存储，校验 `If-Match` / `If-None-Match`；前 N 次 manifest PUT 模拟其他设备抢先上传（HTTP 412）。
actor InMemoryWebDAV: WebDAVTransport {
    private var files: [String: Data] = [:]
    private var etags: [String: String] = [:]
    private var version = 0
    private var pendingFailures = 0

    private(set) var putCounts: [String: Int] = [:]
    private(set) var getCounts: [String: Int] = [:]
    private(set) var deletedPaths: [String] = []
    private(set) var lastCondition: WebDAVPutCondition?

    /// 当前 manifest 的 PUT 次数（412 重试用例关心这个）。
    var putAttempts: Int { putCounts[Sync2Manifest.currentPath] ?? 0 }
    var totalPuts: Int { putCounts.values.reduce(0, +) }

    // MARK: WebDAVTransport

    func ensureFolder(_ target: WebDAVSync.Target) async throws -> Int { 200 }

    func ensureCollection(_ target: WebDAVSync.Target, path: String) async throws -> Int { 201 }

    func get(_ target: WebDAVSync.Target, path: String) async throws -> WebDAVRemoteFile? {
        getCounts[path, default: 0] += 1
        guard let data = files[path] else { return nil }
        return WebDAVRemoteFile(data: data, etag: etags[path])
    }

    func put(_ target: WebDAVSync.Target, path: String, data: Data, condition: WebDAVPutCondition) async throws {
        putCounts[path, default: 0] += 1
        if path == Sync2Manifest.currentPath {
            lastCondition = condition
            if pendingFailures > 0 {
                pendingFailures -= 1
                bump(path)
                throw WebDAVSync.SyncError.preconditionFailed
            }
            try check(condition, path: path)
        }
        files[path] = data
        bump(path)
    }

    func delete(_ target: WebDAVSync.Target, path: String) async throws {
        deletedPaths.append(path)
        files[path] = nil
        etags[path] = nil
    }

    // MARK: 测试操作

    func failNextPuts(_ count: Int) { pendingFailures = count }

    func resetCounters() {
        putCounts = [:]
        getCounts = [:]
        deletedPaths = []
        lastCondition = nil
    }

    func seed(_ path: String, _ data: Data) {
        files[path] = data
        bump(path)
    }

    func raw(_ path: String) -> Data? { files[path] }

    func manifest() throws -> Sync2Manifest {
        guard let data = files[Sync2Manifest.currentPath] else { throw Sync2Error.corrupt("云端没有 manifest") }
        return try Sync2Manifest.decode(data)
    }

    func putCount(for path: String) -> Int { putCounts[path] ?? 0 }

    func blobPuts() -> [String] { putCounts.keys.filter { $0.hasPrefix("sync2/blobs/") }.sorted() }

    /// 按 manifest 装配云端归档；只有 v1 时返回 v1 归档字节。
    func archiveData() throws -> Data? {
        guard let manifestData = files[Sync2Manifest.currentPath] else {
            return files[WebDAVSync.syncFileName]
        }
        let manifest = try Sync2Manifest.decode(manifestData)
        guard let infos = manifest.infos else { throw Sync2Error.corrupt("manifest 段名不完整") }
        var segments: [Sync2Segment: Data] = [:]
        for segment in Sync2Segment.allCases {
            guard let info = infos[segment], let blob = files[Sync2Manifest.blobPath(info.sha256)] else {
                throw Sync2Error.corrupt("云端缺少段 \(segment.rawValue)")
            }
            segments[segment] = try Sync2Codec.inflate(blob, limit: Sync2FileSet.maxBytes)
        }
        return try Sync2Archive.join(segments)
    }

    func archive() throws -> AppBackup.Archive {
        guard let data = try archiveData() else { throw WebDAVSync.SyncError.noRemoteBackup }
        return try AppBackup.decodeArchive(data)
    }

    func editArchive(_ change: (inout AppBackup.Archive) -> Void) throws {
        guard let data = try archiveData() else { throw WebDAVSync.SyncError.noRemoteBackup }
        var archive = try AppBackup.decodeArchive(data)
        let oldManifest = files[Sync2Manifest.currentPath]
        change(&archive)
        try store(archive, previous: oldManifest)
    }

    func editDefaults(_ change: (inout [String: Any]) -> Void) throws {
        try editArchive { archive in
            var plist = SyncArchiveDoc.defaultsPlist(archive) ?? [:]
            change(&plist)
            let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            archive.defaultsPlistBase64 = data?.base64EncodedString()
        }
    }

    /// 把归档写成 v2（blobs + manifest），可选把旧 manifest 记为前一代。
    func store(_ archive: AppBackup.Archive, previous: Data? = nil) throws {
        let segments = try Sync2Archive.split(archive)
        var infos: [Sync2Segment: Sync2SegmentInfo] = [:]
        for (segment, raw) in segments {
            let info = Sync2SegmentInfo(data: raw)
            files[Sync2Manifest.blobPath(info.sha256)] = try Sync2Codec.deflate(raw)
            infos[segment] = info
        }
        if let previous { files[Sync2Manifest.previousPath] = previous }
        files[Sync2Manifest.currentPath] = try Sync2Manifest(infos).encode()
        bump(Sync2Manifest.currentPath)
    }

    // MARK: 工具

    private func check(_ condition: WebDAVPutCondition, path: String) throws {
        switch condition {
        case .ifNoneMatch where files[path] != nil:
            throw WebDAVSync.SyncError.preconditionFailed
        case .ifMatch(let tag) where etags[path] != tag:
            throw WebDAVSync.SyncError.preconditionFailed
        default:
            return
        }
    }

    private func bump(_ path: String) {
        version += 1
        etags[path] = "\"v\(version)\""
    }
}

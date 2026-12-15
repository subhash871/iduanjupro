import Foundation

/// 本地私有缓存 `sync2/blobs/<sha256>`：内容是**未压缩**段原始字节，不上传（规格见「本地缓存」）。
struct Sync2Cache: Sendable {
    static let folderName = "sync2/blobs"

    let directory: URL

    init(directory: URL = Sync2Cache.defaultDirectory) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    /// 命中时同时核对文件名哈希、内容哈希和 manifest 的 `bytes`；损坏按未命中处理并删除。
    func load(_ info: Sync2SegmentInfo) -> Data? {
        let url = fileURL(info.sha256)
        guard let data = try? Data(contentsOf: url), data.count == info.bytes, Sync2Codec.sha256(data) == info.sha256 else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return data
    }

    func store(_ data: Data, sha256: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(sha256), options: .atomic)
    }

    /// 只保留给定哈希的段；其余可以清理，不影响正确性。
    func prune(keeping hashes: Set<String>) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where !hashes.contains(name) {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func fileURL(_ sha256: String) -> URL {
        directory.appendingPathComponent(sha256, isDirectory: false)
    }
}

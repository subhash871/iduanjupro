import Foundation

/// 本机私有的同步基线 `sync-base.json`（不上传）。`target` 不一致或读取失败时视为没有基线。
struct SyncBaseStore {
    static let fileName = "sync-base.json"
    static let currentVersion = 1
    static let syncFormatV2 = 2

    private struct Stored: Codable {
        var version: Int
        var target: String
        var syncFormat: Int?
        var base: SyncBase
    }

    let fileURL: URL

    static var defaultFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(fileName, isDirectory: false)
    }

    init(fileURL: URL = SyncBaseStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    /// 服务器地址、远程目录与账号拼接成的标识，不含密码。
    static func target(serverURL: String, folder: String, username: String) -> String {
        [serverURL, folder, username].joined(separator: "\n")
    }

    func load(target: String, requireV2: Bool = false) -> SyncBase? {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Self.currentVersion,
              stored.target == target else { return nil }
        if requireV2, (stored.syncFormat ?? 1) < Self.syncFormatV2 {
            return nil
        }
        return stored.base
    }

    func save(_ base: SyncBase, target: String) throws {
        let data = try JSONEncoder().encode(Stored(version: Self.currentVersion, target: target, syncFormat: Self.syncFormatV2, base: base))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

import Foundation

/// v1 归档与 v2 六段之间的映射（规格见 `shared/sync/sync-v2.md`「段映射」）。
enum Sync2Archive {
    /// `prefs` 段之外的五个字段，其余根字段全部留在 `prefs`。
    private static let segmentKeys = ["portable", "pluginFiles", "tvboxFiles", "novelFiles", "legadoSourcesBase64"]

    static func split(_ archive: AppBackup.Archive) throws -> [Sync2Segment: Data] {
        let plugins = try Sync2FileSet.encode(flattenPlugins(archive.pluginFiles))
        let tvbox = try Sync2FileSet.encode(try flattenBase64(archive.tvboxFiles.filter { !Sync2Exclusions.isExcludedTVBox($0.key) }))
        let novels = try Sync2FileSet.encode(try flattenBase64(archive.novelFiles.filter { !Sync2Exclusions.isExcludedNovel($0.key) }))
        var out: [Sync2Segment: Data] = [:]
        out[.prefs] = try prefsData(archive)
        out[.portable] = try portableData(archive.portable)
        out[.plugins] = plugins
        out[.tvbox] = tvbox
        out[.novels] = novels
        out[.legado] = try legadoData(archive.legadoSourcesBase64)
        return out
    }

    /// 六段重建为 v1 归档 JSON 字节；任一段缺失或非法时抛错，绝不返回半份归档。
    static func join(_ segments: [Sync2Segment: Data]) throws -> Data {
        var root = try prefsObject(segments)
        guard let portable = segments[.portable], let plugins = segments[.plugins],
              let tvbox = segments[.tvbox], let novels = segments[.novels], let legado = segments[.legado] else {
            throw Sync2Error.corrupt("归档缺少段")
        }
        root["portable"] = try Sync2Codec.object(from: portable)
        root["pluginFiles"] = try nestedFiles(try Sync2FileSet.decode(plugins))
        root["tvboxFiles"] = flatFiles(try Sync2FileSet.decode(tvbox))
        root["novelFiles"] = flatFiles(try Sync2FileSet.decode(novels))
        root["legadoSourcesBase64"] = legado.isEmpty ? nil : legado.base64EncodedString()
        guard JSONSerialization.isValidJSONObject(root) else { throw Sync2Error.corrupt("归档重建失败") }
        // 交给旧恢复层前必须还原成 v1 归档字节（还原逻辑用 `isBackupData` 校验格式）。
        return try AppBackup.encodeArchive(try AppBackup.decodeArchive(try JSONSerialization.data(withJSONObject: root)))
    }

    // MARK: 导出

    private static func prefsData(_ archive: AppBackup.Archive) throws -> Data {
        // Strip large segment fields on a shallow struct copy before encoding to avoid serializing multi-MB blobs just to discard them.
        var stripped = archive
        stripped.portable = nil
        stripped.pluginFiles = [:]
        stripped.tvboxFiles = [:]
        stripped.novelFiles = [:]
        stripped.legadoSourcesBase64 = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var root = try JSONSerialization.jsonObject(with: encoder.encode(stripped)) as? [String: Any] else {
            throw Sync2Error.corrupt("归档无法序列化")
        }
        for key in segmentKeys { root.removeValue(forKey: key) }
        return Sync2Codec.canonicalJSON(root)
    }

    private static func portableData(_ portable: AppBackup.PortableData?) throws -> Data {
        guard let portable else { return Data("null".utf8) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Sync2Codec.canonicalJSON(try Sync2Codec.object(from: encoder.encode(portable)))
    }

    private static func flattenPlugins(_ files: [String: [String: String]]) throws -> [String: Data] {
        var pairs: [String: String] = [:]
        for (dir, entries) in files {
            for (file, base64) in entries {
                pairs["\(dir)/\(file)"] = base64
            }
        }
        return try flattenBase64(pairs)
    }

    /// 非法 base64 必须报错：静默丢弃等于丢数据。
    private static func flattenBase64(_ files: [String: String]) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for (path, base64) in files {
            guard let data = Data(base64Encoded: base64) else {
                throw Sync2Error.corrupt("文件 \(path) 不是合法 base64")
            }
            out[path] = data
        }
        return out
    }

    /// 空字节表示字段不存在；合法空值与非法 base64 必须区分。
    private static func legadoData(_ base64: String?) throws -> Data {
        guard let base64 else { return Data() }
        guard let data = Data(base64Encoded: base64) else { throw Sync2Error.corrupt("书源字段不是合法 base64") }
        return data
    }

    // MARK: 导入

    private static func prefsObject(_ segments: [Sync2Segment: Data]) throws -> [String: Any] {
        guard let prefs = segments[.prefs] else { throw Sync2Error.corrupt("归档缺少 prefs 段") }
        guard let root = try Sync2Codec.object(from: prefs) as? [String: Any] else {
            throw Sync2Error.corrupt("prefs 段不是 JSON 对象")
        }
        return root
    }

    /// `pluginFiles` 只有两层：`<插件目录>/<文件名>`；缺 `/` 或多于一层都算损坏。
    private static func nestedFiles(_ files: [String: Data]) throws -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        for (path, data) in files {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { throw Sync2Error.invalidPath(path) }
            out[String(parts[0]), default: [:]][String(parts[1])] = data.base64EncodedString()
        }
        return out
    }

    private static func flatFiles(_ files: [String: Data]) -> [String: String] {
        files.mapValues { $0.base64EncodedString() }
    }

    // MARK: 伪变化抑制

    /// 语义相同但字节不同的字段（plist / JSON 键序）不算变化：沿用远端字节，避免每轮都 PUT。
    /// `createdAt` / `appVersion` 同理：以远端归档为写回底稿时必须保留，跨端版本号不得制造伪变化。
    static func stabilize(_ archive: AppBackup.Archive, remote: AppBackup.Archive?) -> AppBackup.Archive {
        guard let remote else { return archive }
        var out = archive
        out.createdAt = remote.createdAt
        out.appVersion = remote.appVersion
        if let local = archive.defaultsPlistBase64, let remoteValue = remote.defaultsPlistBase64,
           samePlist(local, remoteValue) {
            out.defaultsPlistBase64 = remoteValue
        }
        if let local = archive.pluginsIndexBase64, let remoteValue = remote.pluginsIndexBase64,
           sameJSON(local, remoteValue) {
            out.pluginsIndexBase64 = remoteValue
        }
        // TVBox 恢复会重新编码状态 JSON，键序变化不应触发新段上传。
        let statePath = "tvbox_store_v2.json"
        if let local = archive.tvboxFiles[statePath], let remoteValue = remote.tvboxFiles[statePath],
           sameJSON(local, remoteValue) {
            out.tvboxFiles[statePath] = remoteValue
        }
        return out
    }

    private static func samePlist(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = plistObject(lhs), let b = plistObject(rhs) else { return lhs == rhs }
        return SyncValue.same(SyncValue(foundation: a), SyncValue(foundation: b))
    }

    private static func plistObject(_ base64: String) -> [String: Any]? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func sameJSON(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = jsonValue(lhs), let b = jsonValue(rhs) else { return lhs == rhs }
        return SyncValue.same(a, b)
    }

    private static func jsonValue(_ base64: String) -> SyncValue? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return SyncValue(jsonData: data)
    }
}

/// 默认不同步的大文件（规格见「默认不同步大文件」）。
enum Sync2Exclusions {
    static let novelLocalPath = "novel-local.txt"

    static func isExcludedTVBox(_ path: String) -> Bool {
        path.lowercased().hasSuffix(".jar")
    }

    static func isExcludedNovel(_ path: String) -> Bool {
        path == novelLocalPath
    }
}

import Foundation

/// 把 `.idjbackup` 归档中参与三方合并的部分抽取成 `SyncDoc`（iOS 适配层，规格见 `shared/sync/README.md`）。
///
/// - 分组 `ios:defaults`：`defaultsPlistBase64` 中参与三方合并的键，完整快照；
/// - 分组 `homePrefs`：`portable.homePrefs` 除文件夹外的字段，非完整快照；
/// - 分组 `portable`：`portable` 顶层标量与 `music.preferLXSource`，非完整快照；
/// - 分组 `tvbox`：`tvbox_store_v2.json` 中除配置列表与测速结果外的字段，非完整快照；
/// - 集合：跨端统一命名，`pluginBundles` 的 `cookies` 不参与比较。
enum SyncArchiveDoc {
    enum GroupName {
        static let defaults = "ios:defaults"
        static let homePrefs = "homePrefs"
        static let portable = "portable"
        static let tvbox = "tvbox"
    }

    enum CollectionName {
        static let cmsSites = "cmsSites"
        static let pluginSubscriptions = "pluginSubscriptions"
        static let pluginBundles = "pluginBundles"
        static let tgChannels = "tgChannels"
        static let homeFolders = "homeFolders"
        static let tvboxRepos = "tvboxRepos"
        static let tvboxDepots = "tvboxDepots"
        static let legadoSources = "legadoSources"
    }

    static let tvboxStateFile = "tvbox_store_v2.json"
    static let homeFoldersField = "homeFolders"
    static let preferLXField = "music.preferLXSource"
    static let pluginCookiesField = "cookies"
    /// `tvbox_store_v2.json` 中按分组合并的字段；`repos` / `depots` 走集合，`latency` 是本机测速结果。
    static let tvboxGroupFields = ["active", "lastSite", "lastLive", "favorites", "unlocked", "aliases", "allowLan", "doh"]
    static let tvboxReposField = "repos"
    static let tvboxDepotsField = "depots"
    static let legadoIDFields = ["bookSourceUrl", "sourceUrl"]

    static func extract(_ archive: AppBackup.Archive) -> SyncDoc {
        var doc = SyncDoc()
        if let defaults = defaultsGroup(archive) { doc.groups[GroupName.defaults] = defaults }
        if let portable = archive.portable { addPortable(portable, to: &doc) }
        if let state = tvboxState(archive) { addTVBox(state, to: &doc) }
        if let sources = legadoSources(archive) {
            doc.collections[CollectionName.legadoSources] = keyedItems(sources, idFields: legadoIDFields)
        }
        doc.tombstones = archive.portable?.configTombstones ?? [:]
        return doc
    }

    // MARK: 原生设置

    static func defaultsPlist(_ archive: AppBackup.Archive) -> [String: Any]? {
        guard let base64 = archive.defaultsPlistBase64, let data = Data(base64Encoded: base64) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func defaultsGroup(_ archive: AppBackup.Archive) -> SyncGroup? {
        guard let plist = defaultsPlist(archive) else { return nil }
        var values: [String: SyncValue] = [:]
        for (key, value) in plist where SyncDefaultsKeys.isThreeWay(key) {
            values[key] = SyncValue(foundation: value)
        }
        return SyncGroup(isComplete: true, values: values)
    }

    // MARK: portable

    private static func addPortable(_ portable: AppBackup.PortableData, to doc: inout SyncDoc) {
        if let homePrefs = portable.homePrefs, var values = encodedObject(homePrefs) {
            values.removeValue(forKey: homeFoldersField)
            doc.groups[GroupName.homePrefs] = SyncGroup(isComplete: false, values: values)
            doc.collections[CollectionName.homeFolders] = collection(homePrefs.homeFolders ?? [], id: \.id)
        }
        let scalars = portableScalars(portable)
        if !scalars.isEmpty { doc.groups[GroupName.portable] = SyncGroup(isComplete: false, values: scalars) }
        if let list = portable.cmsSites { doc.collections[CollectionName.cmsSites] = collection(list, id: \.key) }
        if let list = portable.pluginSubscriptions {
            doc.collections[CollectionName.pluginSubscriptions] = collection(list, id: \.url)
        }
        if let list = portable.pluginBundles {
            let items = collection(list, id: \.id)
            doc.collections[CollectionName.pluginBundles] = items.mapValues { $0.filter { $0.key != pluginCookiesField } }
        }
        // 条目 id 用小写用户名，与 TGStore 的频道 id 一致
        if let list = portable.tgChannels { doc.collections[CollectionName.tgChannels] = collection(list) { $0.username.lowercased() } }
    }

    private static func portableScalars(_ portable: AppBackup.PortableData) -> [String: SyncValue] {
        var values: [String: SyncValue] = [:]
        if let flag = portable.adultUnlocked { values["adultUnlocked"] = .bool(flag) }
        if let flag = portable.adStripEnabled { values["adStripEnabled"] = .bool(flag) }
        if let flag = portable.music?.preferLXSource { values[preferLXField] = .bool(flag) }
        return values
    }

    // MARK: TVBox

    static func tvboxState(_ archive: AppBackup.Archive) -> [String: Any]? {
        guard let base64 = archive.tvboxFiles[tvboxStateFile], let data = Data(base64Encoded: base64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func addTVBox(_ state: [String: Any], to doc: inout SyncDoc) {
        var values: [String: SyncValue] = [:]
        for field in tvboxGroupFields {
            if let value = state[field] { values[field] = SyncValue(foundation: value) }
        }
        doc.groups[GroupName.tvbox] = SyncGroup(isComplete: false, values: values)
        doc.collections[CollectionName.tvboxRepos] = keyedItems(state[tvboxReposField] as? [Any] ?? [], idFields: ["id"])
        doc.collections[CollectionName.tvboxDepots] = keyedItems(state[tvboxDepotsField] as? [Any] ?? [], idFields: ["id"])
    }

    // MARK: Legado 书源

    static func legadoSources(_ archive: AppBackup.Archive) -> [Any]? {
        guard let base64 = archive.legadoSourcesBase64, let data = Data(base64Encoded: base64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [Any]
    }

    // MARK: 工具

    /// 条目 id：按顺序取第一个非空字符串字段。
    static func itemID(_ item: SyncItem, idFields: [String]) -> String? {
        for field in idFields {
            if let id = item[field]?.stringValue, !id.isEmpty { return id }
        }
        return nil
    }

    /// 原始 JSON 数组 → 以 id 为键的条目；同一 id 只取第一条。
    static func keyedItems(_ list: [Any], idFields: [String]) -> [String: SyncItem] {
        var out: [String: SyncItem] = [:]
        for raw in list {
            guard let item = SyncValue(foundation: raw).objectValue, let id = itemID(item, idFields: idFields) else { continue }
            if out[id] == nil { out[id] = item }
        }
        return out
    }

    static func collection<T: Encodable>(_ list: [T], id: (T) -> String) -> [String: SyncItem] {
        var out: [String: SyncItem] = [:]
        for element in list {
            let key = id(element)
            guard !key.isEmpty, out[key] == nil, let item = encodedObject(element) else { continue }
            out[key] = item
        }
        return out
    }

    static func encodedObject<T: Encodable>(_ value: T) -> [String: SyncValue]? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return SyncValue(jsonData: data)?.objectValue
    }
}

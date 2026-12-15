import Foundation

/// 一组标量设置。`isComplete` 表示这份数据是完整快照：云端缺少某个键即代表被删除。
struct SyncGroup: Equatable, Sendable {
    var isComplete: Bool
    var values: [String: SyncValue]
}

/// 集合里的一个条目：字段名 → 值。
typealias SyncItem = [String: SyncValue]
/// 集合名 → 条目 id → 删除时间（毫秒）。
typealias SyncTombstones = [String: [String: Int64]]

/// 参与三方合并的文档，结构与 `shared/sync/README.md`「文档模型」一致。
struct SyncDoc: Equatable, Sendable {
    var groups: [String: SyncGroup] = [:]
    var collections: [String: [String: SyncItem]] = [:]
    var tombstones: SyncTombstones = [:]
}

extension SyncDoc {
    /// 解析规格里的 JSON 形式：`{ groups: {g: {complete, values}}, collections, tombstones }`。
    init(json: [String: Any]) {
        let groupMap = json["groups"] as? [String: Any] ?? [:]
        for (name, raw) in groupMap {
            guard let group = raw as? [String: Any] else { continue }
            let values = (group["values"] as? [String: Any] ?? [:]).mapValues(SyncValue.init(foundation:))
            groups[name] = SyncGroup(isComplete: group["complete"] as? Bool ?? false, values: values)
        }
        let collectionMap = json["collections"] as? [String: [String: Any]] ?? [:]
        for (name, items) in collectionMap {
            collections[name] = items.compactMapValues { SyncValue(foundation: $0).objectValue }
        }
        let tombstoneMap = json["tombstones"] as? [String: [String: Any]] ?? [:]
        tombstones = tombstoneMap.mapValues { entries in entries.compactMapValues { ($0 as? NSNumber)?.int64Value } }
    }
}

/// 基线：值替换成规范化 JSON 的 SHA-256，只保存在本机。
struct SyncBase: Codable, Equatable, Sendable {
    var groups: [String: [String: String]] = [:]
    var collections: [String: [String: [String: String]]] = [:]
    var tombstones: SyncTombstones = [:]

    init(hashing doc: SyncDoc) {
        groups = doc.groups.mapValues { $0.values.mapValues(\.sha256) }
        collections = doc.collections.mapValues { items in items.mapValues { $0.mapValues(\.sha256) } }
        tombstones = doc.tombstones
    }
}

/// WebDAV 配置三方合并引擎（纯逻辑，规则见 `shared/sync/README.md`「规则」）。
struct SyncThreeWay {
    static let defaultTombstoneTtlMs: Int64 = 180 * 24 * 60 * 60 * 1000
    static let defaultTombstoneLimit = 500

    let nowMs: Int64
    var tombstoneTtlMs: Int64 = SyncThreeWay.defaultTombstoneTtlMs
    var tombstoneLimit: Int = SyncThreeWay.defaultTombstoneLimit

    /// 单个集合的三方输入；`base == nil` 表示没有基线。
    private struct CollectionInput {
        let local: [String: SyncItem]
        let base: [String: [String: String]]?
        let remote: [String: SyncItem]
        let remoteTombstones: [String: Int64]
    }

    private enum ItemOutcome {
        case keep(SyncItem)
        case drop
        case dropWithTombstone
    }

    func merge(local: SyncDoc, base: SyncBase?, remote: SyncDoc) -> SyncDoc {
        var out = SyncDoc()
        out.groups = mergeGroups(local: local, base: base, remote: remote)
        var added: SyncTombstones = [:]
        let names = Set(local.collections.keys).union(remote.collections.keys).union(base.map { Array($0.collections.keys) } ?? [])
        for name in names {
            let input = CollectionInput(
                local: local.collections[name] ?? [:],
                base: base.map { $0.collections[name] ?? [:] },
                remote: remote.collections[name] ?? [:],
                remoteTombstones: remote.tombstones[name] ?? [:]
            )
            let (items, deleted) = mergeCollection(input)
            if !items.isEmpty { out.collections[name] = items }
            if !deleted.isEmpty { added[name] = Dictionary(uniqueKeysWithValues: deleted.map { ($0, nowMs) }) }
        }
        out.tombstones = mergeTombstones([base?.tombstones ?? [:], remote.tombstones, added], live: out.collections)
        return out
    }

    // MARK: 标量

    private func mergeGroups(local: SyncDoc, base: SyncBase?, remote: SyncDoc) -> [String: SyncGroup] {
        var out: [String: SyncGroup] = [:]
        for name in Set(local.groups.keys).union(remote.groups.keys) {
            let localGroup = local.groups[name]
            let remoteGroup = remote.groups[name]
            let values = mergeGroup(local: localGroup, base: base.map { $0.groups[name] ?? [:] }, remote: remoteGroup)
            guard !values.isEmpty else { continue }
            let isComplete = remoteGroup?.isComplete ?? localGroup?.isComplete ?? false
            out[name] = SyncGroup(isComplete: isComplete, values: values)
        }
        return out
    }

    private func mergeGroup(local: SyncGroup?, base: [String: String]?, remote: SyncGroup?) -> [String: SyncValue] {
        let localValues = local?.values ?? [:]
        let remoteValues = remote?.values ?? [:]
        guard let base else { return localValues.merging(remoteValues) { _, remoteValue in remoteValue } }
        let isRemoteComplete = remote?.isComplete == true
        var out: [String: SyncValue] = [:]
        for key in Set(localValues.keys).union(remoteValues.keys) {
            let localValue = localValues[key]
            if !Self.matches(localValue, hash: base[key]) {
                out[key] = localValue
            } else if let remoteValue = remoteValues[key] {
                out[key] = remoteValue
            } else if !isRemoteComplete {
                out[key] = localValue
            }
        }
        return out
    }

    // MARK: 条目

    private func mergeCollection(_ input: CollectionInput) -> (items: [String: SyncItem], deleted: [String]) {
        var items: [String: SyncItem] = [:]
        var deleted: [String] = []
        let ids = Set(input.local.keys).union(input.remote.keys).union(input.base.map { Array($0.keys) } ?? [])
        for id in ids {
            switch mergeItem(id, input) {
            case .keep(let item): items[id] = item
            case .drop: break
            case .dropWithTombstone: deleted.append(id)
            }
        }
        return (items, deleted)
    }

    private func mergeItem(_ id: String, _ input: CollectionInput) -> ItemOutcome {
        let local = input.local[id]
        let remote = input.remote[id]
        let hasRemoteTombstone = input.remoteTombstones[id] != nil
        guard let base = input.base else {
            if let remote { return .keep(remote) }
            if hasRemoteTombstone { return .drop }
            return local.map(ItemOutcome.keep) ?? .drop
        }
        guard let baseItem = base[id] else {
            guard let local else { return remote.map(ItemOutcome.keep) ?? .drop }
            guard let remote else { return .keep(local) }
            return .keep(Self.mergeFields(local: local, base: [:], remote: remote))
        }
        guard let local else { return .dropWithTombstone }
        guard let remote else {
            return hasRemoteTombstone && Self.matches(local, hashes: baseItem) ? .drop : .keep(local)
        }
        return .keep(Self.mergeFields(local: local, base: baseItem, remote: remote))
    }

    private static func mergeFields(local: SyncItem, base: [String: String], remote: SyncItem) -> SyncItem {
        var out: SyncItem = [:]
        for field in Set(local.keys).union(remote.keys) {
            let localField = local[field]
            out[field] = matches(localField, hash: base[field]) ? (remote[field] ?? localField) : localField
        }
        return out
    }

    // MARK: 删除记录

    private func mergeTombstones(_ sources: [SyncTombstones], live: [String: [String: SyncItem]]) -> SyncTombstones {
        var all: SyncTombstones = [:]
        for source in sources {
            for (name, entries) in source {
                all[name, default: [:]].merge(entries) { max($0, $1) }
            }
        }
        let cutoff = nowMs - tombstoneTtlMs
        var out: SyncTombstones = [:]
        for (name, entries) in all {
            let liveItems = live[name] ?? [:]
            let kept = entries.filter { liveItems[$0.key] == nil && $0.value >= cutoff }
            let newest = kept.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(tombstoneLimit)
            if !newest.isEmpty { out[name] = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) }) }
        }
        return out
    }

    // MARK: 比较

    private static func matches(_ value: SyncValue?, hash: String?) -> Bool {
        value?.sha256 == hash
    }

    private static func matches(_ item: SyncItem, hashes: [String: String]) -> Bool {
        item.count == hashes.count && item.allSatisfy { hashes[$0.key] == $0.value.sha256 }
    }
}

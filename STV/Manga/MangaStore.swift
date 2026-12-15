import Foundation
import Combine

struct MangaProgress: Codable, Hashable {
    var item: MangaItem
    var chapterId: String
    var chapterTitle: String
    var chapterIndex: Int
    var page: Int
    var pageCount: Int
    var updatedAt: Date
}

/// Downloaded chapter: pages saved as files under Documents/Manga/<source>/<manga>/<chapter>/.
struct MangaOffline: Codable, Hashable {
    enum State: String, Codable { case running, done, failed }
    var item: MangaItem
    var chapter: MangaChapter
    var files: [String] = []
    var total: Int = 0
    var state: State = .running
    var error: String? = nil
}

/// LWW deletion tombstones for manga favorites so unfavoriting propagates across devices.
struct MangaFavMeta: Codable, Equatable {
    var added: [String: Int64] = [:]
    var deleted: [String: Int64] = [:]
}

/// LWW deletion tombstones for manga reading history so deleting history propagates across devices.
struct MangaProgressMeta: Codable, Equatable {
    var deleted: [String: Int64] = [:]
}

/// Favorites, reading progress and offline chapters (local only).
@MainActor
final class MangaStore: ObservableObject {
    static let shared = MangaStore()
    @Published private(set) var favorites: [MangaItem] = []
    private(set) var favMeta: MangaFavMeta = MangaFavMeta()
    @Published private(set) var progress: [String: MangaProgress] = [:]
    private(set) var progressMeta: MangaProgressMeta = MangaProgressMeta()
    @Published private(set) var offline: [String: MangaOffline] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private let d = UserDefaults.standard

    private init() {
        if MangaFixtures.provider != nil { return }   // DEBUG fixture runs: in-memory only
        favorites = load("stv.manga.favorites") ?? []
        favMeta = load("stv.manga.favMeta") ?? MangaFavMeta()
        progress = load("stv.manga.progress") ?? [:]
        progressMeta = load("stv.manga.progressMeta") ?? MangaProgressMeta()
        offline = (load("stv.manga.offline") as [String: MangaOffline]?)?.mapValues { var o = $0; if o.state == .running { o.state = .failed; o.error = "已中断" }; return o } ?? [:]
    }

    static func key(_ m: MangaItem, _ c: MangaChapter) -> String { m.id + "#" + c.chapterId }

    // MARK: Favorites / progress

    func isFavorite(_ m: MangaItem) -> Bool { favorites.contains { $0.id == m.id } }
    func toggleFavorite(_ m: MangaItem) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        if isFavorite(m) {
            let prevAdd = favMeta.added[m.id] ?? 0
            favorites.removeAll { $0.id == m.id }
            favMeta.added.removeValue(forKey: m.id)
            favMeta.deleted[m.id] = max(nowMs, prevAdd + 1, (favMeta.deleted[m.id] ?? 0) + 1)
        } else {
            let prevDel = favMeta.deleted[m.id] ?? 0
            favorites.insert(m, at: 0)
            favMeta.added[m.id] = max(nowMs, prevDel + 1)
            favMeta.deleted.removeValue(forKey: m.id)
        }
        if favMeta.deleted.count > 400 {
            let keep = favMeta.deleted.sorted { $0.value > $1.value }.prefix(400)
            favMeta.deleted = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        save(favorites, "stv.manga.favorites")
        save(favMeta, "stv.manga.favMeta")
    }

    func record(_ m: MangaItem, _ c: MangaChapter, page: Int, of n: Int) {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        let prevDel = progressMeta.deleted[m.id] ?? 0
        let tsMs = max(nowMs, prevDel + 1)
        progress[m.id] = MangaProgress(item: m, chapterId: c.chapterId, chapterTitle: c.title, chapterIndex: c.index, page: page, pageCount: n, updatedAt: Date(timeIntervalSince1970: Double(tsMs) / 1000.0))
        if prevDel > 0 {
            progressMeta.deleted.removeValue(forKey: m.id)
            save(progressMeta, "stv.manga.progressMeta")
        }
        save(progress, "stv.manga.progress")
    }

    func removeProgress(id: String) {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        let prevAt = progress[id].map { Int64(($0.updatedAt.timeIntervalSince1970 * 1000.0).rounded()) } ?? 0
        progress.removeValue(forKey: id)
        progressMeta.deleted[id] = max(nowMs, prevAt + 1, (progressMeta.deleted[id] ?? 0) + 1)
        trimProgressDeleted()
        save(progress, "stv.manga.progress")
        save(progressMeta, "stv.manga.progressMeta")
    }

    func removeProgress(_ item: MangaItem) { removeProgress(id: item.id) }

    func clearProgress(ids: [String]? = nil) {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        let targetIds = ids ?? Array(progress.keys)
        guard !targetIds.isEmpty else { return }
        for id in targetIds {
            let prevAt = progress[id].map { Int64(($0.updatedAt.timeIntervalSince1970 * 1000.0).rounded()) } ?? 0
            progress.removeValue(forKey: id)
            progressMeta.deleted[id] = max(nowMs, prevAt + 1, (progressMeta.deleted[id] ?? 0) + 1)
        }
        trimProgressDeleted()
        save(progress, "stv.manga.progress")
        save(progressMeta, "stv.manga.progressMeta")
    }

    private func trimProgressDeleted() {
        if progressMeta.deleted.count > 400 {
            let keep = progressMeta.deleted.sorted { $0.value > $1.value }.prefix(400)
            progressMeta.deleted = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    var recent: [MangaProgress] { progress.values.sorted { $0.updatedAt > $1.updatedAt } }

    func reloadFromDefaults() {
        favorites = load("stv.manga.favorites") ?? []
        favMeta = load("stv.manga.favMeta") ?? MangaFavMeta()
        progress = load("stv.manga.progress") ?? [:]
        progressMeta = load("stv.manga.progressMeta") ?? MangaProgressMeta()
    }

    nonisolated static func mergeProgress(
        local: [String: MangaProgress],
        localMeta: MangaProgressMeta,
        incoming: [String: MangaProgress],
        incomingMeta: MangaProgressMeta
    ) -> ([String: MangaProgress], MangaProgressMeta) {
        var deleted = localMeta.deleted
        for (k, v) in incomingMeta.deleted where v > (deleted[k] ?? 0) { deleted[k] = v }
        var merged = local
        for (id, p) in incoming {
            if let cur = merged[id] {
                if p.updatedAt >= cur.updatedAt { merged[id] = p }
            } else {
                merged[id] = p
            }
        }
        for (id, p) in Array(merged) {
            let atMs = Int64((p.updatedAt.timeIntervalSince1970 * 1000.0).rounded())
            let delMs = deleted[id] ?? 0
            if delMs > 0 && atMs <= delMs {
                merged.removeValue(forKey: id)
            } else if delMs > 0 && atMs > delMs {
                deleted.removeValue(forKey: id)
            }
        }
        let trimmedDeleted: [String: Int64] = deleted.count > 400
            ? Dictionary(uniqueKeysWithValues: deleted.sorted { $0.value > $1.value }.prefix(400).map { ($0.key, $0.value) })
            : deleted
        return (merged, MangaProgressMeta(deleted: trimmedDeleted))
    }

    nonisolated static func mergeFavorites(
        localItems: [MangaItem],
        localMeta: MangaFavMeta,
        incomingItems: [MangaItem],
        incomingMeta: MangaFavMeta
    ) -> ([MangaItem], MangaFavMeta) {
        var added = localMeta.added
        for (k, v) in incomingMeta.added where v > (added[k] ?? 0) { added[k] = v }
        var deleted = localMeta.deleted
        for (k, v) in incomingMeta.deleted where v > (deleted[k] ?? 0) { deleted[k] = v }
        var byId: [String: MangaItem] = [:]
        var order: [String] = []
        for m in incomingItems + localItems {
            if byId[m.id] == nil { byId[m.id] = m; order.append(m.id) }
        }
        var aliveIds: [String] = []
        for id in order {
            let a = added[id] ?? 0
            let d = deleted[id] ?? 0
            if d > 0 && a <= d { continue }
            if d > 0 && a > d { deleted.removeValue(forKey: id) }
            aliveIds.append(id)
        }
        aliveIds.sort { (added[$0] ?? 0) > (added[$1] ?? 0) }
        let aliveSet = Set(aliveIds)
        let trimmedAdded = added.filter { aliveSet.contains($0.key) }
        let trimmedDeleted: [String: Int64] = deleted.count > 400
            ? Dictionary(uniqueKeysWithValues: deleted.sorted { $0.value > $1.value }.prefix(400).map { ($0.key, $0.value) })
            : deleted
        return (aliveIds.compactMap { byId[$0] }, MangaFavMeta(added: trimmedAdded, deleted: trimmedDeleted))
    }

    // MARK: Offline chapters

    nonisolated static var root: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Manga", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    nonisolated static func dir(_ m: MangaItem, _ c: MangaChapter) -> URL {
        let safe = { (s: String) in String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }) }
        return root.appendingPathComponent(m.source.rawValue).appendingPathComponent(safe(m.mangaId)).appendingPathComponent(safe(c.chapterId))
    }

    func offlineState(_ m: MangaItem, _ c: MangaChapter) -> MangaOffline? { offline[Self.key(m, c)] }

    /// Local file URLs when the chapter is fully downloaded.
    func localPages(_ m: MangaItem, _ c: MangaChapter) -> [String]? {
        guard let o = offline[Self.key(m, c)], o.state == .done, !o.files.isEmpty else { return nil }
        let dir = Self.dir(m, c)
        return o.files.map { dir.appendingPathComponent($0).absoluteString }
    }

    func download(_ m: MangaItem, _ c: MangaChapter) {
        let k = Self.key(m, c)
        guard tasks[k] == nil, offline[k]?.state != .done else { return }
        offline[k] = MangaOffline(item: m, chapter: c)
        persistOffline()
        tasks[k] = Task {
            do {
                let p = m.source.provider
                let urls = try await p.pages(m, c)
                offline[k]?.total = urls.count
                let dir = Self.dir(m, c)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var files: [String] = []
                for (i, u) in urls.enumerated() {
                    try Task.checkCancellation()
                    let ext = u.hasPrefix(PluginMedia.scheme) ? "jpg" : URL(string: u)?.pathExtension.lowercased()
                    let name = String(format: "%04d.", i) + (ext.map { ["jpg", "jpeg", "png", "webp", "gif"].contains($0) ? $0 : "jpg" } ?? "jpg")
                    let dest = dir.appendingPathComponent(name)
                    if !FileManager.default.fileExists(atPath: dest.path) {
                        let data = u.hasPrefix(PluginMedia.scheme) ? try await PluginMedia.load(u) : try await MangaHTTP.get(u, headers: p.imageHeaders).0
                        try data.write(to: dest, options: .atomic)
                    }
                    files.append(name)
                    offline[k]?.files = files
                }
                offline[k]?.state = .done
            } catch is CancellationError {
                offline[k] = nil
            } catch {
                offline[k]?.state = .failed; offline[k]?.error = error.localizedDescription
            }
            tasks[k] = nil
            persistOffline()
        }
    }

    func deleteOffline(_ m: MangaItem, _ c: MangaChapter) {
        let k = Self.key(m, c)
        tasks.removeValue(forKey: k)?.cancel()
        try? FileManager.default.removeItem(at: Self.dir(m, c))
        offline[k] = nil
        persistOffline()
    }

    var offlineList: [MangaOffline] { offline.values.sorted { ($0.item.title, $0.chapter.index) < ($1.item.title, $1.chapter.index) } }

    private func persistOffline() { save(offline, "stv.manga.offline") }
    private func load<T: Decodable>(_ k: String) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func save<T: Encodable>(_ v: T, _ k: String) { if MangaFixtures.provider != nil { return }; if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: k) } }
}

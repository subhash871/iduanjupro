import Foundation
import SwiftUI
import CQuickJS
import Security

// MARK: - MusicFree Plugin Models (100% Serverless Local Sandbox)

struct MusicFreePluginConfig: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var version: String
    var author: String
    var srcUrl: String?
    var sourceURL: String?
    var script: String
    var enabled: Bool
    var capabilities: [String]
    var supportedSearchType: [String]
    var addedAt: Date
    var lastError: String?

    var pluginID: String { "mf:\(id)" }

    func supports(_ cap: String) -> Bool {
        capabilities.contains(cap)
    }

    var capabilityBadges: [String] {
        let map: [(String, String)] = [
            ("search", "搜歌"),
            ("topLists", "榜单"),
            ("recommendSheets", "歌单"),
            ("mediaSource", "播放"),
            ("lyric", "歌词"),
        ]
        return map.compactMap { capabilities.contains($0.0) ? $0.1 : nil }
    }
}

struct MusicFreeSubscription: Identifiable, Codable, Hashable {
    var id: String
    var url: String
    var name: String
    var updatedAt: Date
    var pluginCount: Int
}

struct MusicFreeImportSummary {
    var plugins: [MusicFreePluginConfig]
    var subscription: MusicFreeSubscription?
    var failedCount: Int
}

enum MusicFreeError: LocalizedError {
    case invalidScript(String)
    case network(String)
    case runtime(String)

    var errorDescription: String? {
        switch self {
        case .invalidScript(let m): return m
        case .network(let m): return m
        case .runtime(let m): return m
        }
    }
}

// MARK: - Store

@MainActor
final class MusicFreePluginStore: ObservableObject {
    static let shared = MusicFreePluginStore()

    @Published private(set) var plugins: [MusicFreePluginConfig] = []
    @Published private(set) var subscriptions: [MusicFreeSubscription] = []

    private nonisolated static var pluginsFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MusicFreePlugins.json")
    }

    private nonisolated static var subsFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MusicFreeSubscriptions.json")
    }

    private init() {
        plugins = Self.loadFromDisk(Self.pluginsFileURL, as: [MusicFreePluginConfig].self) ?? []
        subscriptions = Self.loadFromDisk(Self.subsFileURL, as: [MusicFreeSubscription].self) ?? []
    }

    func reloadFromDisk() {
        plugins = Self.loadFromDisk(Self.pluginsFileURL, as: [MusicFreePluginConfig].self) ?? []
        subscriptions = Self.loadFromDisk(Self.subsFileURL, as: [MusicFreeSubscription].self) ?? []
    }

    func mergeFromSync(_ incomingPlugins: [MusicFreePluginConfig], subscriptions incomingSubs: [MusicFreeSubscription]) {
        var changed = false
        for inc in incomingPlugins where !inc.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let effUrl = inc.sourceURL ?? inc.srcUrl
            if let idx = plugins.firstIndex(where: {
                $0.id == inc.id
                    || (!(effUrl ?? "").isEmpty && ($0.sourceURL == effUrl || $0.srcUrl == effUrl))
                    || $0.name.lowercased() == inc.name.lowercased()
            }) {
                if inc.addedAt > plugins[idx].addedAt {
                    plugins[idx] = inc
                    changed = true
                }
            } else {
                plugins.append(inc)
                changed = true
            }
        }
        for sub in incomingSubs where !sub.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let idx = subscriptions.firstIndex(where: { $0.url == sub.url }) {
                if sub.updatedAt > subscriptions[idx].updatedAt {
                    subscriptions[idx] = sub
                    changed = true
                }
            } else {
                subscriptions.append(sub)
                changed = true
            }
        }
        if changed { persist() }
    }

    private nonisolated static func loadFromDisk<T: Decodable>(_ url: URL, as type: T.Type) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }

    private func persist() {
        let fm = FileManager.default
        let dir = Self.pluginsFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(plugins) { try? d.write(to: Self.pluginsFileURL, options: .atomic) }
        if let d = try? JSONEncoder().encode(subscriptions) { try? d.write(to: Self.subsFileURL, options: .atomic) }
    }

    nonisolated static func enabledPluginsSync(capability: String? = nil) -> [MusicFreePluginConfig] {
        let all = loadFromDisk(pluginsFileURL, as: [MusicFreePluginConfig].self) ?? []
        return all.filter { cfg in
            cfg.enabled && (capability == nil || cfg.capabilities.contains(capability!))
        }
    }

    nonisolated static func pluginSync(forPluginID pid: String) -> MusicFreePluginConfig? {
        let rawId = pid.hasPrefix("mf:") ? String(pid.dropFirst(3)) : pid
        let all = loadFromDisk(pluginsFileURL, as: [MusicFreePluginConfig].self) ?? []
        return all.first { $0.id == rawId }
    }

    nonisolated static func displayNameSync(forPluginID pid: String) -> String? {
        pluginSync(forPluginID: pid)?.name
    }

    func enabledPlugins(capability: String? = nil) -> [MusicFreePluginConfig] {
        plugins.filter { cfg in
            cfg.enabled && (capability == nil || cfg.capabilities.contains(capability!))
        }
    }

    func plugin(forPluginID pid: String) -> MusicFreePluginConfig? {
        let rawId = pid.hasPrefix("mf:") ? String(pid.dropFirst(3)) : pid
        return plugins.first { $0.id == rawId }
    }

    /// Smart URL importer: accepts EITHER a single MusicFree `.js` plugin OR a MusicFree `plugins.json` subscription!
    @discardableResult
    func importFromURL(_ urlStr: String) async throws -> MusicFreeImportSummary {
        let trimmed = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw MusicFreeError.network("请输入有效的 http/https 链接")
        }
        guard !LXMusicRuntime.isBlockedHost(url.host ?? "") else {
            throw MusicFreeError.network("禁止从本机或内网地址导入插件")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw MusicFreeError.network("下载失败：\(error.localizedDescription)")
        }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw MusicFreeError.network("下载失败（HTTP \(code)）")
        }
        guard data.count <= 4 * 1024 * 1024 else {
            throw MusicFreeError.invalidScript("文件过大（上限 4 MB）")
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

        // Check if this is a MusicFree `plugins.json` subscription
        if text.hasPrefix("{") || text.hasPrefix("["),
           let json = try? JSONSerialization.jsonObject(with: data) {
            if let dict = json as? [String: Any], let arr = dict["plugins"] as? [[String: Any]] {
                let subName = (dict["desc"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? url.host
                    ?? "MusicFree 订阅"
                return try await importSubscriptionEntries(arr, subURL: trimmed, subName: subName)
            }
            if let arr = json as? [[String: Any]], arr.first?["url"] is String {
                return try await importSubscriptionEntries(arr, subURL: trimmed, subName: url.host ?? "MusicFree 订阅")
            }
        }

        let fallback = url.deletingPathExtension().lastPathComponent
        let cfg = try await importScript(text, sourceURL: trimmed, fallbackName: fallback.isEmpty ? "MusicFree 插件" : fallback)
        return MusicFreeImportSummary(plugins: [cfg], subscription: nil, failedCount: 0)
    }

    private func importSubscriptionEntries(
        _ entries: [[String: Any]],
        subURL: String,
        subName: String
    ) async throws -> MusicFreeImportSummary {
        var imported: [MusicFreePluginConfig] = []
        var failed = 0
        for item in entries.prefix(30) {
            guard let rawUrl = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let u = URL(string: rawUrl),
                  let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  !LXMusicRuntime.isBlockedHost(u.host ?? "") else {
                failed += 1
                continue
            }
            let fallbackName = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "MusicFree 插件"
            do {
                var req = URLRequest(url: u, timeoutInterval: 15)
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
                let (d, r) = try await URLSession.shared.data(for: req)
                guard let http = r as? HTTPURLResponse, (200..<300).contains(http.statusCode), d.count <= 2 * 1024 * 1024 else {
                    failed += 1
                    continue
                }
                let script = String(decoding: d, as: UTF8.self)
                let cfg = try await importScript(script, sourceURL: rawUrl, fallbackName: fallbackName)
                imported.append(cfg)
            } catch {
                failed += 1
            }
        }
        guard !imported.isEmpty else {
            throw MusicFreeError.invalidScript("订阅中未能成功导入任何有效 MusicFree 插件（失败 \(failed) 个）")
        }
        let sub = MusicFreeSubscription(
            id: subscriptions.first(where: { $0.url == subURL })?.id ?? UUID().uuidString,
            url: subURL,
            name: String(subName.prefix(40)),
            updatedAt: Date(),
            pluginCount: imported.count
        )
        if let idx = subscriptions.firstIndex(where: { $0.url == subURL }) {
            subscriptions[idx] = sub
        } else {
            subscriptions.insert(sub, at: 0)
        }
        persist()
        return MusicFreeImportSummary(plugins: imported, subscription: sub, failedCount: failed)
    }

    @discardableResult
    func importScript(_ script: String, sourceURL: String? = nil, fallbackName: String = "MusicFree 插件") async throws -> MusicFreePluginConfig {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MusicFreeError.invalidScript("脚本内容为空")
        }
        guard trimmed.utf8.count <= 2 * 1024 * 1024 else {
            throw MusicFreeError.invalidScript("脚本体积过大（上限 2 MB）")
        }
        let probe = try await MusicFreeRuntime.probe(script: trimmed, fallbackName: fallbackName)
        let effectiveURL = sourceURL ?? probe.srcUrl
        let existingIdx = plugins.firstIndex {
            (!(effectiveURL ?? "").isEmpty && $0.sourceURL == effectiveURL)
                || ($0.name.lowercased() == probe.platform.lowercased())
        }
        let cfg = MusicFreePluginConfig(
            id: existingIdx.map { plugins[$0].id } ?? UUID().uuidString,
            name: probe.platform,
            version: probe.version,
            author: probe.author,
            srcUrl: probe.srcUrl,
            sourceURL: effectiveURL,
            script: trimmed,
            enabled: existingIdx.map { plugins[$0].enabled } ?? true,
            capabilities: probe.capabilities,
            supportedSearchType: probe.supportedSearchType,
            addedAt: Date(),
            lastError: nil
        )
        if let idx = existingIdx {
            plugins[idx] = cfg
        } else {
            plugins.insert(cfg, at: 0)
        }
        persist()
        return cfg
    }

    func refresh(_ cfg: MusicFreePluginConfig) async throws -> MusicFreePluginConfig {
        guard let urlStr = cfg.sourceURL ?? cfg.srcUrl, !urlStr.isEmpty else {
            throw MusicFreeError.network("该插件为本地导入，没有可更新的源链接")
        }
        let summary = try await importFromURL(urlStr)
        guard let first = summary.plugins.first else {
            throw MusicFreeError.invalidScript("更新失败")
        }
        return first
    }

    func refreshSubscription(_ sub: MusicFreeSubscription) async throws -> MusicFreeImportSummary {
        try await importFromURL(sub.url)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[i].enabled = on
        persist()
    }

    func promote(_ id: String) {
        guard let i = plugins.firstIndex(where: { $0.id == id }), i > 0 else { return }
        let item = plugins.remove(at: i)
        plugins.insert(item, at: 0)
        persist()
    }

    func remove(_ id: String) {
        plugins.removeAll { $0.id == id }
        persist()
    }

    func removeSubscription(_ id: String) {
        subscriptions.removeAll { $0.id == id }
        persist()
    }
}

// MARK: - QuickJS Sandbox Runtime for MusicFree Plugins

enum MusicFreeRuntime {
    private static let memoryLimit: Int = 64 << 20
    private static let stackLimit: Int = 4 << 20

    struct ProbeResult {
        var platform: String
        var version: String
        var author: String
        var srcUrl: String?
        var capabilities: [String]
        var supportedSearchType: [String]
    }

    static func inferLXPlatform(from platformName: String) -> String? {
        let s = platformName.lowercased()
        if s.contains("网易") || s.contains("netease") || s == "wy" { return "wy" }
        if s.contains("qq") || s == "tx" { return "tx" }
        if s.contains("酷狗") || s.contains("kugou") || s == "kg" { return "kg" }
        if s.contains("酷我") || s.contains("kuwo") || s == "kw" { return "kw" }
        if s.contains("咪咕") || s.contains("migu") || s == "mg" { return "mg" }
        if s.contains("汽水") || s.contains("qishui") || s == "qs" { return "qs" }
        return nil
    }

    static func qualityCandidates(for quality: MusicAudioQuality) -> [String] {
        switch quality {
        case .hires: return ["super", "high", "standard", "low"]
        case .lossless: return ["super", "high", "standard", "low"]
        case .exhigh: return ["high", "standard", "low"]
        case .standard: return ["standard", "low", "high"]
        }
    }

    static func qualityLabel(_ q: String, pluginName: String) -> String {
        let tier: String = switch q.lowercased() {
        case "super": "无损 / 超高"
        case "high": "高品 320k"
        case "standard": "标准"
        case "low": "流畅"
        default: q
        }
        return "\(tier) · \(pluginName)"
    }

    static func probe(script: String, fallbackName: String = "MusicFree 插件") async throws -> ProbeResult {
        let raw = try await runJS(script: script, invokeExpr: "globalThis.__mfProbe()", timeout: 10)
        guard let dict = raw as? [String: Any] else {
            throw MusicFreeError.invalidScript("脚本未导出有效的 MusicFree 插件对象（需使用 module.exports = { platform, ... }）")
        }
        let caps = (dict["capabilities"] as? [String]) ?? []
        guard !caps.isEmpty else {
            throw MusicFreeError.invalidScript("未检测到标准 MusicFree 接口（至少需要 search / getMediaSource / getTopLists / getRecommendSheetsByTag / getLyric 之一）")
        }
        let rawPlatform = (dict["platform"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let platform = rawPlatform.isEmpty ? fallbackName : rawPlatform
        let version = ((dict["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "1.0.0"
        let author = (dict["author"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let srcUrl = ((dict["srcUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let searchTypes = (dict["supportedSearchType"] as? [String]) ?? ["music"]
        return ProbeResult(
            platform: platform,
            version: version,
            author: author,
            srcUrl: srcUrl,
            capabilities: caps,
            supportedSearchType: searchTypes
        )
    }

    static func search(cfg: MusicFreePluginConfig, query: String, page: Int = 1, limit: Int = 18) async -> [MusicTrack] {
        guard cfg.supports("search") else { return [] }
        guard let qJSON = encodeJSON(query) else { return [] }
        guard let raw = try? await runJS(script: cfg.script, invokeExpr: "globalThis.__mfSearch(\(qJSON), \(page))", timeout: 15),
              let dict = raw as? [String: Any],
              let list = dict["data"] as? [[String: Any]] else { return [] }
        return list.prefix(limit).compactMap { toTrack($0, cfg: cfg) }
    }

    static func fetchCharts(cfg: MusicFreePluginConfig, maxBoards: Int = 4) async -> [MusicChart] {
        guard cfg.supports("topLists") else { return [] }
        guard let raw = try? await runJS(script: cfg.script, invokeExpr: "globalThis.__mfCharts(\(maxBoards))", timeout: 22),
              let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            let board = (item["board"] as? [String: Any]) ?? [:]
            let name = ((board["title"] as? String) ?? (board["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tracksRaw = (item["tracks"] as? [[String: Any]]) ?? []
            let tracks = tracksRaw.prefix(30).compactMap { toTrack($0, cfg: cfg) }
            guard !name.isEmpty, !tracks.isEmpty else { return nil }
            let rawId = board["id"].map { "\($0)" } ?? name
            let cover = httpsURL((board["coverImg"] as? String) ?? (board["artwork"] as? String) ?? "")
            let covers = ([cover] + tracks.prefix(3).map(\.coverURL)).filter { !$0.isEmpty }
            let desc = (board["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return MusicChart(
                id: "mf:\(cfg.id):\(rawId)",
                source: .plugin,
                name: name,
                updateFrequency: desc.isEmpty ? cfg.name : desc,
                updatedLabel: "\(cfg.name) · 实时榜单",
                coverURLs: Array(covers.prefix(3)),
                previewTracks: Array(tracks.prefix(3)),
                tracks: tracks,
                pluginId: cfg.pluginID
            )
        }
    }

    static func fetchRecommendedPlaylists(cfg: MusicFreePluginConfig, limit: Int = 10) async -> [MusicPlaylist] {
        guard cfg.supports("recommendSheets") else { return [] }
        guard let raw = try? await runJS(script: cfg.script, invokeExpr: "globalThis.__mfRecommendSheets(\(limit))", timeout: 18),
              let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { sheet in
            let title = ((sheet["title"] as? String) ?? (sheet["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let rawId = sheet["id"].map { "\($0)" } ?? UUID().uuidString
            let sheetJSON = encodeJSON(sheet) ?? rawId
            let cover = httpsURL((sheet["artwork"] as? String) ?? (sheet["coverImg"] as? String) ?? "")
            let count = (sheet["worksNum"] as? Int) ?? (sheet["worksNums"] as? Int) ?? 0
            let playCnt = (sheet["playCount"] as? NSNumber)?.doubleValue ?? 0
            let playText = playCnt >= 10000 ? "\(Int(playCnt / 10000))万" : ""
            return MusicPlaylist(
                id: "mf:\(cfg.id):sheet:\(rawId)",
                name: title,
                subtitle: (sheet["artist"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(cfg.name)推荐歌单",
                createdAt: Date(),
                tracks: [],
                coverURL: cover.isEmpty ? nil : cover,
                source: .plugin,
                remoteId: sheetJSON,
                trackCountHint: count > 0 ? count : nil,
                playCountText: playText.isEmpty ? nil : playText,
                isSubscribed: nil,
                pluginId: cfg.pluginID
            )
        }
    }

    static func fetchPlaylistTracks(cfg: MusicFreePluginConfig, sheetPayload: String) async -> [MusicTrack] {
        guard let argJSON = encodeJSON(sheetPayload) else { return [] }
        guard let raw = try? await runJS(script: cfg.script, invokeExpr: "globalThis.__mfSheetInfo(\(argJSON))", timeout: 18),
              let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { toTrack($0, cfg: cfg) }
    }

    static func resolveAudio(
        cfg: MusicFreePluginConfig,
        track: MusicTrack,
        preferredQuality: MusicAudioQuality
    ) async -> MusicProviderHub.ResolvedAudio? {
        guard cfg.supports("mediaSource") else { return nil }
        let rawObj = rawMusicItemObject(for: track, cfg: cfg)
        let tiers = qualityCandidates(for: preferredQuality)
        guard let itemJSON = encodeJSON(rawObj), let tiersJSON = encodeJSON(tiers) else { return nil }
        guard let raw = try? await runJS(
            script: cfg.script,
            invokeExpr: "globalThis.__mfMediaSource(\(itemJSON), \(tiersJSON))",
            timeout: 18
        ), let dict = raw as? [String: Any] else { return nil }
        let urlStr = ((dict["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard urlStr.hasPrefix("http://") || urlStr.hasPrefix("https://"),
              let url = URL(string: urlStr),
              !LXMusicRuntime.isBlockedHost(url.host ?? "") else { return nil }
        var headers: [String: String] = [:]
        if let h = dict["headers"] as? [String: Any] {
            for (k, v) in h { headers[k] = "\(v)" }
        }
        if let ua = dict["userAgent"] as? String, !ua.isEmpty, headers["User-Agent"] == nil {
            headers["User-Agent"] = ua
        }
        let q = (dict["quality"] as? String) ?? "standard"
        return MusicProviderHub.ResolvedAudio(
            url: url,
            headers: headers,
            qualityLabel: qualityLabel(q, pluginName: cfg.name),
            entitlement: .full,
            actualSource: .plugin,
            isCached: false
        )
    }

    static func resolveLyrics(cfg: MusicFreePluginConfig, track: MusicTrack) async -> [MusicLyricLine] {
        guard cfg.supports("lyric") else { return [] }
        let rawObj = rawMusicItemObject(for: track, cfg: cfg)
        guard let itemJSON = encodeJSON(rawObj) else { return [] }
        guard let raw = try? await runJS(
            script: cfg.script,
            invokeExpr: "globalThis.__mfLyric(\(itemJSON))",
            timeout: 12
        ) else { return [] }
        if let dict = raw as? [String: Any] {
            let main = (dict["rawLrc"] as? String) ?? (dict["lyric"] as? String) ?? ""
            let trans = ((dict["translation"] as? String) ?? (dict["tlyric"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
            if !main.isEmpty {
                return MusicLyricsParser.parse(lrc: main, translation: trans?.isEmpty == true ? nil : trans)
            }
        } else if let str = raw as? String, !str.isEmpty {
            return MusicLyricsParser.parse(lrc: str)
        }
        return []
    }

    // MARK: - Normalization Helpers

    private static func rawMusicItemObject(for track: MusicTrack, cfg: MusicFreePluginConfig) -> [String: Any] {
        if let raw = track.mfRawItemJSON,
           let d = raw.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            return obj
        }
        return [
            "id": track.sourceId,
            "platform": cfg.name,
            "title": track.title,
            "artist": track.artist,
            "album": track.album,
            "artwork": track.coverURL,
            "duration": Int(track.durationSec),
        ]
    }

    private static func toTrack(_ item: [String: Any], cfg: MusicFreePluginConfig) -> MusicTrack? {
        let sid = item["id"].map { "\($0)" }?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (item["bvid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        let title = ((item["title"] as? String) ?? (item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty, !title.isEmpty else { return nil }
        let artist = ((item["artist"] as? String) ?? (item["singer"] as? String) ?? "未知歌手").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = ((item["album"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cover = httpsURL((item["artwork"] as? String) ?? (item["coverImg"] as? String) ?? (item["pic"] as? String) ?? "")
        let rawDur = (item["duration"] as? NSNumber)?.doubleValue ?? 210
        let durSec = rawDur > 36000 ? rawDur / 1000.0 : rawDur
        let rawJSON = encodeJSON(item)
        let extraHash = (item["hash"] as? String) ?? (item["songmid"] as? String)
        let directURL = (item["url"] as? String).flatMap { ($0.hasPrefix("http://") || $0.hasPrefix("https://")) ? $0 : nil }
        return MusicTrack(
            id: "mf:\(cfg.id):\(sid)",
            source: .plugin,
            sourceId: sid,
            title: title,
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: album,
            coverURL: cover,
            durationSec: max(15, durSec),
            qualityLabel: cfg.name,
            entitlement: .full,
            streamURL: directURL,
            pluginId: cfg.pluginID,
            extraHash: extraHash,
            lxPlatform: inferLXPlatform(from: cfg.name),
            mfRawItemJSON: rawJSON
        )
    }

    private static func httpsURL(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("//") { return "https:\(t)" }
        if t.hasPrefix("http://") { return "https://" + t.dropFirst(7) }
        return t
    }

    private static func encodeJSON(_ obj: Any) -> String? {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: - Isolated QuickJS Host Bridge

    private final class HostBridge {
        var requestCount = 0
        static let maxRequests = 24

        func handle(_ name: String, _ argsJSON: String) throws -> String? {
            let args = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8), options: [.fragmentsAllowed])) as? [String: Any] ?? [:]
            func str(_ k: String) -> String { args[k] as? String ?? (args[k].map { "\($0)" } ?? "") }
            func jsonOut(_ v: Any) throws -> String {
                let d = try JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])
                return String(decoding: d, as: UTF8.self)
            }

            switch name {
            case "b64.enc":
                let data = try PluginCrypto.decode(str("text"), str("enc"))
                return try jsonOut(data.base64EncodedString())
            case "b64.dec":
                let data = try PluginCrypto.decode(str("b64"), "base64")
                return try jsonOut(try PluginCrypto.encode(data, str("enc")))
            case "crypto.hash":
                let data = try PluginCrypto.decode(str("data"), str("inEnc"))
                let out = try PluginCrypto.hash(alg: str("alg"), data)
                return try jsonOut(out.base64EncodedString())
            case "crypto.hmac":
                let data = try PluginCrypto.decode(str("data"), str("inEnc"))
                let key = try PluginCrypto.decode(str("key"), str("keyEnc"))
                let out = try PluginCrypto.hmac(alg: str("alg"), key: key, data)
                return try jsonOut(out.base64EncodedString())
            case "crypto.randomBytes":
                let size = min(max(1, args["size"] as? Int ?? 16), 4096)
                var bytes = [UInt8](repeating: 0, count: size)
                _ = SecRandomCopyBytes(kSecRandomDefault, size, &bytes)
                return try jsonOut(Data(bytes).base64EncodedString())
            case "crypto.aes":
                let encrypt = str("op") != "decrypt"
                let rawMode = str("mode").lowercased()
                let mode = rawMode.contains("ecb") ? "ecb" : rawMode.contains("ctr") ? "ctr" : rawMode.contains("gcm") ? "gcm" : "cbc"
                let data = try PluginCrypto.decode(str("data"), "base64")
                let key = try PluginCrypto.decode(str("key"), "base64")
                let ivStr = str("iv")
                let iv = ivStr.isEmpty ? nil : try PluginCrypto.decode(ivStr, "base64")
                let pad = (args["padding"] as? Bool) ?? true
                let res = try PluginCrypto.aes(encrypt: encrypt, mode: mode, key: key, iv: iv, data: data, padding: pad)
                return try jsonOut(res.base64EncodedString())
            case "http":
                requestCount += 1
                guard requestCount <= Self.maxRequests else {
                    return try jsonOut(["error": "单次调用网络请求次数超限"])
                }
                return try jsonOut(performSyncHTTP(args))
            default:
                throw MusicFreeError.runtime("不支持的 MusicFree 宿主能力：\(name)")
            }
        }

        private func performSyncHTTP(_ args: [String: Any]) -> [String: Any] {
            let urlStr = (args["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: urlStr),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                return ["error": "无效请求地址"]
            }
            guard !LXMusicRuntime.isBlockedHost(url.host ?? "") else {
                return ["error": "禁止访问本机或内网地址"]
            }
            let timeoutSec = min(max(3.0, (args["timeout"] as? Double ?? 12000.0) / 1000.0), 20.0)
            var req = URLRequest(url: url, timeoutInterval: timeoutSec)
            req.httpMethod = (args["method"] as? String ?? "GET").uppercased()
            if let hdrs = args["headers"] as? [String: Any] {
                for (k, v) in hdrs where !(v is NSNull) {
                    req.setValue("\(v)", forHTTPHeaderField: k)
                }
            }
            if req.value(forHTTPHeaderField: "User-Agent") == nil {
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
            }
            if let body = args["body"], !(body is NSNull) {
                if let s = body as? String {
                    req.httpBody = Data(s.utf8)
                } else if let d = try? JSONSerialization.data(withJSONObject: body) {
                    req.httpBody = d
                    if req.value(forHTTPHeaderField: "Content-Type") == nil {
                        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                    }
                }
            }

            let sem = DispatchSemaphore(value: 0)
            var result: [String: Any] = ["error": "请求超时"]
            let task = URLSession.shared.dataTask(with: req) { data, resp, err in
                defer { sem.signal() }
                if let err {
                    result = ["error": err.localizedDescription]
                    return
                }
                let http = resp as? HTTPURLResponse
                if let finalHost = http?.url?.host, LXMusicRuntime.isBlockedHost(finalHost) {
                    result = ["error": "重定向到受限地址"]
                    return
                }
                var headers: [String: String] = [:]
                for (k, v) in http?.allHeaderFields ?? [:] {
                    headers["\(k)".lowercased()] = "\(v)"
                }
                let rawText = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                result = [
                    "status": http?.statusCode ?? 0,
                    "statusText": HTTPURLResponse.localizedString(forStatusCode: http?.statusCode ?? 0),
                    "headers": headers,
                    "body": rawText,
                ]
            }
            task.resume()
            if sem.wait(timeout: .now() + timeoutSec + 1.0) == .timedOut {
                task.cancel()
            }
            return result
        }
    }

    private static let hostCallback: idj_host_fn = { opaque, namePtr, argsPtr, isError in
        guard let opaque, let namePtr else { return nil }
        let bridge = Unmanaged<HostBridge>.fromOpaque(opaque).takeUnretainedValue()
        let name = String(cString: namePtr)
        let args = argsPtr.map { String(cString: $0) } ?? "{}"
        do {
            let out = try bridge.handle(name, args)
            return out.map { strdup($0) }
        } catch {
            isError?.pointee = 1
            let payload = ["code": "E_MF", "message": error.localizedDescription]
            let s = (try? JSONSerialization.data(withJSONObject: payload)).map { String(decoding: $0, as: UTF8.self) }
                ?? #"{"code":"E_MF","message":"host error"}"#
            return strdup(s)
        }
    }

    /// Full CommonJS + MusicFree dependency prelude (`axios`, `cheerio`, `crypto-js`, `dayjs`, `he`, `qs`, `big-integer`, `buffer`, `url`).
    private static let preludeJS: String = #"""
(function(g) {
  function mfCall(name, args) {
    return JSON.parse(g.__host(name, JSON.stringify(args || {})));
  }
  function bytesFromAny(obj) {
    if (obj instanceof Uint8Array) return obj;
    if (ArrayBuffer.isView(obj)) return new Uint8Array(obj.buffer, obj.byteOffset, obj.byteLength);
    if (obj instanceof ArrayBuffer) return new Uint8Array(obj);
    if (Array.isArray(obj)) return new Uint8Array(obj);
    return new Uint8Array(0);
  }
  function toBase64(data) {
    if (typeof data === 'string') return mfCall('b64.enc', { text: data, enc: 'utf8' });
    const u8 = bytesFromAny(data);
    let bin = '';
    for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
    return mfCall('b64.enc', { text: bin, enc: 'latin1' });
  }
  function fromBase64(b64) {
    const bin = mfCall('b64.dec', { b64: String(b64 || ''), enc: 'latin1' });
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i) & 0xff;
    out.toString = (fmt) => bufToString(out, fmt);
    return out;
  }
  function bufFrom(data, encoding) {
    if (data instanceof Uint8Array || Array.isArray(data)) {
      const c = new Uint8Array(data);
      c.toString = (fmt) => bufToString(c, fmt);
      return c;
    }
    const enc = String(encoding || 'utf8').toLowerCase();
    return fromBase64(mfCall('b64.enc', { text: String(data || ''), enc: enc === 'utf-8' ? 'utf8' : enc }));
  }
  function bufToString(buf, format) {
    const enc = String(format || 'utf8').toLowerCase();
    const b64 = toBase64(buf);
    if (enc === 'base64') return b64;
    return mfCall('b64.dec', { b64: b64, enc: enc === 'utf-8' ? 'utf8' : enc });
  }
  if (typeof g.window === 'undefined') g.window = g;
  if (typeof g.self === 'undefined') g.self = g;
  if (typeof g.global === 'undefined') g.global = g;
  if (typeof g.process === 'undefined') g.process = { env: {}, platform: 'ios', nextTick: (fn) => Promise.resolve().then(fn) };
  if (typeof g.Buffer === 'undefined') {
    g.Buffer = {
      from: (d, e) => bufFrom(d, e),
      alloc: (n, fill) => { const u = new Uint8Array(Number(n) || 0); if (fill !== undefined) u.fill(Number(fill) || 0); u.toString = (f) => bufToString(u, f); return u; },
      byteLength: (d, e) => bufFrom(d, e).length,
      isBuffer: (x) => x instanceof Uint8Array,
      concat: (list) => {
        const total = list.reduce((a, b) => a + b.length, 0);
        const out = new Uint8Array(total);
        let off = 0;
        for (const b of list) { out.set(b, off); off += b.length; }
        out.toString = (f) => bufToString(out, f);
        return out;
      },
    };
  }
  if (typeof g.atob === 'undefined') g.atob = (s) => mfCall('b64.dec', { b64: String(s || ''), enc: 'latin1' });
  if (typeof g.btoa === 'undefined') g.btoa = (s) => mfCall('b64.enc', { text: String(s || ''), enc: 'latin1' });
  if (typeof g.console === 'undefined') g.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
  if (typeof g.setTimeout === 'undefined') {
    let tid = 1; const live = new Set();
    g.setTimeout = (fn, ms) => { const id = tid++; if ((Number(ms) || 0) < 1000) { live.add(id); Promise.resolve().then(() => { if (live.delete(id) && typeof fn === 'function') fn(); }); } return id; };
    g.clearTimeout = (id) => { live.delete(id); };
    g.setInterval = () => tid++;
    g.clearInterval = () => {};
  }
  if (typeof g.URLSearchParams === 'undefined') {
    g.URLSearchParams = function URLSearchParams(init) {
      this._p = [];
      if (typeof init === 'string') {
        const s = init.startsWith('?') ? init.slice(1) : init;
        if (s) for (const part of s.split('&')) {
          const i = part.indexOf('=');
          const k = decodeURIComponent((i >= 0 ? part.slice(0, i) : part).replace(/\+/g, ' '));
          const v = decodeURIComponent((i >= 0 ? part.slice(i + 1) : '').replace(/\+/g, ' '));
          this._p.push([k, v]);
        }
      } else if (init && typeof init === 'object') {
        for (const k of Object.keys(init)) if (init[k] !== undefined && init[k] !== null) this._p.push([k, String(init[k])]);
      }
    };
    g.URLSearchParams.prototype.append = function(k, v) { this._p.push([String(k), String(v)]); };
    g.URLSearchParams.prototype.set = function(k, v) { this.delete(k); this._p.push([String(k), String(v)]); };
    g.URLSearchParams.prototype.get = function(k) { const f = this._p.find((x) => x[0] === String(k)); return f ? f[1] : null; };
    g.URLSearchParams.prototype.delete = function(k) { this._p = this._p.filter((x) => x[0] !== String(k)); };
    g.URLSearchParams.prototype.toString = function() { return this._p.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&'); };
  }
  if (typeof g.URL === 'undefined') {
    g.URL = function URL(input) {
      const str = String(input || '');
      const m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(str);
      this.href = str; this.protocol = m ? m[1] : 'https:'; this.host = m ? m[2] : '';
      const hp = this.host.split(':'); this.hostname = hp[0] || ''; this.port = hp[1] || '';
      this.origin = this.protocol + '//' + this.host;
      this.pathname = m && m[3] ? m[3] : '/'; this.search = m && m[4] ? m[4] : ''; this.hash = m && m[5] ? m[5] : '';
      this.searchParams = new g.URLSearchParams(this.search);
    };
    g.URL.prototype.toString = function() { const q = this.searchParams.toString(); return this.origin + this.pathname + (q ? '?' + q : '') + this.hash; };
  }

  // --- he (HTML entities) ---
  const NAMED_ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', mdash: '—', ndash: '–', hellip: '…', middot: '·', copy: '©', reg: '®', trade: '™', laquo: '«', raquo: '»', lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”' };
  const heMod = {
    decode(s) {
      return String(s == null ? '' : s).replace(/&(?:#x([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z]+));/g, (m, hex, dec, name) => {
        if (hex) return String.fromCodePoint(parseInt(hex, 16));
        if (dec) return String.fromCodePoint(parseInt(dec, 10));
        return Object.prototype.hasOwnProperty.call(NAMED_ENT, name) ? NAMED_ENT[name] : m;
      });
    },
    encode(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); },
  };
  heMod.unescape = heMod.decode; heMod.escape = heMod.encode; heMod.default = heMod;

  // --- qs ---
  const qsMod = {
    stringify(obj, opts) {
      const enc = !(opts && opts.encode === false);
      const e = (x) => enc ? encodeURIComponent(String(x)) : String(x);
      const parts = [];
      function walk(prefix, val) {
        if (val === undefined || val === null) return;
        if (Array.isArray(val)) { val.forEach((v) => walk(prefix, v)); }
        else if (typeof val === 'object') { for (const k of Object.keys(val)) walk(prefix ? prefix + '[' + k + ']' : k, val[k]); }
        else { parts.push(e(prefix) + '=' + e(val)); }
      }
      if (obj && typeof obj === 'object') for (const k of Object.keys(obj)) walk(k, obj[k]);
      return parts.join('&');
    },
    parse(str) {
      const out = {};
      const s = String(str || '').replace(/^\?/, '');
      if (!s) return out;
      for (const p of s.split('&')) {
        const i = p.indexOf('=');
        const k = decodeURIComponent((i >= 0 ? p.slice(0, i) : p).replace(/\+/g, ' '));
        const v = decodeURIComponent((i >= 0 ? p.slice(i + 1) : '').replace(/\+/g, ' '));
        out[k] = v;
      }
      return out;
    },
  };
  qsMod.default = qsMod;

  // --- dayjs ---
  function makeDayjs(d) {
    const dt = d instanceof Date ? new Date(d.getTime())
      : (d && d._d instanceof Date ? new Date(d._d.getTime())
      : (typeof d === 'number' || typeof d === 'string' ? new Date(d) : new Date()));
    const pad = (n, w) => String(n).padStart(w || 2, '0');
    const obj = {
      _d: dt,
      valueOf: () => dt.getTime(),
      unix: () => Math.floor(dt.getTime() / 1000),
      year: () => dt.getFullYear(),
      month: () => dt.getMonth(),
      date: () => dt.getDate(),
      hour: () => dt.getHours(),
      minute: () => dt.getMinutes(),
      second: () => dt.getSeconds(),
      toISOString: () => dt.toISOString(),
      add(n, unit) {
        const u = String(unit || 'ms').toLowerCase().replace(/s$/, '');
        const mult = { millisecond: 1, ms: 1, second: 1000, minute: 60000, hour: 3600000, day: 86400000, week: 604800000 }[u] || 1;
        return makeDayjs(new Date(dt.getTime() + Number(n) * mult));
      },
      subtract(n, unit) { return obj.add(-Number(n), unit); },
      format(fmt) {
        const f = String(fmt || 'YYYY-MM-DDTHH:mm:ss');
        return f
          .replace(/YYYY/g, String(dt.getFullYear()))
          .replace(/YY/g, String(dt.getFullYear()).slice(-2))
          .replace(/MM/g, pad(dt.getMonth() + 1))
          .replace(/DD/g, pad(dt.getDate()))
          .replace(/HH/g, pad(dt.getHours()))
          .replace(/mm/g, pad(dt.getMinutes()))
          .replace(/ss/g, pad(dt.getSeconds()))
          .replace(/M/g, String(dt.getMonth() + 1))
          .replace(/D/g, String(dt.getDate()))
          .replace(/H/g, String(dt.getHours()));
      },
    };
    return obj;
  }
  function dayjsFn(d) { return makeDayjs(d); }
  dayjsFn.unix = (sec) => makeDayjs(new Date(Number(sec || 0) * 1000));
  dayjsFn.default = dayjsFn;

  // --- big-integer (native BigInt backed) ---
  function wrapBI(n) {
    const v = typeof n === 'bigint' ? n : BigInt(n);
    const b = {
      _v: v,
      add: (x) => wrapBI(v + toBI(x)),
      plus: (x) => wrapBI(v + toBI(x)),
      subtract: (x) => wrapBI(v - toBI(x)),
      minus: (x) => wrapBI(v - toBI(x)),
      multiply: (x) => wrapBI(v * toBI(x)),
      times: (x) => wrapBI(v * toBI(x)),
      divide: (x) => wrapBI(v / toBI(x)),
      over: (x) => wrapBI(v / toBI(x)),
      mod: (x) => wrapBI(v % toBI(x)),
      remainder: (x) => wrapBI(v % toBI(x)),
      pow: (x) => wrapBI(v ** toBI(x)),
      modPow(exp, mod) {
        let e = toBI(exp), m = toBI(mod), base = ((v % m) + m) % m, res = 1n;
        while (e > 0n) { if (e & 1n) res = (res * base) % m; e >>= 1n; base = (base * base) % m; }
        return wrapBI(res);
      },
      and: (x) => wrapBI(v & toBI(x)),
      or: (x) => wrapBI(v | toBI(x)),
      xor: (x) => wrapBI(v ^ toBI(x)),
      shiftLeft: (x) => wrapBI(v << toBI(x)),
      shiftRight: (x) => wrapBI(v >> toBI(x)),
      abs: () => wrapBI(v < 0n ? -v : v),
      negate: () => wrapBI(-v),
      isZero: () => v === 0n,
      isPositive: () => v >= 0n,
      isNegative: () => v < 0n,
      isOdd: () => (v & 1n) === 1n,
      isEven: () => (v & 1n) === 0n,
      compare: (x) => { const o = toBI(x); return v < o ? -1 : v > o ? 1 : 0; },
      equals: (x) => v === toBI(x),
      eq: (x) => v === toBI(x),
      notEquals: (x) => v !== toBI(x),
      neq: (x) => v !== toBI(x),
      greater: (x) => v > toBI(x),
      gt: (x) => v > toBI(x),
      greaterOrEquals: (x) => v >= toBI(x),
      geq: (x) => v >= toBI(x),
      lesser: (x) => v < toBI(x),
      lt: (x) => v < toBI(x),
      lesserOrEquals: (x) => v <= toBI(x),
      leq: (x) => v <= toBI(x),
      toJSNumber: () => Number(v),
      valueOf: () => Number(v),
      toString: (radix) => v.toString(radix || 10),
    };
    return b;
  }
  function toBI(x, radix) {
    if (x && typeof x._v === 'bigint') return x._v;
    if (typeof x === 'bigint') return x;
    if (typeof x === 'string') {
      const s = x.trim();
      if (radix === 16) return BigInt('0x' + s.replace(/^0x/i, ''));
      if (radix && radix !== 10) {
        let acc = 0n, r = BigInt(radix);
        for (const ch of s) acc = acc * r + BigInt(parseInt(ch, radix));
        return acc;
      }
      return BigInt(s || '0');
    }
    return BigInt(Math.trunc(Number(x) || 0));
  }
  function bigIntFn(v, radix) { return wrapBI(toBI(v, radix)); }
  bigIntFn.zero = wrapBI(0n); bigIntFn.one = wrapBI(1n); bigIntFn.default = bigIntFn;

  // --- crypto-js ---
  function makeWA(b64) {
    return {
      _b64: String(b64 || ''),
      toString(enc) {
        if (!enc) return mfCall('b64.dec', { b64: this._b64, enc: 'hex' });
        if (typeof enc === 'function') return enc(this);
        if (enc && typeof enc.stringify === 'function') return enc.stringify(this);
        return mfCall('b64.dec', { b64: this._b64, enc: 'hex' });
      },
    };
  }
  function waB64(input) {
    if (input && typeof input._b64 === 'string') return input._b64;
    if (input instanceof Uint8Array) return toBase64(input);
    return mfCall('b64.enc', { text: String(input == null ? '' : input), enc: 'utf8' });
  }
  const encUtf8 = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'utf8' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'utf8' }) };
  const encBase64 = { parse: (s) => makeWA(String(s || '')), stringify: (w) => waB64(w) };
  const encHex = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'hex' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'hex' }) };
  const encLatin1 = { parse: (s) => makeWA(mfCall('b64.enc', { text: String(s || ''), enc: 'latin1' })), stringify: (w) => mfCall('b64.dec', { b64: waB64(w), enc: 'latin1' }) };
  const CryptoJS = {
    enc: { Utf8: encUtf8, UTF8: encUtf8, Base64: encBase64, Hex: encHex, Latin1: encLatin1 },
    mode: { CBC: 'cbc', ECB: 'ecb', CTR: 'ctr', CFB: 'cbc', OFB: 'cbc' },
    pad: { Pkcs7: true, NoPadding: false, ZeroPadding: false },
    lib: { WordArray: { random: (n) => makeWA(mfCall('crypto.randomBytes', { size: Number(n) || 16 })), create: (arr) => makeWA(toBase64(arr || [])) } },
    MD5: (m) => makeWA(mfCall('crypto.hash', { alg: 'md5', data: waB64(m), inEnc: 'base64' })),
    SHA1: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha1', data: waB64(m), inEnc: 'base64' })),
    SHA256: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha256', data: waB64(m), inEnc: 'base64' })),
    SHA512: (m) => makeWA(mfCall('crypto.hash', { alg: 'sha512', data: waB64(m), inEnc: 'base64' })),
    HmacMD5: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'md5', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    HmacSHA1: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'sha1', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    HmacSHA256: (m, k) => makeWA(mfCall('crypto.hmac', { alg: 'sha256', data: waB64(m), inEnc: 'base64', key: waB64(k), keyEnc: 'base64' })),
    AES: {
      encrypt(msg, key, cfg) {
        cfg = cfg || {};
        const ct = mfCall('crypto.aes', {
          op: 'encrypt', mode: String(cfg.mode || 'cbc'),
          data: waB64(msg), key: waB64(key), iv: cfg.iv ? waB64(cfg.iv) : '',
          padding: cfg.padding !== false,
        });
        const wa = makeWA(ct);
        return { ciphertext: wa, toString: (fmt) => fmt ? wa.toString(fmt) : ct };
      },
      decrypt(cipher, key, cfg) {
        cfg = cfg || {};
        const ctB64 = typeof cipher === 'string' ? cipher : (cipher && cipher.ciphertext ? waB64(cipher.ciphertext) : waB64(cipher));
        const pt = mfCall('crypto.aes', {
          op: 'decrypt', mode: String(cfg.mode || 'cbc'),
          data: ctB64, key: waB64(key), iv: cfg.iv ? waB64(cfg.iv) : '',
          padding: cfg.padding !== false,
        });
        return makeWA(pt);
      },
    },
  };
  CryptoJS.default = CryptoJS;

  // --- lightweight cheerio ---
  const VOID_TAGS = new Set(['area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr']);
  function parseHTML(html) {
    const root = { tag: '#root', attrs: {}, children: [], parent: null, text: '' };
    const stack = [root];
    const re = /<!--[\s\S]*?-->|<\/([a-zA-Z0-9:-]+)\s*>|<([a-zA-Z0-9:-]+)((?:\s+[^<>'"=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*)\s*(\/?)>|([^<]+)/g;
    let m;
    while ((m = re.exec(String(html || '')))) {
      const top = stack[stack.length - 1];
      if (m[1]) {
        const closeTag = m[1].toLowerCase();
        for (let i = stack.length - 1; i >= 1; i--) {
          if (stack[i].tag === closeTag) { stack.length = i; break; }
        }
      } else if (m[2]) {
        const tag = m[2].toLowerCase();
        const attrs = {};
        if (m[3]) {
          const are = /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
          let am;
          while ((am = are.exec(m[3]))) {
            attrs[am[1].toLowerCase()] = heMod.decode(am[2] ?? am[3] ?? am[4] ?? '');
          }
        }
        const node = { tag, attrs, children: [], parent: top, text: null };
        top.children.push(node);
        if (!m[4] && !VOID_TAGS.has(tag)) stack.push(node);
      } else if (m[5]) {
        top.children.push({ tag: '#text', attrs: {}, children: [], parent: top, text: heMod.decode(m[5]) });
      }
    }
    return root;
  }
  function nodeText(n) {
    if (!n) return '';
    if (n.tag === '#text') return n.text || '';
    return n.children.map(nodeText).join('');
  }
  function nodeHtml(n) {
    if (!n) return '';
    if (n.tag === '#text') return n.text || '';
    return n.children.map((c) => {
      if (c.tag === '#text') return c.text || '';
      const a = Object.keys(c.attrs).map((k) => ' ' + k + '="' + heMod.encode(c.attrs[k]) + '"').join('');
      return '<' + c.tag + a + '>' + nodeHtml(c) + '</' + c.tag + '>';
    }).join('');
  }
  function matchSimple(node, sel) {
    if (!node || node.tag === '#text' || node.tag === '#root') return false;
    let s = sel.trim();
    if (!s || s === '*') return true;
    const attrChecks = [];
    s = s.replace(/\[([^\]=~*^$|]+)(?:([*^$|]?=)["']?([^"'\]]*)["']?)?\]/g, (_, k, op, v) => {
      attrChecks.push([k.trim().toLowerCase(), op || '', v || '']);
      return '';
    });
    const parts = s.split(/(?=[.#])/).filter(Boolean);
    for (const p of parts) {
      if (p[0] === '#') { if (node.attrs.id !== p.slice(1)) return false; }
      else if (p[0] === '.') {
        const cls = (node.attrs.class || '').split(/\s+/);
        if (!cls.includes(p.slice(1))) return false;
      } else {
        if (node.tag !== p.toLowerCase()) return false;
      }
    }
    for (const [k, op, v] of attrChecks) {
      const av = node.attrs[k];
      if (av === undefined) return false;
      if (op === '=' && av !== v) return false;
      if (op === '*=' && !av.includes(v)) return false;
      if (op === '^=' && !av.startsWith(v)) return false;
      if (op === '$=' && !av.endsWith(v)) return false;
    }
    return true;
  }
  function queryNodes(roots, selector) {
    const out = [];
    const seen = new Set();
    for (const group of String(selector || '').split(',')) {
      const tokens = group.trim().replace(/\s*>\s*/g, ' > ').split(/\s+/).filter(Boolean);
      if (!tokens.length) continue;
      let cur = roots.slice();
      let directOnly = false;
      for (let ti = 0; ti < tokens.length; ti++) {
        const tok = tokens[ti];
        if (tok === '>') { directOnly = true; continue; }
        let pseudo = null;
        let baseTok = tok.replace(/:(first|last|eq\(\d+\))$/i, (_, ps) => { pseudo = ps.toLowerCase(); return ''; });
        const next = [];
        const addMatches = (node) => {
          for (const ch of node.children || []) {
            if (ch.tag !== '#text') {
              if (matchSimple(ch, baseTok)) next.push(ch);
              if (!directOnly) addMatches(ch);
            }
          }
        };
        for (const r of cur) addMatches(r);
        directOnly = false;
        if (pseudo === 'first') cur = next.slice(0, 1);
        else if (pseudo === 'last') cur = next.slice(-1);
        else if (pseudo && pseudo.startsWith('eq(')) { const idx = parseInt(pseudo.slice(3, -1), 10); cur = idx >= 0 && idx < next.length ? [next[idx]] : []; }
        else cur = next;
      }
      for (const n of cur) if (!seen.has(n)) { seen.add(n); out.push(n); }
    }
    return out;
  }
  function makeCheerio(nodes) {
    const list = Array.isArray(nodes) ? nodes : (nodes ? [nodes] : []);
    const wrap = {
      length: list.length,
      text: () => list.map(nodeText).join(''),
      html: () => list.length ? nodeHtml(list[0]) : '',
      attr: (k) => list.length ? list[0].attrs[String(k || '').toLowerCase()] : undefined,
      prop: (k) => list.length ? list[0].attrs[String(k || '').toLowerCase()] : undefined,
      data: (k) => list.length ? list[0].attrs['data-' + String(k || '').toLowerCase()] : undefined,
      find: (sel) => makeCheerio(queryNodes(list, sel)),
      children: (sel) => {
        const ch = [];
        for (const n of list) for (const c of (n.children || [])) if (c.tag !== '#text' && (!sel || matchSimple(c, sel))) ch.push(c);
        return makeCheerio(ch);
      },
      parent: () => makeCheerio(list.map((n) => n.parent).filter((p) => p && p.tag !== '#root')),
      eq: (i) => makeCheerio(i >= 0 && i < list.length ? [list[i]] : []),
      first: () => makeCheerio(list.length ? [list[0]] : []),
      last: () => makeCheerio(list.length ? [list[list.length - 1]] : []),
      slice: (a, b) => makeCheerio(list.slice(a, b)),
      each: (fn) => { for (let i = 0; i < list.length; i++) { if (fn.call(list[i], i, list[i]) === false) break; } return wrap; },
      map: (fn) => {
        const mapped = [];
        for (let i = 0; i < list.length; i++) { const v = fn.call(list[i], i, list[i]); if (v !== undefined && v !== null) mapped.push(v); }
        return { get: () => mapped, toArray: () => mapped, length: mapped.length };
      },
      get: (i) => i === undefined ? list.slice() : list[i],
      toArray: () => list.slice(),
      filter: (sel) => makeCheerio(typeof sel === 'function' ? list.filter((n, i) => sel.call(n, i, n)) : list.filter((n) => matchSimple(n, sel))),
    };
    for (let i = 0; i < list.length; i++) wrap[i] = list[i];
    return wrap;
  }
  const cheerioMod = {
    load(html) {
      const root = parseHTML(html);
      const $ = function(sel, ctx) {
        if (!sel) return makeCheerio([]);
        if (typeof sel === 'object') return makeCheerio(sel.children ? [sel] : []);
        const roots = ctx ? (typeof ctx === 'string' ? queryNodes([root], ctx) : (ctx.get ? ctx.get() : [ctx])) : [root];
        return makeCheerio(queryNodes(roots, sel));
      };
      $.root = () => makeCheerio([root]);
      $.html = () => nodeHtml(root);
      $.text = () => nodeText(root);
      return $;
    },
  };
  cheerioMod.default = cheerioMod;

  // --- axios ---
  function createAxios(baseDefaults) {
    const defaults = Object.assign({ headers: { common: {} }, timeout: 12000 }, baseDefaults || {});
    function doReq(configOrUrl, maybeCfg) {
      const cfg = typeof configOrUrl === 'string'
        ? Object.assign({}, maybeCfg || {}, { url: configOrUrl })
        : Object.assign({}, configOrUrl || {});
      const method = String(cfg.method || defaults.method || 'GET').toUpperCase();
      let url = String(cfg.url || '');
      const base = cfg.baseURL || defaults.baseURL || '';
      if (base && !/^https?:\/\//i.test(url)) {
        url = base.replace(/\/+$/, '') + '/' + url.replace(/^\/+/, '');
      }
      if (cfg.params && typeof cfg.params === 'object') {
        const q = qsMod.stringify(cfg.params);
        if (q) url += (url.includes('?') ? '&' : '?') + q;
      }
      const hdrs = Object.assign({}, (defaults.headers && defaults.headers.common) || {}, defaults.headers || {}, cfg.headers || {});
      delete hdrs.common; delete hdrs.get; delete hdrs.post;
      const resp = mfCall('http', {
        url, method, headers: hdrs,
        body: cfg.data !== undefined ? cfg.data : null,
        timeout: Number(cfg.timeout || defaults.timeout || 12000),
      });
      if (resp && resp.error) return Promise.reject(new Error(resp.error));
      let data = resp ? (resp.body || '') : '';
      const rt = String(cfg.responseType || '').toLowerCase();
      if (rt !== 'text') {
        const t = typeof data === 'string' ? data.trim() : '';
        if (t && (t[0] === '{' || t[0] === '[')) { try { data = JSON.parse(t); } catch (_) {} }
      }
      const status = resp ? (resp.status || 0) : 0;
      const out = { status, statusText: (resp && resp.statusText) || '', headers: (resp && resp.headers) || {}, data, config: cfg };
      const ok = typeof cfg.validateStatus === 'function' ? cfg.validateStatus(status) : (status >= 200 && status < 400);
      if (!ok) { const e = new Error('Request failed with status code ' + status); e.response = out; return Promise.reject(e); }
      return Promise.resolve(out);
    }
    doReq.request = (c) => doReq(c);
    doReq.get = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'GET' }));
    doReq.delete = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'DELETE' }));
    doReq.head = (u, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'HEAD' }));
    doReq.post = (u, d, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'POST', data: d }));
    doReq.put = (u, d, c) => doReq(Object.assign({}, c || {}, { url: u, method: 'PUT', data: d }));
    doReq.create = (d) => createAxios(d);
    doReq.defaults = defaults;
    doReq.default = doReq;
    return doReq;
  }
  const axiosMod = createAxios({});

  // --- CommonJS require ---
  const MODULES = {
    axios: axiosMod,
    cheerio: cheerioMod,
    'crypto-js': CryptoJS,
    'crypto-js/md5': CryptoJS.MD5,
    'crypto-js/sha1': CryptoJS.SHA1,
    'crypto-js/sha256': CryptoJS.SHA256,
    'crypto-js/hmac-sha256': CryptoJS.HmacSHA256,
    'crypto-js/aes': CryptoJS.AES,
    'crypto-js/enc-utf8': CryptoJS.enc.Utf8,
    'crypto-js/enc-base64': CryptoJS.enc.Base64,
    'crypto-js/enc-hex': CryptoJS.enc.Hex,
    dayjs: dayjsFn,
    he: heMod,
    qs: qsMod,
    'big-integer': bigIntFn,
    buffer: { Buffer: g.Buffer, default: { Buffer: g.Buffer } },
    querystring: { stringify: qsMod.stringify, parse: qsMod.parse, encode: qsMod.stringify, decode: qsMod.parse },
    url: { URL: g.URL, URLSearchParams: g.URLSearchParams, parse: (u) => new g.URL(u) },
  };
  g.require = function(name) {
    const key = String(name || '').trim();
    if (Object.prototype.hasOwnProperty.call(MODULES, key)) return MODULES[key];
    const clean = key.replace(/^node:/, '');
    if (Object.prototype.hasOwnProperty.call(MODULES, clean)) return MODULES[clean];
    throw new Error('MusicFree 沙箱暂不支持模块: ' + key);
  };
  g.env = { getUserVariables: () => ({}), os: 'ios', appVersion: '1.6' };
  g.module = { exports: {} };
  g.exports = g.module.exports;

  g.__mfResolvePlugin = () => {
    const ex = g.module && g.module.exports ? g.module.exports : {};
    return (ex && ex.__esModule && ex.default) ? ex.default : ex;
  };
  g.__mfProbe = () => {
    const p = g.__mfResolvePlugin();
    if (!p || typeof p !== 'object') return null;
    const caps = [];
    if (typeof p.search === 'function') caps.push('search');
    if (typeof p.getTopLists === 'function' && typeof p.getTopListDetail === 'function') caps.push('topLists');
    if (typeof p.getRecommendSheetsByTag === 'function') caps.push('recommendSheets');
    if (typeof p.getMediaSource === 'function') caps.push('mediaSource');
    if (typeof p.getLyric === 'function') caps.push('lyric');
    return {
      platform: String(p.platform || ''),
      version: String(p.version || ''),
      author: String(p.author || ''),
      srcUrl: p.srcUrl ? String(p.srcUrl) : '',
      capabilities: caps,
      supportedSearchType: Array.isArray(p.supportedSearchType) ? p.supportedSearchType.map(String) : ['music'],
    };
  };
  g.__mfSearch = async (query, page) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.search !== 'function') return { data: [] };
    const r = await p.search(query, page || 1, 'music');
    if (Array.isArray(r)) return { data: r };
    return { data: Array.isArray(r && r.data) ? r.data : [] };
  };
  g.__mfCharts = async (maxBoards) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getTopLists !== 'function' || typeof p.getTopListDetail !== 'function') return [];
    const groups = await p.getTopLists();
    const flat = [];
    for (const grp of (Array.isArray(groups) ? groups : [])) {
      if (grp && Array.isArray(grp.data)) {
        for (const item of grp.data) flat.push(item);
      } else if (grp && (grp.id || grp.title)) {
        flat.push(grp);
      }
    }
    const out = [];
    for (const board of flat.slice(0, maxBoards || 4)) {
      try {
        const det = await p.getTopListDetail(board, 1);
        const tracks = Array.isArray(det && det.musicList) ? det.musicList
          : (Array.isArray(det && det.data) ? det.data : (Array.isArray(det) ? det : []));
        if (tracks.length) out.push({ board: (det && det.topListItem) || board, tracks: tracks.slice(0, 30) });
      } catch (_) {}
    }
    return out;
  };
  g.__mfRecommendSheets = async (limit) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getRecommendSheetsByTag !== 'function') return [];
    let tag = { id: '', title: '默认' };
    if (typeof p.getRecommendSheetTags === 'function') {
      try {
        const tags = await p.getRecommendSheetTags();
        if (tags && Array.isArray(tags.pinned) && tags.pinned[0]) tag = tags.pinned[0];
        else if (tags && Array.isArray(tags.data) && tags.data[0] && Array.isArray(tags.data[0].data) && tags.data[0].data[0]) tag = tags.data[0].data[0];
      } catch (_) {}
    }
    const r = await p.getRecommendSheetsByTag(tag, 1);
    const list = Array.isArray(r && r.data) ? r.data : (Array.isArray(r) ? r : []);
    return list.slice(0, limit || 10);
  };
  g.__mfSheetInfo = async (sheetPayload) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getMusicSheetInfo !== 'function') return [];
    let sheetObj = { id: sheetPayload };
    try { const parsed = JSON.parse(sheetPayload); if (parsed && typeof parsed === 'object') sheetObj = parsed; } catch (_) {}
    const r = await p.getMusicSheetInfo(sheetObj, 1);
    return Array.isArray(r && r.musicList) ? r.musicList : (Array.isArray(r && r.data) ? r.data : []);
  };
  g.__mfMediaSource = async (musicItem, qualities) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getMediaSource !== 'function') return null;
    for (const q of (qualities || ['high', 'standard', 'low'])) {
      try {
        const r = await p.getMediaSource(musicItem, q);
        const u = r && typeof r.url === 'string' ? r.url.trim() : '';
        if (u.startsWith('http://') || u.startsWith('https://')) {
          return { url: u, headers: (r && r.headers) || {}, userAgent: (r && r.userAgent) || '', quality: q };
        }
      } catch (_) {}
    }
    return null;
  };
  g.__mfLyric = async (musicItem) => {
    const p = g.__mfResolvePlugin();
    if (typeof p.getLyric !== 'function') return null;
    return await p.getLyric(musicItem);
  };
})(globalThis);
"""#

    private static func runJS(script: String, invokeExpr: String, timeout: Double) async throws -> Any {
        try await withCheckedThrowingContinuation { cont in
            let t = Thread {
                let bridge = HostBridge()
                guard let box = idj_new_with_eval(memoryLimit, stackLimit, hostCallback, Unmanaged.passUnretained(bridge).toOpaque()) else {
                    cont.resume(throwing: MusicFreeError.runtime("QuickJS 引擎初始化失败"))
                    return
                }
                defer { idj_free(box) }
                var err: UnsafeMutablePointer<CChar>?
                if let pOut = idj_eval_sloppy(box, preludeJS, 5, &err) {
                    idj_str_free(pOut)
                } else {
                    let msg = err.map { String(cString: $0) } ?? "prelude error"
                    if let err { idj_str_free(err) }
                    cont.resume(throwing: MusicFreeError.runtime(msg))
                    return
                }
                err = nil
                let wrappedScript = "(function(module, exports, require, __filename, __dirname) {\n\(script)\n})(globalThis.module, globalThis.exports, globalThis.require, 'plugin.js', '/');"
                if let sOut = idj_eval_sloppy(box, wrappedScript, 15, &err) {
                    idj_str_free(sOut)
                } else {
                    let msg = err.map { String(cString: $0) } ?? "插件加载或语法错误"
                    if let err { idj_str_free(err) }
                    cont.resume(throwing: MusicFreeError.invalidScript("脚本执行失败：\(msg)"))
                    return
                }
                err = nil
                if let rOut = idj_eval_sloppy(box, invokeExpr, timeout, &err) {
                    let jsonStr = String(cString: rOut)
                    idj_str_free(rOut)
                    let parsed = (try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8), options: [.fragmentsAllowed])) ?? NSNull()
                    cont.resume(returning: parsed)
                } else {
                    let msg = err.map { String(cString: $0) } ?? "调用失败"
                    if let err { idj_str_free(err) }
                    cont.resume(throwing: MusicFreeError.runtime(msg))
                }
            }
            t.stackSize = 8 << 20
            t.qualityOfService = .userInitiated
            t.start()
        }
    }
}

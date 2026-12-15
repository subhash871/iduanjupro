import Foundation
import SwiftUI

enum MusicSourceKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case netease
    case qq
    case kugou
    case qishui
    case navidrome
    case emby
    case fnos
    case plugin
    case itunes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .netease: "网易云"
        case .qq: "QQ音乐"
        case .kugou: "酷狗"
        case .qishui: "汽水音乐"
        case .navidrome: "Navidrome"
        case .emby: "Emby"
        case .fnos: "飞牛音乐"
        case .plugin: "插件"
        case .itunes: "iTunes"
        }
    }

    var fullName: String {
        switch self {
        case .netease: "网易云音乐"
        case .qq: "QQ 音乐"
        case .kugou: "酷狗音乐"
        case .qishui: "汽水音乐"
        case .navidrome: "Navidrome / Subsonic"
        case .emby: "Emby / Jellyfin"
        case .fnos: "飞牛音乐 (fnOS)"
        case .plugin: "自定义 .idjplugin"
        case .itunes: "Apple / iTunes 试听"
        }
    }

    var isNAS: Bool {
        self == .navidrome || self == .emby || self == .fnos
    }

    var isOnlineDefault: Bool {
        self == .netease || self == .qq || self == .kugou || self == .qishui
    }

    /// Maps an installed external music plugin ID to its native login/provider kind.
    static func fromPluginID(_ pluginID: String) -> MusicSourceKind? {
        let lower = pluginID.lowercased()
        if lower == "com.iduanju.music.netease" || lower.contains("netease") || lower.contains("163") { return .netease }
        if lower == "com.iduanju.music.qq" || lower.hasSuffix(".qq") || lower.contains("qqmusic") { return .qq }
        if lower == "com.iduanju.music.kugou" || lower.contains("kugou") { return .kugou }
        if lower == "com.iduanju.music.qishui" || lower.contains("qishui") || lower.contains("luna") { return .qishui }
        return nil
    }
}

enum MusicEntitlement: String, Codable, Hashable {
    case full
    case preview
    case unavailable
}

enum MusicAudioQuality: String, Codable, CaseIterable, Identifiable, Hashable {
    case standard
    case exhigh
    case lossless
    case hires

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "标准音质"
        case .exhigh: "极高音质"
        case .lossless: "无损 FLAC"
        case .hires: "Hi-Res 母带"
        }
    }

    var shortBadge: String {
        switch self {
        case .standard: "128k"
        case .exhigh: "HQ 320k"
        case .lossless: "FLAC"
        case .hires: "Hi-Res"
        }
    }

    var detail: String {
        switch self {
        case .standard: "128kbps MP3/AAC · 省流秒播"
        case .exhigh: "320kbps HQ · 高品质均衡"
        case .lossless: "CD 级无损 FLAC · 会员推荐"
        case .hires: "最高解析度母带 · 优先 Hi-Res / FLAC"
        }
    }

    /// Real quality tiers supported by each specific platform (avoids showing identical fake tiers across sources).
    static func supportedQualities(for source: MusicSourceKind) -> [MusicAudioQuality] {
        switch source {
        case .netease: return [.hires, .lossless, .exhigh, .standard]
        case .qq: return [.lossless, .exhigh, .standard]
        case .kugou: return [.lossless, .exhigh, .standard]
        case .qishui: return [.lossless, .exhigh, .standard]
        case .navidrome, .emby, .fnos: return [.hires]
        case .plugin: return [.hires, .lossless, .exhigh, .standard]
        case .itunes: return [.exhigh]
        }
    }

    func platformLabel(for source: MusicSourceKind) -> String {
        switch source {
        case .netease:
            switch self {
            case .hires: "Hi-Res 母带 (网易云)"
            case .lossless: "FLAC 无损 (网易云)"
            case .exhigh: "极高 320k (网易云)"
            case .standard: "标准 128k (网易云)"
            }
        case .qq:
            switch self {
            case .hires, .lossless: "SQ 无损 FLAC (F000)"
            case .exhigh: "HQ 320k MP3 (M800)"
            case .standard: "标准 128k / AAC"
            }
        case .kugou:
            switch self {
            case .hires, .lossless: "FLAC 无损 (酷狗)"
            case .exhigh: "高品 320k MP3"
            case .standard: "标准 128k MP3"
            }
        case .qishui:
            switch self {
            case .hires, .lossless: "优先无损 / 最高 AAC 256k"
            case .exhigh: "极高 AAC ~256k (highest)"
            case .standard: "标准 AAC 128k / 64k"
            }
        case .navidrome, .emby, .fnos:
            "原始文件直通（不转码）"
        case .plugin:
            label
        case .itunes:
            "AAC 256k（30 秒预览）"
        }
    }

    func platformDetail(for source: MusicSourceKind) -> String {
        switch source {
        case .netease:
            switch self {
            case .hires: "24-bit / 96–192 kHz FLAC · 需黑胶 SVIP，否则自动降级"
            case .lossless: "16-bit / 44.1 kHz FLAC · 需黑胶 VIP"
            case .exhigh: "MP3 320 kbps · 免费曲目与会员通用"
            case .standard: "MP3 128 kbps · 省流量快速起播"
            }
        case .qq:
            switch self {
            case .hires, .lossless: "16-bit / 44.1 kHz FLAC · 需登录绿钻账号"
            case .exhigh: "MP3 320 kbps · 需登录 QQ 音乐"
            case .standard: "MP3 128k / M4A 96k · 自动向下兼容"
            }
        case .kugou:
            switch self {
            case .hires, .lossless: "FLAC 16-bit 无损 · 需酷狗会员"
            case .exhigh: "MP3 320 kbps · 平衡听感与流量"
            case .standard: "MP3 128 kbps · 省流量"
            }
        case .qishui:
            switch self {
            case .hires, .lossless: "汽水网页/直连流最高多为 AAC 256k M4A，仅曲目带无损流时输出 FLAC"
            case .exhigh: "M4A AAC ~256 kbps · 44.1 kHz（汽水最高直连档）"
            case .standard: "M4A AAC 128k / 64k · 省流"
            }
        case .navidrome, .emby, .fnos:
            "按个人曲库原始格式（FLAC / ALAC / WAV / MP3）直接解码"
        case .plugin:
            detail
        case .itunes:
            "Apple 公共预览流（30 秒试听）"
        }
    }
}

struct MusicTrack: Identifiable, Codable, Hashable {
    let id: String
    let source: MusicSourceKind
    let sourceId: String
    let title: String
    let artist: String
    let album: String
    let coverURL: String
    let durationSec: Double
    var qualityLabel: String
    var entitlement: MusicEntitlement
    var streamURL: String?
    var streamHeaders: [String: String]?
    var pluginId: String?
    var extraHash: String?
    var artistId: String? = nil
    var albumId: String? = nil
    var lxPlatform: String? = nil
    var mfRawItemJSON: String? = nil

    var primaryArtistName: String {
        artist.components(separatedBy: "/").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? artist
    }

    var seed: UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in (id + title + artist).utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return h == 0 ? 7 : h
    }

    var formattedDuration: String {
        let s = max(0, Int(durationSec.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var sourceDisplayLabel: String {
        if let pid = pluginId, !pid.isEmpty {
            if pid.hasPrefix("mf:") {
                return MusicFreePluginStore.displayNameSync(forPluginID: pid) ?? "MusicFree"
            }
            return PluginStore.snapshot(pid)?.manifest.name ?? pid
        }
        return source.label
    }
}

struct MusicArtistRef: Hashable, Identifiable {
    let name: String
    let artistId: String?
    let source: MusicSourceKind
    let coverURL: String?
    var pluginId: String? = nil
    var id: String { "\(pluginId ?? source.rawValue):\(artistId ?? name)" }
}

struct MusicAlbumRef: Hashable, Identifiable {
    let name: String
    let albumId: String?
    let artist: String
    let artistId: String?
    let source: MusicSourceKind
    let coverURL: String?
    var pluginId: String? = nil
    var id: String { "\(pluginId ?? source.rawValue):\(albumId ?? name)" }
}

struct MusicAlbumSummary: Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let artistId: String?
    let source: MusicSourceKind
    let coverURL: String
    let yearText: String?
    let trackCount: Int
}

struct MusicArtistDetail: Hashable {
    let id: String
    let name: String
    let source: MusicSourceKind
    let coverURL: String
    let bio: String
    let hotSongs: [MusicTrack]
    let albums: [MusicAlbumSummary]
}

struct MusicAlbumDetail: Hashable {
    let id: String
    let name: String
    let artist: String
    let artistId: String?
    let source: MusicSourceKind
    let coverURL: String
    let releaseDate: String?
    let company: String?
    let description: String
    let tracks: [MusicTrack]
}

struct MusicChart: Identifiable, Hashable {
    let id: String
    let source: MusicSourceKind
    let name: String
    let updateFrequency: String
    let updatedLabel: String
    let coverURLs: [String]
    let previewTracks: [MusicTrack]
    var tracks: [MusicTrack]
    var pluginId: String? = nil

    var displaySourceLabel: String {
        if let pid = pluginId, !pid.isEmpty {
            if pid.hasPrefix("mf:") { return MusicFreePluginStore.displayNameSync(forPluginID: pid) ?? "MusicFree" }
            return PluginStore.snapshot(pid)?.manifest.name ?? pid
        }
        return source.label
    }
}

struct MusicPlaylist: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    var subtitle: String
    var createdAt: Date
    var tracks: [MusicTrack]
    var coverURL: String?
    var source: MusicSourceKind?
    var remoteId: String?
    var trackCountHint: Int?
    var playCountText: String?
    var isSubscribed: Bool?
    var pluginId: String?

    init(
        id: String,
        name: String,
        subtitle: String,
        createdAt: Date = Date(),
        tracks: [MusicTrack] = [],
        coverURL: String? = nil,
        source: MusicSourceKind? = nil,
        remoteId: String? = nil,
        trackCountHint: Int? = nil,
        playCountText: String? = nil,
        isSubscribed: Bool? = nil,
        pluginId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.createdAt = createdAt
        self.tracks = tracks
        self.coverURL = coverURL
        self.source = source
        self.remoteId = remoteId
        self.trackCountHint = trackCountHint
        self.playCountText = playCountText
        self.isSubscribed = isSubscribed
        self.pluginId = pluginId
    }

    enum CodingKeys: String, CodingKey {
        case id, name, subtitle, createdAt, tracks, coverURL, source, remoteId, trackCountHint, playCountText, isSubscribed, pluginId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        tracks = try c.decodeIfPresent([MusicTrack].self, forKey: .tracks) ?? []
        coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL)
        source = try c.decodeIfPresent(MusicSourceKind.self, forKey: .source)
        remoteId = try c.decodeIfPresent(String.self, forKey: .remoteId)
        trackCountHint = try c.decodeIfPresent(Int.self, forKey: .trackCountHint)
        playCountText = try c.decodeIfPresent(String.self, forKey: .playCountText)
        isSubscribed = try c.decodeIfPresent(Bool.self, forKey: .isSubscribed)
        pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId)
    }

    var isCloud: Bool { (source != nil || !(pluginId ?? "").isEmpty) && !(remoteId ?? "").isEmpty }
    var displayTrackCount: Int { max(tracks.count, trackCountHint ?? 0) }
    var displayCoverURL: String {
        if let c = coverURL, !c.isEmpty { return c }
        return tracks.first(where: { !$0.coverURL.isEmpty })?.coverURL ?? ""
    }
}

struct MusicLyricLine: Identifiable, Hashable {
    let id: Int
    let timeSec: Double
    let text: String
    var translation: String?
    var romaji: String?
}

struct MusicSignalPath: Equatable {
    var sourceStage: String
    var streamStage: String
    var decodeStage: String
    var processingStage: String = "无处理 · 原始直通"
    var outputStage: String
    var deviceCapabilityNote: String = ""
    var isLossless: Bool
    var isCached: Bool
}

struct MusicAlternative: Identifiable, Hashable {
    let id: String
    let track: MusicTrack
    let latencyMs: Int
    let qualityLabel: String
    let entitlement: MusicEntitlement
    let resolvedURL: String?
    let headers: [String: String]?
    var sourceLabel: String = ""
    var lxSourceId: String? = nil

    var displaySourceName: String {
        if !sourceLabel.isEmpty { return sourceLabel }
        if !track.sourceDisplayLabel.isEmpty { return track.sourceDisplayLabel }
        return track.source.fullName
    }
}

struct MusicNASConfig: Identifiable, Codable, Hashable {
    let id: String
    var kind: MusicSourceKind
    var name: String
    var serverURL: String
    var username: String
    var password: String
    var enabled: Bool
}

struct MusicSourcePref: Identifiable, Codable, Hashable {
    let id: String
    var kind: MusicSourceKind
    var enabled: Bool
    var customCookie: String?
    var accountNickname: String? = nil
    var accountAvatarURL: String? = nil
}

struct YueqianKeep: Equatable {
    let monthText: String
    let dayText: String
    let weekdayText: String
    let lyricLine: String
    let track: MusicTrack
    let openedDaysThisMonth: Int
}

enum MusicLyricsParser {
    private static let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    /// Qishui / Douyin / Kugou KRC line header: `[startMs,durationMs]<wStart,wDur,0>word...`
    private static let krcLineRegex = try? NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
    private static let krcWordTagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)

    /// Parses standard synced LRC and word-timed KRC (+ optional translated & romaji LRC) into sorted `MusicLyricLine`s.
    static func parse(lrc: String, translation: String? = nil, romaji: String? = nil) -> [MusicLyricLine] {
        let base = parseSingle(lrc)
        guard !base.isEmpty else { return [] }
        let transMap = translation.map(parseSingle) ?? []
        let romaMap = romaji.map(parseSingle) ?? []

        func nearest(_ list: [(Double, String)], to t: Double) -> String? {
            guard !list.isEmpty else { return nil }
            var best: (Double, String)?
            var bestDiff = 0.65
            for item in list {
                let d = abs(item.0 - t)
                if d < bestDiff {
                    bestDiff = d
                    best = item
                }
            }
            return best?.1
        }

        return base.enumerated().map { idx, pair in
            MusicLyricLine(
                id: idx,
                timeSec: pair.0,
                text: pair.1,
                translation: nearest(transMap, to: pair.0),
                romaji: nearest(romaMap, to: pair.0)
            )
        }
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        return input
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func parseSingle(_ raw: String) -> [(Double, String)] {
        guard let regex = tagRegex else { return [] }
        let normalized = decodeHTMLEntities(raw)
        var rows: [(Double, String)] = []
        for line in normalized.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let ns = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let lastEnd = matches.last!.range.location + matches.last!.range.length
                let text = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                for m in matches {
                    let minStr = ns.substring(with: m.range(at: 1))
                    let secStr = ns.substring(with: m.range(at: 2))
                    let fracRange = m.range(at: 3)
                    let fracStr = fracRange.location != NSNotFound ? ns.substring(with: fracRange) : ""
                    let minutes = Double(minStr) ?? 0
                    let seconds = Double(secStr) ?? 0
                    let frac: Double
                    if fracStr.count == 3 { frac = (Double(fracStr) ?? 0) / 1000.0 }
                    else if fracStr.count == 2 { frac = (Double(fracStr) ?? 0) / 100.0 }
                    else if fracStr.count == 1 { frac = (Double(fracStr) ?? 0) / 10.0 }
                    else { frac = 0 }
                    rows.append((minutes * 60.0 + seconds + frac, text))
                }
            } else if let krcRe = krcLineRegex,
                      let km = krcRe.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                let startMs = Double(ns.substring(with: km.range(at: 1))) ?? 0
                let bodyRaw = ns.substring(with: km.range(at: 3))
                let stripped: String
                if let wRe = krcWordTagRegex {
                    stripped = wRe.stringByReplacingMatches(in: bodyRaw, range: NSRange(location: 0, length: (bodyRaw as NSString).length), withTemplate: "")
                } else {
                    stripped = bodyRaw
                }
                let cleaned = stripped
                    .replacingOccurrences(of: "  ", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    rows.append((startMs / 1000.0, cleaned))
                }
            }
        }
        return rows.sorted { $0.0 < $1.0 }
    }

    /// Picks a poetic 6..24-char hook line from synced lyrics (skipping credit lines like 作词/作曲/编曲).
    static func pickYueqianHook(from lines: [MusicLyricLine]) -> String? {
        let creditWords = ["作词", "作曲", "编曲", "制作", "混音", "母带", "录音", "吉他", "和声", "出品", "监制", "词：", "曲：", "词:", "曲:"]
        let good = lines.map(\.text).filter { text in
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count >= 6, t.count <= 26 else { return false }
            return !creditWords.contains(where: { t.contains($0) })
        }
        guard !good.isEmpty else { return nil }
        return good[min(good.count / 3, good.count - 1)]
    }
}

/// Persistent client-only store for music favorites, playlists, play history, source order, NAS servers, and LRU audio cache.
/// LWW sync & tombstone metadata for MusicStore so music logins, recents, favorites, playlists & NAS merge cleanly.
struct MusicSyncMeta: Codable, Equatable {
    var favAdded: [String: Int64] = [:]
    var favDeleted: [String: Int64] = [:]
    var recentsPlayedAt: [String: Int64] = [:]
    var deletedPlaylists: [String: Int64] = [:]
    var deletedNas: [String: Int64] = [:]
    /// MusicSourceKind.rawValue -> latest cookie/login update epoch ms.
    var sourceUpdatedAt: [String: Int64] = [:]
    /// MusicSourceKind.rawValue -> latest explicit logout epoch ms.
    var sourceLoggedOutAt: [String: Int64] = [:]
}

@MainActor
final class MusicStore: ObservableObject {
    static let shared = MusicStore()

    static let favoritesKey = "stv.music.favorites"
    static let playlistsKey = "stv.music.playlists"
    static let cloudPlaylistsKey = "stv.music.cloudPlaylists"
    static let recentsKey = "stv.music.recents"
    static let sourcesKey = "stv.music.sources"
    static let nasKey = "stv.music.nas"
    static let settingsKey = "stv.music.settings"
    static let syncMetaKey = "stv.music.syncMeta"

    struct Settings: Codable, Equatable {
        var lrclibEnabled: Bool = true
        var musicBrainzEnabled: Bool = true
        var wifiOnlyCache: Bool = true
        var maxCacheMB: Int = 2048
        var autoFallback: Bool = true
        var preferredQuality: MusicAudioQuality = .hires

        init(
            lrclibEnabled: Bool = true,
            musicBrainzEnabled: Bool = true,
            wifiOnlyCache: Bool = true,
            maxCacheMB: Int = 2048,
            autoFallback: Bool = true,
            preferredQuality: MusicAudioQuality = .hires
        ) {
            self.lrclibEnabled = lrclibEnabled
            self.musicBrainzEnabled = musicBrainzEnabled
            self.wifiOnlyCache = wifiOnlyCache
            self.maxCacheMB = maxCacheMB
            self.autoFallback = autoFallback
            self.preferredQuality = preferredQuality
        }

        enum CodingKeys: String, CodingKey {
            case lrclibEnabled, musicBrainzEnabled, wifiOnlyCache, maxCacheMB, autoFallback, preferredQuality
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lrclibEnabled = try c.decodeIfPresent(Bool.self, forKey: .lrclibEnabled) ?? true
            musicBrainzEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicBrainzEnabled) ?? true
            wifiOnlyCache = try c.decodeIfPresent(Bool.self, forKey: .wifiOnlyCache) ?? true
            maxCacheMB = try c.decodeIfPresent(Int.self, forKey: .maxCacheMB) ?? 2048
            autoFallback = try c.decodeIfPresent(Bool.self, forKey: .autoFallback) ?? true
            preferredQuality = try c.decodeIfPresent(MusicAudioQuality.self, forKey: .preferredQuality) ?? .hires
        }
    }

    @Published private(set) var favorites: [MusicTrack] = []
    @Published private(set) var playlists: [MusicPlaylist] = []
    @Published private(set) var cloudPlaylists: [MusicPlaylist] = []
    @Published private(set) var syncingCloudPlaylists: Bool = false
    @Published private(set) var recents: [MusicTrack] = []
    @Published var sourcePrefs: [MusicSourcePref] = []
    @Published var nasConfigs: [MusicNASConfig] = []
    private(set) var syncMeta: MusicSyncMeta = MusicSyncMeta()
    @Published var settings: Settings = Settings() {
        didSet { save(settings, key: Self.settingsKey) }
    }
    @Published private(set) var cacheBytes: Int64 = 0
    @Published private(set) var cachedCount: Int = 0
    @Published private(set) var nasTracks: [MusicTrack] = []
    private var nasTracksByConfig: [String: [MusicTrack]] = [:]

    let cacheDirectory: URL
    private let nasTracksCacheURL: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        cacheDirectory = caches.appendingPathComponent("MusicAudioCache", isDirectory: true)
        nasTracksCacheURL = caches.appendingPathComponent("MusicNASTracks.json")
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        reloadFromDefaults()
        loadCachedNASTracksAsync()
        let dir = cacheDirectory
        Task.detached(priority: .utility) {
            Self.purgeLegacyDotAudioFiles(in: dir)
            let stats = Self.computeCacheStats(in: dir)
            await MainActor.run {
                MusicStore.shared.cacheBytes = stats.bytes
                MusicStore.shared.cachedCount = stats.count
            }
        }
    }

    func reloadFromDefaults() {
        favorites = load([MusicTrack].self, key: Self.favoritesKey) ?? []
        playlists = load([MusicPlaylist].self, key: Self.playlistsKey) ?? []
        cloudPlaylists = load([MusicPlaylist].self, key: Self.cloudPlaylistsKey) ?? []
        recents = load([MusicTrack].self, key: Self.recentsKey) ?? []
        nasConfigs = load([MusicNASConfig].self, key: Self.nasKey) ?? []
        syncMeta = load(MusicSyncMeta.self, key: Self.syncMetaKey) ?? MusicSyncMeta()
        settings = load(Settings.self, key: Self.settingsKey) ?? Settings()

        // Zero built-in online music platforms on clean install: UI & MusicProviderHub only use
        // external `type: "music"` plugins + personal NAS + LX scripts. Preserve any stored prefs
        // so legacy WebDAV `.idjbackup` merge/restore round-trips remain intact.
        sourcePrefs = load([MusicSourcePref].self, key: Self.sourcesKey) ?? []
    }

    var enabledOnlineSources: [MusicSourceKind] {
        (PluginStore.musicPlugins().isEmpty && MusicFreePluginStore.shared.enabledPlugins().isEmpty) ? [] : [.plugin]
    }

    func isSourceLoggedIn(_ kind: MusicSourceKind) -> Bool {
        if kind == .plugin { return hasAnyLoggedInSource }
        guard let ck = sourcePrefs.first(where: { $0.kind == kind })?.customCookie else { return false }
        return !ck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func isTrackLoggedIn(_ track: MusicTrack) -> Bool {
        if let pid = track.pluginId, !pid.isEmpty {
            return PluginAccountManager.shared.isLoggedIn(pid)
        }
        return isSourceLoggedIn(track.source)
    }

    func isFavorite(_ track: MusicTrack) -> Bool {
        favorites.contains { $0.id == track.id || ($0.title == track.title && $0.artist == track.artist) }
    }

    func toggleFavorite(_ track: MusicTrack) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        if let idx = favorites.firstIndex(where: { $0.id == track.id || ($0.title == track.title && $0.artist == track.artist) }) {
            let removed = favorites.remove(at: idx)
            let prevAdd = max(syncMeta.favAdded[removed.id] ?? 0, syncMeta.favAdded[track.id] ?? 0)
            syncMeta.favAdded.removeValue(forKey: removed.id)
            syncMeta.favAdded.removeValue(forKey: track.id)
            syncMeta.favDeleted[removed.id] = max(nowMs, prevAdd + 1)
            syncMeta.favDeleted[track.id] = max(nowMs, prevAdd + 1)
        } else {
            let prevDel = syncMeta.favDeleted[track.id] ?? 0
            favorites.insert(track, at: 0)
            syncMeta.favAdded[track.id] = max(nowMs, prevDel + 1)
            syncMeta.favDeleted.removeValue(forKey: track.id)
        }
        save(favorites, key: Self.favoritesKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    func recordPlay(_ track: MusicTrack) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        recents.removeAll { $0.id == track.id }
        recents.insert(track, at: 0)
        if recents.count > 80 { recents = Array(recents.prefix(80)) }
        syncMeta.recentsPlayedAt[track.id] = max(nowMs, (syncMeta.recentsPlayedAt[track.id] ?? 0) + 1)
        let activeRecents = Set(recents.map(\.id))
        syncMeta.recentsPlayedAt = syncMeta.recentsPlayedAt.filter { activeRecents.contains($0.key) }
        save(recents, key: Self.recentsKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    @discardableResult
    func cloneChartAsPlaylist(name: String, tracks: [MusicTrack]) -> (added: Int, skipped: Int) {
        if let idx = playlists.firstIndex(where: { $0.name == name }) {
            var existing = playlists[idx]
            let existingKeys = Set(existing.tracks.map { "\($0.title.lowercased())|\($0.artist.lowercased())" })
            var added = 0, skipped = 0
            for t in tracks {
                let k = "\(t.title.lowercased())|\(t.artist.lowercased())"
                if existingKeys.contains(k) { skipped += 1 }
                else { existing.tracks.append(t); added += 1 }
            }
            playlists[idx] = existing
            save(playlists, key: Self.playlistsKey)
            return (added, skipped)
        }
        var seen = Set<String>()
        var unique: [MusicTrack] = []
        var skipped = 0
        for t in tracks {
            let k = "\(t.title.lowercased())|\(t.artist.lowercased())"
            if seen.insert(k).inserted { unique.append(t) } else { skipped += 1 }
        }
        let pl = MusicPlaylist(
            id: UUID().uuidString,
            name: name,
            subtitle: "本地克隆歌单 · \(unique.count) 首",
            createdAt: Date(),
            tracks: unique
        )
        playlists.insert(pl, at: 0)
        save(playlists, key: Self.playlistsKey)
        return (unique.count, skipped)
    }

    func addTrack(_ track: MusicTrack, toPlaylistId pid: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == pid }) else { return }
        if !playlists[idx].tracks.contains(where: { $0.id == track.id }) {
            playlists[idx].tracks.insert(track, at: 0)
            playlists[idx].subtitle = "本地歌单 · \(playlists[idx].tracks.count) 首"
            save(playlists, key: Self.playlistsKey)
        }
    }

    func createPlaylist(name: String, initialTrack: MusicTrack? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let items = initialTrack.map { [$0] } ?? []
        let pl = MusicPlaylist(id: UUID().uuidString, name: trimmed, subtitle: "自建歌单 · \(items.count) 首", createdAt: Date(), tracks: items)
        playlists.insert(pl, at: 0)
        save(playlists, key: Self.playlistsKey)
    }

    func deletePlaylist(id: String) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        playlists.removeAll { $0.id == id }
        syncMeta.deletedPlaylists[id] = max(nowMs, (syncMeta.deletedPlaylists[id] ?? 0) + 1)
        save(playlists, key: Self.playlistsKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    func toggleSource(_ id: String) {
        guard let idx = sourcePrefs.firstIndex(where: { $0.id == id }) else { return }
        sourcePrefs[idx].enabled.toggle()
        save(sourcePrefs, key: Self.sourcesKey)
    }

    func promoteSource(_ id: String) {
        guard let idx = sourcePrefs.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        let item = sourcePrefs.remove(at: idx)
        sourcePrefs.insert(item, at: 0)
        save(sourcePrefs, key: Self.sourcesKey)
    }

    private func ensureSourcePrefIndex(for id: String) -> Int? {
        if let idx = sourcePrefs.firstIndex(where: { $0.id == id }) {
            return idx
        }
        guard let kind = MusicSourceKind(rawValue: id) else { return nil }
        sourcePrefs.append(MusicSourcePref(id: id, kind: kind, enabled: false))
        return sourcePrefs.count - 1
    }

    func setSourceCookie(_ id: String, cookie: String?) {
        guard let idx = ensureSourcePrefIndex(for: id) else { return }
        let kind = sourcePrefs[idx].kind
        let trimmed = cookie?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        sourcePrefs[idx].customCookie = (trimmed?.isEmpty == false) ? trimmed : nil
        if sourcePrefs[idx].customCookie == nil {
            sourcePrefs[idx].accountNickname = nil
            sourcePrefs[idx].accountAvatarURL = nil
            let prevUpd = syncMeta.sourceUpdatedAt[kind.rawValue] ?? 0
            syncMeta.sourceLoggedOutAt[kind.rawValue] = max(nowMs, prevUpd + 1)
            cloudPlaylists.removeAll { $0.source == kind }
            save(cloudPlaylists, key: Self.cloudPlaylistsKey)
        } else {
            let prevOut = syncMeta.sourceLoggedOutAt[kind.rawValue] ?? 0
            syncMeta.sourceUpdatedAt[kind.rawValue] = max(nowMs, prevOut + 1)
        }
        save(sourcePrefs, key: Self.sourcesKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    func setSourceAccount(_ id: String, cookie: String, nickname: String?, avatarURL: String?) {
        guard let idx = ensureSourcePrefIndex(for: id) else { return }
        let kind = sourcePrefs[idx].kind
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let prevOut = syncMeta.sourceLoggedOutAt[kind.rawValue] ?? 0
        sourcePrefs[idx].customCookie = cookie
        sourcePrefs[idx].accountNickname = nickname
        sourcePrefs[idx].accountAvatarURL = avatarURL
        syncMeta.sourceUpdatedAt[kind.rawValue] = max(nowMs, prevOut + 1)
        save(sourcePrefs, key: Self.sourcesKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    func logoutSource(_ id: String) {
        setSourceCookie(id, cookie: nil)
    }

    func cookie(for kind: MusicSourceKind) -> String? {
        sourcePrefs.first(where: { $0.kind == kind })?.customCookie
    }

    var cookieMap: [MusicSourceKind: String] {
        var map: [MusicSourceKind: String] = [:]
        for p in sourcePrefs {
            if let ck = p.customCookie?.trimmingCharacters(in: .whitespacesAndNewlines), !ck.isEmpty {
                map[p.kind] = ck
            }
        }
        return map
    }

    var hasAnyLoggedInSource: Bool {
        PluginStore.musicPlugins().contains { PluginAccountManager.shared.isLoggedIn($0.id) }
    }

    var loginFingerprint: String {
        PluginStore.musicPlugins().compactMap { p -> String? in
            guard let prof = PluginAccountManager.shared.profile(for: p.id) else { return nil }
            return "\(p.id):\(prof.id):\(prof.nickname)"
        }.joined(separator: "|")
    }

    func updateCloudPlaylistTracks(playlistId: String, tracks: [MusicTrack]) {
        guard !tracks.isEmpty, let idx = cloudPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        cloudPlaylists[idx].tracks = tracks
        cloudPlaylists[idx].trackCountHint = max(cloudPlaylists[idx].trackCountHint ?? 0, tracks.count)
        save(cloudPlaylists, key: Self.cloudPlaylistsKey)
    }

    @discardableResult
    func syncCloudPlaylists() async -> Int {
        let loggedInPlugins = PluginStore.musicPlugins(capability: "accountPlaylists")
            .filter { PluginAccountManager.shared.isLoggedIn($0.id) }
        guard !loggedInPlugins.isEmpty else {
            if !cloudPlaylists.isEmpty {
                cloudPlaylists = []
                save(cloudPlaylists, key: Self.cloudPlaylistsKey)
            }
            return 0
        }
        if syncingCloudPlaylists { return cloudPlaylists.count }
        syncingCloudPlaylists = true
        defer { syncingCloudPlaylists = false }
        var fetched: [MusicPlaylist] = []
        for rec in loggedInPlugins {
            let list = await JSMusicProvider(pluginID: rec.id).accountPlaylists()
            fetched.append(contentsOf: list)
        }
        if !fetched.isEmpty {
            let existingTracks = Dictionary(uniqueKeysWithValues: cloudPlaylists.map { ($0.id, $0.tracks) })
            cloudPlaylists = fetched.map { pl in
                var merged = pl
                if merged.tracks.isEmpty, let cached = existingTracks[pl.id], !cached.isEmpty {
                    merged.tracks = cached
                }
                return merged
            }
            save(cloudPlaylists, key: Self.cloudPlaylistsKey)
        }
        return cloudPlaylists.count
    }

    func saveNAS(_ config: MusicNASConfig) {
        if let idx = nasConfigs.firstIndex(where: { $0.id == config.id }) {
            nasConfigs[idx] = config
        } else {
            nasConfigs.append(config)
        }
        syncMeta.deletedNas.removeValue(forKey: config.id)
        save(nasConfigs, key: Self.nasKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    func removeNAS(id: String) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        nasConfigs.removeAll { $0.id == id }
        nasTracksByConfig.removeValue(forKey: id)
        rebuildNASTracksAndPersist()
        syncMeta.deletedNas[id] = max(nowMs, (syncMeta.deletedNas[id] ?? 0) + 1)
        save(nasConfigs, key: Self.nasKey)
        save(syncMeta, key: Self.syncMetaKey)
    }

    /// Smart-merge incoming music collections & login cookies (LWW) so pull-before-push never wipes local logins/recents.
    nonisolated static func mergeState(
        localFavs: [MusicTrack],
        localRecents: [MusicTrack],
        localPlaylists: [MusicPlaylist],
        localNas: [MusicNASConfig],
        localSources: [MusicSourcePref],
        localMeta: MusicSyncMeta,
        incomingFavs: [MusicTrack],
        incomingRecents: [MusicTrack],
        incomingPlaylists: [MusicPlaylist],
        incomingNas: [MusicNASConfig],
        incomingSources: [MusicSourcePref],
        incomingMeta: MusicSyncMeta
    ) -> (
        favorites: [MusicTrack],
        recents: [MusicTrack],
        playlists: [MusicPlaylist],
        nas: [MusicNASConfig],
        sources: [MusicSourcePref],
        meta: MusicSyncMeta
    ) {
        var meta = localMeta
        for (k, v) in incomingMeta.favAdded where v > (meta.favAdded[k] ?? 0) { meta.favAdded[k] = v }
        for (k, v) in incomingMeta.favDeleted where v > (meta.favDeleted[k] ?? 0) { meta.favDeleted[k] = v }
        for (k, v) in incomingMeta.recentsPlayedAt where v > (meta.recentsPlayedAt[k] ?? 0) { meta.recentsPlayedAt[k] = v }
        for (k, v) in incomingMeta.deletedPlaylists where v > (meta.deletedPlaylists[k] ?? 0) { meta.deletedPlaylists[k] = v }
        for (k, v) in incomingMeta.deletedNas where v > (meta.deletedNas[k] ?? 0) { meta.deletedNas[k] = v }

        // 1. Favorites with LWW tombstones
        var favById: [String: MusicTrack] = [:]
        var favOrder: [String] = []
        for t in incomingFavs + localFavs {
            if favById[t.id] == nil { favById[t.id] = t; favOrder.append(t.id) }
        }
        var aliveFavIds: [String] = []
        for id in favOrder {
            let a = meta.favAdded[id] ?? 0
            let d = meta.favDeleted[id] ?? 0
            if d > 0 && a <= d { continue }
            if d > 0 && a > d { meta.favDeleted.removeValue(forKey: id) }
            aliveFavIds.append(id)
        }
        aliveFavIds.sort { (meta.favAdded[$0] ?? 0) > (meta.favAdded[$1] ?? 0) }
        let mergedFavs = aliveFavIds.compactMap { favById[$0] }
        let aliveFavSet = Set(aliveFavIds)
        meta.favAdded = meta.favAdded.filter { aliveFavSet.contains($0.key) }

        // 2. Recents merged by playedAt (preserving newest-first order)
        var recById: [String: MusicTrack] = [:]
        var recOrder: [String] = []
        for t in localRecents + incomingRecents {
            if recById[t.id] == nil { recById[t.id] = t; recOrder.append(t.id) }
        }
        let sortedRecIds = recOrder.sorted { (meta.recentsPlayedAt[$0] ?? 0) > (meta.recentsPlayedAt[$1] ?? 0) }
        let mergedRecents = Array(sortedRecIds.prefix(120)).compactMap { recById[$0] }

        // 3. Local playlists merged by id (union tracks, honoring playlist deletions)
        var plById: [String: MusicPlaylist] = [:]
        var plOrder: [String] = []
        for pl in localPlaylists {
            if plById[pl.id] == nil { plById[pl.id] = pl; plOrder.append(pl.id) }
        }
        for pl in incomingPlaylists {
            if var cur = plById[pl.id] {
                var seen = Set(cur.tracks.map(\.id))
                for t in pl.tracks where seen.insert(t.id).inserted { cur.tracks.append(t) }
                cur.subtitle = "自建歌单 · \(cur.tracks.count) 首"
                plById[pl.id] = cur
            } else {
                plById[pl.id] = pl
                plOrder.append(pl.id)
            }
        }
        let mergedPlaylists = plOrder.compactMap { id -> MusicPlaylist? in
            guard let pl = plById[id] else { return nil }
            let delTs = meta.deletedPlaylists[id] ?? 0
            let createdMs = Int64((pl.createdAt.timeIntervalSince1970 * 1000.0).rounded())
            if delTs > 0 && createdMs <= delTs { return nil }
            return pl
        }

        // 4. NAS configs unioned by id (honoring deletions)
        var nasById: [String: MusicNASConfig] = [:]
        var nasOrder: [String] = []
        for n in incomingNas + localNas {
            if nasById[n.id] == nil { nasById[n.id] = n; nasOrder.append(n.id) }
        }
        let mergedNas = nasOrder.compactMap { id -> MusicNASConfig? in
            if (meta.deletedNas[id] ?? 0) > 0 { return nil }
            return nasById[id]
        }

        // 5. Music source prefs & account login cookies (LWW per platform — never wipe local login with empty remote!)
        var mergedSources = localSources
        if mergedSources.isEmpty { mergedSources = incomingSources }
        for inc in incomingSources {
            let k = inc.kind.rawValue
            let incCookie = inc.customCookie?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasIncCookie = !(incCookie ?? "").isEmpty
            let incUpd = incomingMeta.sourceUpdatedAt[k] ?? (hasIncCookie ? 1 : 0)
            let incOut = incomingMeta.sourceLoggedOutAt[k] ?? 0

            if let idx = mergedSources.firstIndex(where: { $0.kind == inc.kind }) {
                let locCookie = mergedSources[idx].customCookie?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hasLocCookie = !(locCookie ?? "").isEmpty
                let locUpd = localMeta.sourceUpdatedAt[k] ?? (hasLocCookie ? 1 : 0)
                let locOut = localMeta.sourceLoggedOutAt[k] ?? 0

                let bestOut = max(locOut, incOut)
                let bestUpd = max(locUpd, incUpd)
                if bestOut > 0 { meta.sourceLoggedOutAt[k] = bestOut }
                if bestUpd > 0 { meta.sourceUpdatedAt[k] = bestUpd }

                if bestOut > bestUpd {
                    mergedSources[idx].customCookie = nil
                    mergedSources[idx].accountNickname = nil
                    mergedSources[idx].accountAvatarURL = nil
                } else if hasIncCookie && (!hasLocCookie || incUpd >= locUpd) {
                    mergedSources[idx].customCookie = incCookie
                    if let nick = inc.accountNickname, !nick.isEmpty { mergedSources[idx].accountNickname = nick }
                    if let av = inc.accountAvatarURL, !av.isEmpty { mergedSources[idx].accountAvatarURL = av }
                }
            } else {
                var added = inc
                if incOut > incUpd {
                    added.customCookie = nil
                    added.accountNickname = nil
                    added.accountAvatarURL = nil
                }
                mergedSources.append(added)
                if incOut > 0 { meta.sourceLoggedOutAt[k] = max(meta.sourceLoggedOutAt[k] ?? 0, incOut) }
                if incUpd > 0 { meta.sourceUpdatedAt[k] = max(meta.sourceUpdatedAt[k] ?? 0, incUpd) }
            }
        }

        return (mergedFavs, mergedRecents, mergedPlaylists, mergedNas, mergedSources, meta)
    }

    func deleteNAS(id: String) { removeNAS(id: id) }

    func setNASTracks(_ tracks: [MusicTrack], for configId: String? = nil) {
        if let cid = configId, !cid.isEmpty {
            nasTracksByConfig[cid] = tracks
            rebuildNASTracksAndPersist()
        } else {
            nasTracksByConfig = tracks.isEmpty ? [:] : ["_default": tracks]
            nasTracks = tracks
            persistNASTracksAsync(nasTracksByConfig)
        }
    }

    private func rebuildNASTracksAndPersist() {
        let validIds = Set(nasConfigs.map(\.id))
        var merged: [MusicTrack] = []
        var seen = Set<String>()
        for cfg in nasConfigs {
            for t in nasTracksByConfig[cfg.id] ?? [] where seen.insert(t.id).inserted {
                merged.append(t)
            }
        }
        for (k, list) in nasTracksByConfig where !validIds.contains(k) && k == "_default" {
            for t in list where seen.insert(t.id).inserted {
                merged.append(t)
            }
        }
        nasTracks = merged
        persistNASTracksAsync(nasTracksByConfig)
    }

    private func loadCachedNASTracksAsync() {
        let url = nasTracksCacheURL
        Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let dict = try? JSONDecoder().decode([String: [MusicTrack]].self, from: data),
                  !dict.isEmpty else { return }
            await MainActor.run {
                let store = MusicStore.shared
                guard store.nasTracks.isEmpty else { return }
                let validIds = Set(store.nasConfigs.map(\.id))
                store.nasTracksByConfig = dict.filter { validIds.contains($0.key) || ($0.key == "_default" && !validIds.isEmpty) }
                var merged: [MusicTrack] = []
                var seen = Set<String>()
                for cfg in store.nasConfigs {
                    for t in store.nasTracksByConfig[cfg.id] ?? [] where seen.insert(t.id).inserted {
                        merged.append(t)
                    }
                }
                if merged.isEmpty, let legacy = store.nasTracksByConfig["_default"] {
                    merged = legacy
                }
                store.nasTracks = merged
            }
        }
    }

    private func persistNASTracksAsync(_ snapshot: [String: [MusicTrack]]) {
        let url = nasTracksCacheURL
        Task.detached(priority: .utility) {
            if snapshot.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    var formattedCacheSize: String {
        let mb = Double(cacheBytes) / 1_048_576.0
        if mb >= 1024 { return String(format: "%.2f GB", mb / 1024.0) }
        return String(format: "%.1f MB", mb)
    }

    // MARK: - Smart LRU Local Audio Cache (Real Extensions Required by AVFoundation)

    func cachedFileURL(for track: MusicTrack) -> URL? {
        let base = safeCacheStem(for: track)
        for ext in ["flac", "wav", "m4a", "mp3", "aac"] {
            let f = cacheDirectory.appendingPathComponent("\(base).\(ext)")
            if FileManager.default.fileExists(atPath: f.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: f.path),
               let sz = attrs[.size] as? Int64, sz > 16_384 {
                return f
            }
        }
        return nil
    }

    func removeCachedFile(for track: MusicTrack) {
        let base = safeCacheStem(for: track)
        let dir = cacheDirectory
        Task.detached(priority: .utility) {
            for ext in ["flac", "wav", "m4a", "mp3", "aac", "audio"] {
                let f = dir.appendingPathComponent("\(base).\(ext)")
                try? FileManager.default.removeItem(at: f)
            }
            let stats = Self.computeCacheStats(in: dir)
            await MainActor.run {
                MusicStore.shared.cacheBytes = stats.bytes
                MusicStore.shared.cachedCount = stats.count
            }
        }
    }

    func cacheAudioData(_ data: Data, for track: MusicTrack, sourceURL: URL? = nil) {
        guard data.count > 16_384, let ext = Self.detectAudioExtension(data: data, url: sourceURL) else { return }
        let base = safeCacheStem(for: track)
        let dir = cacheDirectory
        let maxMB = settings.maxCacheMB
        Task.detached(priority: .background) {
            Self.writeCachedAudioOffMain(data: data, ext: ext, base: base, dir: dir, maxCacheMB: maxMB)
            let stats = Self.computeCacheStats(in: dir)
            await MainActor.run {
                MusicStore.shared.cacheBytes = stats.bytes
                MusicStore.shared.cachedCount = stats.count
            }
        }
    }

    /// Background-safe write + LRU trim so large FLAC saves never block the UI thread.
    nonisolated static func writeCachedAudioOffMain(data: Data, ext: String, base: String, dir: URL, maxCacheMB: Int) {
        for oldExt in ["flac", "wav", "m4a", "mp3", "aac", "audio"] where oldExt != ext {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(base).\(oldExt)"))
        }
        let dest = dir.appendingPathComponent("\(base).\(ext)")
        try? data.write(to: dest, options: .atomic)
        trimCacheLRUIfNeeded(in: dir, maxCacheMB: maxCacheMB)
    }

    nonisolated static func detectAudioExtension(data: Data, url: URL?) -> String? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0x3C || b[0] == 0x7B { return nil }
        if b[0] == 0x66 && b[1] == 0x4C && b[2] == 0x61 && b[3] == 0x43 { return "flac" }
        if b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 { return "m4a" }
        if (b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) || (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) { return "mp3" }
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 { return "wav" }
        let pathExt = url?.pathExtension.lowercased() ?? ""
        if ["mp3", "m4a", "flac", "aac", "wav"].contains(pathExt) { return pathExt }
        return nil
    }

    nonisolated private static func purgeLegacyDotAudioFiles(in dir: URL) {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for u in items where u.pathExtension.lowercased() == "audio" {
                try? fm.removeItem(at: u)
            }
        }
    }

    func clearCache() {
        let dir = cacheDirectory
        cacheBytes = 0
        cachedCount = 0
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for u in items { try? fm.removeItem(at: u) }
            }
            let stats = Self.computeCacheStats(in: dir)
            await MainActor.run {
                MusicStore.shared.cacheBytes = stats.bytes
                MusicStore.shared.cachedCount = stats.count
            }
        }
    }

    func clearAudioCache() { clearCache() }

    func refreshCacheStats() {
        let dir = cacheDirectory
        Task.detached(priority: .utility) {
            let stats = Self.computeCacheStats(in: dir)
            await MainActor.run {
                MusicStore.shared.cacheBytes = stats.bytes
                MusicStore.shared.cachedCount = stats.count
            }
        }
    }

    nonisolated static func computeCacheStats(in dir: URL) -> (bytes: Int64, count: Int) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return (0, 0)
        }
        var total: Int64 = 0
        for u in items {
            let sz = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(sz)
        }
        return (total, items.count)
    }

    nonisolated private static func trimCacheLRUIfNeeded(in dir: URL, maxCacheMB: Int) {
        let limit = Int64(max(128, maxCacheMB)) * 1024 * 1024
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var entries: [(url: URL, size: Int64, date: Date)] = items.map { u in
            let rv = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (u, Int64(rv?.fileSize ?? 0), rv?.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        entries.sort { $0.date < $1.date }
        for e in entries where total > limit {
            try? fm.removeItem(at: e.url)
            total -= e.size
        }
    }

    nonisolated static func safeCacheStem(for trackId: String) -> String {
        trackId.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
    }

    private func safeCacheStem(for track: MusicTrack) -> String {
        Self.safeCacheStem(for: track.id)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

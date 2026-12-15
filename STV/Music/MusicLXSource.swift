import Foundation
import SwiftUI
import CQuickJS
import Compression
import Security

// MARK: - LX Music (洛雪音乐) Custom Source Models

struct LXDeclaredPlatform: Codable, Hashable {
    var name: String
    var type: String
    var actions: [String]
    var qualitys: [String]
}

struct LXMusicSourceConfig: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var description: String
    var version: String
    var author: String
    var homepage: String
    var sourceURL: String?
    var script: String
    var enabled: Bool
    var sources: [String: LXDeclaredPlatform]
    var addedAt: Date
    var lastError: String?

    var platformBadges: [String] {
        let map: [(String, String)] = [
            ("wy", "网易云"),
            ("tx", "QQ"),
            ("kg", "酷狗"),
            ("kw", "酷我"),
            ("mg", "咪咕"),
            ("qs", "汽水"),
            ("local", "本地")
        ]
        var out: [String] = []
        for (k, label) in map where sources[k] != nil {
            out.append(label)
        }
        for k in sources.keys.sorted() where !map.contains(where: { $0.0 == k }) {
            out.append(sources[k]?.name.isEmpty == false ? sources[k]!.name : k)
        }
        return out
    }

    var qualitySummary: String {
        let order = ["master", "hires", "flac24bit", "flac", "320k", "128k"]
        let all = Set(sources.values.flatMap(\.qualitys).map { $0.lowercased() })
        let sorted = order.filter { all.contains($0) }
        return sorted.isEmpty ? "标准" : sorted.joined(separator: " / ")
    }

    func supports(lxKey: String, action: String) -> Bool {
        guard let p = sources[lxKey] else { return false }
        return p.actions.isEmpty || p.actions.contains(action)
    }
}

struct LXScriptHeaderMeta {
    var name: String
    var description: String
    var version: String
    var author: String
    var homepage: String

    static func parse(from script: String, fallbackName: String = "洛雪自定义音源") -> LXScriptHeaderMeta {
        func extract(_ tag: String) -> String {
            let pattern = #"@\#(tag)\s+([^\r\n\*]+)"#
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
                  m.numberOfRanges > 1,
                  let r = Range(m.range(at: 1), in: script) else { return "" }
            return script[r].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let n = extract("name")
        return LXScriptHeaderMeta(
            name: n.isEmpty ? fallbackName : n,
            description: extract("description"),
            version: extract("version"),
            author: extract("author"),
            homepage: extract("homepage")
        )
    }
}

enum LXMusicSourceError: LocalizedError {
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

// MARK: - Store (Persisted locally, 100% serverless)

@MainActor
final class LXMusicSourceStore: ObservableObject {
    static let shared = LXMusicSourceStore()

    @Published private(set) var sources: [LXMusicSourceConfig] = []
    @Published var preferLXSource: Bool {
        didSet { UserDefaults.standard.set(preferLXSource, forKey: Self.preferKey) }
    }

    private static let preferKey = "stv.music.lx.prefer"
    /// 串行写盘：多次 `persist()` 按顺序落盘，`reloadFromDisk()` 先等待未完成的写入。
    private nonisolated static let writeQueue = DispatchQueue(label: "stv.music.lx.write", qos: .utility)
    private nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MusicLXSources.json")
    }

    private init() {
        preferLXSource = UserDefaults.standard.object(forKey: Self.preferKey) as? Bool ?? false
        sources = Self.loadFromDisk()
    }

    func reloadFromDisk() {
        Self.writeQueue.sync {}
        preferLXSource = UserDefaults.standard.object(forKey: Self.preferKey) as? Bool ?? false
        sources = Self.loadFromDisk()
    }

    func mergeFromSync(_ incoming: [LXMusicSourceConfig], prefer: Bool?) {
        if let prefer { preferLXSource = prefer }
        guard !incoming.isEmpty else { return }
        var next = sources
        var changed = false
        for item in incoming {
            guard !item.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let idx = next.firstIndex(where: {
                $0.id == item.id
                    || (!(item.sourceURL ?? "").isEmpty && $0.sourceURL == item.sourceURL)
                    || ($0.name == item.name && $0.author == item.author)
            }) {
                if item.addedAt >= next[idx].addedAt {
                    next[idx] = item
                    changed = true
                }
            } else {
                next.append(item)
                changed = true
            }
        }
        if changed {
            sources = next
            persist()
        }
    }

    private nonisolated static func loadFromDisk() -> [LXMusicSourceConfig] {
        guard let d = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([LXMusicSourceConfig].self, from: d) else { return [] }
        return list
    }

    private func persist() {
        let snapshot = sources
        let target = Self.fileURL
        Self.writeQueue.async {
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: target, options: .atomic)
            }
        }
    }

    var enabledSources: [LXMusicSourceConfig] {
        sources.filter(\.enabled)
    }

    func snapshotForResolver() -> (sources: [LXMusicSourceConfig], prefer: Bool) {
        (sources.filter(\.enabled), preferLXSource)
    }

    func importScript(_ raw: String, sourceURL: String? = nil, fallbackName: String? = nil) async throws -> LXMusicSourceConfig {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\u{FEFF}") { trimmed.removeFirst() }
        guard !trimmed.isEmpty else {
            throw LXMusicSourceError.invalidScript("脚本内容为空")
        }
        guard trimmed.count <= 4 * 1024 * 1024 else {
            throw LXMusicSourceError.invalidScript("脚本体积超过 4 MB 限制")
        }
        let header = LXScriptHeaderMeta.parse(from: trimmed, fallbackName: fallbackName ?? "洛雪自定义音源")
        let probed = try await LXMusicRuntime.probe(script: trimmed, meta: header)
        let existingIdx = sources.firstIndex { cfg in
            if let u = sourceURL, !u.isEmpty, cfg.sourceURL == u { return true }
            return cfg.name == header.name && cfg.author == header.author
        }
        let cfg = LXMusicSourceConfig(
            id: existingIdx.map { sources[$0].id } ?? UUID().uuidString,
            name: header.name,
            description: header.description,
            version: header.version.isEmpty ? "1.0.0" : header.version,
            author: header.author,
            homepage: header.homepage,
            sourceURL: sourceURL,
            script: trimmed,
            enabled: existingIdx.map { sources[$0].enabled } ?? true,
            sources: probed,
            addedAt: existingIdx.map { sources[$0].addedAt } ?? Date(),
            lastError: nil
        )
        if let i = existingIdx {
            sources[i] = cfg
        } else {
            sources.insert(cfg, at: 0)
        }
        persist()
        return cfg
    }

    func importFromURL(_ urlString: String) async throws -> LXMusicSourceConfig {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw LXMusicSourceError.invalidScript("请输入合法的 http/https 音源脚本链接（.js）")
        }
        guard !LXMusicRuntime.isBlockedHost(url.host ?? "") else {
            throw LXMusicSourceError.network("拒绝访问本机或内网地址")
        }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw LXMusicSourceError.network("下载失败（HTTP \(status)）")
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw LXMusicSourceError.invalidScript("脚本不是有效的 UTF-8 文本")
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        return try await importScript(text, sourceURL: clean, fallbackName: fallback.isEmpty ? "洛雪自定义音源" : fallback)
    }

    func refresh(_ config: LXMusicSourceConfig) async throws -> LXMusicSourceConfig {
        if let u = config.sourceURL, !u.isEmpty {
            return try await importFromURL(u)
        }
        return try await importScript(config.script, sourceURL: nil, fallbackName: config.name)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[i].enabled = on
        persist()
    }

    func promote(_ id: String) {
        guard let i = sources.firstIndex(where: { $0.id == id }), i > 0 else { return }
        let item = sources.remove(at: i)
        sources.insert(item, at: 0)
        persist()
    }

    func remove(_ id: String) {
        sources.removeAll { $0.id == id }
        persist()
    }
}

// MARK: - QuickJS Sandbox Runtime for LX Music Custom Sources

enum LXMusicRuntime {
    private static let memoryLimit: Int = 64 << 20
    private static let stackLimit: Int = 4 << 20

    static func lxSourceKey(for kind: MusicSourceKind) -> String? {
        switch kind {
        case .netease: return "wy"
        case .qq: return "tx"
        case .kugou: return "kg"
        case .qishui: return "qs"
        default: return nil
        }
    }

    static func lxSourceKey(for track: MusicTrack) -> String? {
        if let p = track.lxPlatform?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !p.isEmpty {
            return p
        }
        if let k = lxSourceKey(for: track.source) { return k }
        let hint = [track.pluginId ?? "", track.sourceDisplayLabel].joined(separator: " ").lowercased()
        if hint.contains("netease") || hint.contains("网易") { return "wy" }
        if hint.contains("qq") || hint.contains("tx") { return "tx" }
        if hint.contains("kugou") || hint.contains("酷狗") { return "kg" }
        if hint.contains("kuwo") || hint.contains("酷我") { return "kw" }
        if hint.contains("migu") || hint.contains("咪咕") { return "mg" }
        if hint.contains("qishui") || hint.contains("汽水") { return "qs" }
        return nil
    }

    static func qualityCandidates(for quality: MusicAudioQuality, declared: [String]) -> [String] {
        let base: [String] = switch quality {
        case .hires: ["hires", "flac24bit", "master", "flac", "320k", "128k"]
        case .lossless: ["flac", "320k", "128k"]
        case .exhigh: ["320k", "128k"]
        case .standard: ["128k"]
        }
        guard !declared.isEmpty else { return base }
        let set = Set(declared.map { $0.lowercased() })
        let filtered = base.filter { set.contains($0) }
        return filtered.isEmpty ? Array(declared.prefix(2)) : filtered
    }

    static func qualityDisplayBadge(_ lxQuality: String, sourceName: String) -> String {
        let q: String = switch lxQuality.lowercased() {
        case "master": "臻品母带"
        case "hires", "flac24bit": "Hi-Res 24bit"
        case "spatial", "atmos", "atmos_plus": "空间音频"
        case "flac": "FLAC 无损"
        case "320k": "HQ 320k"
        case "192k": "192k"
        default: "128k"
        }
        return "\(q) · \(sourceName)"
    }

    static func isBlockedHost(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.isEmpty || h == "localhost" || h == "0.0.0.0" || h == "::1" || h.hasSuffix(".local") { return true }
        if h.hasPrefix("127.") || h.hasPrefix("10.") || h.hasPrefix("169.254.") || h.hasPrefix("192.168.") { return true }
        if h.hasPrefix("172.") {
            let parts = h.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) { return true }
        }
        return false
    }

    /// Runs the script inside an isolated QuickJS context to verify it follows the LX Music spec and capture declared sources.
    static func probe(script: String, meta: LXScriptHeaderMeta) async throws -> [String: LXDeclaredPlatform] {
        let raw = try await runJS(script: script, meta: meta, invokeExpr: "globalThis.__lxGetInited()", timeout: 10)
        guard let dict = raw as? [String: Any] else {
            throw LXMusicSourceError.invalidScript("脚本未返回有效的初始化结果")
        }
        let hasHandler = dict["hasHandler"] as? Bool ?? false
        let inited = dict["inited"] as? [String: Any]
        guard hasHandler, let sourcesObj = inited?["sources"] as? [String: Any], !sourcesObj.isEmpty else {
            throw LXMusicSourceError.invalidScript("未检测到标准洛雪音源协议（需调用 lx.on(EVENT_NAMES.request, ...) 与 lx.send(EVENT_NAMES.inited, { sources })）")
        }
        var parsed: [String: LXDeclaredPlatform] = [:]
        for (key, value) in sourcesObj {
            guard let info = value as? [String: Any] else { continue }
            let name = info["name"] as? String ?? key
            let type = info["type"] as? String ?? "music"
            let actions = (info["actions"] as? [String]) ?? ["musicUrl"]
            let qualitys = (info["qualitys"] as? [String]) ?? ["128k", "320k"]
            parsed[key.lowercased()] = LXDeclaredPlatform(name: name, type: type, actions: actions, qualitys: qualitys)
        }
        guard !parsed.isEmpty else {
            throw LXMusicSourceError.invalidScript("脚本声明的音源列表为空")
        }
        return parsed
    }

    static func resolveFromSource(
        _ cfg: LXMusicSourceConfig,
        for track: MusicTrack,
        preferredQuality: MusicAudioQuality,
        requireEnabled: Bool = true
    ) async -> MusicProviderHub.ResolvedAudio? {
        guard let lxKey = lxSourceKey(for: track) else { return nil }
        if requireEnabled && !cfg.enabled { return nil }
        guard cfg.supports(lxKey: lxKey, action: "musicUrl") else { return nil }
        let declaredQ = cfg.sources[lxKey]?.qualitys ?? []
        let tiers = qualityCandidates(for: preferredQuality, declared: declaredQ)
        guard !tiers.isEmpty else { return nil }
        let meta = LXScriptHeaderMeta(name: cfg.name, description: cfg.description, version: cfg.version, author: cfg.author, homepage: cfg.homepage)
        let batch: [[String: Any]] = tiers.map { q in
            ["quality": q, "payload": buildPayload(lxKey: lxKey, action: "musicUrl", track: track, quality: q)]
        }
        guard let batchJSON = encodeJSON(batch) else { return nil }
        if let res = try? await runJS(script: cfg.script, meta: meta, invokeExpr: "globalThis.__lxDispatchFirst(\(batchJSON))", timeout: 22),
           let dict = res as? [String: Any],
           let q = dict["quality"] as? String,
           let rawResult = dict["result"],
           let resolved = parseMusicURLResult(rawResult, track: track, lxQuality: q, sourceName: cfg.name) {
            return resolved
        }
        return nil
    }

    static func resolveAudio(
        for track: MusicTrack,
        preferredQuality: MusicAudioQuality,
        sources: [LXMusicSourceConfig],
        excludingURL: URL? = nil
    ) async -> MusicProviderHub.ResolvedAudio? {
        guard !sources.isEmpty else { return nil }
        for cfg in sources where cfg.enabled {
            if let resolved = await resolveFromSource(cfg, for: track, preferredQuality: preferredQuality, requireEnabled: true) {
                if let ex = excludingURL, resolved.url == ex { continue }
                return resolved
            }
        }
        return nil
    }

    static func resolveLyrics(
        for track: MusicTrack,
        sources: [LXMusicSourceConfig]
    ) async -> [MusicLyricLine] {
        guard let lxKey = lxSourceKey(for: track), !sources.isEmpty else { return [] }
        for cfg in sources where cfg.enabled && cfg.supports(lxKey: lxKey, action: "lyric") {
            let meta = LXScriptHeaderMeta(name: cfg.name, description: cfg.description, version: cfg.version, author: cfg.author, homepage: cfg.homepage)
            let payload = buildPayload(lxKey: lxKey, action: "lyric", track: track, quality: "128k")
            guard let payloadJSON = encodeJSON(payload) else { continue }
            if let res = try? await runJS(script: cfg.script, meta: meta, invokeExpr: "globalThis.__lxDispatch(\(payloadJSON))", timeout: 12) {
                if let dict = res as? [String: Any] {
                    let main = (dict["lyric"] as? String) ?? (dict["lxlyric"] as? String) ?? ""
                    let trans = (dict["tlyric"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let roma = (dict["rlyric"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !main.isEmpty {
                        let parsed = MusicLyricsParser.parse(lrc: main, translation: trans, romaji: roma)
                        if !parsed.isEmpty { return parsed }
                    }
                } else if let str = res as? String, !str.isEmpty {
                    let parsed = MusicLyricsParser.parse(lrc: str)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }
        return []
    }

    private static func buildPayload(lxKey: String, action: String, track: MusicTrack, quality: String) -> [String: Any] {
        let hash = (track.extraHash?.isEmpty == false) ? track.extraHash! : track.sourceId
        var musicInfo: [String: Any] = [
            "id": track.sourceId,
            "songmid": track.sourceId,
            "name": track.title,
            "singer": track.artist,
            "albumName": track.album,
            "interval": track.formattedDuration,
            "source": lxKey,
            "img": track.coverURL,
        ]
        var metaObj: [String: Any] = [
            "songId": track.sourceId,
            "albumName": track.album,
            "picUrl": track.coverURL,
        ]
        if lxKey == "tx" {
            musicInfo["strMediaMid"] = hash
            metaObj["strMediaMid"] = hash
        } else if lxKey == "kg" {
            musicInfo["hash"] = hash
            metaObj["hash"] = hash
            if let aid = track.albumId {
                musicInfo["albumId"] = aid
                metaObj["albumId"] = aid
            }
        }
        musicInfo["meta"] = metaObj
        return [
            "source": lxKey,
            "action": action,
            "info": [
                "type": quality,
                "musicInfo": musicInfo,
            ],
        ]
    }

    private static func parseMusicURLResult(
        _ raw: Any,
        track: MusicTrack,
        lxQuality: String,
        sourceName: String
    ) -> MusicProviderHub.ResolvedAudio? {
        var urlStr: String?
        var headers: [String: String] = [:]
        if let s = raw as? String {
            urlStr = s.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let dict = raw as? [String: Any] {
            urlStr = ((dict["url"] as? String) ?? (dict["musicUrl"] as? String) ?? (dict["data"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let h = dict["headers"] as? [String: String] { headers = h }
        }
        guard let candidate = urlStr,
              candidate.hasPrefix("http://") || candidate.hasPrefix("https://"),
              let parsed = URL(string: candidate),
              !isBlockedHost(parsed.host ?? "") else { return nil }
        return MusicProviderHub.ResolvedAudio(
            url: parsed,
            headers: headers,
            qualityLabel: qualityDisplayBadge(lxQuality, sourceName: sourceName),
            entitlement: .full,
            actualSource: track.source,
            isCached: false
        )
    }

    private static func encodeJSON(_ obj: Any) -> String? {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: - Isolated QuickJS Execution

    private final class HostBridge {
        var requestCount = 0
        static let maxRequests = 32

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
            case "crypto.md5":
                let d = try PluginCrypto.hash(alg: "md5", Data(str("text").utf8))
                return try jsonOut(try PluginCrypto.encode(d, "hex"))
            case "crypto.randomBytes":
                let size = min(max(1, args["size"] as? Int ?? 16), 4096)
                var bytes = [UInt8](repeating: 0, count: size)
                _ = SecRandomCopyBytes(kSecRandomDefault, size, &bytes)
                return try jsonOut(Data(bytes).base64EncodedString())
            case "crypto.aes":
                let encrypt = str("op") != "decrypt"
                let rawMode = str("mode").lowercased()
                let mode: String = rawMode.contains("ecb") ? "ecb"
                    : rawMode.contains("ctr") ? "ctr"
                    : rawMode.contains("gcm") ? "gcm" : "cbc"
                let data = try PluginCrypto.decode(str("data"), "base64")
                let key = try PluginCrypto.decode(str("key"), "base64")
                let ivStr = str("iv")
                let iv = ivStr.isEmpty ? nil : try PluginCrypto.decode(ivStr, "base64")
                let res = try PluginCrypto.aes(encrypt: encrypt, mode: mode, key: key, iv: iv, data: data, padding: true)
                return try jsonOut(res.base64EncodedString())
            case "crypto.rsa":
                let data = try PluginCrypto.decode(str("data"), "base64")
                let key = try PluginCrypto.publicKey(pem: str("key"))
                var cfErr: Unmanaged<CFError>?
                guard let out = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data as CFData, &cfErr) as Data? else {
                    throw LXMusicSourceError.runtime("RSA 加密失败")
                }
                return try jsonOut(out.base64EncodedString())
            case "zlib.deflate":
                let data = try PluginCrypto.decode(str("data"), "base64")
                let out = try zlibCompress(data)
                return try jsonOut(out.base64EncodedString())
            case "zlib.inflate":
                let data = try PluginCrypto.decode(str("data"), "base64")
                let out = try zlibDecompress(data)
                return try jsonOut(out.base64EncodedString())
            case "http":
                requestCount += 1
                guard requestCount <= Self.maxRequests else {
                    return try jsonOut(["error": "单次解析请求次数超限"])
                }
                return try jsonOut(performSyncHTTP(args))
            default:
                throw LXMusicSourceError.runtime("不支持的 LX 宿主能力: \(name)")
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
            let timeoutSec = min(max(3.0, (args["timeout"] as? Double ?? 15000.0) / 1000.0), 20.0)
            var req = URLRequest(url: url, timeoutInterval: timeoutSec)
            req.httpMethod = (args["method"] as? String ?? "GET").uppercased()
            if let hdrs = args["headers"] as? [String: Any] {
                for (k, v) in hdrs { req.setValue("\(v)", forHTTPHeaderField: k) }
            }
            if req.value(forHTTPHeaderField: "User-Agent") == nil {
                req.setValue("lx-music-request/2.0.0", forHTTPHeaderField: "User-Agent")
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
            } else if let form = (args["form"] as? [String: Any]) ?? (args["formData"] as? [String: Any]) {
                let encoded = form.map { k, v in
                    let ek = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
                    let ev = "\(v)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "\(v)"
                    return "\(ek)=\(ev)"
                }.joined(separator: "&")
                req.httpBody = Data(encoded.utf8)
                if req.value(forHTTPHeaderField: "Content-Type") == nil {
                    req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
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
                    "statusCode": http?.statusCode ?? 0,
                    "statusMessage": HTTPURLResponse.localizedString(forStatusCode: http?.statusCode ?? 0),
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

        private func zlibCompress(_ input: Data) throws -> Data {
            let cap = max(64, input.count + 64)
            var out = [UInt8](repeating: 0, count: cap)
            let written = input.withUnsafeBytes { src -> Int in
                guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_encode_buffer(&out, cap, base, input.count, nil, COMPRESSION_ZLIB)
            }
            guard written > 0 else { throw LXMusicSourceError.runtime("zlib 压缩失败") }
            // Wrap raw deflate in standard 2-byte zlib header + Adler-32 trailer for Node zlib compatibility
            var wrapped = Data([0x78, 0x9C])
            wrapped.append(contentsOf: out[0..<written])
            var s1: UInt32 = 1, s2: UInt32 = 0
            for b in input {
                s1 = (s1 + UInt32(b)) % 65521
                s2 = (s2 + s1) % 65521
            }
            var adler = ((s2 << 16) | s1).bigEndian
            withUnsafeBytes(of: &adler) { wrapped.append(contentsOf: $0) }
            return wrapped
        }

        private func zlibDecompress(_ input: Data) throws -> Data {
            // Strip optional 2-byte zlib header (0x78 ..) so Apple COMPRESSION_ZLIB (raw RFC1951 deflate) handles both
            let payload: Data = (input.count >= 6 && input[0] == 0x78) ? input.subdata(in: 2..<(input.count - 4)) : input
            var cap = max(256, payload.count * 8)
            for _ in 0..<4 {
                var out = [UInt8](repeating: 0, count: cap)
                let written = payload.withUnsafeBytes { src -> Int in
                    guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                    return compression_decode_buffer(&out, cap, base, payload.count, nil, COMPRESSION_ZLIB)
                }
                if written > 0 && written < cap {
                    return Data(out[0..<written])
                }
                cap *= 4
            }
            throw LXMusicSourceError.runtime("zlib 解压失败")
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
            let payload = ["code": "E_LX", "message": error.localizedDescription]
            let s = (try? JSONSerialization.data(withJSONObject: payload)).map { String(decoding: $0, as: UTF8.self) }
                ?? #"{"code":"E_LX","message":"host error"}"#
            return strdup(s)
        }
    }

    private static func prelude(meta: LXScriptHeaderMeta, rawScript: String) -> String {
        let infoObj: [String: Any] = [
            "name": meta.name,
            "description": meta.description,
            "version": meta.version,
            "author": meta.author,
            "homepage": meta.homepage,
            "rawScript": rawScript,
        ]
        let infoJSON = encodeJSON(infoObj) ?? "{}"
        return """
        (function(g) {
          const EVENT_NAMES = { request: 'request', inited: 'inited', updateAlert: 'updateAlert' };
          let _requestHandler = null;
          let _initedData = null;
          let _updateAlert = null;
          let _dispatching = false;
          function lxCall(name, args) {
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
            if (typeof data === 'string') return lxCall('b64.enc', { text: data, enc: 'utf8' });
            const u8 = bytesFromAny(data);
            let bin = '';
            for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
            return lxCall('b64.enc', { text: bin, enc: 'latin1' });
          }
          function fromBase64(b64) {
            const bin = lxCall('b64.dec', { b64: String(b64 || ''), enc: 'latin1' });
            const out = new Uint8Array(bin.length);
            for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i) & 0xff;
            out.toString = (fmt) => lxBufToString(out, fmt);
            return out;
          }
          function lxBufFrom(data, encoding) {
            if (data instanceof Uint8Array) {
              const c = new Uint8Array(data);
              c.toString = (fmt) => lxBufToString(c, fmt);
              return c;
            }
            if (Array.isArray(data)) {
              const c = new Uint8Array(data);
              c.toString = (fmt) => lxBufToString(c, fmt);
              return c;
            }
            const enc = String(encoding || 'utf8').toLowerCase();
            const b64 = lxCall('b64.enc', { text: String(data || ''), enc: enc === 'utf-8' ? 'utf8' : enc });
            return fromBase64(b64);
          }
          function lxBufToString(buf, format) {
            const enc = String(format || 'utf8').toLowerCase();
            const b64 = toBase64(buf);
            if (enc === 'base64') return b64;
            return lxCall('b64.dec', { b64: b64, enc: enc === 'utf-8' ? 'utf8' : enc });
          }
          if (typeof g.Buffer === 'undefined') {
            g.Buffer = {
              from: (data, enc) => lxBufFrom(data, enc),
              alloc: (size, fill) => {
                const out = new Uint8Array(Number(size) || 0);
                if (fill !== undefined) out.fill(typeof fill === 'number' ? fill : 0);
                out.toString = (fmt) => lxBufToString(out, fmt);
                return out;
              },
              byteLength: (data, enc) => lxBufFrom(data, enc).length,
              isBuffer: (x) => x instanceof Uint8Array,
              concat: (list) => {
                const total = list.reduce((a, b) => a + b.length, 0);
                const out = new Uint8Array(total);
                let off = 0;
                for (const b of list) { out.set(b, off); off += b.length; }
                out.toString = (fmt) => lxBufToString(out, fmt);
                return out;
              },
            };
          }
          if (typeof g.window === 'undefined') g.window = g;
          if (typeof g.self === 'undefined') g.self = g;
          if (typeof g.global === 'undefined') g.global = g;
          if (typeof g.navigator === 'undefined') g.navigator = { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148', language: 'zh-CN', languages: ['zh-CN', 'zh'], platform: 'iPhone', vendor: 'Apple Computer, Inc.' };
          if (typeof g.location === 'undefined') g.location = { href: 'https://localhost/', origin: 'https://localhost', protocol: 'https:', host: 'localhost', hostname: 'localhost', port: '', pathname: '/', search: '', hash: '' };
          if (typeof g.screen === 'undefined') g.screen = { width: 390, height: 844, availWidth: 390, availHeight: 844, colorDepth: 24, pixelDepth: 24 };
          if (typeof g.performance === 'undefined') g.performance = { now: () => Date.now(), timing: { navigationStart: Date.now() } };
          if (typeof g.addEventListener === 'undefined') { g.addEventListener = () => {}; g.removeEventListener = () => {}; g.dispatchEvent = () => true; }
          if (typeof g.localStorage === 'undefined') {
            const _ls = Object.create(null);
            g.localStorage = { getItem: (k) => (k in _ls ? _ls[k] : null), setItem: (k, v) => { _ls[String(k)] = String(v); }, removeItem: (k) => { delete _ls[String(k)]; }, clear: () => { for (const k in _ls) delete _ls[k]; }, key: (i) => Object.keys(_ls)[i] || null, get length() { return Object.keys(_ls).length; } };
          }
          if (typeof g.sessionStorage === 'undefined') g.sessionStorage = g.localStorage;
          const _scriptInfo = \(infoJSON);
          const _rawScript = _scriptInfo.rawScript || '';
          if (typeof g.document === 'undefined') {
            const _mkEl = (tag) => {
              const el = {
                tagName: String(tag || 'DIV').toUpperCase(), nodeName: String(tag || 'DIV').toUpperCase(), nodeType: 1,
                style: {}, children: [], childNodes: [], attributes: Object.create(null), innerHTML: '', innerText: '', textContent: '', text: '', value: '', href: '', src: '',
                setAttribute(k, v) { this.attributes[k] = String(v); this[k] = String(v); },
                getAttribute(k) { return k in this.attributes ? this.attributes[k] : null; },
                removeAttribute(k) { delete this.attributes[k]; },
                appendChild(c) { this.children.push(c); this.childNodes.push(c); return c; },
                removeChild(c) { return c; },
                insertBefore(c) { this.children.push(c); return c; },
                addEventListener() {}, removeEventListener() {},
                querySelector() { return null; }, querySelectorAll() { return []; },
                getElementsByTagName() { return []; }, getElementsByClassName() { return []; },
                getContext() { return { fillText(){}, measureText(){ return { width: 0 }; }, fillRect(){}, getImageData(){ return { data: new Uint8ClampedArray(16) }; } }; },
                toDataURL() { return 'data:image/png;base64,'; },
              };
              return el;
            };
            const _head = _mkEl('head'), _body = _mkEl('body'), _html = _mkEl('html');
            const _scriptEl = _mkEl('script');
            _scriptEl.innerText = _rawScript;
            _scriptEl.textContent = _rawScript;
            _scriptEl.innerHTML = _rawScript;
            _scriptEl.text = _rawScript;
            g.document = {
              nodeType: 9, readyState: 'complete', cookie: '', title: '', referrer: '', domain: 'localhost',
              location: g.location, defaultView: g, head: _head, body: _body, documentElement: _html,
              currentScript: _scriptEl, scripts: [_scriptEl],
              createElement: _mkEl, createElementNS: (_, t) => _mkEl(t),
              createTextNode: (t) => ({ nodeType: 3, nodeValue: String(t || '') }),
              createDocumentFragment: () => _mkEl('fragment'),
              getElementById: () => null,
              getElementsByTagName: (t) => String(t || '').toLowerCase() === 'script' ? [_scriptEl] : [],
              getElementsByClassName: () => [],
              querySelector: (s) => String(s || '').toLowerCase() === 'script' ? _scriptEl : null,
              querySelectorAll: (s) => String(s || '').toLowerCase() === 'script' ? [_scriptEl] : [],
              addEventListener: () => {}, removeEventListener: () => {},
            };
          }
          if (typeof g.URLSearchParams === 'undefined') {
            g.URLSearchParams = function URLSearchParams(init) {
              this._p = [];
              if (typeof init === 'string') {
                const s = init.startsWith('?') ? init.slice(1) : init;
                if (s) for (const part of s.split('&')) {
                  const idx = part.indexOf('=');
                  const k = decodeURIComponent((idx >= 0 ? part.slice(0, idx) : part).replace(/\\+/g, ' '));
                  const v = decodeURIComponent((idx >= 0 ? part.slice(idx + 1) : '').replace(/\\+/g, ' '));
                  this._p.push([k, v]);
                }
              } else if (init && typeof init === 'object') {
                for (const k of Object.keys(init)) this._p.push([k, String(init[k])]);
              }
            };
            g.URLSearchParams.prototype.append = function(k, v) { this._p.push([String(k), String(v)]); };
            g.URLSearchParams.prototype.set = function(k, v) { this.delete(k); this._p.push([String(k), String(v)]); };
            g.URLSearchParams.prototype.get = function(k) { const f = this._p.find((x) => x[0] === String(k)); return f ? f[1] : null; };
            g.URLSearchParams.prototype.has = function(k) { return this._p.some((x) => x[0] === String(k)); };
            g.URLSearchParams.prototype.delete = function(k) { this._p = this._p.filter((x) => x[0] !== String(k)); };
            g.URLSearchParams.prototype.forEach = function(cb) { this._p.forEach(([k, v]) => cb(v, k, this)); };
            g.URLSearchParams.prototype.toString = function() { return this._p.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&'); };
          }
          if (typeof g.URL === 'undefined') {
            g.URL = function URL(input) {
              const str = String(input || '');
              const m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\\/\\/([^\\/?#]*)([^?#]*)(\\?[^#]*)?(#.*)?$/.exec(str);
              this.href = str;
              this.protocol = m ? m[1] : 'https:';
              this.host = m ? m[2] : '';
              const hp = this.host.split(':');
              this.hostname = hp[0] || '';
              this.port = hp[1] || '';
              this.origin = this.protocol + '//' + this.host;
              this.pathname = m && m[3] ? m[3] : '/';
              this.search = m && m[4] ? m[4] : '';
              this.hash = m && m[5] ? m[5] : '';
              this.searchParams = new g.URLSearchParams(this.search);
            };
            g.URL.prototype.toString = function() {
              const q = this.searchParams.toString();
              return this.origin + this.pathname + (q ? '?' + q : '') + this.hash;
            };
          }
          if (typeof g.process === 'undefined') g.process = { env: {}, versions: {}, platform: 'darwin', nextTick: (fn) => Promise.resolve().then(fn) };
          if (typeof g.TextEncoder === 'undefined') {
            g.TextEncoder = function TextEncoder() {};
            g.TextEncoder.prototype.encode = (s) => lxBufFrom(String(s || ''), 'utf8');
          }
          if (typeof g.TextDecoder === 'undefined') {
            g.TextDecoder = function TextDecoder(enc) { this.encoding = enc || 'utf-8'; };
            g.TextDecoder.prototype.decode = (b) => lxBufToString(b, this.encoding);
          }
          if (typeof g.crypto === 'undefined') {
            g.crypto = {
              getRandomValues: (arr) => {
                const rnd = fromBase64(lxCall('crypto.randomBytes', { size: arr.byteLength || arr.length || 16 }));
                const u8 = new Uint8Array(arr.buffer, arr.byteOffset, arr.byteLength);
                u8.set(rnd.subarray(0, u8.length));
                return arr;
              },
            };
          }
          if (typeof g.atob === 'undefined') g.atob = (s) => lxCall('b64.dec', { b64: String(s || ''), enc: 'latin1' });
          if (typeof g.btoa === 'undefined') g.btoa = (s) => lxCall('b64.enc', { text: String(s || ''), enc: 'latin1' });
          if (typeof g.setTimeout === 'undefined') {
            let tid = 1, ran = 0; const live = new Set();
            g.setTimeout = (fn, ms) => {
              const id = tid++;
              const delay = Number(ms) || 0;
              // Skip long anti-debug / heartbeat timers (>= 1s) and cap microtask timer recursion.
              if (delay >= 1000 || ran >= 64) return id;
              live.add(id);
              Promise.resolve().then(() => {
                if (live.delete(id) && typeof fn === 'function') { ran++; fn(); }
              });
              return id;
            };
            g.clearTimeout = (id) => { live.delete(id); };
          }
          if (typeof g.setInterval === 'undefined') {
            let iid = 10000;
            g.setInterval = () => iid++;
            g.clearInterval = () => {};
          }
          if (typeof g.console === 'undefined') g.console = { log: () => {}, warn: () => {}, error: () => {}, info: () => {}, debug: () => {}, table: () => {}, trace: () => {} };
          if (typeof g.fetch === 'undefined') {
            g.fetch = (url, init) => {
              init = init || {};
              const resp = lxCall('http', {
                url: String(url || ''),
                method: String(init.method || 'GET').toUpperCase(),
                headers: init.headers || {},
                body: init.body !== undefined ? init.body : null,
                timeout: 15000,
              });
              if (resp && resp.error) return Promise.reject(new Error(resp.error));
              const raw = resp ? (resp.body || '') : '';
              return Promise.resolve({
                ok: resp.statusCode >= 200 && resp.statusCode < 300,
                status: resp.statusCode || 0,
                headers: resp.headers || {},
                text: () => Promise.resolve(raw),
                json: () => Promise.resolve(JSON.parse(raw)),
              });
            };
          }
          const lx = {
            EVENT_NAMES,
            version: '2.0.0',
            env: 'mobile',
            currentScriptInfo: _scriptInfo,
            on(eventName, handler) {
              if (eventName === EVENT_NAMES.request && typeof handler === 'function') _requestHandler = handler;
            },
            send(eventName, data) {
              if (eventName === EVENT_NAMES.inited) _initedData = data || {};
              else if (eventName === EVENT_NAMES.updateAlert) _updateAlert = data || null;
              return Promise.resolve();
            },
            request(url, options, callback) {
              if (typeof options === 'function') { callback = options; options = {}; }
              options = options || {};
              if (_initedData && !_dispatching) {
                if (typeof callback === 'function') callback(new Error('init background probe skipped'), null, null);
                return () => {};
              }
              try {
                const resp = lxCall('http', {
                  url: String(url || ''),
                  method: String(options.method || 'GET').toUpperCase(),
                  headers: options.headers || {},
                  body: options.body !== undefined ? options.body : null,
                  form: options.form !== undefined ? options.form : null,
                  formData: options.formData !== undefined ? options.formData : null,
                  timeout: typeof options.timeout === 'number' ? options.timeout : 15000,
                });
                if (resp && resp.error) {
                  if (typeof callback === 'function') callback(new Error(resp.error), null, null);
                } else {
                  let body = resp ? resp.body : '';
                  const t = typeof body === 'string' ? body.trim() : '';
                  if (t && (t[0] === '{' || t[0] === '[')) { try { body = JSON.parse(t); } catch (_) {} }
                  const respObj = {
                    statusCode: resp ? resp.statusCode : 0,
                    statusMessage: resp ? (resp.statusMessage || '') : '',
                    headers: resp ? (resp.headers || {}) : {},
                    body: body,
                    raw: resp ? (resp.body || '') : '',
                  };
                  if (typeof callback === 'function') callback(null, respObj, body);
                }
              } catch (e) {
                if (typeof callback === 'function') callback(e, null, null);
              }
              return () => {};
            },
            utils: {
              buffer: {
                from: (data, encoding) => lxBufFrom(data, encoding),
                bufToString: (buf, format) => lxBufToString(buf, format),
              },
              crypto: {
                md5: (s) => lxCall('crypto.md5', { text: String(s || '') }),
                randomBytes: (n) => fromBase64(lxCall('crypto.randomBytes', { size: Number(n) || 16 })),
                aesEncrypt: (buf, mode, key, iv) => fromBase64(lxCall('crypto.aes', {
                  op: 'encrypt', mode: String(mode || 'aes-128-ecb'), data: toBase64(buf),
                  key: toBase64(typeof key === 'string' ? lxBufFrom(key, 'utf8') : key),
                  iv: iv ? toBase64(typeof iv === 'string' ? lxBufFrom(iv, 'utf8') : iv) : '',
                })),
                aesDecrypt: (buf, mode, key, iv) => fromBase64(lxCall('crypto.aes', {
                  op: 'decrypt', mode: String(mode || 'aes-128-ecb'), data: toBase64(buf),
                  key: toBase64(typeof key === 'string' ? lxBufFrom(key, 'utf8') : key),
                  iv: iv ? toBase64(typeof iv === 'string' ? lxBufFrom(iv, 'utf8') : iv) : '',
                })),
                rsaEncrypt: (buf, key) => fromBase64(lxCall('crypto.rsa', { data: toBase64(buf), key: String(key || '') })),
              },
              zlib: {
                inflate: (buf) => Promise.resolve(fromBase64(lxCall('zlib.inflate', { data: toBase64(buf) }))),
                deflate: (buf) => Promise.resolve(fromBase64(lxCall('zlib.deflate', { data: toBase64(buf) }))),
                inflateSync: (buf) => fromBase64(lxCall('zlib.inflate', { data: toBase64(buf) })),
                deflateSync: (buf) => fromBase64(lxCall('zlib.deflate', { data: toBase64(buf) })),
              },
            },
          };
          g.lx = lx;
          g.globalThis = g;
          g.__lxGetInited = () => ({ inited: _initedData, hasHandler: typeof _requestHandler === 'function', updateAlert: _updateAlert });
          g.__lxDispatch = async (payload) => {
            if (typeof _requestHandler !== 'function') throw new Error('LX source missing request handler');
            _dispatching = true;
            try { return await _requestHandler(payload); } finally { _dispatching = false; }
          };
          g.__lxDispatchFirst = async (items) => {
            if (typeof _requestHandler !== 'function') throw new Error('LX source missing request handler');
            _dispatching = true;
            try {
              for (const item of items || []) {
                try {
                  const res = await _requestHandler(item.payload);
                  const s = typeof res === 'string' ? res.trim()
                    : (res && typeof res === 'object' ? String(res.url || res.musicUrl || res.data || '').trim() : '');
                  if (s.startsWith('http://') || s.startsWith('https://')) {
                    return { quality: item.quality, result: res };
                  }
                } catch (_) {}
              }
              return null;
            } finally {
              _dispatching = false;
            }
          };
        })(globalThis);
        """
    }

    private static func runJS(script: String, meta: LXScriptHeaderMeta, invokeExpr: String, timeout: Double) async throws -> Any {
        try await withCheckedThrowingContinuation { cont in
            let t = Thread {
                let bridge = HostBridge()
                guard let box = idj_new_with_eval(memoryLimit, stackLimit, hostCallback, Unmanaged.passUnretained(bridge).toOpaque()) else {
                    cont.resume(throwing: LXMusicSourceError.runtime("QuickJS 引擎初始化失败"))
                    return
                }
                defer { idj_free(box) }
                var err: UnsafeMutablePointer<CChar>?
                if let pOut = idj_eval_sloppy(box, prelude(meta: meta, rawScript: script), 5, &err) {
                    idj_str_free(pOut)
                } else {
                    let msg = err.map { String(cString: $0) } ?? "prelude error"
                    if let err { idj_str_free(err) }
                    cont.resume(throwing: LXMusicSourceError.runtime(msg))
                    return
                }
                err = nil
                if let sOut = idj_eval_sloppy(box, script, 15, &err) {
                    idj_str_free(sOut)
                } else {
                    let msg = err.map { String(cString: $0) } ?? "脚本语法或初始化错误"
                    if let err { idj_str_free(err) }
                    cont.resume(throwing: LXMusicSourceError.invalidScript("脚本执行失败：\(msg)"))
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
                    cont.resume(throwing: LXMusicSourceError.runtime(msg))
                }
            }
            t.stackSize = 8 << 20
            t.qualityOfService = .userInitiated
            t.start()
        }
    }
}

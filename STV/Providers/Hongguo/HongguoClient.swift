import Foundation
import CryptoKit

/// Direct-to-upstream port of the gateway hongguo provider (rank / search / detail / panel / category / resolve).
/// No gateway, no API key: the device registers its own anonymous device and signs requests locally.
actor HongguoClient {
    static let shared = HongguoClient()

    let session: URLSession
    /// Player batch only: bypass system proxy (proxied requests get 200 + 0 bytes; direct streams).
    let playerSession: URLSession
    var device: HGDevice?
    var registering: Task<HGDevice, Error>?
    var searchEntered = false
    var lastSearchQuery = ""
    var lastSearchAt: Date?
    let vmDeviceId = HongguoClient.vmID()
    let vmInstallId = HongguoClient.vmID()
    /// Resolved play URLs (hongguo-open-player entry cache, 180 s) + in-flight dedupe for next-episode prefetch.
    var resolveCache: [String: (video: HGResolvedVideo, at: Date)] = [:]
    var resolveInflight: [String: Task<HGResolvedVideo, Error>] = [:]
    var lastAutoReregister: Date?
    var panelCache: [String: (Date, HGPanel)] = [:]
    var preferredPreloadHost: String?
    var preferredSingleHost: String?
    var playerIdentity: HGPlayerIdentity?
    var playerRegistering: Task<HGPlayerIdentity, Error>?
    var playerRejected = Set<String>()
    var playerBlockedUntil: Date?
    var playerRegisterAfter = Date.distantPast
    var playerTimeOffset: TimeInterval = 0
    var playerClockAfter = Date.distantPast

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "HTTPProxy": "", "HTTPSProxy": "", "SOCKSProxy": ""
        ]
        session = URLSession(configuration: cfg)
        let pcfg = URLSessionConfiguration.ephemeral
        pcfg.timeoutIntervalForRequest = 20
        pcfg.httpCookieStorage = nil
        pcfg.httpShouldSetCookies = false
        // Empty dict alone does not defeat Clash TUN/fake-ip, so disable
        // URLSession-level HTTP/HTTPS/SOCKS for the signed player requests.
        pcfg.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
            "HTTPProxy": "", "HTTPSProxy": "", "SOCKSProxy": ""
        ]
        playerSession = URLSession(configuration: pcfg)
        HGProtocol.shared.load()
        HGProtocol.shared.refreshAsync(session: session)
    }

    static func vmID() -> String { String(1_000_000_000_000_000_000 + UInt64.random(in: 0..<8_000_000_000_000_000_000)) }

    // MARK: constants (fetch.go / rank_cell.go)
    static let ua = HGDevice.ua
    /// AB-on form (dr_scene in path). Soft-rejected when server AB is off (2026-10-21).
    static let urlBatch = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_model/player/v1?"
    /// AB-off form (dr_scene stays in body). Default preferred since 2026-10-21 gateway fix 2d70cfd.
    static let urlBatchABOff = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_model/v1?"
    static let urlDetail = "https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_detail/preload/v1?"
    static let urlBookDir = "https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/directory/all_items/v?"
    static let urlRankCell = "https://api5-normal-sinfonlinec.fqnovel.com/reading/bookapi/bookmall/cell/change/v:version/?"
    /// 「系列剧」落地页（scene=10 + stick_ids），与 gateway list.go buildSeriesLandingURL 一致。
    static let urlPlan = "https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/plan/v?"
    static let urlVideoModel = "https://api5-normal-sinfonlineb.fqnovel.com/novel/player/video_model/v1/"
    static let videoModelUA = "com.phoenix.read/73532 (Linux; U; Android 16; zh_CN; 25053RT47C; Build/BP2A.250605.031.A3; Cronet/TTNetVersion:04657795 2026-01-23 QuicVersion:c67e9834 2025-09-08)"


    /// Remember last successful batch endpoint form (gateway hgPlayerBatchBase). Default AB-off.
    static var preferredBatchABOff = true

    static func playerBatchBases() -> [String] {
        preferredBatchABOff ? [urlBatchABOff, urlBatch] : [urlBatch, urlBatchABOff]
    }

    static func rememberPlayerBatchBase(_ base: String) {
        preferredBatchABOff = (base == urlBatchABOff)
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Device segment from `HGPlayerDevice` (gateway player_device.go); no longer hard-coded.
    static func playerQuery(_ rt: Int64) -> String {
        HGPlayerDevice.queryPart() + "&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
        "&version_code=72133&version_name=7.2.133&device_platform=android&os=android&ssmix=a&device_type=EML-AL00&device_brand=HUAWEI" +
        "&language=zh&os_api=29&os_version=10&manifest_version_code=72133&resolution=1080*2340&dpi=480&update_version_code=72133&_rticket=\(rt)"
    }
    static func detailQuery(_ rt: Int64) -> String {
        HGPlayerDevice.queryPart() + "&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
        "&version_code=73332&version_name=7.3.3.32&device_platform=android&os=android&ssmix=a&device_type=sdk_gphone64_arm64&device_brand=google" +
        "&language=en&os_api=35&os_version=15&manifest_version_code=73332&resolution=1080*2400&dpi=420&update_version_code=73332" +
        "&_rticket=\(rt)&host_abi=arm64-v8a&dragon_device_type=phone&pv_player=73332&compliance_status=0&need_personal_recommend=1" +
        "&player_so_load=1&is_android_pad_screen=0&rom_version=sdk_gphone64_arm64-userdebug+15+AE3A.240806.043+12960925+dev-keys" +
        "&cdid=22daeba8-ef23-4742-abbe-c41bc3d6d4c8"
    }
    static func listQuery(_ d: HGDevice, _ rt: Int64) -> String {
        let vc = HGDevice.versionCode
        return "iid=\(d.iid)&device_id=\(d.deviceId)&ac=wifi&channel=ry_hongguo_offlinestore_04&aid=8662&app_name=novelread" +
        "&version_code=\(vc)&version_name=\(HGDevice.appVersion)&device_platform=android&os=android&ssmix=a" +
        "&device_type=sdk_gphone64_arm64&device_brand=google&language=zh&os_api=35&os_version=15" +
        "&manifest_version_code=\(vc)&resolution=1080*2400&dpi=420&update_version_code=\(vc)&_rticket=\(rt)" +
        "&host_abi=arm64-v8a&dragon_device_type=phone&pv_player=\(vc)&compliance_status=0&need_personal_recommend=1&player_so_load=1" +
        "&is_android_pad_screen=0&rom_version=sdk_gphone64_arm64-userdebug+15+AE3A.240806.043+12960925+dev-keys&cdid=\(d.cdid)"
    }

    // MARK: device

    func ensureDevice() async throws -> HGDevice {
        if let d = device { return d }
        if let d = HGDevice.load() { device = d; return d }
        if let t = registering { return try await t.value }
        let s = session
        // device_register occasionally answers device_id 0 (seen right after a burst); one short retry.
        let t = Task {
            do { return try await HGDevice.register(session: s) } catch {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return try await HGDevice.register(session: s)
            }
        }
        registering = t
        defer { registering = nil }
        let d = try await t.value
        device = d
        return d
    }

    func resetDevice() {
        device = nil
        HGDevice.reset()
        playerIdentity = nil
        playerRejected.removeAll()
        playerBlockedUntil = nil
        HGPlayerIdentity.reset()
        resolveCache.removeAll()
    }

    static let autoReregisterMinInterval: TimeInterval = 30

    static var hasPurePlayerOverride: Bool {
        guard let s = UserDefaults.standard.string(forKey: "stv.hg.purePlayerDevice") else { return false }
        let p = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return p.count == 2 && !p[0].isEmpty && !p[1].isEmpty
    }

    /// Proactive renewal before video_model: a registered device only plays for ~10 min after device_register, so a
    /// device restored on a cold start (or kept across a long session) is already dead. Same as tapping 「重置」.
    func refreshDeviceIfStaleForPlayback() async {
        if Self.hasPurePlayerOverride { return }
        guard let d = device ?? HGDevice.load(), d.isStaleForPlayback else { return }
        if let t = lastAutoReregister, Date().timeIntervalSince(t) < Self.autoReregisterMinInterval { return }
        lastAutoReregister = Date()
        resetDevice()
        if let n = try? await ensureDevice() {
            NSLog("[HG] device …%@ older than %.0fs -> re-registered …%@", String(d.deviceId.suffix(4)),
                  HGDevice.playbackMaxAge, String(n.deviceId.suffix(4)))
        }
    }

    /// Automatic 「重置红果设备注册」: video_model soft-rejects (HTTP 200 + 0 bytes) a registered device after it has
    /// been used for a while, and nothing ever renewed it, so every later play came back empty until the user reset by hand.
    /// Drops the device only if it is still the one that failed (a concurrent prefetch may already have replaced it).
    /// Returns true when a different, usable device is now in place.
    func reregisterAfterSoftReject(failedDeviceId did: String) async -> Bool {
        if Self.hasPurePlayerOverride { return false }          // user-pinned device: never replace it
        if let cur = device ?? HGDevice.load(), cur.deviceId != did { return true }
        if let t = lastAutoReregister, Date().timeIntervalSince(t) < Self.autoReregisterMinInterval { return false }
        lastAutoReregister = Date()
        resetDevice()
        do {
            let d = try await ensureDevice()
            NSLog("[HG] soft reject on device …%@ -> re-registered …%@", String(did.suffix(4)), String(d.deviceId.suffix(4)))
            return d.deviceId != did
        } catch {
            NSLog("[HG] auto re-register failed: %@", String(describing: error))
            return false
        }
    }

    // MARK: transport

    func commonHeaders(_ req: inout URLRequest) {
        req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Accept")
        req.setValue("8662", forHTTPHeaderField: "x-ss-dp")
        req.setValue("1506", forHTTPHeaderField: "comment-source")
        req.setValue("101", forHTTPHeaderField: "lc")
        req.setValue("2", forHTTPHeaderField: "sdk-version")
        req.setValue("5051452", forHTTPHeaderField: "passport-sdk-version")
        req.setValue("4.0.3.cn", forHTTPHeaderField: "x-vc-bdturing-sdk-version")
        req.setValue("cn-cq", forHTTPHeaderField: "x-tt-store-region")
        req.setValue("did", forHTTPHeaderField: "x-tt-store-region-src")
        req.setValue("0", forHTTPHeaderField: "x-xs-from-web")
        req.setValue("\(Self.nowMs())-\(Int.random(in: 100_000_000..<1_000_000_000))", forHTTPHeaderField: "x-reading-request")
    }

    func send(_ req: URLRequest, retries: Int = 2) async throws -> [String: Any] {
        var last: Error = ProviderError.upstream("请求失败")
        for i in 0...retries {
            if i > 0 { try await Task.sleep(nanoseconds: UInt64(i) * 800_000_000) }
            do {
                let (data, resp) = try await session.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if data.isEmpty { last = ProviderError.upstream("HTTP \(status) 空响应（上游软拒绝）"); continue }
                return try J.parse(data)
            } catch let e as ProviderError { last = e } catch { last = error }
        }
        throw last
    }

    /// GET / empty POST with list headers; `signed` adds the 6-header search signature.
    func list(_ url: String, method: String = "GET", signed: Bool = false) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw ProviderError.invalid("URL") }
        var req = URLRequest(url: u)
        req.httpMethod = method
        if method == "POST" { req.httpBody = Data() }
        commonHeaders(&req)
        if signed, let d = device {
            for (k, v) in try HGSign.fullHeaders(rawURL: url, device: d) { req.setValue(v, forHTTPHeaderField: k) }
        }
        return try await send(req)
    }

    /// gzip JSON POST with x-ss-stub (fetch.go postJSON). For detail/list — **not** player batch.
    func postJSON(_ base: String, _ query: String, _ body: Data, retries: Int = 2) async throws -> [String: Any] {
        let gz = Gzip.compress(body)
        let now = Self.nowMs()
        var req = URLRequest(url: URL(string: base + query)!)
        req.httpMethod = "POST"
        req.httpBody = gz
        commonHeaders(&req)
        req.setValue("application/json; charset=utf-8,application/x-protobuf", forHTTPHeaderField: "Accept")
        req.setValue(String(now), forHTTPHeaderField: "x-ss-req-ticket")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        req.setValue(Bytes.hex(Bytes.md5(Array(gz))).uppercased(), forHTTPHeaderField: "x-ss-stub")
        return try await send(req, retries: retries)
    }

    /// Soft reject from multi_video_model/player/v1: HTTP 200 + 0 bytes (gateway errPlayerEmptyBody).
    struct PlayerEmptyBody: Error {}

    /// Player batch dialect (gateway `postPlayerBatch`): **no gzip**; signer from `playerSigner(base)`.
    /// AB-off (`multi_video_model/v1`) → genericSessionHeaders (flags 0x0000 + Argus);
    /// AB-on (`…/player/v1`) → videoModelHeaders (0x84404…).
    static func playerBatchURL(baseEndingWithQuestion base: String, query: String) -> URL {
        let root = String(base.dropLast())
        var c = URLComponents(string: root)!
        c.percentEncodedQuery = query
        return c.url!
    }

    static func playerSignHeaders(base: String, query: String, body: Data, now: Date) -> [String: String] {
        let bytes = Array(body)
        if base == urlBatchABOff {
            return HGSign.genericSessionHeaders(rawQuery: query, body: bytes, now: now)
        }
        return HGSign.videoModelHeaders(rawQuery: query, body: bytes, now: now)
    }

    func postPlayerBatch(_ base: String, _ query: String, _ body: Data) async throws -> [String: Any] {
        var last: Error = PlayerEmptyBody()
        for i in 0...2 {
            if i > 0 { try await Task.sleep(nanoseconds: UInt64(i) * 1_000_000_000) }
            let now = Date()
            var req = URLRequest(url: Self.playerBatchURL(baseEndingWithQuestion: base, query: query))
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("0", forHTTPHeaderField: "X-XS-From-Web")
            req.setValue("2", forHTTPHeaderField: "Sdk-Version")
            for (k, v) in Self.playerSignHeaders(base: base, query: query, body: body, now: now) {
                req.setValue(v, forHTTPHeaderField: k)
            }
            do {
                let (data, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if data.isEmpty {
                    last = PlayerEmptyBody()
                    let form = (base == Self.urlBatchABOff) ? "ab_off" : "ab_on"
                    NSLog("[HG] player batch HTTP %d empty form=%@ attempt=%d", status, form, i + 1)
                    continue
                }
                return try J.parse(data)
            } catch let e as PlayerEmptyBody {
                last = e
            } catch {
                last = error
            }
        }
        throw last
    }

    func ok(_ j: [String: Any], _ what: String) throws -> [String: Any] {
        let code = J.str(j["code"])
        guard code == "0" else { throw ProviderError.upstream("\(what) code=\(code) \(J.str(j["message"]))") }
        return J.dict(j["data"])
    }

}

// MARK: - rank / search enums (shared by UI)

enum HGRankGenre: String, CaseIterable, Identifiable {
    case all, human, comic, ai
    var id: String { rawValue }
    var label: String { switch self { case .all: "全部"; case .human: "真人剧"; case .comic: "漫剧"; case .ai: "AI剧" } }
    var subs: [HGRankSub] {
        switch self {
        case .all: [.hot, .recommend, .new, .hotSearch, .mustWatch, .followed, .zhenguo, .subscribe]
        case .human: [.hot, .recommend, .new, .hotSearch, .mustWatch, .followed]
        case .comic: [.hot, .recommend, .new, .hotSearch]
        case .ai: [.hot, .recommend, .new, .mustWatch, .followed, .hotSearch]
        }
    }
}

enum HGRankSub: String, CaseIterable, Identifiable {
    case hot, recommend, new, hotSearch = "hot_search", mustWatch = "must_watch", followed, zhenguo, subscribe
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hot: "热播"; case .recommend: "推荐"; case .new: "新剧"; case .hotSearch: "热搜"
        case .mustWatch: "必看"; case .followed: "收藏"; case .zhenguo: "臻果"; case .subscribe: "预约"
        }
    }
}

enum HGContentFilter: String, CaseIterable, Identifiable {
    case all, human, comic, ai
    var id: String { rawValue }
    var label: String { switch self { case .all: "全部"; case .human: "真人剧"; case .comic: "漫剧"; case .ai: "AI剧" } }
}


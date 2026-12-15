import Foundation
import CryptoKit

extension HongguoClient {
    // MARK: resolve (7.4.7.32 Medusa v5 video_model/v1 single + preload/v1 + video_tab/v1 + web fallback)

    static let v5UA = "com.phoenix.read/74732 (Linux; U; Android 16; zh_CN; 25053RT47C; Build/BP2A.250605.031.A3; Cronet/TTNetVersion:8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18)"
    static let singleV5Path = "/novel/player/video_model/v1/"
    static let singleV5ExtraHosts = ["api5-normal-hl.fqnovel.com", "api5-normal-lf.fqnovel.com"]

    static func fallbackIdentity() -> HGPlayerIdentity {
        HGProtocol.shared.current.fallbackIdentity ?? HGPlayerIdentity.fallbackVerified
    }


    func orderedPreloadHosts() -> [String] {
        let hosts = HGProtocol.shared.current.preloadHosts
        guard let first = preferredPreloadHost, hosts.contains(first) else { return hosts }
        return [first] + hosts.filter { $0 != first }
    }

    func orderedSingleHosts() -> [String] {
        var hosts: [String] = []
        for h in HGProtocol.shared.current.preloadHosts + Self.singleV5ExtraHosts where !hosts.contains(h) {
            hosts.append(h)
        }
        guard let first = preferredSingleHost, hosts.contains(first) else { return hosts }
        return [first] + hosts.filter { $0 != first }
    }

    static func streamHeight(_ s: HGStream) -> Int {
        if let q = s.quality, let h = Int(q.lowercased().replacingOccurrences(of: "p", with: "")), h > 0 { return h }
        if let w = s.width, let h = s.height, w > 0, h > 0 { return min(w, h) }
        return 0
    }

    static func maxStreamHeight(_ r: HGResolvedVideo?) -> Int {
        r?.streams.map(streamHeight).max() ?? 0
    }

    static func pickBetterResolved(_ a: HGResolvedVideo?, _ b: HGResolvedVideo?) -> HGResolvedVideo? {
        guard let a, !a.streams.isEmpty else { return b }
        guard let b, !b.streams.isEmpty else { return a }
        let ha = maxStreamHeight(a), hb = maxStreamHeight(b)
        if hb != ha { return hb > ha ? b : a }
        return b.streams.count > a.streams.count ? b : a
    }

    func v5PlayerIdentity() async throws -> HGPlayerIdentity {
        if let override = Self.purePlayerOverride {
            let cdid = Self.stableUUID("hongguo-player-cdid:" + override.did)
            let openudid = HGPlayerSign.hexStr(Array(SHA256.hash(data: Data(("hongguo-player-openudid:" + override.did).utf8)).prefix(8)))
            return HGPlayerIdentity(deviceId: override.did, iid: override.iid, cdid: cdid, openudid: openudid, registeredAt: Date().timeIntervalSince1970)
        }
        return try await ensurePlayerIdentity()
    }

    static func v5BasePairs(_ id: HGPlayerIdentity) -> [(String, String)] {
        HGProtocol.shared.current.appQuery.map { ($0.k, $0.v) } + [("iid", id.iid), ("cdid", id.cdid), ("device_id", id.deviceId)]
    }

    func resolveFresh(vid: String) async throws -> HGResolvedVideo {
        guard !vid.isEmpty, vid.count <= 30, vid.allSatisfy(\.isNumber) else {
            throw ProviderError.invalid("红果分集编号无效")
        }
        var lastErr: Error = ProviderError.upstream("没有可用播放流")

        func tryIdentity(_ identity: HGPlayerIdentity) async throws -> HGResolvedVideo? {
            var best: HGResolvedVideo?
            var sawEmpty = false

            func attempt(_ work: () async throws -> HGResolvedVideo) async throws {
                do {
                    let r = try await work()
                    if r.err == nil, !r.streams.isEmpty {
                        best = Self.pickBetterResolved(best, r)
                    } else if let err = r.err {
                        lastErr = ProviderError.upstream(err)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch is PlayerEmptyBody {
                    sawEmpty = true
                } catch {
                    lastErr = error
                }
            }

            try await attempt { try await resolveSingleV5(vid, identity: identity) }
            if Self.maxStreamHeight(best) >= 1080 { return best }
            if best == nil, sawEmpty, identity.registeredAt > 0, Date().timeIntervalSince1970 - identity.registeredAt < 8 {
                try await Task.sleep(for: .milliseconds(1500))
                try await attempt { try await resolveSingleV5(vid, identity: identity) }
                if Self.maxStreamHeight(best) >= 1080 { return best }
            }
            try await attempt { try await resolvePreloadV5(vid, identity: identity) }
            if Self.maxStreamHeight(best) >= 1080 { return best }
            try await attempt { try await resolveVideoTabV5(vid, identity: identity) }
            if let best, !best.streams.isEmpty { return best }
            if sawEmpty { throw PlayerEmptyBody() }
            return nil
        }

        try Task.checkCancellation()
        let primary = try? await v5PlayerIdentity()
        if let primary {
            do {
                if let r = try await tryIdentity(primary) { return r }
            } catch is CancellationError {
                throw CancellationError()
            } catch is PlayerEmptyBody {
                lastErr = PlayerEmptyBody()
                if Self.purePlayerOverride == nil {
                    playerRejected.insert(primary.deviceId)
                    if playerIdentity?.deviceId == primary.deviceId {
                        playerIdentity = nil
                        HGPlayerIdentity.reset()
                    }
                }
            } catch {
                lastErr = error
            }
        }

        if Self.purePlayerOverride == nil {
            try Task.checkCancellation()
            let secondary: HGPlayerIdentity?
            if primary?.deviceId == Self.fallbackIdentity().deviceId {
                secondary = try? await HGPlayerIdentity.register(session: playerSession)
            } else {
                secondary = Self.fallbackIdentity()
            }
            if let secondary, !playerRejected.contains(secondary.deviceId) {
                do {
                    if let r = try await tryIdentity(secondary) {
                        playerIdentity = secondary
                        secondary.save()
                        return r
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastErr = error
                }
            }
        }

        HGProtocol.shared.refreshAsync(session: session, force: true)
        if let web = try? await resolveWebFallbackAPI(vid: vid) {
            return web
        }
        if lastErr is PlayerEmptyBody {
            throw ProviderError.upstream("取流被上游空包拒绝，请稍后重试或在「我的」重置红果设备")
        }
        throw lastErr
    }

    func resolveSingleV5(_ vid: String, identity: HGPlayerIdentity) async throws -> HGResolvedVideo {
        let cfg = HGProtocol.shared.current
        let rawBody = J.encodeSorted([
            "biz_param": [
                "detail_page_version": 0, "device_level": cfg.preloadDeviceLevel,
                "disable_digg_stat": false, "disable_video_relate_book": false,
                "need_all_video_definition": true, "need_mp4_align": false,
                "use_os_player": false, "use_server_dns": false,
                "video_platform": 1024,
            ] as [String: Any],
            "video_id": vid,
        ] as [String: Any])
        let gz = Gzip.compress(rawBody)
        let gzBytes = Array(gz)
        let pairs = Self.v5BasePairs(identity)
        var sawEmpty = false
        var lastErr: Error = PlayerEmptyBody()
        var best: HGResolvedVideo?
        for host in orderedSingleHosts() {
            try Task.checkCancellation()
            let now = try await signingMillis()
            let signed = try HGCurrentPlayer.signPlaybackV5(pairs: pairs, nowMillis: now, body: gzBytes, includeBodyHeaders: true, field21: cfg.field21)
            guard let url = URL(string: "https://\(host)\(Self.singleV5Path)?\(signed.query)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "POST"
            req.httpBody = gz
            req.setValue(Self.v5UA, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
            for (k, v) in signed.headers { req.setValue(v, forHTTPHeaderField: k) }
            do {
                let (bytes, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 429 || status >= 500 {
                    lastErr = ProviderError.upstream("video_model/v1 HTTP \(status)")
                    continue
                }
                guard status == 200 else { throw ProviderError.upstream("video_model/v1 HTTP \(status)") }
                if bytes.isEmpty {
                    sawEmpty = true
                    NSLog("[HG] video_model/v1 HTTP 200 empty host=%@", host)
                    continue
                }
                let j = try J.parse(bytes)
                for code in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where code != nil {
                    guard J.str(code) == "0" else {
                        throw ProviderError.upstream("video_model/v1 code=\(J.str(code)) \(J.str(j["message"]))")
                    }
                }
                let data = J.dict(j["data"])
                guard let model = Self.videoModelJSON(data["video_model"]) ?? (Self.hasInlineList(data) ? data : nil) else {
                    throw ProviderError.upstream("video_model/v1 缺少请求的分集")
                }
                let resolved = try await materialize(model, vid: vid)
                best = Self.pickBetterResolved(best, resolved)
                if Self.maxStreamHeight(best) >= 1080 {
                    preferredSingleHost = host
                    return best!
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastErr = error
            }
        }
        if let best, !best.streams.isEmpty { return best }
        if sawEmpty { throw PlayerEmptyBody() }
        throw lastErr
    }

    func resolvePreloadV5(_ vid: String, identity: HGPlayerIdentity) async throws -> HGResolvedVideo {
        let cfg = HGProtocol.shared.current
        let rawBody = J.encodeSorted([
            "biz_param": [
                "detail_page_version": 0, "device_level": cfg.preloadDeviceLevel,
                "disable_digg_stat": false, "disable_video_relate_book": false,
                "need_all_video_definition": true, "need_mp4_align": false,
                "use_os_player": false, "use_server_dns": false,
                "video_platform": 1024,
            ] as [String: Any],
            "dr_scene": cfg.preloadDrScene,
            "mixed_video_id_map": ["1004": [vid]],
        ] as [String: Any])
        let gz = Gzip.compress(rawBody)
        let gzBytes = Array(gz)
        let pairs = Self.v5BasePairs(identity)
        var sawEmpty = false
        var lastErr: Error = PlayerEmptyBody()
        for host in orderedPreloadHosts() {
            try Task.checkCancellation()
            let now = try await signingMillis()
            let signed = try HGCurrentPlayer.signPlaybackV5(pairs: pairs, nowMillis: now, body: gzBytes, includeBodyHeaders: true, field21: cfg.field21)
            guard let url = URL(string: "https://\(host)\(cfg.preloadPath)?\(signed.query)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "POST"
            req.httpBody = gz
            req.setValue(Self.v5UA, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
            for (k, v) in signed.headers { req.setValue(v, forHTTPHeaderField: k) }
            do {
                let (bytes, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 429 || status >= 500 {
                    lastErr = ProviderError.upstream("preload/v1 HTTP \(status)")
                    continue
                }
                guard status == 200 else { throw ProviderError.upstream("preload/v1 HTTP \(status)") }
                if bytes.isEmpty {
                    sawEmpty = true
                    NSLog("[HG] preload/v1 HTTP 200 empty host=%@", host)
                    continue
                }
                let j = try J.parse(bytes)
                for code in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where code != nil {
                    guard J.str(code) == "0" else {
                        throw ProviderError.upstream("preload/v1 code=\(J.str(code)) \(J.str(j["message"]))")
                    }
                }
                let data = J.dict(j["data"])
                let entries = (data["1004"] as? [String: Any]) ?? data
                guard let model = Self.videoModelJSON(J.dict(entries[vid])["video_model"]) else {
                    throw ProviderError.upstream("preload/v1 缺少请求的分集")
                }
                preferredPreloadHost = host
                return try await materialize(model, vid: vid)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastErr = error
            }
        }
        if sawEmpty { throw PlayerEmptyBody() }
        throw lastErr
    }

    func resolveVideoTabV5(_ vid: String, identity: HGPlayerIdentity) async throws -> HGResolvedVideo {
        let cfg = HGProtocol.shared.current
        let pairs = Self.v5BasePairs(identity) + [
            ("video_id", vid), ("video_id_type", "0"), ("device_level", String(cfg.tabDeviceLevel)),
            ("need_all_video_definition", "1"), ("need_mp4_align", "0"), ("use_os_player", "0"),
            ("video_platform", "1024"), ("source", "0"), ("from_video_id", ""),
        ]
        var sawEmpty = false
        var lastErr: Error = PlayerEmptyBody()
        for host in cfg.tabHosts {
            try Task.checkCancellation()
            let now = try await signingMillis()
            let signed = try HGCurrentPlayer.signPlaybackV5(pairs: pairs, nowMillis: now, body: [], includeBodyHeaders: false, field21: cfg.field21)
            guard let url = URL(string: "https://\(host)\(cfg.tabPath)?\(signed.query)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue(Self.v5UA, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Accept")
            req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            for (k, v) in signed.headers { req.setValue(v, forHTTPHeaderField: k) }
            do {
                let (bytes, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    lastErr = ProviderError.upstream("video_tab HTTP \(status)")
                    continue
                }
                if bytes.isEmpty {
                    sawEmpty = true
                    NSLog("[HG] video_tab HTTP 200 empty host=%@", host)
                    continue
                }
                let j = try J.parse(bytes)
                for code in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where code != nil {
                    guard J.str(code) == "0" else {
                        throw ProviderError.upstream("video_tab code=\(J.str(code)) \(J.str(j["message"]))")
                    }
                }
                let data = J.dict(j["data"])
                let bucket = (data["video_model_data"] as? [String: Any]) ?? (data["1004"] as? [String: Any]) ?? data
                guard let model = Self.videoModelJSON(J.dict(bucket[vid])["video_model"]) else {
                    throw ProviderError.upstream("video_tab 缺少请求的分集")
                }
                return try await materialize(model, vid: vid)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastErr = error
            }
        }
        if sawEmpty { throw PlayerEmptyBody() }
        throw lastErr
    }

    func resolveWebFallbackAPI(vid: String) async throws -> HGResolvedVideo {
        guard let url = URL(string: "https://hongguoduanju.com/api/video/protected/fallback-play-info") else {
            throw ProviderError.invalid("红果网页接口")
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.httpBody = J.encodeSorted(["item_id": vid, "force_refresh": false] as [String: Any])
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("https://hongguoduanju.com", forHTTPHeaderField: "Origin")
        req.setValue("https://hongguoduanju.com/", forHTTPHeaderField: "Referer")
        let (data, resp) = try await playerSession.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            throw ProviderError.upstream("网页备用播放接口不可用")
        }
        let j = try J.parse(data)
        let d = J.dict(j["data"]).isEmpty ? j : J.dict(j["data"])
        let rawURL = J.firstNonEmpty(J.str(d["play_url"]), J.str(d["main_url"]), J.str(d["url"]))
        guard let media = URL(string: rawURL), ["http", "https"].contains(media.scheme) else {
            throw ProviderError.upstream("网页备用播放地址无效")
        }
        let quality = J.str(d["definition"]).isEmpty ? "360p" : J.str(d["definition"])
        let stream = HGStream(streamId: "web-\(vid)", quality: quality, url: media.absoluteString, key: "", kind: .mp4Clear)
        return HGResolvedVideo(vid: vid, url: media.absoluteString, key: nil, duration: J.double(d["duration"]),
                               expiresAt: J.int(d["expire_time"]), err: nil, streams: [stream], note: "web")
    }

    /// Pure video_model at level 3 then 4. An empty body at level 3 means the device is rejected, so level 4 is
    /// skipped (it would only spend another request on a dead device).
    func resolvePureLevels(_ vid: String, sawSoftReject: inout Bool) async throws -> HGResolvedVideo? {
        for level in [3, 4] {
            try Task.checkCancellation()
            do {
                let r = try await resolvePure(vid, level: level)
                if r.err == Self.byteVC2Only && level == 3 { continue }
                return r
            } catch is PlayerEmptyBody {
                sawSoftReject = true
                NSLog("[HG] resolvePure empty level=%d", level)
                return nil
            } catch {
                NSLog("[HG] resolvePure error level=%d: %@", level, String(describing: error))
            }
        }
        return nil
    }

    // MARK: pure player (gateway player_pure.go, 7.3.9.32 profile)

    static let purePlayerHost = "api5-normal-sinfonlinea.fqnovel.com"
    static let purePlayerPath = "/novel/player/video_model/v1/"
    static let purePlayerVersionName = "7.3.9.32"
    static let purePlayerVersionCode = "73932"
    static let purePlayerUA = "com.phoenix.read/73932 (Linux; U; Android 14; zh_CN; 23127PN0CC; Build/UKQ1.230804.001; Cronet/TTNetVersion:8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18)"

    func signingMillis() async throws -> Int64 {
        let now = Date()
        if now >= playerClockAfter {
            playerClockAfter = now.addingTimeInterval(60)
            var request = URLRequest(url: URL(string: "https://" + Self.purePlayerHost + Self.purePlayerPath)!, timeoutInterval: 5)
            request.httpMethod = "HEAD"
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue(Self.purePlayerUA, forHTTPHeaderField: "User-Agent")
            do {
                let (_, response) = try await playerSession.data(for: request)
                let received = Date()
                if let http = response as? HTTPURLResponse, (200..<500).contains(http.statusCode),
                   response.url?.host == Self.purePlayerHost, received.timeIntervalSince(now) <= 10,
                   http.value(forHTTPHeaderField: "Age").map({ Int($0) == 0 }) ?? true,
                   let value = http.value(forHTTPHeaderField: "Date") {
                    let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX")
                    parser.timeZone = TimeZone(secondsFromGMT: 0); parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                    if let server = parser.date(from: value) {
                        playerTimeOffset = server.timeIntervalSince1970 + 0.5 - (now.timeIntervalSince1970 + received.timeIntervalSince1970) / 2
                        playerClockAfter = received.addingTimeInterval(300)
                    }
                }
            } catch { try Task.checkCancellation() }
        }
        return Int64((Date().timeIntervalSince1970 + playerTimeOffset) * 1000)
    }

    func ensurePlayerIdentity(replacing failedID: String = "") async throws -> HGPlayerIdentity {
        if !failedID.isEmpty { playerRejected.insert(failedID); if playerIdentity?.deviceId == failedID { playerIdentity = nil } }
        if let id = playerIdentity, id.isUsable, !playerRejected.contains(id.deviceId), id.deviceId != failedID { return id }
        if let saved = HGPlayerIdentity.load(), saved.isUsable, !playerRejected.contains(saved.deviceId), saved.deviceId != failedID {
            playerIdentity = saved
            return saved
        }
        if HGProtocol.shared.current.preferFallbackIdentity {
            let fb = Self.fallbackIdentity()
            if fb.isUsable, !playerRejected.contains(fb.deviceId), fb.deviceId != failedID {
                playerIdentity = fb
                return fb
            }
        }
        if let task = playerRegistering { return try await task.value }
        if let until = playerBlockedUntil, Date() < until { throw ProviderError.upstream("播放器设备注册冷却中，请稍后重试") }
        let session = playerSession
        let task = Task { try await HGPlayerIdentity.register(session: session) }
        playerRegistering = task
        defer { playerRegistering = nil }
        let wait = playerRegisterAfter.timeIntervalSinceNow
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        do {
            let id = try await task.value
            playerIdentity = id
            playerRegisterAfter = Date().addingTimeInterval(1)
            return id
        } catch {
            playerBlockedUntil = Date().addingTimeInterval(30)
            throw error
        }
    }

    static var purePlayerOverride: (did: String, iid: String)? {
        guard let s = UserDefaults.standard.string(forKey: "stv.hg.purePlayerDevice") else { return nil }
        let p = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return p.count == 2 && !p[0].isEmpty && !p[1].isEmpty ? (p[0], p[1]) : nil
    }

    static func stableUUID(_ seed: String) -> String {
        var b = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        b[6] = (b[6] & 0x0f) | 0x40
        b[8] = (b[8] & 0x3f) | 0x80
        let h = HGPlayerSign.hexStr(b)
        let c = Array(h)
        let parts: [ArraySlice<Character>] = [c[0..<8], c[8..<12], c[12..<16], c[16..<20], c[20..<32]]
        return parts.map { String($0) }.joined(separator: "-")
    }

    func purePlayerPairs() async throws -> [(String, String)] {
        if let override = Self.purePlayerOverride { return Self.purePlayerPairs(override.did, override.iid, nil, nil) }
        let id = try await ensurePlayerIdentity()
        return Self.purePlayerPairs(id.deviceId, id.iid, id.cdid, id.openudid)
    }

    static func purePlayerPairs(_ did: String, _ iid: String, _ registeredCDID: String?, _ registeredOpenUDID: String?) -> [(String, String)] {
        let cdid = registeredCDID ?? stableUUID("hongguo-player-cdid:" + did)
        let openudid = registeredOpenUDID ?? HGPlayerSign.hexStr(Array(SHA256.hash(data: Data(("hongguo-player-openudid:" + did).utf8)).prefix(8)))
        let vc = purePlayerVersionCode
        return [("iid", iid), ("device_id", did), ("ac", "wifi"), ("channel", "xiaomi_8662_64"), ("aid", "8662"),
                ("app_name", "novelread"), ("cdid", cdid), ("version_code", vc), ("version_name", purePlayerVersionName),
                ("device_platform", "android"), ("os", "android"), ("ssmix", "a"), ("device_type", "23127PN0CC"),
                ("device_brand", "Xiaomi"), ("language", "zh"), ("os_api", "34"), ("os_version", "14"),
                ("manifest_version_code", vc), ("resolution", "1200*2670"), ("dpi", "460"), ("update_version_code", vc),
                ("host_abi", "arm64-v8a"), ("dragon_device_type", "phone"), ("pv_player", vc), ("compliance_status", "0"),
                ("need_personal_recommend", "1"), ("player_so_load", "1"), ("is_android_pad_screen", "0"), ("openudid", openudid)]
    }

    func resolvePure(_ vid: String, level: Int, pairs frozen: [(String, String)]? = nil) async throws -> HGResolvedVideo {
        // Keep the previously compatible single-video body; sign its exact bytes.
        let bodyObj: [String: Any] = ["video_id": vid,
                                      "biz_param": ["video_id_type": 0, "need_all_video_definition": true, "video_platform": 3,
                                                    "device_level": level >= 4 ? 4 : 3] as [String: Any]]
        let body = J.encodeSorted(bodyObj)
        var last: Error = PlayerEmptyBody()
        for attempt in 0..<2 {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .milliseconds(500)) }
            let now = Date()
            let nowMs = try await signingMillis()
            let pairs: [(String, String)]
            if let frozen { pairs = frozen } else { pairs = try await purePlayerPairs() }
            let did = pairs.first { $0.0 == "device_id" }?.1 ?? ""
            let signed = try HGCurrentPlayer.sign(pairs: pairs, nowMillis: nowMs, deviceID: did, versionName: Self.purePlayerVersionName, body: Array(body))
            let q = signed.query, headers = signed.headers
            var req = URLRequest(url: URL(string: "https://" + Self.purePlayerHost + Self.purePlayerPath + "?" + q)!)
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            for (k, v) in headers where !v.isEmpty { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue(Self.purePlayerUA, forHTTPHeaderField: "User-Agent")
            req.setValue("8662", forHTTPHeaderField: "x-ss-dp")
            req.setValue("101", forHTTPHeaderField: "lc")
            req.setValue("\(headers["x-ss-req-ticket"]!)-\(Int64(now.timeIntervalSince1970 * 1_000_000_000) & 0x7fffffff)", forHTTPHeaderField: "x-reading-request")
            do {
                // Same no-proxy session as batch — system proxy/SOCKS yields 200 empty on this Mac.
                let (data, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 429 || status >= 500 { last = ProviderError.upstream("video_model HTTP \(status)"); continue }
                guard status == 200 else { throw ProviderError.upstream("video_model HTTP \(status)") }
                if data.isEmpty { NSLog("[HG] resolvePure HTTP 200 empty level=%d", level); throw PlayerEmptyBody() }
                let j = try J.parse(data)
                for c in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where c != nil {
                    if J.str(c) != "0" { throw ProviderError.upstream("video_model code=\(J.str(c)) \(J.str(j["message"]))") }
                }
                guard let raw = Self.videoModelJSON(J.dict(j["data"])["video_model"]) else { throw ProviderError.upstream("video_model 缺失") }
                let r = try await materialize(raw, vid: vid)
                NSLog("[HG] resolvePure ok level=%d streams=%d", level, r.streams.count)
                return r
            } catch let e as URLError {
                last = e
            }
        }
        throw last
    }

    func resolveCurrentBatch(_ vid: String, level: Int, pairs: [(String, String)], path: String) async throws -> HGResolvedVideo {
        let body = J.encodeSorted(["biz_param": ["detail_page_version": 0, "device_level": level, "disable_digg_stat": false,
            "disable_video_relate_book": false, "need_all_video_definition": true, "need_mp4_align": false, "use_os_player": false,
            "use_server_dns": true, "use_server_dns_scene": "cold_start_stage", "video_platform": 1024] as [String: Any],
            "dr_scene": "player", "mixed_video_id_map": ["1004": [vid]]] as [String: Any])
        let did = pairs.first { $0.0 == "device_id" }?.1 ?? ""
        let now = try await signingMillis()
        let signed = try HGCurrentPlayer.sign(pairs: pairs, nowMillis: now, deviceID: did, versionName: Self.purePlayerVersionName, body: Array(body))
        var request = URLRequest(url: URL(string: "https://" + Self.purePlayerHost + path + "?" + signed.query)!)
        request.httpMethod = "POST"; request.httpBody = body
        request.allHTTPHeaderFields = signed.headers
        request.setValue(Self.purePlayerUA, forHTTPHeaderField: "User-Agent")
        request.setValue("8662", forHTTPHeaderField: "x-ss-dp"); request.setValue("101", forHTTPHeaderField: "lc")
        request.setValue("\(signed.headers["x-ss-req-ticket"]!)-\(now & 0x7fffffff)", forHTTPHeaderField: "x-reading-request")
        let (bytes, response) = try await playerSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ProviderError.upstream("multi_video_model HTTP \(status)") }
        guard !bytes.isEmpty else { throw PlayerEmptyBody() }
        let j = try J.parse(bytes)
        for code in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where code != nil {
            guard J.str(code) == "0" else { throw ProviderError.upstream("multi_video_model code=\(J.str(code))") }
        }
        guard let model = Self.videoModelJSON(J.dict(J.dict(j["data"])[vid])["video_model"]) else { throw ProviderError.upstream("multi_video_model 缺少请求的分集") }
        return try await materialize(model, vid: vid)
    }

    static let byteVC2Only = "该集仅返回 ByteVC2 编码，iOS 无法解码"

    func resolveBatch(_ vid: String, level: Int) async throws -> HGResolvedVideo? {
        let body: [String: Any] = [
            "biz_param": ["detail_page_version": 0, "device_level": level, "disable_digg_stat": false, "disable_video_relate_book": false,
                          "need_all_video_definition": true, "need_mp4_align": false, "use_os_player": false, "use_server_dns": true,
                          "use_server_dns_scene": "cold_start_stage", "video_platform": 1024] as [String: Any],
            "dr_scene": "player", "mixed_video_id_map": ["1004": [vid]]
        ]
        let bodyData = J.encodeSorted(body)
        // Gateway postPlayerChunk (2d70cfd): try both AB forms per device; remint only if both soft-reject.
        let attempts = HGPlayerDevice.devicesForChunk()
        var lastEmpty: Error?
        for attempt in 0..<attempts {
            let bases = Self.playerBatchBases()
            for base in bases {
                do {
                    let j = try await postPlayerBatch(base, Self.playerQuery(Self.nowMs()), bodyData)
                    Self.rememberPlayerBatchBase(base)
                    let ent = J.dict(J.dict(j["data"])[vid])
                    guard let raw = Self.videoModelJSON(ent["video_model"]) else {
                        NSLog("[HG] player batch code=%@ no video_model", J.str(j["code"]))
                        return nil
                    }
                    let r = try await materialize(raw, vid: vid)
                    let form = (base == Self.urlBatchABOff) ? "ab_off" : "ab_on"
                    NSLog("[HG] player batch code=%@ form=%@ level=%d streams=%d device=%@", J.str(j["code"]), form, level, r.streams.count, HGPlayerDevice.current().deviceId)
                    return r
                } catch is PlayerEmptyBody {
                    lastEmpty = PlayerEmptyBody()
                    continue
                } catch {
                    // Non-empty errors: do not rotate device; fall through to single dialect.
                    throw error
                }
            }
            if attempt + 1 >= attempts { break }
            let d = HGPlayerDevice.remint()
            NSLog("[HG] player device remint after both forms empty -> %@", d.deviceId)
        }
        if lastEmpty != nil { throw PlayerEmptyBody() }
        return nil
    }

    func resolveSingle(_ vid: String, level: Int) async throws -> HGResolvedVideo {
        let bodyObj: [String: Any] = ["video_id": vid, "content_type": 1,
                                      "biz_param": ["need_all_video_definition": true, "video_platform": 3, "device_level": level] as [String: Any]]
        let body = J.encodeSorted(bodyObj)
        let now = Date()
        // video_model.go: separate anonymous 19-digit ids (newVideoModelDeviceID), never player mint / search device.
        let q = GoURL.encode([
            "aid": "8662", "app_name": "novelread", "version_code": "73532", "version_name": "7.3.5.32",
            "manifest_version_code": "73532", "update_version_code": "73532", "channel": "update_64",
            "device_platform": "android", "os": "android", "ssmix": "a", "device_type": "25053RT47C", "device_brand": "Redmi",
            "language": "zh", "os_api": "36", "os_version": "16", "resolution": "1280*2772", "dpi": "520", "ac": "wifi",
            "device_id": vmDeviceId, "iid": vmInstallId, "_rticket": String(Int64(now.timeIntervalSince1970 * 1000))
        ])
        var req = URLRequest(url: URL(string: Self.urlVideoModel + "?" + q)!)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(Self.videoModelUA, forHTTPHeaderField: "User-Agent")
        req.setValue("0", forHTTPHeaderField: "X-XS-From-Web")
        req.setValue("2", forHTTPHeaderField: "Sdk-Version")
        for (k, v) in HGSign.videoModelHeaders(rawQuery: q, body: Array(body), now: now) { req.setValue(v, forHTTPHeaderField: k) }
        // Same no-proxy session as batch — system proxy/SOCKS yields 200 empty on this Mac.
        let (data, resp) = try await playerSession.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if data.isEmpty {
            NSLog("[HG] resolveSingle HTTP %d empty (soft reject)", status)
            throw ProviderError.upstream("HTTP \(status) 空响应（上游软拒绝）")
        }
        let j = try J.parse(data)
        for c in [j["code"], J.dict(j["BaseResp"])["StatusCode"]] where c != nil {
            if J.str(c) != "0" { throw ProviderError.upstream("video_model code=\(J.str(c))") }
        }
        guard let raw = Self.videoModelJSON(J.dict(j["data"])["video_model"]) else { throw ProviderError.upstream("video_model 缺失") }
        let r = try await materialize(raw, vid: vid)
        NSLog("[HG] resolveSingle code ok level=%d streams=%d", level, r.streams.count)
        return r
    }

    static func videoModelJSON(_ v: Any?) -> [String: Any]? {
        if let d = v as? [String: Any] { return d }
        if let s = v as? String, let data = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return o }
        return nil
    }

    static let qualityMap = [1: "1080p", 10: "720p", 20: "540p", 30: "480p", 40: "360p"]

    static func mediaURL(_ value: Any?) -> URL? {
        var address = J.str(value)
        if !address.hasPrefix("http"), let data = Data(base64Encoded: address) {
            address = String(decoding: data, as: UTF8.self)
        }
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme), url.host != nil else { return nil }
        return url
    }

    static func parseVideoModel(_ vm: [String: Any], vid: String, keySeed: Data? = nil) -> HGResolvedVideo {
        let duration = J.double(vm["video_duration"])
        let expire = J.int(vm["url_expire"])
        var entries: [[String: Any]] = []
        if let m = vm["video_list"] as? [String: Any] { entries = m.values.compactMap { $0 as? [String: Any] } }
        else { entries = J.arr(vm["video_list"]).compactMap { $0 as? [String: Any] } }
        var choices: [(HGStream, Int, Bool)] = []
        var vc2 = 0
        for v in entries {
            let meta = J.dict(v["video_meta"])
            let enc = J.dict(v["encrypt_info"])
            let codec = J.firstNonEmpty(J.str(meta["codec_type"]), J.str(v["codec_type"])).lowercased()
            if codec == "bytevc2" || J.str(v["gear_des_key"]).lowercased().contains("bytevc2") { vc2 += 1; continue }
            // fallback_api models put alternates in backup_url_list; key_seed models AES-wrap every address.
            let alts = ([v["backup_url"]] + J.arr(v["backup_url_list"]).map { Optional($0) }).compactMap { mediaURL($0, seed: keySeed) }
            let backup = alts.first
            guard let primary = mediaURL(v["main_url"], seed: keySeed) ?? backup else { continue }
            var key = ""
            let spade = J.firstNonEmpty(J.str(enc["spade_a"]), J.str(v["spade_a"]))
            if !spade.isEmpty || J.bool(enc["encrypt"]) || J.str(enc["encryption_method"]) == "cenc-aes-ctr" {
                guard let k = HGSign.contentKey(envelope: spade) else { continue }
                key = k
            }
            let w = J.int(meta["vwidth"]) > 0 ? J.int(meta["vwidth"]) : J.int(v["vwidth"])
            let h = J.int(meta["vheight"]) > 0 ? J.int(meta["vheight"]) : J.int(v["vheight"])
            var height = Int(J.firstNonEmpty(J.str(meta["definition"]), J.str(v["definition"])).lowercased().replacingOccurrences(of: "p", with: "")) ?? 0
            if height == 0 && w > 0 && h > 0 { height = min(w, h) }
            if height == 0 { height = Int((qualityMap[J.int(v["quality_type"])] ?? "").replacingOccurrences(of: "p", with: "")) ?? 0 }
            let am = J.dict(v["audio_meta"])
            let audio = am.isEmpty ? nil : HGStreamAudio(codec: J.firstNonEmpty(J.str(am["codec_type"]), J.str(am["codec"])), profile: J.str(am["profile"]),
                                                         language: J.str(am["language"]), channels: J.int(am["channels"]),
                                                         sampleRate: J.int(am["sample_rate"]), bitrate: J.int(am["bitrate"]))
            let q = height > 0 ? "\(height)p" : nil
            let size = Int(J.firstPositive(v["size"], v["file_size"]))
            let s = HGStream(streamId: "\(q ?? "")|\(codec)", quality: q, url: primary.absoluteString, key: key, width: w, height: h, codec: codec,
                             size: size, bitrate: J.int(v["bitrate"]), audio: audio, kind: key.isEmpty ? .mp4Clear : .mp4Cenc,
                             backupURL: backup == primary ? nil : backup)
            choices.append((s, height, codec == "h264" || codec == "avc1"))
        }
        choices.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.2 != b.2 { return a.2 }
            return (a.0.bitrate ?? 0) > (b.0.bitrate ?? 0)
        }
        guard let top = choices.first else {
            return HGResolvedVideo(vid: vid, url: nil, key: nil, duration: duration, expiresAt: expire,
                                   err: (!entries.isEmpty && vc2 == entries.count) ? byteVC2Only : "没有可用的媒体/密钥", streams: [])
        }
        var seen = Set<String>(); var streams: [HGStream] = []
        for c in choices where !seen.contains(c.0.id) { seen.insert(c.0.id); streams.append(c.0) }
        return HGResolvedVideo(vid: vid, url: top.0.url, key: top.0.key, duration: duration, expiresAt: expire, err: nil, streams: streams)
    }

}

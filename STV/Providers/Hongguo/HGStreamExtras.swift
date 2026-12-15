import Foundation
import CryptoKit
import CommonCrypto

// MARK: - Stream robustness (ported from hongguo-open-player app-source.js)
// 1. Resolve cache (180 s) + in-flight dedupe, so next episodes can be prefetched and switched instantly.
// 2. `fallback_api` follow when video_model has no inline video_list.
// 3. `key_seed` AES-wrapped media addresses (decryptSpadeUrl).

extension HongguoClient {
    static let resolveTTL: TimeInterval = 180

    private struct SignedResolveTimeout: Error {}

    /// The public Hongguo player page currently exposes a clear MP4 URL in its
    /// JSON-LD. It is the stable recovery path when the signed App model returns
    /// HTTP 200 with an empty body.
    private static let webPlayerOrigin = "https://hongguoduanju.com/player/"
    private static let webPlayerUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1"
    private static let webSession: URLSession = URLSession(configuration: .ephemeral)

    func resolve(seriesId: String, vid: String) async throws -> HGResolvedVideo {
        if let hit = cachedResolve(vid), hit.note != "web" { return hit }
        if cachedResolve(vid)?.note == "web" { resolveCache[vid] = nil }
        var lastError: Error?
        do {
            let signed = try await resolve(vid: vid)
            if !signed.streams.isEmpty { return signed }
            lastError = ProviderError.upstream(signed.err ?? "没有可用播放流")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            lastError = error
            NSLog("[HG] signed resolve unavailable, using web fallback vid=%@ error=%@", vid, String(describing: error))
        }
        if let web = try? await resolveWeb(seriesId: seriesId, vid: vid) {
            resolveCache[vid] = (web, Date())
            return web
        }
        throw lastError ?? ProviderError.upstream("没有可用播放流")
    }

    private func resolveWeb(seriesId: String, vid: String) async throws -> HGResolvedVideo {
        guard Self.looksSID(vid) else { throw ProviderError.invalid("红果分集编号") }
        if let api = try? await resolveWebFallbackAPI(vid: vid), !api.streams.isEmpty {
            return api
        }
        guard Self.looksSID(seriesId), let pageURL = URL(string: Self.webPlayerOrigin + seriesId + "/" + vid) else {
            throw ProviderError.invalid("红果网页地址")
        }
        var request = URLRequest(url: pageURL, timeoutInterval: 10)
        request.setValue(Self.webPlayerUA, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.webSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ProviderError.upstream("红果网页取流 HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let html = String(decoding: data, as: UTF8.self)
        let prefix = "https://hongguoduanju.com/video/public/\(vid)/"
        guard let start = html.range(of: prefix) else { throw ProviderError.upstream("红果网页缺少本集 MP4") }
        let tail = html[start.lowerBound...]
        let end = tail.firstIndex(of: "\"") ?? tail.endIndex
        let rawURL = String(tail[..<end])
        guard let media = URL(string: rawURL), media.host == "hongguoduanju.com", media.pathExtension.lowercased() == "mp4" else {
            throw ProviderError.upstream("红果网页片源地址无效")
        }
        let filename = media.deletingPathExtension().lastPathComponent
        let height = Int(filename.dropLast(1))
        let quality = height.map { "\($0)p" }
        let stream = HGStream(streamId: "web-\(vid)", quality: quality, url: media.absoluteString, key: "",
                              height: height, kind: .mp4Clear)
        return HGResolvedVideo(vid: vid, url: media.absoluteString, key: nil, duration: nil,
                               expiresAt: nil, err: nil, streams: [stream], note: "web")
    }

    /// Primary entry. Cached / shared in-flight result first, then the unchanged resolve chain.
    func resolve(vid: String) async throws -> HGResolvedVideo {
        if let hit = cachedResolve(vid) { return hit }
        if let t = resolveInflight[vid] { return try await t.value }
        let t = Task { try await self.resolveFresh(vid: vid) }
        resolveInflight[vid] = t
        defer { resolveInflight[vid] = nil }
        let r = try await t.value
        if r.err == nil, !r.streams.isEmpty { resolveCache[vid] = (r, Date()) }
        return r
    }

    func cachedResolve(_ vid: String) -> HGResolvedVideo? {
        guard let e = resolveCache[vid] else { return nil }
        let now = Date()
        let urlAlive = (e.video.expiresAt ?? 0) <= 0 || TimeInterval(e.video.expiresAt!) > now.timeIntervalSince1970 + 60
        if now.timeIntervalSince(e.at) < Self.resolveTTL && urlAlive { return e.video }
        resolveCache[vid] = nil
        return nil
    }

    /// Warm play URLs for upcoming episodes (sequential, at most 3) — like their batch `nextVids`.
    func prefetch(vids: [String]) {
        let todo = Array(vids.filter { !$0.isEmpty && cachedResolve($0) == nil && resolveInflight[$0] == nil }.prefix(3))
        guard !todo.isEmpty else { return }
        Task {
            for v in todo {
                let t0 = Date()
                do {
                    let r = try await self.resolve(vid: v)
                    NSLog("[HG] prefetch %@ ok streams=%d %.2fs", v, r.streams.count, Date().timeIntervalSince(t0))
                } catch { NSLog("[HG] prefetch %@ failed: %@", v, error.localizedDescription) }
            }
        }
    }

    func clearResolveCache() { resolveCache.removeAll() }

    // MARK: fallback_api / key_seed

    /// Inline video_list with decodable renditions → return directly; otherwise (or when bytevc2 drops 1080p) negotiate compatible H.264/HEVC via `fallback_api` (`codec_type=1/3`).
    func materialize(_ vm: [String: Any], vid: String) async throws -> HGResolvedVideo {
        let seed = Self.keySeed(vm)
        let inlineResult = Self.hasInlineList(vm) ? Self.parseVideoModel(vm, vid: vid, keySeed: seed) : nil
        let inlineMaxH = Self.maxStreamHeight(inlineResult)
        let needFallback = (inlineResult?.streams.isEmpty ?? true) ||
            (Self.hasByteVC2(vm) && (inlineMaxH < 1080 || (inlineResult?.streams.count ?? 0) <= 1))
        if let inlineResult, !needFallback { return inlineResult }

        let fb = Self.fallbackAPI(vm["fallback_api"])
        guard !fb.isEmpty else { return inlineResult ?? Self.parseVideoModel(vm, vid: vid, keySeed: seed) }
        guard let baseComponents = URLComponents(string: fb),
              let host = baseComponents.host?.lowercased(),
              baseComponents.scheme == "https" || baseComponents.scheme == "http",
              ["fqnovel.com", "snssdk.com", "bytedanceapi.com", "byteimg.com", "pstatp.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
            throw ProviderError.upstream("fallback_api 地址不受信任")
        }

        var candidateURLs: [URL] = []
        for codec in ["1", "3"] {
            var comps = baseComponents
            var items = (comps.queryItems ?? []).filter { $0.name != "codec_type" }
            items.append(URLQueryItem(name: "codec_type", value: codec))
            comps.queryItems = items
            if let u = comps.url, !candidateURLs.contains(u) { candidateURLs.append(u) }
        }
        if let orig = baseComponents.url, !candidateURLs.contains(orig) { candidateURLs.append(orig) }

        var bestFallback: HGResolvedVideo?
        for target in candidateURLs {
            var req = URLRequest(url: target, timeoutInterval: 15)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, resp) = try await playerSession.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200, !data.isEmpty else { continue }
                let outer = try J.parse(data)
                let vi = J.dict(outer["video_info"])
                var badCode = false
                for c in [outer["code"] ?? outer["Code"], vi["code"] ?? vi["Code"]] where c != nil {
                    if J.int(c) != 0 { badCode = true; break }
                }
                if badCode { continue }
                var info = J.dict(vi["data"])
                guard !info.isEmpty else { continue }
                if info["video_duration"] == nil { info["video_duration"] = vm["video_duration"] }
                if info["url_expire"] == nil { info["url_expire"] = vm["url_expire"] }
                let r = Self.parseVideoModel(info, vid: vid, keySeed: Self.keySeed(info) ?? seed)
                if !r.streams.isEmpty {
                    bestFallback = Self.pickBetterResolved(bestFallback, r)
                    if Self.maxStreamHeight(bestFallback) >= 1080 { break }
                }
            } catch {
                continue
            }
        }
        if let fbRes = bestFallback, !fbRes.streams.isEmpty {
            if let inlineResult, !inlineResult.streams.isEmpty {
                let merged = Self.mergeResolvedStreams(inlineResult, fbRes)
                NSLog("[HG] fallback_api merged vid=%@ streams=%d maxH=%d", vid, merged.streams.count, Self.maxStreamHeight(merged))
                return merged
            }
            var out = fbRes
            out.note = "fallback_api"
            NSLog("[HG] fallback_api followed vid=%@ streams=%d", vid, out.streams.count)
            return out
        }
        return inlineResult ?? Self.parseVideoModel(vm, vid: vid, keySeed: seed)
    }

    static func hasByteVC2(_ vm: [String: Any]) -> Bool {
        var entries: [[String: Any]] = []
        if let m = vm["video_list"] as? [String: Any] { entries = m.values.compactMap { $0 as? [String: Any] } }
        else { entries = J.arr(vm["video_list"]).compactMap { $0 as? [String: Any] } }
        for v in entries {
            let meta = J.dict(v["video_meta"])
            let codec = J.firstNonEmpty(J.str(meta["codec_type"]), J.str(v["codec_type"])).lowercased()
            if codec == "bytevc2" || J.str(v["gear_des_key"]).lowercased().contains("bytevc2") { return true }
        }
        return false
    }

    private static func mergeResolvedStreams(_ a: HGResolvedVideo, _ b: HGResolvedVideo) -> HGResolvedVideo {
        let sorted = (a.streams + b.streams).sorted { x, y in
            let hx = streamHeight(x), hy = streamHeight(y)
            if hx != hy { return hx > hy }
            let x264 = (x.codec == "h264" || x.codec == "avc1"), y264 = (y.codec == "h264" || y.codec == "avc1")
            if x264 != y264 { return x264 }
            return (x.bitrate ?? 0) > (y.bitrate ?? 0)
        }
        var seen = Set<String>()
        var streams: [HGStream] = []
        for s in sorted where seen.insert(s.id).inserted { streams.append(s) }
        guard let top = streams.first else { return a }
        return HGResolvedVideo(
            vid: a.vid, url: top.url, key: top.key.isEmpty ? nil : top.key,
            duration: a.duration ?? b.duration, expiresAt: a.expiresAt ?? b.expiresAt,
            err: nil, streams: streams, note: "fallback_api"
        )
    }

    static func hasInlineList(_ vm: [String: Any]) -> Bool {
        if let m = vm["video_list"] as? [String: Any] { return !m.isEmpty }
        return !J.arr(vm["video_list"]).isEmpty
    }

    static func fallbackAPI(_ v: Any?) -> String {
        if let s = v as? String {
            if let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return J.str(o["fallback_api"]) }
            return s
        }
        if let a = v as? [Any] { return J.str(a.first) }
        return J.str(J.dict(v)["fallback_api"])
    }

    static func keySeed(_ vm: [String: Any]) -> Data? {
        let s = J.str(vm["key_seed"]); guard !s.isEmpty else { return nil }
        return b64(s)
    }

    /// Tolerant base64 (url-safe, missing padding) like Node's Buffer.from(…, 'base64').
    static func b64(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    static func mediaURL(_ value: Any?, seed: Data?) -> URL? {
        if let seed, let plain = decryptSpadeURL(J.str(value), seed: seed),
           let u = URL(string: plain), ["http", "https"].contains(u.scheme), u.host != nil { return u }
        return mediaURL(value)
    }

    private static let spadeURLConst: [UInt8] = Bytes.fromHex("4dd4c2e6b83162090e52b3c7a6733ba41cb2462b829ab58a196b39db57177524f49baf7f08e8d68d26a72e37c1a95a2f1f05a51892aef2949732b62a38aadd58")!

    /// app-source.js decryptSpadeUrl: header a8 ?? 01 00, AES-128-CBC with key/iv from SHA512(SHA512(seed) ‖ const).
    static func decryptSpadeURL(_ value: String, seed: Data) -> String? {
        guard !value.isEmpty, let raw = b64(value) else { return nil }
        let b = [UInt8](raw)
        guard b.count >= 5, b[0] == 0xa8, b[2] == 0x01, b[3] == 0x00 else { return nil }
        let n = (b.count - 4) / 16 * 16
        guard n > 0 else { return nil }
        let h1 = Array(SHA512.hash(data: seed))
        let h2 = Array(SHA512.hash(data: Data(h1 + spadeURLConst)))
        let key = Array(h2[0..<16]), iv = Array(h2[16..<32])
        let cipher = Array(b[4..<(4 + n)])
        var out = [UInt8](repeating: 0, count: n + 16)
        var moved = 0
        let st = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(0), key, key.count, iv,
                         cipher, cipher.count, &out, out.count, &moved)
        guard st == kCCSuccess else { return nil }
        var plain = Array(out[0..<moved])
        if let pad = plain.last, pad >= 1, pad <= 16, Int(pad) <= plain.count { plain.removeLast(Int(pad)) }
        while plain.last == 0 { plain.removeLast() }
        return String(bytes: plain, encoding: .utf8)
    }
}

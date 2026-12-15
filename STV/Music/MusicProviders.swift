import Foundation
import CryptoKit
import CommonCrypto
import Security

/// Shared direct-connection networking that explicitly disables HTTP/HTTPS/SOCKS system proxies
/// (exact parity with `HongguoClient.playerSession`) so Clash/Shadowrocket/VPN proxies never break direct music CDNs.
enum MusicDirectNet {
    static let noProxyDictionary: [AnyHashable: Any] = [
        "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
        "HTTPProxy": "", "HTTPSProxy": "", "SOCKSProxy": ""
    ]

    static func makeConfiguration(timeout: TimeInterval = 12, resourceTimeout: TimeInterval = 25) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = resourceTimeout
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.connectionProxyDictionary = noProxyDictionary
        return c
    }

    static let session = URLSession(configuration: makeConfiguration(timeout: 10, resourceTimeout: 20))
    static let longPollSession = URLSession(configuration: makeConfiguration(timeout: 35, resourceTimeout: 42))
    static let mediaSession = URLSession(configuration: makeConfiguration(timeout: 15, resourceTimeout: 90))
}

final class MusicNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// 100% serverless client-side music aggregator (direct upstream only, zero proxy, zero relay server).
/// Directly queries NetEase, QQ Music, Kugou, LRCLIB, iTunes, installed `.idjplugin` music plugins,
/// and optional self-hosted NAS connectors (Navidrome / Emby / 飞牛音乐 fnOS).
actor MusicProviderHub {
    static let shared = MusicProviderHub()

    let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    let session: URLSession = MusicDirectNet.session

    var chartCache: [String: (fetchedAt: Date, charts: [MusicChart])] = [:]
    let chartTTL: TimeInterval = 10 * 60

    struct DailyRecResult {
        let tracks: [MusicTrack]
        let isPersonalized: Bool
        let subtitle: String
    }

    var dailyRecCache: (key: String, fetchedAt: Date, result: DailyRecResult)?
    var cachedNetEaseAnonCookie: (cookie: String, fetchedAt: Date)?
    var cachedQimei36: String?
    var cachedQishuiDiscoverTracks: [MusicTrack] = []

    /// Fetches daily recommendations from installed `type: "music"` plugins (or blends installed plugin charts).
    func fetchDailyRecommendations(
        cookies: [MusicSourceKind: String],
        enabledSources: [MusicSourceKind],
        forceRefresh: Bool = false
    ) async -> DailyRecResult {
        let plugins = PluginStore.musicPlugins()
        let mfPlugins = MusicFreePluginStore.enabledPluginsSync()
        guard !plugins.isEmpty || !mfPlugins.isEmpty else {
            return DailyRecResult(tracks: [], isPersonalized: false, subtitle: "暂未安装音乐插件")
        }
        let cal = Calendar.current
        let now = Date()
        let dayKey = "\(cal.component(.year, from: now))-\(cal.component(.month, from: now))-\(cal.component(.day, from: now))"
        let pluginKey = plugins.map { "\($0.id):\($0.manifest.version)" }.joined(separator: ",")
            + "|" + mfPlugins.map { "\($0.id):\($0.version)" }.joined(separator: ",")
        let cacheKey = "plg|\(dayKey)|\(pluginKey)"
        if !forceRefresh, let hit = dailyRecCache, hit.key == cacheKey, now.timeIntervalSince(hit.fetchedAt) < 30 * 60 {
            return hit.result
        }

        // 1) Try plugins implementing `daily`
        var personalTracks: [MusicTrack] = []
        var publicTracks: [MusicTrack] = []
        var personalName: String?
        for rec in plugins where PluginRuntime.supportsCapability(rec.id, "daily") {
            let res = await JSMusicProvider(pluginID: rec.id).daily(limit: 30)
            if !res.tracks.isEmpty {
                if res.personalized && personalTracks.isEmpty {
                    personalTracks = res.tracks
                    personalName = rec.manifest.name
                } else {
                    publicTracks.append(contentsOf: res.tracks)
                }
            }
        }
        if !personalTracks.isEmpty {
            let result = DailyRecResult(
                tracks: personalTracks,
                isPersonalized: true,
                subtitle: "\(personalName ?? "插件")私人日推 · 共 \(personalTracks.count) 首"
            )
            dailyRecCache = (cacheKey, now, result)
            return result
        }
        if !publicTracks.isEmpty {
            let dedup = PluginOut.unique(publicTracks) { "\($0.title.lowercased())|\($0.primaryArtistName.lowercased())" }
            let result = DailyRecResult(
                tracks: Array(dedup.prefix(30)),
                isPersonalized: false,
                subtitle: "今日精选推荐 · 共 \(min(dedup.count, 30)) 首"
            )
            dailyRecCache = (cacheKey, now, result)
            return result
        }

        // 2) Fallback: daily-seeded round-robin mix from installed music plugin charts
        let allCharts = await fetchCharts(for: nil, enabledSources: enabledSources, forceRefresh: false)
        let buckets = allCharts.map(\.tracks).filter { !$0.isEmpty }
        let daySeed = cal.ordinality(of: .day, in: .year, for: now) ?? 1
        var picked: [MusicTrack] = []
        var seenKey = Set<String>()
        if !buckets.isEmpty {
            let maxDepth = buckets.map(\.count).max() ?? 0
            for depth in 0..<maxDepth where picked.count < 30 {
                for bIdx in 0..<buckets.count where picked.count < 30 {
                    let list = buckets[(bIdx + daySeed) % buckets.count]
                    let pos = (depth + (daySeed * 3 + bIdx * 5)) % list.count
                    let t = list[pos]
                    if seenKey.insert("\(t.title.lowercased())|\(t.primaryArtistName.lowercased())").inserted {
                        picked.append(t)
                    }
                }
            }
        }
        let result = DailyRecResult(
            tracks: picked,
            isPersonalized: false,
            subtitle: "今日混排精选 · 共 \(picked.count) 首"
        )
        dailyRecCache = (cacheKey, now, result)
        return result
    }

    func fetchKugouDailyRecommendations(cookie: String) async -> [MusicTrack] {
        let parsed = Self.parseKugouCookie(cookie)
        guard !parsed.token.isEmpty else { return [] }
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970))"
        let bodyStr = "{\"platform\":\"ios\"}"
        var qp: [String: String] = [
            "dfid": parsed.dfid, "mid": mid, "uuid": "-", "appid": "1005",
            "clientver": "11430", "clienttime": ts, "token": parsed.token,
            "userid": parsed.userid, "platform": "ios"
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://gateway.kugou.com/everyday_song_recommend?\(Self.kugouQueryString(qp))") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyStr.utf8)
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("everydayrec.service.kugou.com", forHTTPHeaderField: "x-router")
        req.setValue(parsed.dfid, forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let list = d["song_list"] as? [[String: Any]] else { return [] }
        return list.compactMap { s in
            let hash = (s["hash"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (s["songname"] as? String ?? s["filename"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hash.isEmpty, !name.isEmpty else { return nil }
            let singer = (s["author_name"] as? String ?? s["singername"] as? String ?? "未知歌手").trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (s["album_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCover = (s["sizable_cover"] as? String ?? "").replacingOccurrences(of: "{size}", with: "400")
            let rawDur = (s["time_length"] as? Double) ?? Double(s["time_length"] as? Int ?? 210_000)
            let durSec = rawDur > 1000 ? rawDur / 1000.0 : rawDur
            return MusicTrack(
                id: "kugou:\(hash)",
                source: .kugou,
                sourceId: hash,
                title: name,
                artist: singer.isEmpty ? "未知歌手" : singer,
                album: album,
                coverURL: Self.httpsURL(rawCover),
                durationSec: max(30, durSec),
                qualityLabel: "HQ 320k",
                entitlement: .full,
                extraHash: hash
            )
        }
    }

    // MARK: - Personal FM, Recommended Playlists & User Cloud Playlist Sync (100% Direct Zero-Proxy)

    struct PersonalFMResult {
        let tracks: [MusicTrack]
        let isPersonalized: Bool
        let sourceLabel: String
    }

    struct RecommendPlaylistsResult {
        let playlists: [MusicPlaylist]
        let isPersonalized: Bool
    }

    var recommendPlaylistsCache: (key: String, fetchedAt: Date, result: RecommendPlaylistsResult)?

    static func formatPlayCount(_ count: Double) -> String {
        if count >= 100_000_000 { return String(format: "%.1f亿", count / 100_000_000) }
        if count >= 10_000 { return "\(Int(count / 10_000))万" }
        if count > 0 { return "\(Int(count))" }
        return ""
    }

    static func parseNetEaseSongObject(_ t: [String: Any], loggedIn: Bool = false) -> MusicTrack? {
        guard let tid = t["id"] else { return nil }
        let sid = String(describing: tid)
        let name = (t["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty, !name.isEmpty else { return nil }
        let arList = (t["ar"] as? [[String: Any]]) ?? (t["artists"] as? [[String: Any]]) ?? []
        let artists = arList.compactMap { $0["name"] as? String }.joined(separator: " / ")
        let arId = arList.first?["id"].map { String(describing: $0) }
        let al = (t["al"] as? [String: Any]) ?? (t["album"] as? [String: Any])
        let album = al?["name"] as? String ?? ""
        let alId = al?["id"].map { String(describing: $0) }
        let pic = httpsURL((al?["picUrl"] as? String) ?? (al?["blurPicUrl"] as? String) ?? "")
        let rawDt = (t["dt"] as? Double) ?? Double(t["dt"] as? Int ?? 0)
        let rawDur = (t["duration"] as? Double) ?? Double(t["duration"] as? Int ?? 0)
        let ms = rawDt > 0 ? rawDt : (rawDur > 0 ? rawDur : 210_000)
        let fee = t["fee"] as? Int ?? 0
        let ent: MusicEntitlement = (!loggedIn && (fee == 1 || fee == 4)) ? .preview : .full
        return MusicTrack(
            id: "netease:\(sid)",
            source: .netease,
            sourceId: sid,
            title: name,
            artist: artists.isEmpty ? "未知歌手" : artists,
            album: album,
            coverURL: pic,
            durationSec: max(30, ms / 1000.0),
            qualityLabel: ent == .full ? "HQ 320k" : "320k / 自动换源",
            entitlement: ent,
            artistId: arId,
            albumId: alId
        )
    }

    /// Personal FM routed strictly through installed `type: "music"` plugins.
    func fetchPersonalFM(
        cookies: [MusicSourceKind: String],
        enabledSources: [MusicSourceKind]
    ) async -> PersonalFMResult {
        let plugins = PluginStore.musicPlugins()
        for rec in plugins where PluginRuntime.supportsCapability(rec.id, "fm") {
            let res = await JSMusicProvider(pluginID: rec.id).fm(limit: 15)
            if !res.tracks.isEmpty {
                return PersonalFMResult(tracks: res.tracks, isPersonalized: res.personalized, sourceLabel: res.sourceLabel)
            }
        }
        let daily = await fetchDailyRecommendations(cookies: cookies, enabledSources: enabledSources, forceRefresh: false)
        return PersonalFMResult(tracks: daily.tracks.shuffled(), isPersonalized: daily.isPersonalized, sourceLabel: "插件探索 FM")
    }

    /// Curated & personalized recommended playlists routed strictly through installed `type: "music"` plugins.
    func fetchRecommendedPlaylists(
        cookies: [MusicSourceKind: String],
        enabledSources: [MusicSourceKind],
        forceRefresh: Bool = false
    ) async -> RecommendPlaylistsResult {
        let plugins = PluginStore.musicPlugins(capability: "playlists")
        let mfPlugins = MusicFreePluginStore.enabledPluginsSync(capability: "recommendSheets")
        guard !plugins.isEmpty || !mfPlugins.isEmpty else { return RecommendPlaylistsResult(playlists: [], isPersonalized: false) }
        let cacheKey = "plg|" + plugins.map { "\($0.id):\($0.manifest.version)" }.joined(separator: ",")
            + "|mf:" + mfPlugins.map { "\($0.id):\($0.version)" }.joined(separator: ",")
        let now = Date()
        if !forceRefresh, let hit = recommendPlaylistsCache, hit.key == cacheKey, now.timeIntervalSince(hit.fetchedAt) < 20 * 60 {
            return hit.result
        }

        let buckets: [(playlists: [MusicPlaylist], personalized: Bool)] = await withTaskGroup(of: (playlists: [MusicPlaylist], personalized: Bool).self) { group in
            for rec in plugins {
                group.addTask { await JSMusicProvider(pluginID: rec.id).playlists(limit: 12) }
            }
            for mf in mfPlugins {
                group.addTask { (await MusicFreeRuntime.fetchRecommendedPlaylists(cfg: mf, limit: 10), false) }
            }
            var out: [(playlists: [MusicPlaylist], personalized: Bool)] = []
            for await r in group { if !r.playlists.isEmpty { out.append(r) } }
            return out
        }
        var merged: [MusicPlaylist] = []
        var seen = Set<String>()
        let maxLen = buckets.map(\.playlists.count).max() ?? 0
        for i in 0..<maxLen {
            for b in buckets where i < b.playlists.count {
                let pl = b.playlists[i]
                if seen.insert(pl.id).inserted { merged.append(pl) }
            }
        }
        let result = RecommendPlaylistsResult(playlists: Array(merged.prefix(20)), isPersonalized: buckets.contains { $0.personalized })
        if !result.playlists.isEmpty { recommendPlaylistsCache = (cacheKey, now, result) }
        return result
    }

    func fetchNetEasePersonalizedPlaylists(cookie: String) async -> [MusicPlaylist] {
        guard let url = URL(string: "https://music.163.com/api/v1/discovery/recommend/resource") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["code"] as? Int) == 200,
              let arr = root["recommend"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let idVal = item["id"] else { return nil }
            let rid = String(describing: idVal)
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let pic = Self.httpsURL(item["picUrl"] as? String ?? "")
            let cnt = item["trackCount"] as? Int ?? 0
            let pc = (item["playcount"] as? Double) ?? Double(item["playcount"] as? Int ?? 0)
            let copy = (item["copywriter"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sub = !copy.isEmpty ? copy : "网易云个性推荐 · \(cnt > 0 ? "\(cnt) 首" : "精选")"
            return MusicPlaylist(
                id: "rec:netease:\(rid)",
                name: name,
                subtitle: sub,
                coverURL: pic,
                source: .netease,
                remoteId: rid,
                trackCountHint: cnt,
                playCountText: Self.formatPlayCount(pc).nilIfEmpty ?? "个性推荐"
            )
        }
    }

    func fetchNetEasePublicRecommendPlaylists() async -> [MusicPlaylist] {
        guard let url = URL(string: "https://music.163.com/api/personalized/playlist?limit=10") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let arr = root["result"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let idVal = item["id"] else { return nil }
            let rid = String(describing: idVal)
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let pic = Self.httpsURL(item["picUrl"] as? String ?? "")
            let cnt = item["trackCount"] as? Int ?? 0
            let pc = (item["playCount"] as? Double) ?? Double(item["playCount"] as? Int ?? 0)
            let pText = Self.formatPlayCount(pc)
            return MusicPlaylist(
                id: "rec:netease:\(rid)",
                name: name,
                subtitle: "网易云推荐歌单\(cnt > 0 ? " · \(cnt) 首" : "")",
                coverURL: pic,
                source: .netease,
                remoteId: rid,
                trackCountHint: cnt,
                playCountText: pText.isEmpty ? nil : pText
            )
        }
    }

    func fetchQQRecommendPlaylists() async -> [MusicPlaylist] {
        guard let url = URL(string: "https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg?picmid=1&rnd=0.5&g_tk=5381&loginUin=0&hostUin=0&format=json&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq.json&needNewCode=0&categoryId=10000000&sortId=5&sin=0&ein=5") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let list = d["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let idVal = item["dissid"] else { return nil }
            let rid = String(describing: idVal)
            let name = MusicLyricsParser.decodeHTMLEntities((item["dissname"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let pic = Self.httpsURL(item["imgurl"] as? String ?? "")
            let pc = (item["listennum"] as? Double) ?? Double(item["listennum"] as? Int ?? 0)
            let pText = Self.formatPlayCount(pc)
            return MusicPlaylist(
                id: "rec:qq:\(rid)",
                name: name,
                subtitle: "QQ 音乐精选歌单",
                coverURL: pic,
                source: .qq,
                remoteId: rid,
                trackCountHint: nil,
                playCountText: pText.isEmpty ? nil : pText
            )
        }
    }

    /// Syncs cloud playlists across all logged-in accounts (NetEase, QQ Music, Kugou, Qishui) directly without proxy.
    func fetchUserCloudPlaylists(cookies: [MusicSourceKind: String]) async -> [MusicPlaylist] {
        await withTaskGroup(of: (Int, [MusicPlaylist]).self) { group in
            if let ck = cookies[.netease], !ck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                group.addTask { (0, await self.fetchNetEaseUserPlaylists(cookie: ck)) }
            }
            if let ck = cookies[.qq], !ck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                group.addTask { (1, await self.fetchQQUserPlaylists(cookie: ck)) }
            }
            if let ck = cookies[.kugou], !ck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                group.addTask { (2, await self.fetchKugouUserPlaylists(cookie: ck)) }
            }
            if let ck = cookies[.qishui], !ck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                group.addTask { (3, await self.fetchQishuiUserPlaylists(cookie: ck)) }
            }
            var buckets: [(Int, [MusicPlaylist])] = []
            for await pair in group { buckets.append(pair) }
            return buckets.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    func fetchNetEaseUserPlaylists(cookie: String) async -> [MusicPlaylist] {
        guard let accURL = URL(string: "https://music.163.com/api/nuser/account/get") else { return [] }
        var accReq = URLRequest(url: accURL)
        accReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        accReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        accReq.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (aData, aResp) = try? await session.data(for: accReq),
              (aResp as? HTTPURLResponse)?.statusCode == 200,
              let aRoot = (try? JSONSerialization.jsonObject(with: aData)) as? [String: Any] else { return [] }
        let uidVal = (aRoot["account"] as? [String: Any])?["id"] ?? (aRoot["profile"] as? [String: Any])?["userId"]
        guard let uidVal else { return [] }
        let uid = String(describing: uidVal)
        guard !uid.isEmpty, uid != "0",
              let url = URL(string: "https://music.163.com/api/user/playlist?uid=\(Self.urlValueEnc(uid))&limit=60&offset=0&includeVideo=true") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let arr = root["playlist"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let idVal = item["id"] else { return nil }
            let rid = String(describing: idVal)
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let pic = Self.httpsURL(item["coverImgUrl"] as? String ?? "")
            let cnt = item["trackCount"] as? Int ?? 0
            let subscribed = item["subscribed"] as? Bool ?? false
            let specialType = item["specialType"] as? Int ?? 0
            let tag = specialType == 5 ? "我喜欢的音乐" : (subscribed ? "收藏歌单" : "自建歌单")
            return MusicPlaylist(
                id: "cloud:netease:\(rid)",
                name: name,
                subtitle: "网易云 · \(tag) · \(cnt) 首",
                coverURL: pic,
                source: .netease,
                remoteId: rid,
                trackCountHint: cnt,
                playCountText: specialType == 5 ? "红心" : nil,
                isSubscribed: subscribed
            )
        }
    }

    func fetchQQUserPlaylists(cookie: String) async -> [MusicPlaylist] {
        let parsed = Self.parseQQCookie(cookie)
        guard !parsed.uin.isEmpty, parsed.uin != "0",
              let url = URL(string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?format=json&cid=205360838&userid=\(Self.urlValueEnc(parsed.uin))&reqfrom=1") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any] else { return [] }
        var out: [MusicPlaylist] = []
        if let mymusic = d["mymusic"] as? [[String: Any]] {
            for item in mymusic {
                guard let idVal = item["id"] else { continue }
                let rid = String(describing: idVal)
                guard !rid.isEmpty, rid != "0" else { continue }
                let name = (item["title"] as? String ?? "QQ 我喜欢").trimmingCharacters(in: .whitespacesAndNewlines)
                let cnt = Int(String(describing: item["num0"] ?? 0)) ?? 0
                let pic = Self.httpsURL(item["laypic"] as? String ?? item["picurl"] as? String ?? "")
                out.append(MusicPlaylist(
                    id: "cloud:qq:\(rid)",
                    name: name,
                    subtitle: "QQ 音乐 · 我喜欢 · \(cnt) 首",
                    coverURL: pic,
                    source: .qq,
                    remoteId: rid,
                    trackCountHint: cnt,
                    playCountText: "红心",
                    isSubscribed: false
                ))
            }
        }
        if let mydiss = (d["mydiss"] as? [String: Any])?["list"] as? [[String: Any]] {
            for item in mydiss {
                guard let idVal = item["dissid"] else { continue }
                let rid = String(describing: idVal)
                let name = MusicLyricsParser.decodeHTMLEntities((item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                guard !rid.isEmpty, !name.isEmpty else { continue }
                let pic = Self.httpsURL(item["picurl"] as? String ?? "")
                let sub = (item["subtitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                out.append(MusicPlaylist(
                    id: "cloud:qq:\(rid)",
                    name: name,
                    subtitle: sub.isEmpty ? "QQ 音乐 · 自建歌单" : "QQ 音乐 · \(sub)",
                    coverURL: pic,
                    source: .qq,
                    remoteId: rid,
                    trackCountHint: nil,
                    isSubscribed: false
                ))
            }
        }
        return out
    }

    func fetchKugouUserPlaylists(cookie: String) async -> [MusicPlaylist] {
        let parsed = Self.parseKugouCookie(cookie)
        guard !parsed.token.isEmpty else { return [] }
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970))"
        let bodyStr = "{\"userid\":\(Int(parsed.userid) ?? 0),\"token\":\"\(parsed.token)\",\"total_ver\":979,\"type\":2,\"page\":1,\"pagesize\":50}"
        var qp: [String: String] = [
            "dfid": parsed.dfid, "mid": mid, "uuid": "-", "appid": "1005",
            "clientver": "11430", "clienttime": ts, "token": parsed.token, "userid": parsed.userid
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://gateway.kugou.com/v7/get_all_list?\(Self.kugouQueryString(qp))") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyStr.utf8)
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("cloudlist.service.kugou.com", forHTTPHeaderField: "x-router")
        req.setValue(parsed.dfid, forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let list = d["info"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            let gid = (item["global_collection_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lid = item["listid"].map { String(describing: $0) } ?? ""
            let rid = !gid.isEmpty ? gid : lid
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let cnt = item["count"] as? Int ?? 0
            let pic = Self.httpsURL((item["pic"] as? String ?? "").replacingOccurrences(of: "{size}", with: "400"))
            return MusicPlaylist(
                id: "cloud:kugou:\(rid)",
                name: name,
                subtitle: "酷狗 · 云端歌单 · \(cnt) 首",
                coverURL: pic,
                source: .kugou,
                remoteId: rid,
                trackCountHint: cnt,
                isSubscribed: (item["type"] as? Int ?? 0) == 1
            )
        }
    }

    func fetchQishuiUserPlaylists(cookie: String) async -> [MusicPlaylist] {
        guard let url = URL(string: "https://beta-luna.douyin.com/luna/me/playlists") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data("{\"count\":50}".utf8)
        req.setValue("Luna/19.1.0 Android", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let rawList = (root["playlists"] as? [[String: Any]]) ?? (root["user_playlists"] as? [[String: Any]]) ?? []
        return rawList.compactMap { pl in
            guard let idVal = pl["id"] else { return nil }
            let rid = String(describing: idVal)
            let name = (pl["title"] as? String ?? pl["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty, !name.isEmpty else { return nil }
            let pic = Self.qishuiCoverURL(from: pl["url_cover"])
            let cnt = pl["count_tracks"] as? Int ?? pl["track_count"] as? Int ?? 0
            return MusicPlaylist(
                id: "cloud:qishui:\(rid)",
                name: name,
                subtitle: "汽水音乐 · 云端歌单 · \(cnt) 首",
                coverURL: pic,
                source: .qishui,
                remoteId: rid,
                trackCountHint: cnt
            )
        }
    }

    /// Fetches full tracklist for any remote/cloud/recommended playlist via installed `type: "music"` plugins.
    func fetchRemotePlaylistTracks(source: MusicSourceKind, remoteId: String, cookie: String?, pluginId: String? = nil) async -> [MusicTrack] {
        let rid = remoteId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rid.isEmpty else { return [] }
        if let pid = pluginId, !pid.isEmpty {
            if pid.hasPrefix("mf:"), let mf = MusicFreePluginStore.pluginSync(forPluginID: pid) {
                return await MusicFreeRuntime.fetchPlaylistTracks(cfg: mf, sheetPayload: rid)
            }
            return await JSMusicProvider(pluginID: pid).playlistDetail(id: rid)
        }
        for rec in PluginStore.musicPlugins(capability: "playlistDetail") {
            let tracks = await JSMusicProvider(pluginID: rec.id).playlistDetail(id: rid)
            if !tracks.isEmpty { return tracks }
        }
        return []
    }

    func fetchNetEasePlaylistTracks(id: String, cookie: String?) async -> [MusicTrack] {
        let loggedIn = !(cookie?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        guard let url = URL(string: "https://music.163.com/api/v6/playlist/detail?id=\(Self.urlValueEnc(id))&n=100&s=0") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        if let cookie, !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pl = root["playlist"] as? [String: Any] else { return [] }

        let directTracks = (pl["tracks"] as? [[String: Any]] ?? []).compactMap { Self.parseNetEaseSongObject($0, loggedIn: loggedIn) }
        let trackIds = (pl["trackIds"] as? [[String: Any]] ?? []).compactMap { $0["id"].map { String(describing: $0) } }
        if trackIds.count <= directTracks.count || trackIds.isEmpty {
            return directTracks
        }
        let targetIds = Array(trackIds.prefix(150))
        var byId: [String: MusicTrack] = Dictionary(uniqueKeysWithValues: directTracks.map { ($0.sourceId, $0) })
        let missing = targetIds.filter { byId[$0] == nil }
        let chunkSize = 50
        for start in stride(from: 0, to: missing.count, by: chunkSize) {
            let chunk = Array(missing[start..<min(start + chunkSize, missing.count)])
            let cPayload = "[" + chunk.map { "{\"id\":\($0)}" }.joined(separator: ",") + "]"
            guard let dURL = URL(string: "https://music.163.com/api/v3/song/detail?c=\(Self.urlValueEnc(cPayload))") else { continue }
            var dReq = URLRequest(url: dURL)
            dReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            dReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            if let cookie, !cookie.isEmpty { dReq.setValue(cookie, forHTTPHeaderField: "Cookie") }
            if let (dData, dResp) = try? await session.data(for: dReq),
               (dResp as? HTTPURLResponse)?.statusCode == 200,
               let dRoot = (try? JSONSerialization.jsonObject(with: dData)) as? [String: Any],
               let songs = dRoot["songs"] as? [[String: Any]] {
                for s in songs {
                    if let parsed = Self.parseNetEaseSongObject(s, loggedIn: loggedIn) {
                        byId[parsed.sourceId] = parsed
                    }
                }
            }
        }
        let ordered = targetIds.compactMap { byId[$0] }
        return ordered.isEmpty ? directTracks : ordered
    }

    func fetchQQPlaylistTracks(dissid: String, cookie: String?) async -> [MusicTrack] {
        guard let didNum = Int64(dissid),
              let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return [] }
        let body: [String: Any] = [
            "comm": ["ct": 24, "cv": 0, "format": "json"],
            "req": [
                "module": "music.srfDissInfo.aiDissInfo",
                "method": "uniform_get_Dissinfo",
                "param": ["disstid": didNum, "song_begin": 0, "song_num": 100, "onlysonglist": 0]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let cookie, !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let reqObj = root["req"] as? [String: Any],
              let d = reqObj["data"] as? [String: Any],
              let list = d["songlist"] as? [[String: Any]] else { return [] }
        return list.compactMap { s in
            let mid = (s["mid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = MusicLyricsParser.decodeHTMLEntities((s["name"] as? String ?? s["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            guard !mid.isEmpty, !name.isEmpty else { return nil }
            let singers = (s["singer"] as? [[String: Any]] ?? [])
            let artistStr = singers.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let singerMid = singers.first?["mid"] as? String
            let al = s["album"] as? [String: Any]
            let albumName = MusicLyricsParser.decodeHTMLEntities(al?["name"] as? String ?? "")
            let albumMid = al?["mid"] as? String ?? ""
            let cover = !albumMid.isEmpty ? "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg" : ""
            let dur = Double(s["interval"] as? Int ?? 210)
            return MusicTrack(
                id: "qq:\(mid)",
                source: .qq,
                sourceId: mid,
                title: name,
                artist: artistStr.isEmpty ? "未知歌手" : artistStr,
                album: albumName,
                coverURL: cover,
                durationSec: max(30, dur),
                qualityLabel: "SQ / 换源",
                entitlement: .full,
                artistId: singerMid,
                albumId: albumMid.isEmpty ? nil : albumMid
            )
        }
    }

    func fetchKugouPlaylistTracks(globalCollectionId: String, cookie: String?) async -> [MusicTrack] {
        let parsed = Self.parseKugouCookie(cookie ?? "")
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970))"
        let bodyStr = "{\"global_collection_id\":\"\(globalCollectionId)\",\"page\":1,\"pagesize\":100,\"type\":1}"
        var qp: [String: String] = [
            "dfid": parsed.dfid, "mid": mid, "uuid": "-", "appid": "1005",
            "clientver": "11430", "clienttime": ts
        ]
        if !parsed.token.isEmpty { qp["token"] = parsed.token; qp["userid"] = parsed.userid }
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://gateway.kugou.com/v4/get_list_info?\(Self.kugouQueryString(qp))") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyStr.utf8)
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("cloudlist.service.kugou.com", forHTTPHeaderField: "x-router")
        req.setValue(parsed.dfid, forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let songs = d["songs"] as? [[String: Any]] else { return [] }
        return songs.compactMap { s in
            let hash = (s["hash"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName = (s["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hash.isEmpty, !rawName.isEmpty else { return nil }
            let parts = rawName.components(separatedBy: " - ")
            let artist = parts.count >= 2 ? parts[0].trimmingCharacters(in: .whitespaces) : ((s["singerinfo"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: " / ") ?? "未知歌手")
            let title = parts.count >= 2 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : rawName
            let cover = Self.httpsURL((s["cover"] as? String ?? "").replacingOccurrences(of: "{size}", with: "400"))
            let dur = (s["timelen"] as? Double ?? Double(s["timelen"] as? Int ?? 210_000)) / 1000.0
            return MusicTrack(
                id: "kugou:\(hash)",
                source: .kugou,
                sourceId: hash,
                title: title,
                artist: artist.isEmpty ? "未知歌手" : artist,
                album: (s["albuminfo"] as? [String: Any])?["name"] as? String ?? "",
                coverURL: cover,
                durationSec: max(30, dur),
                qualityLabel: "HQ 320k",
                entitlement: .full,
                extraHash: hash
            )
        }
    }

    // MARK: - Charts (榜单 — strictly from installed `type: "music"` plugins)

    func fetchCharts(
        for source: MusicSourceKind?,
        enabledSources: [MusicSourceKind]? = nil,
        forceRefresh: Bool = false,
        pluginID: String? = nil
    ) async -> [MusicChart] {
        let allPlugins = PluginStore.musicPlugins(capability: "charts")
        let allMF = MusicFreePluginStore.enabledPluginsSync(capability: "topLists")
        let targetPlugins = pluginID.map { pid in allPlugins.filter { $0.id == pid } } ?? allPlugins
        let targetMF = pluginID.map { pid in allMF.filter { $0.pluginID == pid } } ?? allMF
        guard !targetPlugins.isEmpty || !targetMF.isEmpty else { return [] }

        let cacheKey = "plg:" + targetPlugins.map { "\($0.id):\($0.manifest.version)" }.joined(separator: ",")
            + "|mf:" + targetMF.map { "\($0.id):\($0.version)" }.joined(separator: ",")
        if !forceRefresh, let hit = chartCache[cacheKey], Date().timeIntervalSince(hit.fetchedAt) < chartTTL {
            return hit.charts
        }

        let totalCount = targetPlugins.count + targetMF.count
        let buckets: [[MusicChart]] = await withTaskGroup(of: (Int, [MusicChart]).self) { group in
            for (idx, rec) in targetPlugins.enumerated() {
                group.addTask { (idx, await JSMusicProvider(pluginID: rec.id).charts(limit: 10)) }
            }
            for (offset, mf) in targetMF.enumerated() {
                let idx = targetPlugins.count + offset
                group.addTask { (idx, await MusicFreeRuntime.fetchCharts(cfg: mf, maxBoards: 4)) }
            }
            var ordered = Array(repeating: [MusicChart](), count: totalCount)
            for await (idx, list) in group { ordered[idx] = list }
            return ordered.filter { !$0.isEmpty }
        }
        var merged: [MusicChart] = []
        let maxDepth = buckets.map(\.count).max() ?? 0
        for i in 0..<maxDepth {
            for b in buckets where i < b.count { merged.append(b[i]) }
        }
        if !merged.isEmpty { chartCache[cacheKey] = (Date(), merged) }
        return merged
    }

    func fetchNetEaseCharts() async -> [MusicChart] {
        let specs: [(id: String, name: String, freq: String)] = [
            ("3778678", "热歌榜", "每天更新"),
            ("19723756", "飙升榜", "每天更新"),
            ("3779629", "新歌榜", "每天更新"),
            ("2884035", "原创榜", "每周四更新")
        ]
        return await withTaskGroup(of: (Int, MusicChart?).self) { group in
            for (idx, sp) in specs.enumerated() {
                group.addTask {
                    let chart = await self.fetchNetEasePlaylistChart(id: sp.id, fallbackName: sp.name, freq: sp.freq)
                    return (idx, chart)
                }
            }
            var pairs: [(Int, MusicChart)] = []
            for await (i, c) in group { if let c { pairs.append((i, c)) } }
            return pairs.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func fetchNetEasePlaylistChart(id: String, fallbackName: String, freq: String) async -> MusicChart? {
        guard let url = URL(string: "https://music.163.com/api/v6/playlist/detail?id=\(id)&n=30") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pl = root["playlist"] as? [String: Any],
              let rawTracks = pl["tracks"] as? [[String: Any]], !rawTracks.isEmpty else { return nil }

        let tracks: [MusicTrack] = rawTracks.prefix(40).compactMap { t in
            guard let tid = t["id"] else { return nil }
            let sid = String(describing: tid)
            let name = (t["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let arList = t["ar"] as? [[String: Any]] ?? []
            let artists = arList.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let arId = arList.first?["id"].map { String(describing: $0) }
            let al = t["al"] as? [String: Any]
            let album = al?["name"] as? String ?? ""
            let alId = al?["id"].map { String(describing: $0) }
            let pic = Self.httpsURL(al?["picUrl"] as? String ?? "")
            let dt = (t["dt"] as? Double ?? Double(t["dt"] as? Int ?? 210_000)) / 1000.0
            let fee = t["fee"] as? Int ?? 0
            let entitlement: MusicEntitlement = (fee == 1 || fee == 4) ? .preview : .full
            return MusicTrack(
                id: "netease:\(sid)",
                source: .netease,
                sourceId: sid,
                title: name,
                artist: artists.isEmpty ? "未知歌手" : artists,
                album: album,
                coverURL: pic,
                durationSec: max(30, dt),
                qualityLabel: entitlement == .full ? "HQ 320k" : "320k / 自动换源",
                entitlement: entitlement,
                streamURL: nil,
                streamHeaders: nil,
                pluginId: nil,
                extraHash: nil,
                artistId: arId,
                albumId: alId
            )
        }
        guard !tracks.isEmpty else { return nil }
        let covers = tracks.prefix(3).map(\.coverURL).filter { !$0.isEmpty }
        let chartName = (pl["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        return MusicChart(
            id: "netease:\(id)",
            source: .netease,
            name: chartName,
            updateFrequency: freq,
            updatedLabel: freq == "每天更新" ? "每日实时更新" : "今日更新 · \(freq)",
            coverURLs: covers,
            previewTracks: Array(tracks.prefix(3)),
            tracks: tracks
        )
    }

    func fetchQQCharts() async -> [MusicChart] {
        let specs: [(topId: Int, name: String, freq: String)] = [
            (26, "QQ 热歌榜", "每天更新"),
            (62, "QQ 飙升榜", "每天更新"),
            (4, "QQ 流行指数榜", "每天更新"),
            (27, "QQ 新歌榜", "每天更新")
        ]
        return await withTaskGroup(of: (Int, MusicChart?).self) { group in
            for (idx, sp) in specs.enumerated() {
                group.addTask {
                    let chart = await self.fetchQQTopDetail(topId: sp.topId, fallbackName: sp.name, freq: sp.freq)
                    return (idx, chart)
                }
            }
            var pairs: [(Int, MusicChart)] = []
            for await (i, c) in group { if let c { pairs.append((i, c)) } }
            return pairs.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func fetchQQTopDetail(topId: Int, fallbackName: String, freq: String) async -> MusicChart? {
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return nil }
        let payload: [String: Any] = [
            "req_1": [
                "module": "musicToplist.ToplistInfoServer",
                "method": "GetDetail",
                "param": ["topid": topId, "offset": 0, "num": 30, "period": ""]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let r1 = root["req_1"] as? [String: Any],
              let d = r1["data"] as? [String: Any],
              let list = d["songInfoList"] as? [[String: Any]], !list.isEmpty else { return nil }

        let meta = d["data"] as? [String: Any]
        let title = (meta?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        let updateTime = (meta?["updateTime"] as? String) ?? "今日"

        let tracks: [MusicTrack] = list.compactMap { s in
            let mid = s["mid"] as? String ?? ""
            let name = (s["name"] as? String ?? s["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mid.isEmpty, !name.isEmpty else { return nil }
            let singerList = s["singer"] as? [[String: Any]] ?? []
            let singers = singerList.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let singerMid = singerList.first?["mid"] as? String
            let al = s["album"] as? [String: Any]
            let alMid = al?["mid"] as? String ?? ""
            let alName = al?["name"] as? String ?? ""
            let pic = alMid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(alMid).jpg"
            let dur = Double(s["interval"] as? Int ?? 210)
            let pay = (s["pay"] as? [String: Any])?["pay_play"] as? Int ?? 0
            let ent: MusicEntitlement = pay == 1 ? .preview : .full
            return MusicTrack(
                id: "qq:\(mid)",
                source: .qq,
                sourceId: mid,
                title: name,
                artist: singers.isEmpty ? "未知歌手" : singers,
                album: alName,
                coverURL: pic,
                durationSec: max(30, dur),
                qualityLabel: ent == .full ? "SQ 无损" : "自动换源",
                entitlement: ent,
                streamURL: nil,
                streamHeaders: nil,
                pluginId: nil,
                extraHash: nil,
                artistId: singerMid,
                albumId: alMid.isEmpty ? nil : alMid
            )
        }
        guard !tracks.isEmpty else { return nil }
        return MusicChart(
            id: "qq:\(topId)",
            source: .qq,
            name: title.hasPrefix("QQ") ? title : "QQ \(title)",
            updateFrequency: freq,
            updatedLabel: "更新于 \(updateTime) · \(freq)",
            coverURLs: tracks.prefix(3).map(\.coverURL).filter { !$0.isEmpty },
            previewTracks: Array(tracks.prefix(3)),
            tracks: tracks
        )
    }

    func fetchKugouCharts() async -> [MusicChart] {
        let specs: [(rankId: Int, name: String, freq: String)] = [
            (8888, "酷狗 TOP500", "每天更新"),
            (6666, "酷狗飙升榜", "每天更新"),
            (31308, "华语新歌榜", "每天更新")
        ]
        return await withTaskGroup(of: (Int, MusicChart?).self) { group in
            for (idx, sp) in specs.enumerated() {
                group.addTask {
                    let chart = await self.fetchKugouRankSongs(rankId: sp.rankId, name: sp.name, freq: sp.freq)
                    return (idx, chart)
                }
            }
            var pairs: [(Int, MusicChart)] = []
            for await (i, c) in group { if let c { pairs.append((i, c)) } }
            return pairs.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func fetchKugouRankSongs(rankId: Int, name: String, freq: String) async -> MusicChart? {
        guard let url = URL(string: "http://mobilecdnbj.kugou.com/api/v3/rank/song?rankid=\(rankId)&page=1&pagesize=30&plat=0&version=9108") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let info = d["info"] as? [[String: Any]], !info.isEmpty else { return nil }

        let tracks: [MusicTrack] = info.compactMap { item in
            let hash = item["hash"] as? String ?? ""
            let filename = item["filename"] as? String ?? ""
            let parts = filename.components(separatedBy: " - ")
            let artist = parts.count >= 2 ? parts[0].trimmingCharacters(in: .whitespaces) : "未知歌手"
            let title = parts.count >= 2 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : filename
            guard !hash.isEmpty, !title.isEmpty else { return nil }
            let rawCover = (item["album_sizable_cover"] as? String ?? item["union_cover"] as? String ?? "")
                .replacingOccurrences(of: "{size}", with: "400")
            let dur = Double(item["duration"] as? Int ?? 210)
            let album = item["remark"] as? String ?? ""
            return MusicTrack(
                id: "kugou:\(hash)",
                source: .kugou,
                sourceId: hash,
                title: title,
                artist: artist,
                album: album,
                coverURL: Self.httpsURL(rawCover),
                durationSec: max(30, dur),
                qualityLabel: "HQ / 换源",
                entitlement: .full,
                streamURL: nil,
                streamHeaders: nil,
                pluginId: nil,
                extraHash: hash
            )
        }
        guard !tracks.isEmpty else { return nil }
        return MusicChart(
            id: "kugou:\(rankId)",
            source: .kugou,
            name: name,
            updateFrequency: freq,
            updatedLabel: freq == "每天更新" ? "每日实时更新" : "今日更新 · \(freq)",
            coverURLs: tracks.prefix(3).map(\.coverURL).filter { !$0.isEmpty },
            previewTracks: Array(tracks.prefix(3)),
            tracks: tracks
        )
    }


    // MARK: - Helpers

    static func bestMatch(in candidates: [MusicTrack], target: MusicTrack) -> MusicTrack? {
        let tTitle = normalize(target.title)
        let tArtist = normalize(target.artist.components(separatedBy: "/").first ?? target.artist)
        var best: (score: Int, track: MusicTrack)?
        for c in candidates {
            let ct = normalize(c.title)
            let ca = normalize(c.artist)
            var score = 0
            if ct == tTitle { score += 50 }
            else if ct.contains(tTitle) || tTitle.contains(ct) { score += 25 }
            if !tArtist.isEmpty && (ca.contains(tArtist) || tArtist.contains(ca)) { score += 35 }
            if abs(c.durationSec - target.durationSec) <= 3.0 { score += 15 }
            if score >= 50 && score > (best?.score ?? -1) {
                best = (score, c)
            }
        }
        return best?.track
    }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: #"\(.*?\)|（.*?）|\[.*?\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
    }

    static func httpsURL(_ s: String) -> String {
        s.hasPrefix("http://") ? "https://" + s.dropFirst(7) : s
    }

    static func urlEnc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    }

    static func urlValueEnc(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

import Foundation

extension HongguoClient {
    // MARK: related seasons / 系列剧 landing (list.go expandSeriesLanding)

    struct SeriesLandRef {
        var stickIds: String = ""
        var from: String = "same_ip_same_series_land_page"
        var query: String = ""
        var bookId: String = ""
    }

    /// Merge detail-response related books with plan/v scene=10 stick_ids landing.
    func loadRelatedSeries(seriesId sid: String, title: String, cover: String, episodeCount: Int, videoData vd: [String: Any], excludeId: String, landed: [HGSeries]?) async -> [HGSeries] {
        var out = Self.parseRelatedFromDetail(vd)
        if let landed {
            out = Self.mergeSeries(out, landed)
        }
        var seen = Set<String>()
        var merged: [HGSeries] = []
        for s in out where !s.seriesId.isEmpty {
            if seen.contains(s.seriesId) { continue }
            seen.insert(s.seriesId)
            merged.append(s)
        }
        // Ensure current season is on the shelf when siblings exist.
        if !seen.contains(excludeId) {
            merged.insert(HGSeries(seriesId: excludeId, title: title, cover: cover, episodeCount: episodeCount), at: 0)
            seen.insert(excludeId)
        } else if let i = merged.firstIndex(where: { $0.seriesId == excludeId }) {
            if merged[i].title.isEmpty { merged[i].title = title }
            if merged[i].cover.isEmpty { merged[i].cover = cover }
            if merged[i].episodeCount == 0 { merged[i].episodeCount = episodeCount }
        }
        if merged.count <= 1 { return [] } // alone — hide shelf
        // Season order 第1季 → 第N季 (hongguo-open-player). Fall back to current-first when nothing is numbered.
        if merged.contains(where: { SeasonParser.parse($0.title).explicit }) { return SeasonParser.sorted(merged) }
        if let i = merged.firstIndex(where: { $0.seriesId == excludeId }), i > 0 {
            let cur = merged.remove(at: i)
            merged.insert(cur, at: 0)
        }
        return merged
    }

    /// plan/v?scene=10&stick_ids=… — same-IP / same-screenplay franchise seasons.
    func seriesLanding(stickIds: String, from: String = "same_ip_same_series_land_page", query: String = "", bookId: String = "", maxPages: Int = 8) async throws -> [HGSeries] {
        let ids = stickIds.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { Self.looksSID(String($0)) }
        guard !ids.isEmpty else { return [] }
        let d = try await ensureDevice()
        var out: [HGSeries] = []
        var seen = Set<String>()
        var offset = 0
        var sessionId = ""
        let fromVal = from.isEmpty ? "same_ip_same_series_land_page" : from
        for _ in 0..<maxPages {
            var q = "scene=10&from=" + GoURL.queryEscape(fromVal) +
                "&stick_ids=" + GoURL.queryEscape(ids.joined(separator: ",")) +
                "&offset=\(offset)"
            if !query.isEmpty { q += "&query=" + GoURL.queryEscape(query) }
            if Self.looksSID(bookId) { q += "&book_id=" + GoURL.queryEscape(bookId) }
            if !sessionId.isEmpty { q += "&session_id=" + GoURL.queryEscape(sessionId) }
            q += "&" + Self.listQuery(d, Self.nowMs())
            let j = try await list(Self.urlPlan + q, signed: true)
            guard J.str(j["code"]) == "0" else {
                if out.isEmpty { throw ProviderError.upstream("series landing code=\(J.str(j["code"]))") }
                break
            }
            let page = Self.parseSeriesLandingJSON(j)
            if !page.sessionId.isEmpty { sessionId = page.sessionId }
            for s in page.items {
                if s.seriesId.isEmpty { continue }
                if seen.contains(s.seriesId) { continue }
                seen.insert(s.seriesId)
                out.append(s)
            }
            if page.items.isEmpty || !page.hasMore || page.nextOffset <= offset { break }
            offset = page.nextOffset
        }
        return out
    }

    struct LandingPage {
        var items: [HGSeries] = []
        var hasMore = false
        var nextOffset = 0
        var sessionId = ""
    }

    static func parseSeriesLandingJSON(_ j: [String: Any]) -> LandingPage {
        var out = LandingPage()
        var data = j
        if let inner = j["data"] as? [String: Any] { data = inner }
        // Some responses wrap as data: [ { cell_data, has_more, ... } ]
        if let list = data["data"] as? [Any], let first = list.first as? [String: Any] { data = first }
        out.hasMore = J.bool(data["has_more"])
        out.nextOffset = J.int(data["next_offset"])
        out.sessionId = J.str(data["session_id"])
        var items: [HGSeries] = []
        for c in J.arr(data["cell_data"]) {
            items.append(contentsOf: parseCellVideoData(J.dict(c)))
        }
        if items.isEmpty { items = parseCellVideoData(data) }
        out.items = items
        return out
    }

    static func parseCellVideoData(_ cell: [String: Any]) -> [HGSeries] {
        var vds = J.arr(cell["video_data"])
        if vds.isEmpty, let one = cell["video_data"] as? [String: Any] { vds = [one] }
        let fallback = firstID(cell, "book_id", "search_result_id", "series_id")
        var out: [HGSeries] = []
        for v in vds {
            var s = parseVideoData(J.dict(v))
            if s.seriesId.isEmpty { s.seriesId = fallback }
            if s.seriesId.isEmpty && s.title.isEmpty { continue }
            out.append(s)
        }
        return out
    }

    static func seriesLandFromCell(_ cell: [String: Any]) -> SeriesLandRef {
        let ld = parseLynxPayload(cell["lynx_data"])
        var cellURL = J.str(cell["cell_url"])
        if cellURL.isEmpty { cellURL = J.str(ld["cell_url"]) }
        let vals = parseLynxQuery(cellURL)
        var land = SeriesLandRef(
            stickIds: firstNonEmpty(vals["stick_ids"] ?? "", joinStickIds(stickIdsFromURL(cellURL))),
            from: firstNonEmpty(vals["from"] ?? "", "same_ip_same_series_land_page"),
            query: vals["query"] ?? "",
            bookId: firstNonEmpty(vals["book_id"] ?? "", J.str(cell["book_id"]))
        )
        if !looksSID(land.bookId) { land.bookId = "" }
        if land.stickIds.isEmpty {
            land.stickIds = joinStickIds(stickIdsFromURL(J.str(ld["cell_url"])))
        }
        // Inline lynx_data.cell_data may already list sibling seasons — keep as stick_ids if missing.
        if land.stickIds.isEmpty, !ld.isEmpty {
            var ids: [String] = []
            for c in J.arr(ld["cell_data"]) {
                for s in parseCellVideoData(J.dict(c)) where looksSID(s.seriesId) { ids.append(s.seriesId) }
            }
            land.stickIds = joinStickIds(ids)
        }
        return land
    }

    static func parseLynxPayload(_ v: Any?) -> [String: Any] {
        if let m = v as? [String: Any] { return m }
        if let s = v as? String, let d = s.data(using: .utf8),
           let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return m }
        return [:]
    }

    static func parseLynxQuery(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        guard !raw.isEmpty else { return out }
        func collect(_ q: [String: String]) {
            for k in ["stick_ids", "from", "query", "book_id", "card_type"] {
                if let v = q[k], !v.isEmpty, out[k] == nil { out[k] = v }
            }
        }
        var walk = raw
        for _ in 0..<4 {
            if let d = walk.removingPercentEncoding, d != walk { walk = d; continue }
            break
        }
        collect(parseRawQuery(walk))
        if let u = URL(string: walk), let comps = URLComponents(url: u, resolvingAgainstBaseURL: false) {
            var qmap: [String: String] = [:]
            for item in comps.queryItems ?? [] { if let v = item.value { qmap[item.name] = v } }
            collect(qmap)
            if let inner = qmap["url"], !inner.isEmpty {
                for (k, v) in parseLynxQuery(inner) where out[k] == nil { out[k] = v }
            }
        }
        return out
    }

    static func parseRawQuery(_ raw: String) -> [String: String] {
        var s = raw
        if let i = s.firstIndex(of: "?") { s = String(s[s.index(after: i)...]) }
        var out: [String: String] = [:]
        for part in s.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2 else { continue }
            let k = String(kv[0])
            let v = String(kv[1]).removingPercentEncoding ?? String(kv[1])
            out[k] = v
        }
        return out
    }

    static func stickIdsFromURL(_ raw: String) -> [String] {
        guard raw.contains("stick_ids=") else { return [] }
        if let u = URL(string: raw), let comps = URLComponents(url: u, resolvingAgainstBaseURL: false) {
            if let v = comps.queryItems?.first(where: { $0.name == "stick_ids" })?.value {
                let ids = splitStickIds(v)
                if !ids.isEmpty { return ids }
            }
            if let inner = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                return stickIdsFromURL(inner.removingPercentEncoding ?? inner)
            }
        }
        return stickIdsFromQuery(raw)
    }

    static func stickIdsFromQuery(_ raw: String) -> [String] {
        guard let r = raw.range(of: "stick_ids=") else { return [] }
        var rest = String(raw[r.upperBound...])
        if let amp = rest.firstIndex(of: "&") { rest = String(rest[..<amp]) }
        rest = rest.removingPercentEncoding ?? rest
        return splitStickIds(rest)
    }

    static func splitStickIds(_ s: String) -> [String] {
        s.split(separator: ",").compactMap { p -> String? in
            let id = String(p).trimmingCharacters(in: .whitespaces)
            return looksSID(id) ? id : nil
        }
    }

    static func joinStickIds(_ ids: [String]) -> String { ids.filter(looksSID).joined(separator: ",") }

    /// Walk detail video_data for related-book arrays (disable_video_relate_book:false).
    static func parseRelatedFromDetail(_ vd: [String: Any]) -> [HGSeries] {
        guard !vd.isEmpty else { return [] }
        var out: [HGSeries] = []
        var seen = Set<String>()
        func take(_ arr: [Any]) {
            for e in arr {
                let m = J.dict(e)
                // Nested video_data / book / series shapes.
                if let nested = m["video_data"] {
                    if let a = nested as? [Any] {
                        for v in a {
                            var s = parseVideoData(J.dict(v))
                            if s.seriesId.isEmpty { s.seriesId = firstID(J.dict(v), "series_id", "book_id", "album_id_str") }
                            if looksSID(s.seriesId), !seen.contains(s.seriesId) { seen.insert(s.seriesId); out.append(s) }
                        }
                    } else if let one = nested as? [String: Any] {
                        var s = parseVideoData(one)
                        if looksSID(s.seriesId), !seen.contains(s.seriesId) { seen.insert(s.seriesId); out.append(s) }
                    }
                } else {
                    var s = parseVideoData(m)
                    if s.seriesId.isEmpty {
                        s.seriesId = firstID(m, "series_id", "book_id", "album_id_str", "relate_book_id", "related_book_id")
                        if s.title.isEmpty { s.title = J.firstNonEmpty(J.str(m["book_name"]), J.str(m["series_title"]), J.str(m["title"]), J.str(m["name"])) }
                        if s.cover.isEmpty { s.cover = J.firstNonEmpty(J.str(m["cover"]), J.str(m["thumb_url"]), J.str(m["series_cover"])) }
                        if s.episodeCount == 0 { s.episodeCount = J.int(m["episode_cnt"]); if s.episodeCount == 0 { s.episodeCount = J.int(m["serial_count"]) } }
                    }
                    if looksSID(s.seriesId), !seen.contains(s.seriesId) { seen.insert(s.seriesId); out.append(s) }
                }
            }
        }
        let keys = [
            "video_relate_book", "video_relate_book_list", "relate_book_list", "related_book_list",
            "relate_video_list", "related_video_list", "same_series_list", "same_ip_list",
            "relate_books", "related_books", "book_relate_list", "recommend_book_list"
        ]
        for k in keys {
            let v = vd[k]
            if let a = v as? [Any] { take(a) }
            else if let m = v as? [String: Any] {
                if let a = m["book_list"] as? [Any] { take(a) }
                else if let a = m["video_data"] as? [Any] { take(a) }
                else if let a = m["list"] as? [Any] { take(a) }
                else { take([m]) }
            }
        }
        // Also scan shallow nested dicts for arrays of series-like objects.
        for (k, v) in vd where k.lowercased().contains("relate") || k.lowercased().contains("same_ip") || k.lowercased().contains("same_series") {
            if let a = v as? [Any] { take(a) }
        }
        return out
    }

    static func mergeSeries(_ a: [HGSeries], _ b: [HGSeries]) -> [HGSeries] {
        var seen = Set<String>()
        var out: [HGSeries] = []
        for s in a + b where looksSID(s.seriesId) {
            if seen.contains(s.seriesId) { continue }
            seen.insert(s.seriesId)
            out.append(s)
        }
        return out
    }

    static func firstNonEmpty(_ vals: String...) -> String {
        for v in vals where !v.isEmpty { return v }
        return ""
    }

    // MARK: parsing helpers (list.go parseVideoData etc.)

    static func looksSID(_ s: String) -> Bool { (15...25).contains(s.count) && s.allSatisfy(\.isNumber) }
    static func firstID(_ m: [String: Any], _ keys: String...) -> String {
        for k in keys { let s = J.str(m[k]).trimmingCharacters(in: .whitespaces); if looksSID(s) { return s } }
        return ""
    }

    static func isNew(_ m: [String: Any]) -> Bool {
        for k in ["video_tag_info", "tag_info"] where J.str(J.dict(m[k])["text"]).contains("新剧") { return true }
        for k in ["cover_tag_info_list", "rec_tags", "secondary_infos"] {
            for e in J.arr(m[k]) { let em = J.dict(e); if J.str(em["content"]).contains("新剧") || J.str(em["text"]).contains("新剧") { return true } }
        }
        return J.str(m["rec_text"]).contains("新剧")
    }

    static func orientation(_ m: [String: Any]) -> String? {
        if let v = m["vertical"] ?? m["video_vertical"], !(v is NSNull) { return J.bool(v) ? "portrait" : "landscape" }
        return nil
    }

    static func parseVideoData(_ vd: [String: Any]) -> HGSeries {
        let det = J.dict(vd["video_detail"])
        var s = HGSeries(seriesId: "", title: J.firstNonEmpty(J.str(vd["raw_book_name"]), J.str(det["series_title"]), J.str(vd["title"])),
                         cover: J.str(vd["cover"]))
        s.subtitle = J.str(vd["sub_title"]).isEmpty ? nil : J.str(vd["sub_title"])
        s.author = J.str(vd["copyright"]).isEmpty ? nil : J.str(vd["copyright"])
        s.episodeCount = J.int(vd["episode_cnt"])
        s.duration = J.int(vd["duration"])
        s.playCount = Int(J.firstPositive(vd["series_play_cnt"], vd["play_cnt"], vd["read_count"], det["series_play_cnt"], det["play_cnt"]))
        s.followCount = Int(J.firstPositive(vd["followed_cnt"], vd["follow_cnt"], vd["collect_cnt"], det["followed_cnt"]))
        s.onlineTime = Int(J.unix(vd["create_time"]))
        if s.onlineTime == 0 { s.onlineTime = Int(J.unix(vd["first_online_time"])) }
        if s.episodeCount == 0 { s.episodeCount = J.int(det["episode_cnt"]) }
        s.orientation = orientation(vd)
        s.isNew = isNew(vd) || isNew(det)
        if let schema = vd["category_schema"] as? String, let d = schema.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            s.tags = arr.map { J.firstNonEmpty(J.str($0["name"]), J.str($0["category_name"])) }.filter { !$0.isEmpty }
        }
        let al = J.dict(vd["album_info"])
        if !al.isEmpty {
            if s.title.isEmpty { s.title = J.str(al["title"]) }
            let n = J.int(al["episode_cnt"]); if n > 0 { s.episodeCount = n }
            if s.cover.isEmpty { s.cover = J.str(al["cover"]) }
            s.seriesId = firstID(al, "album_id_str", "album_id")
        }
        if s.seriesId.isEmpty { s.seriesId = firstID(vd, "series_id", "seriesId", "series_id_str", "recommend_group_id") }
        return s
    }

    static func celebrities(_ vd: [String: Any]) -> [String] {
        for k in ["celebrities", "celebrity_list", "actors"] {
            let names = J.arr(vd[k]).compactMap { e -> String? in
                if let s = e as? String { return s }
                let m = J.dict(e)
                let n = J.firstNonEmpty(J.str(m["name"]), J.str(m["user_name"]), J.str(m["celebrity_name"]), J.str(m["role_name"]))
                return n.isEmpty ? nil : n
            }
            if !names.isEmpty { return Array(NSOrderedSet(array: names)) as? [String] ?? names }
        }
        return []
    }

    static func names(_ vals: Any?...) -> [String] {
        var out: [String] = []
        for v in vals {
            if let a = v as? [Any] {
                for e in a {
                    let n = (e as? String) ?? J.firstNonEmpty(J.str(J.dict(e)["name"]), J.str(J.dict(e)["role_name"]))
                    if !n.isEmpty, !out.contains(n) { out.append(n) }
                }
            } else if let s = v as? String, !s.isEmpty {
                let cleaned = s.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                for p in cleaned.split(whereSeparator: { ",/、|".contains($0) }) {
                    let n = p.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    if !n.isEmpty, !out.contains(n) { out.append(n) }
                }
            }
        }
        return out
    }
}


// MARK: - Official web page (cast / tags / social), celebrities, season discovery
// Ported from hongguo-open-player (hongguo.js parseEpisodeListHtml, hongguo-actor.js, app.js fetchRelatedSeasons).

struct HGWebDetail: Hashable {
    var title = ""
    var cover = ""
    var intro = ""
    var tags: [String] = []
    var cast: [HGCelebrity] = []
    var favoriteCount = 0
    var episodeLabel = ""
    var seriesGroupId = ""
    var rating: Double = 0
    var ratingCount = ""
    var hotText = ""
    var totalEps = 0
    var onlineTime = 0
    var episodes: [HGEpisode] = []
}

extension HongguoClient {
    static let webOrigin = "https://hongguoduanju.com"
    static let webUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"

    /// `https://hongguoduanju.com/player/{sid}` embeds `_ROUTER_DATA` with celebrities (ids + avatars + roles), tags, intro, and `vid_list`.
    func webDetail(seriesId sid: String) async throws -> HGWebDetail {
        guard Self.looksSID(sid) else { throw ProviderError.invalid("seriesId") }
        var req = URLRequest(url: URL(string: Self.webOrigin + "/player/" + sid)!)
        req.timeoutInterval = 10
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(Self.webOrigin + "/", forHTTPHeaderField: "Referer")
        var html = ""
        var lastErr: Error = ProviderError.upstream("官网请求失败")
        for attempt in 0...1 {
            if attempt > 0 { try await Task.sleep(nanoseconds: 300_000_000) }
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else { throw ProviderError.upstream("官网 HTTP \(code)") }
                html = String(decoding: data, as: UTF8.self)
                if !html.isEmpty { break }
            } catch { lastErr = error }
        }
        guard !html.isEmpty else { throw lastErr }
        guard let router = Self.routerData(html) else { throw ProviderError.upstream("官网页面缺少 _ROUTER_DATA") }
        let ld = J.dict(router["loaderData"])
        let page = J.dict(ld["player_(series_id)/page"] ?? ld["player_(series_id)/(vid)/page"] ?? ld["detail_page"])
        let sd = J.dict(page["seriesDetail"])
        guard J.str(sd["series_id"]) == sid else { throw ProviderError.upstream("官网返回的剧集不一致") }
        var w = HGWebDetail()
        w.title = J.str(sd["series_name"])
        w.cover = J.str(sd["series_cover"])
        w.intro = J.str(sd["series_intro"]).trimmingCharacters(in: .whitespacesAndNewlines)
        w.tags = J.arr(sd["tags"]).map { J.str($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        w.episodeLabel = J.str(sd["episode_right_text"]).trimmingCharacters(in: .whitespaces)
        w.seriesGroupId = J.str(J.dict(sd["season_info"])["series_group_id"])
        w.onlineTime = Int(J.unix(sd["first_visible_time"]))
        var vids: [HGEpisode] = []
        for (idx, raw) in J.arr(sd["vid_list"]).enumerated() {
            let vid = J.str(raw).trimmingCharacters(in: .whitespaces)
            if Self.looksSID(vid) { vids.append(HGEpisode(ep: idx + 1, vid: vid, duration: 0, title: "第\(idx + 1)集")) }
        }
        w.episodes = vids
        w.totalEps = max(J.int(sd["episode_cnt"]), J.int(J.dict(sd["series_episode_info"])["episode_total_cnt"]), vids.count)
        var seen = Set<String>()
        for e in J.arr(sd["celebrities"]) {
            let m = J.dict(e)
            if J.bool(m["is_label"]) { continue }
            let name = J.firstNonEmpty(J.str(m["nickname"]), J.str(m["name"]))
            let id = J.firstNonEmpty(J.str(m["celebrity_id"]), J.str(m["actor_id"]))
            if name.isEmpty || seen.contains(id + name) { continue }
            seen.insert(id + name)
            w.cast.append(HGCelebrity(id: id, name: name, avatar: J.str(m["avatar"]),
                                      role: J.firstNonEmpty(J.str(m["sub_title"]), J.str(m["role"]))))
        }
        let social = J.dict(page["seriesSocialInfo"])
        w.favoriteCount = J.int(social["series_favorite_count"])
        w.rating = J.double(social["rating"])
        w.ratingCount = J.str(social["rating_count"])
        w.hotText = J.str(J.dict(social["hot_score_data"])["text"])
        return w
    }

    /// Brace-matching extractor for `window._ROUTER_DATA = {...}` (catalog.js readRouterData).
    static func routerData(_ html: String) -> [String: Any]? {
        guard let r = html.range(of: #"(?:window\.)?_ROUTER_DATA\s*=\s*\{"#, options: .regularExpression) else { return nil }
        let bytes = Array(html.utf8)
        let start = html.utf8.distance(from: html.utf8.startIndex, to: r.upperBound.samePosition(in: html.utf8)!) - 1
        var depth = 0, quoted = false, escaped = false
        var i = start
        while i < bytes.count {
            let c = bytes[i]
            if quoted {
                if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { quoted = false }
            } else if c == 0x22 { quoted = true }
            else if c == 0x7B { depth += 1 }
            else if c == 0x7D {
                depth -= 1
                if depth == 0 {
                    let slice = Data(bytes[start...i])
                    return (try? JSONSerialization.jsonObject(with: slice)) as? [String: Any]
                }
            }
            i += 1
        }
        return nil
    }

    /// Merge web-page metadata into an app-side detail (cast with ids, tags, favorites).
    static func enrich(_ d: HGSeriesDetail, with w: HGWebDetail?) -> HGSeriesDetail {
        guard let w else { return d }
        let nextTitle = d.title.isEmpty ? w.title : d.title
        let nextCover = d.cover.isEmpty ? w.cover : d.cover
        let nextDesc = d.desc.isEmpty ? w.intro : d.desc
        let nextActors = !w.cast.isEmpty ? w.cast.map(\.name) : d.actors
        let nextEps = (d.episodes.isEmpty && !w.episodes.isEmpty) ? w.episodes : d.episodes
        let nextTotal = max(d.totalEps, w.totalEps, nextEps.count)
        let nextOnline = d.onlineTime == 0 ? w.onlineTime : d.onlineTime
        var out = HGSeriesDetail(
            source: d.source, seriesId: d.seriesId, title: nextTitle, cover: nextCover,
            desc: nextDesc, author: d.author, actors: nextActors, onlineTime: nextOnline,
            totalEps: nextTotal, episodes: nextEps, relatedSeries: d.relatedSeries,
            cast: !w.cast.isEmpty ? w.cast : d.cast,
            tags: !w.tags.isEmpty ? w.tags : d.tags,
            favoriteCount: w.favoriteCount > 0 ? w.favoriteCount : d.favoriteCount,
            episodeLabel: w.episodeLabel.isEmpty ? d.episodeLabel : w.episodeLabel
        )
        out.rating = w.rating > 0 ? w.rating : d.rating
        out.ratingCount = w.ratingCount.isEmpty ? d.ratingCount : w.ratingCount
        out.hotText = w.hotText.isEmpty ? d.hotText : w.hotText
        return out
    }

    // MARK: celebrities (hongguo-actor.js; plain GET with list query works unsigned)

    func celebrity(id: String) async throws -> HGActorProfile {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw ProviderError.invalid("演员 ID") }
        let d = try await ensureDevice()
        let u = "https://api5-normal-sinfonlineb.fqnovel.com/reading/user/celebrity/homepage/v1/?encrypted_celebrity_id=" + id +
            "&" + Self.listQuery(d, Self.nowMs())
        let data = try ok(try await list(u), "celebrity")
        let info = J.dict(data["celebrity_info"])
        guard !info.isEmpty else { throw ProviderError.upstream("未查询到该演员信息") }
        let actor = HGCelebrity(id: id, name: J.str(info["nickname"]), avatar: J.str(info["avatar"]), intro: J.str(info["intro"]))
        let related = J.arr(info["related_celebrities"]).compactMap { e -> HGCelebrity? in
            let m = J.dict(e)
            let cid = J.str(m["celebrity_id"]), name = J.str(m["nickname"])
            return cid.isEmpty || name.isEmpty ? nil : HGCelebrity(id: cid, name: name, avatar: J.str(m["avatar"]), intro: J.str(m["intro"]))
        }
        return HGActorProfile(actor: actor, related: related)
    }

    func celebrityWorks(id: String, count: Int = 200) async throws -> HGActorWorks {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw ProviderError.invalid("演员 ID") }
        let d = try await ensureDevice()
        let u = "https://api5-normal-sinfonlineb.fqnovel.com/reading/user/celebrity/works/v1/?encrypted_celebrity_ids=" + id +
            "&offset=0&count=\(max(1, min(300, count)))&req_scene=0&" + Self.listQuery(d, Self.nowMs())
        let data = try ok(try await list(u), "celebrity works")
        let w = J.dict(J.dict(data["works"])[id])
        var seen = Set<String>()
        var items: [HGSeries] = []
        for v in J.arr(w["video_list"]) {
            let m = J.dict(v)
            var s = Self.parseVideoData(m)
            if s.episodeCount == 0, let r = J.str(m["sub_title"]).range(of: #"\d+(?=\s*集)"#, options: .regularExpression) {
                s.episodeCount = Int(J.str(m["sub_title"])[r]) ?? 0
            }
            guard Self.looksSID(s.seriesId), !s.title.isEmpty, !seen.contains(s.seriesId) else { continue }
            seen.insert(s.seriesId)
            items.append(s)
        }
        return HGActorWorks(items: items, total: max(J.int(w["total_count"]), items.count))
    }

    // MARK: season discovery by title (app.js parseSeasonInfo / fetchRelatedSeasons)

    /// Search the base title and keep same-franchise results, sorted 第1季 → 第N季.
    func discoverSeasons(title: String, current: HGSeries) async -> [HGSeries] {
        let info = SeasonParser.parse(title)
        guard info.base.count >= 2 else { return [] }
        var list: [HGSeries] = []
        if let p = try? await search(info.base) {
            list = p.items
            if p.hasMore, p.items.count >= 5, let p2 = try? await search(info.base, cursor: p.nextCursor) { list += p2.items }
        }
        let norm = SeasonParser.normalize(info.base)
        var seen: Set<String> = [current.seriesId]
        var out: [HGSeries] = [current]
        for s in list where Self.looksSID(s.seriesId) && !seen.contains(s.seriesId) {
            let b = SeasonParser.normalize(SeasonParser.parse(s.title).base)
            if b == norm || (norm.count >= 4 && b.contains(norm)) {
                seen.insert(s.seriesId)
                out.append(s)
            }
        }
        return out.count > 1 ? SeasonParser.sorted(out) : []
    }
}

/// 「第N季/部/期/辑」「Season N」「(N)」 parsing shared by detail + player season pickers.
enum SeasonParser {
    struct Info: Hashable { var base: String; var number: Int; var explicit: Bool }

    static let digits: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    static let patterns = [
        // Exact-tail explicit forms (highest priority)
        #"[（(【\s:：·—-]*第\s*([0-9零一二两三四五六七八九十]+)\s*(?:季|部|期|辑)[）)】\s]*$"#,
        // Explicit "第N季" followed by subtitle/edition suffix (e.g. "第三季完结篇", "第三季·大结局", "第三季之魔尊归来")
        #"[（(【\s:：·—-]*第\s*([0-9零一二两三四五六七八九十]+)\s*季(?!度).*$"#,
        // Explicit "第N部/期/辑" followed by delimiter or common edition/part suffix
        #"[（(【\s:：·—-]*第\s*([0-9零一二两三四五六七八九十]+)\s*(?:部|期|辑)(?:[（(【）)】\s:：·—-]|完结|结局|大结局|终|上|中|下|篇|版|番外|特别|前|后|续|之|$).*$"#,
        // Bare ASCII "N季/部/期/辑" (e.g. "3季完结篇", "2部") or delimited CJK "三季完结篇" (avoids matching "四季")
        #"[（(【\s:：·—-]*([0-9]+)\s*(?:季(?!度)|部|期|辑)(?:[（(【）)】\s:：·—-]|完结|结局|大结局|终|上|中|下|篇|版|番外|特别|前|后|续|之|$).*$"#,
        #"[（(【\s:：·—-]+([零一二两三四五六七八九十]+)\s*(?:季(?!度)|部|期|辑)(?:[（(【）)】\s:：·—-]|完结|结局|大结局|终|上|中|下|篇|版|番外|特别|前|后|续|之|$).*$"#,
        // "Season N" / "S N" (with optional trailing suffix)
        #"[（(【\s:：·—-]*(?<![A-Za-z])(?:Season|S)\s*([0-9]+)(?:[（(【）)】\s:：·—-]|完结|结局|大结局|终|上|中|下|篇|版|番外|特别|Finale|Final|Part|$).*$"#,
        // "(N)" / "（N）" / "【N】" at end or before edition suffix
        #"[（(【]\s*([0-9]+)\s*[）)】](?:\s*(?:完结篇|完结|大结局|番外篇?|特别篇|精编版|全集))?\s*$"#
    ]

    static func spinoffTag(_ title: String) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("番外") { return "番外" }
        if t.contains("特别篇") { return "特别篇" }
        if t.contains("前传") { return "前传" }
        if t.contains("彩蛋") { return "彩蛋" }
        if t.contains("合集") || t.contains("精编") { return "合集" }
        return nil
    }

    static func number(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let c = Array(s)
        if c.count == 1 { return c[0] == "十" ? 10 : digits[c[0]] }
        if c.count == 2, c[0] == "十", let b = digits[c[1]] { return 10 + b }
        if c.count == 2, c[1] == "十", let a = digits[c[0]] { return a * 10 }
        if c.count == 3, c[1] == "十", let a = digits[c[0]], let b = digits[c[2]] { return a * 10 + b }
        return nil
    }

    static func parse(_ raw: String) -> Info {
        let title = raw.trimmingCharacters(in: .whitespaces)
        let trimSet = CharacterSet(charactersIn: " :：·_—-")
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let r1 = Range(m.range(at: 1), in: title), let whole = Range(m.range, in: title),
                  let n = number(String(title[r1])), n > 0, n <= 100 else { continue }
            let base = String(title[..<whole.lowerBound]).trimmingCharacters(in: trimSet)
            if !base.isEmpty { return Info(base: base, number: n, explicit: true) }
        }
        return Info(base: title.trimmingCharacters(in: trimSet), number: 1, explicit: false)
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().filter { !$0.isWhitespace && !"：:，,！!？?“”\"'·".contains($0) }
    }

    static func label(_ s: HGSeries) -> String {
        let i = parse(s.title)
        if !i.explicit, let tag = spinoffTag(s.title) { return tag }
        return "第\(i.number)季"
    }

    /// Context-aware season badge that never prints duplicate implicit "第1季" labels.
    static func label(_ s: HGSeries, in list: [HGSeries]) -> String? {
        let parsed = list.map { ($0, parse($0.title)) }
        guard parsed.contains(where: { $0.1.explicit }) else { return nil }
        let i = parse(s.title)
        if i.explicit { return "第\(i.number)季" }
        if let tag = spinoffTag(s.title) { return tag }
        // If an explicit "第1季" already exists, don't label another unnumbered item as "第1季".
        if parsed.contains(where: { $0.1.explicit && $0.1.number == 1 }) { return nil }
        // Among non-spinoff unnumbered items, only the primary season-1 candidate gets "第1季".
        let implicitOnes = parsed
            .filter { !$0.1.explicit && spinoffTag($0.0.title) == nil }
            .sorted { a, b in
                if a.0.title.count != b.0.title.count { return a.0.title.count < b.0.title.count }
                return a.0.episodeCount > b.0.episodeCount
            }
        return implicitOnes.first?.0.seriesId == s.seriesId ? "第1季" : nil
    }

    /// Strict 1 → N; explicit markers before implicit at the same number, spinoffs last, then more episodes first.
    static func sorted(_ items: [HGSeries]) -> [HGSeries] {
        items.map { ($0, parse($0.title)) }.sorted { a, b in
            let aSpin = !a.1.explicit && spinoffTag(a.0.title) != nil
            let bSpin = !b.1.explicit && spinoffTag(b.0.title) != nil
            if aSpin != bSpin { return !aSpin }
            if a.1.number != b.1.number { return a.1.number < b.1.number }
            if a.1.explicit != b.1.explicit { return a.1.explicit }
            return a.0.episodeCount > b.0.episodeCount
        }.map(\.0)
    }
}

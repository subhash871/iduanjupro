import Foundation

extension HongguoClient {
    // MARK: rank (rank_cell.go + rank_options.go)

    static let rankSelected: [HGRankGenre: String] = [.all: "all", .human: "human", .comic: "comic_series_rank", .ai: "ai_playlet"]
    static let rankSubIds: [HGRankGenre: [HGRankSub: String]] = [
        .all: [.subscribe: "ranklist_subscribe", .recommend: "ranklist_hot_sc", .hot: "ranklist_hot_play_sc", .zhenguo: "ranklist_prestige",
               .new: "ranklist_new_rank_sc", .mustWatch: "ranklist_must_watch", .followed: "ranklist_followed", .hotSearch: "ranklist_hot_search_sc"],
        .human: [.recommend: "human_hot_sc", .hot: "human_hot_play", .new: "human_new_rank", .hotSearch: "human_hot_search",
                 .mustWatch: "human_must_watch", .followed: "human_followed"],
        .comic: [.recommend: "comic_series_hot_rank", .hot: "comic_series_hot_play", .new: "comic_series_new_rank", .hotSearch: "comic_series_hot_search"],
        .ai: [.recommend: "ai_playlet_hot_sc", .hot: "ai_playlet_hot_play", .new: "ai_playlet_new_rank", .mustWatch: "ai_playlet_must_watch",
              .followed: "ai_playlet_followed", .hotSearch: "ai_playlet_hot_search"]
    ]

    func rank(sub: HGRankSub, genre: HGRankGenre, offset: Int = 0, seenIds: [String] = []) async throws -> HGPage {
        guard let selected = Self.rankSelected[genre], let subId = Self.rankSubIds[genre]?[sub] else {
            throw ProviderError.invalid("\(genre.label) 没有 \(sub.label) 榜")
        }
        let d = try await ensureDevice()
        let u = Self.urlRankCell + "background_selected_items&celebrity_user_id&cell_id=7470092475068071998" +
            "&client_req_type=2&client_template=2&filter_ids=" + GoURL.queryEscape(seenIds.joined(separator: ",")) +
            "&offset=\(offset)&panel_selected_items&rank_version=\(Int(Date().timeIntervalSince1970))&screen_width_px=1080" +
            "&selected_items=" + selected + "&sub_selected_items=" + subId + "&tab_type=26&unlimited_selector_change_type=1&" +
            Self.listQuery(d, Self.nowMs())
        let data = try ok(try await list(u), "rank")
        var items: [HGSeries] = []
        var rank = offset
        for c in J.arr(J.dict(data["cell_view"])["cell_data"]) {
            for v in J.arr(J.dict(c)["video_data"]) {
                rank += 1
                var s = Self.parseVideoData(J.dict(v)); s.rank = rank
                items.append(s)
            }
        }
        let hasMore = J.bool(data["has_more"])
        return HGPage(items: items, hasMore: hasMore, nextOffset: J.int(data["next_offset"]), nextCursor: nil, sessionId: J.str(data["session_id"]))
    }

    // MARK: search (list.go buildSearchTabURL / parseSearchJSONForTab)

    static func selectorId(_ f: HGContentFilter) -> String? {
        switch f { case .human: "content_type_short_play"; case .comic: "content_type_dynamic_comic"; case .ai: "content_type_ai_dynamic_comic"; case .all: nil }
    }

    /// cursor = previous nextCursor ("offset|passback").
    func search(_ q: String, contentFilter: HGContentFilter = .all, cursor: String? = nil) async throws -> HGPage {
        let d = try await ensureDevice()
        var offset = 0, passback = ""
        if let c = cursor, !c.isEmpty {
            let parts = c.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            offset = Int(parts[0]) ?? 0
            if parts.count > 1 { passback = String(parts[1]) }
        }
        // search page flags (device.go searchPageFlags)
        let last = lastSearchQuery.isEmpty ? q : lastSearchQuery
        let interval = lastSearchAt.map { max(0, Int64(Date().timeIntervalSince($0) * 1000)) } ?? 0
        let first = offset == 0 && !searchEntered
        if offset == 0 { searchEntered = true; lastSearchQuery = q; lastSearchAt = Date() }
        let sid = d.cdid.isEmpty ? "0" : d.cdid
        var u = "https://api5-normal-sinfonlinec.fqnovel.com/reading/bookapi/search/tab/v?" +
            "bookshelf_search_plan=4&live_room_id=0&user_is_login=0&bookstore_tab=-1&biz_config_ctx_infos&last_book_id=0" +
            "&last_search_page_query=" + GoURL.queryEscape(last) +
            "&clicked_content=page_search_button&report_info&use_lynx=false&last_book_consume_time=0&product_id=0&line_words_num=0" +
            "&tab_name&last_consume_interval=0&pad_column_cover=0&last_chapter_id=0&only_feed=false&offset=\(offset)" +
            "&from_rs=false&only_large_card=false&query=" + GoURL.queryEscape(q) +
            "&count=0&search_source=0&search_source_id=clks%23%23%23&use_correct=false&last_search_page_interval=\(interval)" +
            "&seed_product_id=0&from_half_screen=false&is_first_enter_search=\(first)" +
            "&iid=\(d.iid)&device_id=\(d.deviceId)&ac=wifi&channel=vivo_8662_64&aid=8662&app_name=novelread" +
            "&version_code=73532&version_name=7.3.5.32&device_platform=android&os=android&ssmix=a" +
            "&device_type=NX809J&device_brand=Nubia&language=zh&os_api=31&os_version=12" +
            "&manifest_version_code=73532&resolution=1280*720&dpi=240&update_version_code=73532&_rticket=\(Self.nowMs())" +
            "&normal_session_cnt_in_day=1&gender=2&cold_start_session_cnt_in_day=1&host_abi=arm64-v8a&dragon_device_type=pad" +
            "&sys_mini_window=0&pv_player=73532&app_mini_window=0&normal_session_id=" + GoURL.queryEscape(sid + "#1") +
            "&compliance_status=0&har_status=1&cold_start_session_id=" + GoURL.queryEscape(sid) +
            "&cold_start_session_cnt_in_life=1&charging=0&normal_session_cnt_in_life=1&is_power_save_mode=0&app_dark_mode=0" +
            "&screen_brightness=102&battery_pct=80&down_speed=30000&sys_dark_mode=0&need_personal_recommend=1&player_so_load=1" +
            "&font_scale=100&is_android_pad_screen=1&network_type=4&rom_version=Nubia-user+12.0.0+20171130.276299+release-keys" +
            "&current_volume=33&cdid=\(d.cdid)&client_ab_info=" +
            GoURL.queryEscape(#"{"middle_style_from_video":false,"result_style_from_video":false}"#)
        if let s = Self.selectorId(contentFilter) { u += "&selected_items=" + GoURL.queryEscape(s) }
        if !passback.isEmpty { u += "&passback=" + GoURL.queryEscape(passback) }

        var lastErr: Error = ProviderError.upstream("搜索失败")
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(nanoseconds: 1_600_000_000) }
            let j: [String: Any]
            do { j = try await list(u, signed: true) } catch { lastErr = error; continue }
            let code = J.str(j["code"])
            if code != "0" {
                lastErr = ProviderError.upstream("search code=\(code) \(J.str(j["message"]))")
                if code == "100103" { continue }
                break
            }
            var best = -1
            var page = HGPage(items: [], hasMore: false, nextOffset: nil, nextCursor: nil, sessionId: nil)
            for t in J.arr(j["search_tabs"]) {
                let tm = J.dict(t)
                let wanted = J.int(tm["tab_type"]) == 11 || J.str(tm["title"]) == "综合"
                if !wanted { continue }
                var items: [HGSeries] = []
                var seen = Set<String>()
                var lands: [SeriesLandRef] = []
                for c in J.arr(tm["data"]) {
                    let cm = J.dict(c)
                    let land = Self.seriesLandFromCell(cm)
                    if !land.stickIds.isEmpty {
                        lands.append(land)
                        continue
                    }
                    var vds = J.arr(cm["video_data"])
                    if vds.isEmpty, let one = cm["video_data"] as? [String: Any] { vds = [one] }
                    let fallbackSid = Self.firstID(cm, "book_id", "search_result_id")
                    for v in vds {
                        let vm = J.dict(v)
                        if contentFilter != .all, Self.contentFilterOf(vm) != contentFilter { continue }
                        var s = Self.parseVideoData(vm)
                        if s.seriesId.isEmpty { s.seriesId = fallbackSid }
                        if s.seriesId.isEmpty && s.title.isEmpty { continue }
                        if !s.seriesId.isEmpty { if seen.contains(s.seriesId) { continue }; seen.insert(s.seriesId) }
                        items.append(s)
                    }
                }
                let score = (items.isEmpty ? 0 : 10) + 100
                if score > best {
                    best = score
                    let next = J.int(tm["next_offset"])
                    let pb = J.str(tm["passback"])
                    // Expand 「系列剧」landing cards so every season appears in search.
                    for land in lands {
                        if let more = try? await self.seriesLanding(stickIds: land.stickIds, from: land.from, query: land.query, bookId: land.bookId) {
                            for var s in more {
                                if contentFilter != .all {
                                    // Landing cards lack content_type; keep all seasons of the franchise.
                                }
                                if s.seriesId.isEmpty && s.title.isEmpty { continue }
                                if !s.seriesId.isEmpty { if seen.contains(s.seriesId) { continue }; seen.insert(s.seriesId) }
                                items.append(s)
                            }
                        }
                    }
                    page = HGPage(items: items, hasMore: J.bool(tm["has_more"]), nextOffset: next,
                                  nextCursor: "\(next)|\(pb)", sessionId: nil)
                }
            }
            if best < 0 { lastErr = ProviderError.upstream("search 缺少综合栏"); continue }
            return page
        }
        throw lastErr
    }

    /// Lightweight title suggestions from Hongguo's official web endpoint.
    func suggestions(_ keyword: String, limit: Int = 10) async throws -> [HGSeries] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        guard var components = URLComponents(string: Self.webOrigin + "/incent_resource/suggestion") else {
            throw ProviderError.invalid("红果联想地址无效")
        }
        components.queryItems = [
            URLQueryItem(name: "app_id", value: "8662"),
            URLQueryItem(name: "query", value: q),
            URLQueryItem(name: "count", value: String(min(max(limit, 1), 20)))
        ]
        guard let url = components.url else { throw ProviderError.invalid("红果联想地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.6 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue(Self.webOrigin + "/", forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ProviderError.upstream("红果搜索联想请求失败")
        }
        let root = J.dict(try JSONSerialization.jsonObject(with: data))
        let payload = J.dict(root["data"])
        let records = (root["suggest_list"] as? [Any]) ?? (payload["suggest_list"] as? [Any]) ?? []
        var seen = Set<String>()
        var results: [HGSeries] = []
        for value in records {
            let record = J.dict(value)
            guard J.str(record["word_type"]) == "short_play_name" else { continue }
            let video = J.dict(record["video_data"])
            var series = Self.parseVideoData(video)
            if series.seriesId.isEmpty {
                series.seriesId = Self.firstID(video, "series_id_str", "series_id", "album_id_str", "book_id")
            }
            if series.title.isEmpty {
                series.title = J.firstNonEmpty(J.str(record["name"]), J.str(record["keyword"]))
            }
            guard Self.looksSID(series.seriesId), !series.title.isEmpty, !seen.contains(series.seriesId) else { continue }
            seen.insert(series.seriesId)
            results.append(series)
            if results.count >= limit { break }
        }
        return results
    }

    static func contentFilterOf(_ vd: [String: Any]) -> HGContentFilter? {
        let det = J.dict(vd["video_detail"])
        switch J.firstPositive(vd["content_type"], det["content_type"]) {
        case 1: return .human
        case 1004: return J.firstNonEmpty(J.str(det["video_category_type"]), J.str(vd["video_category_type"])) == "ai_video" ? .ai : .comic
        default: return nil
        }
    }

    // MARK: detail (series.go)

    /// `web: false` skips the official-site scrape (cast / tags / rating) — the slowest leg; fill it in later with `enrich`.
    func detail(seriesId sid: String, web: Bool = true) async throws -> HGSeriesDetail {
        let body: [String: Any] = [
            "biz_param": [
                "detail_page_version": 0, "disable_digg_stat": false, "disable_video_relate_book": false,
                "image_shrink_datas_str": "W3siaW1hZ2VfdHlwZSI6MywiaW1hZ2Vfd2lkdGgiOjEwNzksInNocmlua190eXBlIjozfSx7ImltYWdlX3R5cGUiOjQsImltYWdlX3dpZHRoIjo5NCwic2hyaW5rX3R5cGUiOjR9XQ==",
                "need_all_video_definition": false, "need_mp4_align": false, "screen_width_px": "1079", "source": 7,
                "use_os_player": false, "use_server_dns": false
            ] as [String: Any],
            "dr_scene": "preload", "series_id": sid
        ]
        // Fire detail, directory and franchise landing concurrently (was a serial waterfall).
        let t0 = Date()
        async let detailJ = Self.timed("detail.preload", t0) { try? await self.postJSON(Self.urlDetail, Self.detailQuery(Self.nowMs()), J.encodeSorted(body), retries: 0) }
        async let dirJ = Self.timed("detail.directory", t0) { try? await self.bookDirectory(sid) }
        async let landedJ = Self.timed("detail.landing", t0) { try? await self.seriesLanding(stickIds: sid, maxPages: 2) }
        async let webJ = web ? Self.timed("detail.web", t0) { try? await self.webDetail(seriesId: sid) } : nil
        var vd: [String: Any] = [:]
        if let j = await detailJ, J.str(j["code"]) == "0" {
            vd = J.dict(J.dict(J.dict(j["data"])[sid])["video_data"])
        }
        let dir = await dirJ
        let landed = await landedJ
        var webRes = await webJ
        let info = J.dict(J.dict(dir?["data"])["book_info"])
        if vd.isEmpty {
            if let dir {
                let data = J.dict(dir["data"])
                var eps: [HGEpisode] = []
                for (i, raw) in J.arr(data["item_data_list"]).enumerated() {
                    let m = J.dict(raw)
                    let vid = J.firstNonEmpty(J.str(m["item_id"]), J.str(m["vid"]))
                    if vid.isEmpty { continue }
                    let n = J.int(m["chapter_index"])
                    eps.append(HGEpisode(ep: n > 0 ? n : i + 1, vid: vid, duration: 0, title: J.str(m["title"])))
                }
                eps = Self.normalizeSeasonEpisodes(eps)
                if eps.isEmpty && webRes == nil { webRes = try? await self.webDetail(seriesId: sid) }
                let title = J.firstNonEmpty(J.str(info["book_name"]), J.str(info["original_book_name"]), webRes?.title ?? "")
                let cover = J.firstNonEmpty(J.str(info["thumb_url"]), webRes?.cover ?? "")
                let total = max(J.int(info["serial_count"]), eps.count, webRes?.totalEps ?? 0)
                if !eps.isEmpty || !title.isEmpty {
                    let related = await self.loadRelatedSeries(seriesId: sid, title: title, cover: cover, episodeCount: total, videoData: [:], excludeId: sid, landed: landed)
                    return Self.enrich(HGSeriesDetail(seriesId: sid, title: title,
                                          cover: cover, desc: J.str(info["abstract"]),
                                          author: J.str(info["author"]), actors: Self.names(info["roles"], info["role"]),
                                          onlineTime: Int(J.unix(info["create_time"])), totalEps: total, episodes: eps,
                                          relatedSeries: related), with: webRes)
                }
            }
            if webRes == nil { webRes = try? await self.webDetail(seriesId: sid) }
            if let w = webRes, !w.episodes.isEmpty || !w.title.isEmpty {
                let total = max(w.totalEps, w.episodes.count)
                let related = await self.loadRelatedSeries(seriesId: sid, title: w.title, cover: w.cover, episodeCount: total, videoData: [:], excludeId: sid, landed: landed)
                return Self.enrich(HGSeriesDetail(seriesId: sid, title: w.title, cover: w.cover, desc: w.intro,
                                      author: "", actors: w.cast.map(\.name), onlineTime: w.onlineTime,
                                      totalEps: total, episodes: w.episodes, relatedSeries: related), with: w)
            }
            throw ProviderError.upstream("详情获取失败")
        }
        var eps: [HGEpisode] = []
        for e in J.arr(vd["video_list"]) {
            let em = J.dict(e)
            let vid = J.str(em["vid"]); if vid.isEmpty { continue }
            eps.append(HGEpisode(ep: J.int(em["vid_index"]), vid: vid, duration: J.int(em["duration"]), title: J.str(em["title"])))
        }
        eps = Self.normalizeSeasonEpisodes(eps)
        var actors = Self.celebrities(vd)
        if actors.isEmpty { actors = Self.names(info["roles"], info["role"]) }
        let title = J.str(vd["series_title"])
        let cover = J.str(vd["series_cover"])
        let total = J.int(vd["episode_cnt"])
        let related = await self.loadRelatedSeries(seriesId: sid, title: title, cover: cover, episodeCount: max(total, eps.count), videoData: vd, excludeId: sid, landed: landed)
        return Self.enrich(HGSeriesDetail(seriesId: sid, title: title, cover: cover,
                              desc: J.firstNonEmpty(J.str(vd["series_intro"]), J.str(info["abstract"])),
                              author: J.firstNonEmpty(J.str(info["author"]), J.str(info["source"])), actors: actors,
                              onlineTime: Int(J.unix(info["create_time"])), totalEps: J.int(vd["episode_cnt"]), episodes: eps,
                              relatedSeries: related), with: webRes)
    }

    /// Normalizes per-season episode numbers to `1...count` so multi-season Hongguo dramas whose upstream
    /// `vid_index` / `chapter_index` / `title` continue cumulatively from prior seasons (e.g. S3 starting at 161)
    /// always show accurate within-season numbers while preserving genuine plot titles.
    static func normalizeSeasonEpisodes(_ raw: [HGEpisode]) -> [HGEpisode] {
        guard !raw.isEmpty else { return raw }
        let ordered: [HGEpisode] = {
            let nums = raw.map(\.ep)
            if nums.allSatisfy({ $0 > 0 }), Set(nums).count == raw.count {
                return raw.sorted { $0.ep < $1.ep }
            }
            return raw
        }()
        let count = ordered.count
        let pureNumericRe = try? NSRegularExpression(pattern: #"^第?\s*0*(\d{1,5})\s*[集话話回期章]?$"#)
        let prefixNumericRe = try? NSRegularExpression(pattern: #"^第\s*0*(\d{1,5})\s*集(?:\s*[·:\-\s]\s*(.+))?$"#)
        return ordered.enumerated().map { idx, e in
            let localEp = idx + 1
            let trimmed = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var cleanTitle = e.title
            if trimmed.isEmpty {
                cleanTitle = "第\(localEp)集"
            } else {
                let ns = trimmed as NSString
                let fullRange = NSRange(location: 0, length: ns.length)
                if let m = pureNumericRe?.firstMatch(in: trimmed, range: fullRange),
                   let r1 = Range(m.range(at: 1), in: trimmed),
                   let parsed = Int(trimmed[r1]), parsed != localEp {
                    cleanTitle = "第\(localEp)集"
                } else if let m = prefixNumericRe?.firstMatch(in: trimmed, range: fullRange),
                          let r1 = Range(m.range(at: 1), in: trimmed),
                          let parsed = Int(trimmed[r1]), parsed > count && parsed != localEp {
                    if m.numberOfRanges > 2, let r2 = Range(m.range(at: 2), in: trimmed) {
                        let sub = trimmed[r2].trimmingCharacters(in: .whitespacesAndNewlines)
                        cleanTitle = sub.isEmpty ? "第\(localEp)集" : "第\(localEp)集 · \(sub)"
                    } else {
                        cleanTitle = "第\(localEp)集"
                    }
                }
            }
            return HGEpisode(ep: localEp, vid: e.vid, duration: e.duration, title: cleanTitle, page: e.page, media: e.media)
        }
    }

    /// DEBUG: logs how long a 红果 request took since `t0` (one line per call, for latency work).
    static func timed<T>(_ label: String, _ t0: Date, _ work: () async -> T?) async -> T? {
        let v = await work()
        #if DEBUG
        NSLog("%@", String(format: "[HG] t %@ %.2fs%@", label, Date().timeIntervalSince(t0), v == nil ? " (nil)" : ""))
        #endif
        return v
    }

    static func isDirOk(_ j: [String: Any]) -> Bool {
        let code = J.str(j["code"])
        guard code == "0" || code.uppercased() == "SUCCESS" || J.str(j["message"]).uppercased() == "SUCCESS" else { return false }
        let data = J.dict(j["data"])
        return !data.isEmpty && (!J.arr(data["item_data_list"]).isEmpty || !J.dict(data["book_info"]).isEmpty)
    }

    func bookDirectory(_ sid: String) async throws -> [String: Any] {
        var lastErr: Error = ProviderError.upstream("directory 请求失败")
        // 1) Fast unsigned playerQuery path
        do {
            let now = Self.nowMs()
            var req = URLRequest(url: URL(string: Self.urlBookDir + Self.playerQuery(now) + "&book_id=" + sid)!)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json; charset=utf-8,application/x-protobuf", forHTTPHeaderField: "Accept")
            req.setValue("8662", forHTTPHeaderField: "x-ss-dp")
            req.setValue(String(now), forHTTPHeaderField: "x-ss-req-ticket")
            req.setValue(String(now / 1000), forHTTPHeaderField: "x-khronos")
            req.setValue("2", forHTTPHeaderField: "sdk-version")
            req.setValue("5051452", forHTTPHeaderField: "passport-sdk-version")
            let j = try await send(req, retries: 0)
            if Self.isDirOk(j) { return j }
            lastErr = ProviderError.upstream("directory code=\(J.str(j["code"]))")
        } catch {
            lastErr = error
            if !Self.hasPurePlayerOverride { _ = HGPlayerDevice.remint() }
        }
        // 2) Registered device + full 6-header HGSign fallback
        do {
            let d = try await ensureDevice()
            let u = Self.urlBookDir + Self.listQuery(d, Self.nowMs()) + "&book_id=" + sid
            let j = try await list(u, signed: true)
            if Self.isDirOk(j) { return j }
            lastErr = ProviderError.upstream("directory(signed) code=\(J.str(j["code"]))")
        } catch {
            lastErr = error
        }
        // 3) Brief backoff + fresh playerQuery retry
        try await Task.sleep(nanoseconds: 500_000_000)
        let now = Self.nowMs()
        var req = URLRequest(url: URL(string: Self.urlBookDir + Self.playerQuery(now) + "&book_id=" + sid)!)
        req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8,application/x-protobuf", forHTTPHeaderField: "Accept")
        req.setValue("8662", forHTTPHeaderField: "x-ss-dp")
        req.setValue(String(now), forHTTPHeaderField: "x-ss-req-ticket")
        req.setValue(String(now / 1000), forHTTPHeaderField: "x-khronos")
        req.setValue("2", forHTTPHeaderField: "sdk-version")
        req.setValue("5051452", forHTTPHeaderField: "passport-sdk-version")
        let j = try await send(req, retries: 0)
        if Self.isDirOk(j) { return j }
        throw lastErr
    }

    // MARK: panel / category (gateway category_transport.go)

    static let categoryPath = "/reading/distribution/category/landpage/v:version/"
    static let categoryEndpoint = "https://api5-normal-sinfonlinea.fqnovel.com" + categoryPath + "?"

    func panel(genre: String = "") async throws -> HGPanel {
        guard ["", "short_play", "comic_series", "ai_series"].contains(genre) else { throw ProviderError.invalid("未知剧种") }
        if let (at, p) = panelCache[genre], Date().timeIntervalSince(at) < 600 { return p }
        let data = try await categoryData(selection: genre.isEmpty ? [:] : ["genre": [genre]], offset: 0, session: "", seen: [], panel: true)
        let rows = J.arr(data["selector_rows"]).map { r -> HGFilterRow in
            let rm = J.dict(r)
            return HGFilterRow(type: J.str(rm["type"]), name: J.str(rm["row_name"]), selectType: J.int(rm["selection_type"]),
                               items: J.arr(rm["items"]).map { HGFilterOption(id: J.str(J.dict($0)["selector_item_id"]), name: J.str(J.dict($0)["show_name"])) })
        }
        let p = HGPanel(rows: rows)
        panelCache[genre] = (Date(), p)
        return p
    }

    func category(filterIds: [String], offset: Int = 0, sessionId: String? = nil, seenIds: [String] = []) async throws -> HGPage {
        let genre = filterIds.first { ["short_play", "comic_series", "ai_series"].contains($0) } ?? ""
        let panel = try await panel(genre: genre)
        let selection = try Self.categorySelection(panel, filterIds)
        let data = try await categoryData(selection: selection, offset: offset, session: sessionId ?? "", seen: seenIds, panel: false)
        let next = J.int(data["next_offset"])
        var sess = J.str(data["session_id"]); if sess.isEmpty { sess = sessionId ?? "" }
        let more = J.bool(data["has_more"]) && next > offset && !sess.isEmpty
        let items = J.arr(data["video_data"]).map { Self.parseVideoData(J.dict($0)) }
        return HGPage(items: items, hasMore: more, nextOffset: next, nextCursor: nil, sessionId: sess)
    }

    func categoryData(selection: [String: [String]], offset: Int, session: String, seen: [String], panel: Bool) async throws -> [String: Any] {
        let d = try await ensureDevice()
        let body = Self.categoryBody(selection: selection, offset: offset, session: session, seen: seen, panel: panel)
        let pairs = Self.listQuery(d, 0).split(separator: "&").compactMap { part -> (String, String)? in
            let pieces = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let key = pieces.first, key != "_rticket" else { return nil }
            return (key, pieces.count > 1 ? (pieces[1].removingPercentEncoding ?? pieces[1]) : "")
        }
        let now = Self.nowMs()
        let query = HGPlayerSign.encodeQuery(pairs + [("ts", String(now / 1000)), ("_rticket", String(now))])
        var categoryHeaders = try HGPlayerSign.playbackHeaders(query: query, body: Array(body), timestamp: UInt32(now / 1000), emptyInstallToken: true)
        categoryHeaders["Content-Type"] = "application/json; charset=utf-8"
        categoryHeaders["Accept"] = "application/json; charset=utf-8,application/x-protobuf"
        categoryHeaders["sdk-version"] = "2"; categoryHeaders["x-xs-from-web"] = "0"
        categoryHeaders["x-ss-req-ticket"] = String(now)
        let signed = (query: query, headers: categoryHeaders)
        guard let url = URL(string: Self.categoryEndpoint + signed.query) else { throw ProviderError.invalid("分类地址无效") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        for (k, v) in signed.headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("8662", forHTTPHeaderField: "x-ss-dp")
        let (data, resp) = try await self.session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ProviderError.upstream("分类 HTTP \(status)") }
        let j = try J.parse(data)
        guard J.str(j["code"]) == "0", let payload = j["data"] as? [String: Any] else {
            throw ProviderError.upstream("分类 code=\(J.str(j["code"]))")
        }
        return payload
    }

    static func categoryBody(selection: [String: [String]], offset: Int, session: String, seen: [String], panel: Bool) -> Data {
        var scene = "default", kind = "only_content"
        if selection["genre"]?.count == 1, let value = selection["genre"]?.first, value != "short_play" { scene = value }
        if panel { kind = "only_panel" }
        return J.encodeSorted([
            "filter_ids": seen.joined(separator: ","), "req_scene": scene, "offset": offset, "session_id": session,
            "limit": 12, "need_selector_panel": panel, "select_items": selection, "req_type": kind, "client_req_type": 3,
        ] as [String: Any])
    }

    static func categorySelection(_ panel: HGPanel, _ filterIds: [String]) throws -> [String: [String]] {
        var selection = Dictionary(uniqueKeysWithValues: panel.rows.map { ($0.type, [String]()) })
        var single = Dictionary(uniqueKeysWithValues: panel.rows.map { ($0.type, $0.selectType == 2) })
        var types: [String: String] = [:]
        for row in panel.rows { for item in row.items where !item.id.isEmpty { types[item.id] = row.type } }
        var seen = Set<String>()
        for id in filterIds where !id.isEmpty && seen.insert(id).inserted {
            guard let kind = types[id] else { throw ProviderError.invalid("未知分类筛选 \(id)") }
            if single[kind] == true && !(selection[kind] ?? []).isEmpty { throw ProviderError.invalid("分类维度 \(kind) 只能选一个") }
            selection[kind, default: []].append(id)
        }
        return selection
    }

}

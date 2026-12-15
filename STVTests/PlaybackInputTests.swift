import XCTest
@testable import STV

/// What sources may send to the player: odd numbers, byte ranges, upstream errors, addresses of the local network.
final class PlaybackInputTests: XCTestCase {
    private var upstreamProxy = LocalHLSProxy()

    /// Real HTTP upstream with Range/206.
    private func upstream(_ data: Data) throws -> String {
        let id = Int32.random(in: 100_000...9_000_000)
        return try XCTUnwrap(upstreamProxy.tdURL(TDFileRef(id: id), budget: 0, source: MockTDFileSource(data, block: 65_536), chunk: 262_144))
    }

    private func get(_ address: String, _ range: String? = nil) async throws -> (HTTPURLResponse, Data) {
        var r = URLRequest(url: try XCTUnwrap(URL(string: address)))
        r.timeoutInterval = 30
        if let range { r.setValue(range, forHTTPHeaderField: "Range") }
        let (d, resp) = try await URLSession(configuration: .ephemeral).data(for: r)
        return (try XCTUnwrap(resp as? HTTPURLResponse), d)
    }

    func testMalformedPlaylistNumbers() throws {
        let text = """
        #EXTM3U
        #EXT-X-BYTERANGE:
        #EXTINF:inf,
        a.ts
        #EXT-X-BYTERANGE:9223372036854775807@9223372036854775807
        #EXTINF:nan,
        b.ts
        #EXT-X-BYTERANGE:-5@3
        #EXTINF:6,
        c.ts
        #EXT-X-BYTERANGE:100@50
        #EXTINF:6,
        d.ts
        #EXT-X-BYTERANGE:10
        #EXTINF:6,
        d.ts
        """
        let units = try XCTUnwrap(HLSMedia.parse(text, base: URL(string: "https://h.example/x.m3u8")!))
        XCTAssertEqual(units.map(\.range), [nil, nil, nil, 50...149, 150...159])
        XCTAssertEqual(units.map(\.start), [0, 0, 0, 6, 12])
        // lengths nobody can have made count for nothing
        func segs(_ prefix: String, _ n: Int, _ duration: String) -> [String] { (0..<n).flatMap { ["#EXTINF:\(duration),", "\(prefix)\($0).ts"] } }
        var ads = ["#EXTM3U", "#EXT-X-TARGETDURATION:10"]
        ads += segs("main", 6, "6")
        ads.append("#EXT-X-DISCONTINUITY")
        ads += segs("https://bfzy.example/video/adjump/time/ad", 3, "1e300")
        ads.append("#EXT-X-DISCONTINUITY")
        ads += segs("main9", 6, "6")
        ads.append("#EXT-X-ENDLIST")
        XCTAssertEqual(HLSAdFilter.filter(ads.joined(separator: "\n"), base: URL(string: "https://v.example.com/a/index.m3u8")!).removed, 3)
    }

    func testDanmakuColoursOutOfRange() {
        let rows = DanmakuFile.parse(Data(##"{"danmuku":[[1,0,1e30,"x","甲"],[2,0,16711680,"x","乙"],[3,0,"#00FF00","x","丙"],[4,0,-1e30,"x","丁"]]}"##.utf8))
        XCTAssertEqual(rows.map(\.text), ["甲", "乙", "丙", "丁"])
        XCTAssertEqual(rows.map(\.color), ["#FFFFFF", "#FF0000", "#00FF00", "#FFFFFF"])
        XCTAssertEqual(DanmakuFile.parse(Data(#"[{"time":1,"text":"a","color":1e300},{"time":2,"text":"b","color":255}]"#.utf8)).map(\.color), ["#FFFFFF", "#0000FF"])
    }

    func testDanmakuOnlyComesFromTheWeb() async {
        let f = await DanmakuFile.fetch("file:///etc/hosts")
        XCTAssertEqual(f.error, "弹幕地址无效")
        let lan = await DanmakuFile.fetch("http://192.168.1.1/d.xml", lan: false)
        XCTAssertEqual(lan.error, LanPolicy.message)
    }

    func testHeaderFieldsKeepTheirCommas() {
        XCTAssertEqual(MPVPlayerEngine.headerFields(["Cookie": "a=1, b=2", "X": "y", "Referer": "r", "User-Agent": "u"]), "Cookie: a=1\\, b=2,X: y")
        XCTAssertEqual(MPVPlayerEngine.headerFields([:]), "")
    }

    func testEndsThatComeTooEarly() {
        XCTAssertTrue(PlaybackCoordinator.endsEarly(at: 100, of: 3000))
        XCTAssertFalse(PlaybackCoordinator.endsEarly(at: 2950, of: 3000))
        XCTAssertFalse(PlaybackCoordinator.endsEarly(at: 5, of: 12))
        XCTAssertFalse(PlaybackCoordinator.endsEarly(at: 0, of: 0))
        XCTAssertFalse(PlaybackCoordinator.endsEarly(at: .nan, of: 3000))
    }

    func testSlicesOfABiggerFilePassThrough() async throws {
        XCTAssertEqual(LocalHLSProxy.slice("bytes=0-99"), LocalHLSProxy.Slice(from: 0, to: 99))
        XCTAssertEqual(LocalHLSProxy.slice("Bytes=100-"), LocalHLSProxy.Slice(from: 100, to: nil))
        for whole in [nil, "bytes=0-", "bytes=-5", "bytes=5-2", "bytes=0-1,5-6", "bytes=0-9223372036854775807", "items=0-1", "bytes=a-b"] { XCTAssertNil(LocalHLSProxy.slice(whole), whole ?? "nil") }

        let data = Data((0..<(2 * 1_048_576 + 33)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
        let up = try upstream(data), proxy = LocalHLSProxy()
        let list = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false))
        for kind in ["s.ts", "r"] {
            let address = list.replacingOccurrences(of: "/p.m3u8?", with: "/\(kind)?")
            let (h, d) = try await get(address, "bytes=1000-1099")
            XCTAssertEqual(h.statusCode, 206, kind)
            XCTAssertEqual(h.value(forHTTPHeaderField: "Content-Range"), "bytes 1000-1099/\(data.count)", kind)
            XCTAssertEqual(h.value(forHTTPHeaderField: "Content-Length"), "100", kind)
            XCTAssertEqual(d, data.subdata(in: 1000..<1100), kind)
            let (_, all) = try await get(address, "bytes=0-")
            XCTAssertEqual(all, data, kind)
            let (h3, tail) = try await get(address, "bytes=\(data.count - 10)-")
            XCTAssertEqual(h3.statusCode, 206, kind)
            XCTAssertEqual(tail, data.suffix(10), kind)
        }
    }

    func testUpstreamErrorsAndForbiddenAddresses() async throws {
        let up = try upstream(Data("#EXTM3U\n".utf8)), proxy = LocalHLSProxy()
        let gone = String(up[..<(try XCTUnwrap(up.range(of: "/tg/"))).upperBound]) + "1.mp4"
        for kind in ["p.m3u8", "s.ts", "r"] {
            let address = try XCTUnwrap(proxy.playlistURL(gone, headers: [:], strip: false)).replacingOccurrences(of: "/p.m3u8?", with: "/\(kind)?")
            let (h, _) = try await get(address)
            XCTAssertEqual(h.statusCode, 404, kind)
        }
        let dead = try XCTUnwrap(proxy.playlistURL("http://127.0.0.1:9/x.m3u8", headers: [:], strip: false))
        let (h, _) = try await get(dead)
        XCTAssertEqual(h.statusCode, 502)
        // a TVBox source may not reach another server of this device
        let own = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false, lan: true))
        let (h2, d2) = try await get(own)
        XCTAssertEqual(h2.statusCode, 403)
        XCTAssertEqual(String(decoding: d2, as: UTF8.self), LanPolicy.device)
        XCTAssertEqual(LocalHLSProxy.status(URLError(.timedOut)), 502)
        XCTAssertEqual(LocalHLSProxy.status(SegmentFeed.Status(code: 302)), 403)
        XCTAssertEqual(LocalHLSProxy.status(SegmentFeed.Status(code: 410)), 410)
    }

    func testFetchesAreBounded() async throws {
        let up = try upstream(Data(count: 300_000))
        let ok = try await SegmentFeed.fetch(URLRequest(url: URL(string: up)!), limit: 400_000)
        XCTAssertEqual(ok.data.count, 300_000)
        do { _ = try await SegmentFeed.fetch(URLRequest(url: URL(string: up)!), limit: 100_000); XCTFail("no limit") } catch { XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum) }
    }

    func testPrefetcherFollowDoesNotReuseFailedFeed() async throws {
        let deadURL = URL(string: "http://127.0.0.1:9/seg0.ts")!
        let unit = PrefetchUnit(key: "dead-seg0", url: deadURL, range: nil, start: 0, duration: 3)
        let pf = Prefetcher(token: "t-fail", budget: 1_048_576, headers: [:], open: { u, _ in
            SegmentFeed(session: .shared, request: URLRequest(url: u.url))
        }, fetch: { _, _ in Data() })
        defer { pf.stop() }
        let first = try XCTUnwrap(pf.follow(unit))
        do { _ = try await first.head(); XCTFail("dead port should fail") } catch {}
        XCTAssertTrue(first.hasFailed)
        pf.dropFeed(for: unit.key, first)
        let second = try XCTUnwrap(pf.follow(unit))
        XCTAssertFalse(first === second, "retry must open a fresh SegmentFeed instead of returning the failed one")
    }

    func testControlResourceKeyIsCachedInMemoryAfterFirstFetch() async throws {
        let keyBytes = Data((0..<16).map { UInt8($0 + 1) })
        let up = try upstream(keyBytes), proxy = LocalHLSProxy()
        let keyProxyURL = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false))
            .replacingOccurrences(of: "/p.m3u8?", with: "/r?")
        let (h1, d1) = try await get(keyProxyURL)
        XCTAssertEqual(h1.statusCode, 200)
        XCTAssertEqual(d1, keyBytes)
        // Release upstream server route; second fetch of /r must still succeed from LocalHLSProxy's RAM cache.
        if let upTok = LocalHLSProxy.token(of: up) { upstreamProxy.release(upTok) }
        let (h2, d2) = try await get(keyProxyURL)
        XCTAssertEqual(h2.statusCode, 200)
        XCTAssertEqual(d2, keyBytes)
    }

    func testProxyRejectsNonM3U8PlaylistPayloadWith502() async throws {
        let html = Data("<html><body>Access Denied</body></html>".utf8)
        let up = try upstream(html), proxy = LocalHLSProxy()
        let pl = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false))
        let (h, _) = try await get(pl)
        XCTAssertEqual(h.statusCode, 502)
        XCTAssertFalse(LocalHLSProxy.isValidPlaylist("<html>nope</html>"))
        XCTAssertTrue(LocalHLSProxy.isValidPlaylist("\u{FEFF}  #EXTM3U\n#EXTINF:4,\nseg.ts"))
    }

    func testProxyRecoversAfterListenerDroppedAndRebindsSamePort() async throws {
        let m3u8 = Data("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg.ts\n#EXT-X-ENDLIST\n".utf8)
        let up = try upstream(m3u8), proxy = LocalHLSProxy()
        let pl = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false))
        let url = try XCTUnwrap(URL(string: pl))
        let originalPort = proxy.boundPort
        XCTAssertGreaterThan(originalPort, 0)
        XCTAssertTrue(proxy.isLiveProxyURL(url))

        proxy.debugDropListenerForTesting()
        XCTAssertFalse(proxy.isLiveProxyURL(url))

        let rebound = proxy.ensureListening()
        XCTAssertEqual(Int(rebound ?? 0), originalPort)
        XCTAssertTrue(proxy.isLiveProxyURL(url))

        let (h, body) = try await get(pl)
        XCTAssertEqual(h.statusCode, 200)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).hasPrefix("#EXTM3U"))
    }

    func testConcurrentStartSharesSingleLivePort() async throws {
        let m3u8 = Data("#EXTM3U\n#EXTINF:4,\na.ts\n#EXT-X-ENDLIST\n".utf8)
        let up = try upstream(m3u8), proxy = LocalHLSProxy()
        let urls = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<8 {
                group.addTask { proxy.playlistURL(up, headers: [:], strip: false) }
            }
            var out: [String] = []
            for await u in group { if let u { out.append(u) } }
            return out
        }
        XCTAssertEqual(urls.count, 8)
        let ports = Set(urls.compactMap { URL(string: $0)?.port })
        XCTAssertEqual(ports.count, 1)
        for u in urls {
            let (h, _) = try await get(u)
            XCTAssertEqual(h.statusCode, 200)
        }
    }

    func testDisguisedImageSegmentHeaderIsStrippedEvenWhenStripFlagIsFalse() {
        var fakeJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01])
        var ts = Data(count: 188 * 6)
        for i in 0..<6 { ts[i * 188] = 0x47 }
        fakeJpeg.append(ts)
        let out = LocalHLSProxy.normalizeSegment(fakeJpeg, strip: false)
        XCTAssertEqual(out.first, 0x47)
        XCTAssertEqual(out.count, ts.count)
    }

    func testPlaylistRewritePreservesDataKeyURIAndHandlesHead() async throws {
        let m3u8 = Data("""
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAAAAAA=="
        #EXTINF:6,
        seg0.ts
        #EXT-X-ENDLIST
        """.utf8)
        let up = try upstream(m3u8), proxy = LocalHLSProxy()
        let pl = try XCTUnwrap(proxy.playlistURL(up, headers: [:], strip: false))
        let (h, body) = try await get(pl)
        XCTAssertEqual(h.statusCode, 200)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains(#"URI="data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAAAAAA==""#))

        var headReq = URLRequest(url: try XCTUnwrap(URL(string: pl)))
        headReq.httpMethod = "HEAD"
        let (headData, headResp) = try await URLSession(configuration: .ephemeral).data(for: headReq)
        XCTAssertEqual((headResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(headData.isEmpty)
    }
}

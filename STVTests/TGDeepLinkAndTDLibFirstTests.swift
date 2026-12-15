import XCTest
@testable import STV

@MainActor
final class TGDeepLinkAndTDLibFirstTests: XCTestCase {
    private var tempDir: URL!
    private var secureDir: URL!
    private var savedFallback: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        let uid = UUID().uuidString
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("tg-tdfirst-\(uid)", isDirectory: true)
        secureDir = FileManager.default.temporaryDirectory.appendingPathComponent("tg-tdsec-\(uid)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        savedFallback = Keychain.fallbackDir
        Keychain.fallbackDir = secureDir
        Keychain.keychainDisabled = true
        TDCredentials(apiId: "12345", apiHash: String(repeating: "b", count: 32)).save()
        suiteName = "com.local.STVTests.\(uid)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        TDCredentials.clear()
        TDCredentials.clearDatabaseKey()
        Keychain.keychainDisabled = false
        Keychain.fallbackDir = savedFallback
        if let suiteName { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        if let secureDir { try? FileManager.default.removeItem(at: secureDir) }
    }

    // MARK: - 1. TGDeepLink Parsing

    func testDeepLinkChannelsAndPosts() {
        XCTAssertEqual(TGDeepLink(string: "https://t.me/AV16899"), .channel(username: "AV16899", msgId: nil))
        XCTAssertEqual(TGDeepLink(string: "http://telegram.me/durov"), .channel(username: "durov", msgId: nil))
        XCTAssertEqual(TGDeepLink(string: "t.me/NudefilmsTV"), .channel(username: "NudefilmsTV", msgId: nil))
        XCTAssertEqual(TGDeepLink(string: "https://t.me/s/durov"), .channel(username: "durov", msgId: nil))
        XCTAssertEqual(TGDeepLink(string: "https://t.me/s/durov/553"), .channel(username: "durov", msgId: 553))
        XCTAssertEqual(TGDeepLink(string: "https://t.me/AV16899/123"), .channel(username: "AV16899", msgId: 123))
        XCTAssertEqual(TGDeepLink(string: "https://t.me/AV16899/123?single"), .channel(username: "AV16899", msgId: 123))
        XCTAssertEqual(TGDeepLink(string: "tg://resolve?domain=AV16899&post=123"), .channel(username: "AV16899", msgId: 123))
        XCTAssertEqual(TGDeepLink(string: "tg://resolve?domain=telegram"), .channel(username: "telegram", msgId: nil))
        XCTAssertEqual(TGDeepLink(string: "@AV16899"), .channel(username: "AV16899", msgId: nil))
        XCTAssertNil(TGDeepLink(string: "@ab"))
    }

    func testDeepLinkBotsPrivateChatsAndInvites() {
        XCTAssertEqual(
            TGDeepLink(string: "https://t.me/ExampleFileBot?start=abc123"),
            .bot(TGBotLink(bot: "ExampleFileBot", payload: "abc123"))
        )
        XCTAssertEqual(
            TGDeepLink(string: "https://t.me/ExampleFileBot?startapp=mini_99"),
            .bot(TGBotLink(bot: "ExampleFileBot", payload: "mini_99"))
        )
        XCTAssertEqual(
            TGDeepLink(string: "tg://resolve?domain=ExampleFileBot&start=payload_1"),
            .bot(TGBotLink(bot: "ExampleFileBot", payload: "payload_1"))
        )

        XCTAssertEqual(
            TGDeepLink(string: "https://t.me/c/1234567890/42"),
            .privateChat(chatId: -1_001_234_567_890, msgId: 42)
        )
        XCTAssertEqual(
            TGDeepLink(string: "tg://privatepost?channel=1234567890&post=42"),
            .privateChat(chatId: -1_001_234_567_890, msgId: 42)
        )

        XCTAssertEqual(
            TGDeepLink(string: "https://t.me/+AbCdEfGh123"),
            .invite(link: "https://t.me/+AbCdEfGh123")
        )
        XCTAssertEqual(
            TGDeepLink(string: "https://t.me/joinchat/AbCdEfGh123"),
            .invite(link: "https://t.me/joinchat/AbCdEfGh123")
        )
        XCTAssertEqual(
            TGDeepLink(string: "tg://join?invite=AbCdEfGh123"),
            .invite(link: "https://t.me/+AbCdEfGh123")
        )
    }

    func testDeepLinkExcludesReservedSegmentsAndExternalURLs() {
        let reserved = [
            "iv", "share", "addstickers", "addemoji", "addtheme", "setlanguage",
            "proxy", "socks", "bg", "login", "contact", "nft", "giftcode", "boost", "addlist"
        ]
        for seg in reserved {
            XCTAssertNil(TGDeepLink(string: "https://t.me/\(seg)"), "reserved segment \(seg) must not parse as channel")
            XCTAssertNil(TGDeepLink(string: "https://t.me/\(seg)/foo"), "reserved subpath \(seg)/foo must not parse as channel")
        }
        XCTAssertNil(TGDeepLink(string: "https://example.com/AV16899"))
        XCTAssertNil(TGDeepLink(string: "https://t.me/"))
        XCTAssertNil(TGDeepLink(string: "mailto:support@example.com"))
    }

    // MARK: - 2. Legacy Cache Compatibility, HTML Rich Links & AttributedString

    func testLegacyCachedPostDecodesWithoutTextLinksField() throws {
        let legacyJSON = """
        {"channel":"durov","msgId":553,"text":"Hello world","media":[],"links":[],"buttons":[]}
        """
        let post = try JSONDecoder().decode(TGPost.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(post.channel, "durov")
        XCTAssertEqual(post.msgId, 553)
        XCTAssertEqual(post.textLinks, [])
    }

    func testHTMLParserExtractsHiddenAnchorsAndTGTextAppliesLinksAndMentions() throws {
        let html = """
        <div class="tgme_widget_message_wrap">
          <div class="tgme_widget_message" data-post="demo/88">
            <div class="tgme_widget_message_text js-message_text" dir="auto">
              🎬 <a href="https://t.me/AV16899/123" target="_blank"><b>点击观看</b></a> 频道 @AV16899 联系 support@example.com <a href="?q=%23合集">#合集</a>
            </div>
          </div>
        </div>
        """
        let page = TGParser.page(html, channel: "demo")
        let post = try XCTUnwrap(page.posts.first)
        XCTAssertEqual(post.text, "🎬 点击观看 频道 @AV16899 联系 support@example.com #合集")
        XCTAssertEqual(post.textLinks.count, 1)
        let link = try XCTUnwrap(post.textLinks.first)
        XCTAssertEqual(link.url, "https://t.me/AV16899/123")
        let ns = post.text as NSString
        XCTAssertEqual(ns.substring(with: NSRange(location: link.offset, length: link.length)), "点击观看")

        let attr = TGText.attributed(post)
        var foundLinks: [String: String] = [:]
        for run in attr.runs {
            if let u = run.link {
                foundLinks[String(attr[run.range].characters)] = u.absoluteString
            }
        }
        XCTAssertEqual(foundLinks["点击观看"], "https://t.me/AV16899/123")
        XCTAssertEqual(foundLinks["@AV16899"], "https://t.me/AV16899")
        XCTAssertNil(foundLinks["@example"], "email domain must not be turned into a @mention")
    }

    // MARK: - 3. TDLib Document Video/Photo Mapping & UTF-16 Offset Shift

    func testDocumentVideoAndImageMappingAndUTF16OffsetShift() throws {
        #if canImport(TDLibKit)
        let mkv = TDLibKitEngine.mapDocument(
            fileName: "episode_01.MKV",
            mimeType: "application/octet-stream",
            fileId: 404,
            size: 0,
            expectedSize: 85_000_000,
            thumbFileId: 12,
            link: "https://t.me/demo/9"
        )
        XCTAssertEqual(mkv.fallbackText, "")
        XCTAssertEqual(mkv.media.count, 1)
        XCTAssertEqual(mkv.media.first?.kind, .video)
        XCTAssertEqual(mkv.media.first?.thumb, "tdfile://12")
        let ref = try XCTUnwrap(mkv.media.first?.video.flatMap(TDFileRef.init))
        XCTAssertEqual(ref.id, 404)
        XCTAssertEqual(ref.mime, "video/mp4")
        XCTAssertTrue(ref.streaming)
        XCTAssertEqual(ref.size, 85_000_000)

        let img = TDLibKitEngine.mapDocument(
            fileName: "poster.webp",
            mimeType: "image/webp",
            fileId: 505,
            size: 200_000,
            expectedSize: 200_000,
            thumbFileId: nil,
            link: "https://t.me/demo/10"
        )
        XCTAssertEqual(img.fallbackText, "")
        XCTAssertEqual(img.media.first?.kind, .photo)
        XCTAssertEqual(img.media.first?.thumb, "tdfile://505")

        let zip = TDLibKitEngine.mapDocument(
            fileName: "subtitles.zip",
            mimeType: "application/zip",
            fileId: 606,
            size: 1024,
            expectedSize: 1024,
            thumbFileId: nil,
            link: "https://t.me/demo/11"
        )
        XCTAssertTrue(zip.media.isEmpty)
        XCTAssertEqual(zip.fallbackText, "📎 subtitles.zip")

        // Verify UTF-16 entity offset shifting when a prefix ("📎 subtitles.zip\n") precedes caption text with emoji.
        var post = TGPost(channel: "demo", msgId: 11, text: zip.fallbackText)
        let caption = "🔥 点击观看 @AV16899 t.me/durov/553"
        let capNS = caption as NSString
        let watchRange = capNS.range(of: "点击观看")
        let mentionRange = capNS.range(of: "@AV16899")
        let urlRange = capNS.range(of: "t.me/durov/553")
        TDLibKitEngine.applyTestCaption(
            captionText: caption,
            entities: [
                (watchRange.location, watchRange.length, .textUrl("https://t.me/AV16899/123")),
                (mentionRange.location, mentionRange.length, .mention),
                (urlRange.location, urlRange.length, .url)
            ],
            into: &post
        )
        let fullNS = post.text as NSString
        XCTAssertEqual(post.textLinks.count, 3)
        XCTAssertEqual(
            fullNS.substring(with: NSRange(location: post.textLinks[0].offset, length: post.textLinks[0].length)),
            "点击观看"
        )
        XCTAssertEqual(post.textLinks[0].url, "https://t.me/AV16899/123")
        XCTAssertEqual(
            fullNS.substring(with: NSRange(location: post.textLinks[1].offset, length: post.textLinks[1].length)),
            "@AV16899"
        )
        XCTAssertEqual(post.textLinks[1].url, "https://t.me/AV16899")
        XCTAssertEqual(
            fullNS.substring(with: NSRange(location: post.textLinks[2].offset, length: post.textLinks[2].length)),
            "t.me/durov/553"
        )
        XCTAssertEqual(post.textLinks[2].url, "https://t.me/durov/553")
        #endif
    }

    // MARK: - 4. TDLib-First TGStore, Single-Post >20MB Upgrade & Invites

    private func waitReady(_ s: TDLibService) async {
        let start = Date()
        while !s.state.isReady, Date().timeIntervalSince(start) < 5 {
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    func testTGStorePrefersTDLibWhenLoggedInEvenWithoutPreviewUnavailable() async throws {
        let engine = TDMockEngine(mode: .ready)
        let tdDir = tempDir.appendingPathComponent("td-ready", isDirectory: true)
        let td = TDLibService(baseDir: tdDir, makeEngine: { engine }, available: true)
        await td.start()
        await waitReady(td)
        XCTAssertTrue(td.state.isReady)

        var webCalls = 0
        let storeDir = tempDir.appendingPathComponent("store-ready", isDirectory: true)
        let store = TGStore(defaults: defaults, cacheDir: storeDir, td: td) { channel, _, _ in
            webCalls += 1
            return TGChannelPage(info: TGChannel(username: channel, title: "Web"), posts: [TGPost(channel: channel, msgId: 1, text: "web")], before: nil)
        }
        // Replace presets with a non-adult public channel whose `previewUnavailable` is nil.
        for c in store.channels { store.remove(c) }
        XCTAssertEqual(store.add("publicsample"), "publicsample")
        XCTAssertNil(store.channel("publicsample")?.previewUnavailable)

        await store.refresh("publicsample")
        XCTAssertEqual(webCalls, 0, "must load via TDLib first when TDLib is logged in")
        XCTAssertEqual(store.backend["publicsample"], .tdlib)
        XCTAssertEqual(store.posts["publicsample"]?.first?.msgId, 300)

        let searched = await store.remoteSearch("示例帖 #299", channel: "publicsample")
        XCTAssertEqual(webCalls, 0, "remoteSearch must also use TDLib first when logged in")
        XCTAssertEqual(searched.posts.map(\.msgId), [299])
    }

    func testTGStoreFallsBackToWebWhenTDLibLoggedOutAndUpgradesLargeVideoPost() async throws {
        let tdDir = tempDir.appendingPathComponent("td-loggedout", isDirectory: true)
        let loggedOutTD = TDLibService(baseDir: tdDir, makeEngine: { TDMockEngine(mode: .session) }, available: true)
        XCTAssertFalse(loggedOutTD.state.isReady)

        var webCalls = 0
        let bigWebPost = TGPost(
            channel: "bigvideochan",
            msgId: 297,
            text: "25MB 大视频",
            media: [TGMedia(kind: .video, thumb: "https://example.org/thumb.jpg", video: nil, duration: 120, link: "https://t.me/bigvideochan/297")]
        )
        let storeDir = tempDir.appendingPathComponent("store-fallback", isDirectory: true)
        let store = TGStore(defaults: defaults, cacheDir: storeDir, td: loggedOutTD) { channel, _, _ in
            webCalls += 1
            return TGChannelPage(info: TGChannel(username: channel, title: "Big Video"), posts: [bigWebPost], before: nil)
        }
        for c in store.channels { store.remove(c) }
        store.add("bigvideochan")

        await store.refresh("bigvideochan")
        XCTAssertEqual(webCalls, 1)
        XCTAssertEqual(store.backend["bigvideochan"], .web)
        let cached = try XCTUnwrap(store.posts["bigvideochan"]?.first)
        XCTAssertNil(cached.media.first?.video)
        XCTAssertNil(TGVideoProvider.series(cached, media: 0, channel: store.channel("bigvideochan")))

        // User logs in to TDLib and taps play on the cached >20MB video -> resolvePost upgrades it to tdfile://.
        let readyEngine = TDMockEngine(mode: .ready)
        let readyTD = TDLibService(baseDir: tempDir.appendingPathComponent("td-upgrade", isDirectory: true), makeEngine: { readyEngine }, available: true)
        await readyTD.start()
        await waitReady(readyTD)

        let maybeResolved = try await readyTD.resolvePost(channel: "bigvideochan", msgId: 297)
        let resolved = try XCTUnwrap(maybeResolved)
        XCTAssertEqual(resolved.media.first?.video, "tdfile://97")
        store.upgradePost(resolved)

        let upgraded = try XCTUnwrap(store.posts["bigvideochan"]?.first { $0.msgId == 297 })
        let series = try XCTUnwrap(TGVideoProvider.series(upgraded, media: 0, channel: store.channel("bigvideochan")))
        XCTAssertEqual(series.page, "tdfile://97")

        // Check invite & join invite contract.
        readyEngine.mockInviteInfo = TDInviteInfo(chatId: 0, title: "VIP 资源群", memberCount: 2048, isChannel: true)
        let invite = try await readyTD.checkInvite("https://t.me/+InviteHash99")
        XCTAssertEqual(invite.title, "VIP 资源群")
        XCTAssertEqual(invite.memberCount, 2048)
        let joined = try await readyTD.joinInvite("https://t.me/+InviteHash99")
        XCTAssertEqual(joined.id, -100_999)
        XCTAssertEqual(readyEngine.joinedInvites, ["https://t.me/+InviteHash99"])
    }
}

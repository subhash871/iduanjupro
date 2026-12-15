import XCTest
@testable import STV

/// 归档 ⇄ 六段映射：键形状、默认排除、规范化 JSON 与 base64 容错。
final class Sync2ArchiveTests: XCTestCase {
    private let sample = Data("x".utf8).base64EncodedString()

    func testSplitProducesExactlySixSegments() throws {
        let segments = try Sync2Archive.split(AppBackup.Archive(appVersion: "test"))
        XCTAssertEqual(Set(segments.keys), Set(Sync2Segment.allCases))
        XCTAssertEqual(segments.count, Sync2Segment.allCases.count)
    }

    func testRoundTripPreservesEveryField() throws {
        let original = try fullArchive()
        let restored = try roundTrip(original)
        XCTAssertEqual(restored.magic, original.magic)
        XCTAssertEqual(restored.version, original.version)
        XCTAssertEqual(restored.appVersion, original.appVersion)
        XCTAssertEqual(restored.defaultsPlistBase64, original.defaultsPlistBase64)
        XCTAssertEqual(restored.pluginsIndexBase64, original.pluginsIndexBase64)
        XCTAssertEqual(restored.androidPrefsBase64, original.androidPrefsBase64)
        XCTAssertEqual(restored.pluginFiles, original.pluginFiles)
        XCTAssertEqual(restored.tvboxFiles, original.tvboxFiles)
        XCTAssertEqual(restored.novelFiles, original.novelFiles)
        XCTAssertEqual(restored.legadoSourcesBase64, original.legadoSourcesBase64)
        XCTAssertEqual(restored.portable?.cmsSites?.map(\.key), ["k1"])
    }

    /// 只有 `pluginFiles` 还原为嵌套目录；`tvboxFiles` / `novelFiles` 的键原样保留（不 nest）。
    func testKeyShapesMatchArchiveFields() throws {
        var archive = AppBackup.Archive(appVersion: "test")
        archive.pluginFiles = ["pid": ["main.js": sample]]
        archive.tvboxFiles = ["repos/main.json": sample]
        archive.novelFiles = ["android-books/a/book.json": sample]
        let restored = try roundTrip(archive)
        XCTAssertEqual(restored.pluginFiles["pid"]?["main.js"], sample, "插件文件保持两段嵌套")
        XCTAssertEqual(restored.tvboxFiles["repos/main.json"], sample, "TVBox 文件键是完整相对路径")
        XCTAssertNil(restored.tvboxFiles["repos"], "TVBox 文件不得嵌套")
        XCTAssertEqual(restored.novelFiles["android-books/a/book.json"], sample)
        XCTAssertNil(restored.novelFiles["android-books"], "小说文件不得嵌套")
    }

    func testExcludedLargeFilesAreNotExported() throws {
        var archive = AppBackup.Archive(appVersion: "test")
        archive.tvboxFiles = ["local/spider.jar": sample, "local/Spider.JAR": sample, "local/config.json": sample]
        archive.novelFiles = ["novel-local.txt": sample, "b1/book.txt": sample]
        let segments = try Sync2Archive.split(archive)
        let tvbox = Set(try Sync2FileSet.decode(try XCTUnwrap(segments[.tvbox])).keys)
        let novels = Set(try Sync2FileSet.decode(try XCTUnwrap(segments[.novels])).keys)
        XCTAssertEqual(tvbox, ["local/config.json"])
        XCTAssertEqual(novels, ["b1/book.txt"])
    }

    func testLegadoInvalidBase64Throws() {
        var archive = AppBackup.Archive(appVersion: "test")
        archive.legadoSourcesBase64 = "not base64 !!"
        XCTAssertThrowsError(try Sync2Archive.split(archive)) { error in
            XCTAssertEqual(error as? Sync2Error, .corrupt("书源字段不是合法 base64"))
        }
    }

    func testEmptyLegadoRestoresAbsentField() throws {
        let restored = try roundTrip(AppBackup.Archive(appVersion: "test"))
        XCTAssertNil(restored.legadoSourcesBase64, "空字节表示字段不存在")
    }

    func testPortableNullWhenAbsent() throws {
        let segments = try Sync2Archive.split(AppBackup.Archive(appVersion: "test"))
        XCTAssertEqual(String(decoding: try XCTUnwrap(segments[.portable]), as: UTF8.self), "null")
        XCTAssertNil(try roundTrip(AppBackup.Archive(appVersion: "test")).portable)
    }

    func testPrefsExcludesOtherSegmentsAndIsCanonical() throws {
        let segments = try Sync2Archive.split(try fullArchive())
        let prefs = String(decoding: try XCTUnwrap(segments[.prefs]), as: UTF8.self)
        for key in ["portable", "pluginFiles", "tvboxFiles", "novelFiles", "legadoSourcesBase64"] {
            XCTAssertFalse(prefs.contains("\"\(key)\""), "prefs 不应包含 \(key)")
        }
        XCTAssertTrue(prefs.contains("\"defaultsPlistBase64\""))
        XCTAssertFalse(prefs.contains("\": "), "规范化 JSON 不含结构空白")
        XCTAssertEqual(prefs, SyncValue(foundation: try JSONSerialization.jsonObject(with: Data(prefs.utf8))).canonicalJSON)
    }

    func testPluginPathsMustBeExactlyTwoLevels() throws {
        var segments = try Sync2Archive.split(AppBackup.Archive(appVersion: "test"))
        segments[.plugins] = try Sync2FileSet.encode(["pid": Data([1])])
        XCTAssertThrowsError(try Sync2Archive.join(segments), "缺少 / 的插件路径必须报错")
        segments[.plugins] = try Sync2FileSet.encode(["a/b/c.js": Data([1])])
        XCTAssertThrowsError(try Sync2Archive.join(segments), "多于两层的插件路径必须报错")
    }

    // MARK: 工具

    private func fullArchive() throws -> AppBackup.Archive {
        var archive = AppBackup.Archive(appVersion: "test 1 (1)")
        let plist: [String: Any] = ["stv.dm.speed": "fast"]
        archive.defaultsPlistBase64 = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).base64EncodedString()
        archive.pluginsIndexBase64 = Data("[]".utf8).base64EncodedString()
        archive.pluginFiles = ["pid": ["main.js": sample, "storage.json": sample]]
        archive.tvboxFiles = ["tvbox_store_v2.json": sample, "repos/main.json": sample]
        archive.novelFiles = ["b1/book.txt": sample, "b1/cover": sample]
        archive.legadoSourcesBase64 = Data(#"[{"bookSourceUrl":"https://a"}]"#.utf8).base64EncodedString()
        archive.androidPrefsBase64 = Data("prefs".utf8).base64EncodedString()
        archive.portable = AppBackup.PortableData(
            cmsSites: [AppBackup.PortableData.CMSSiteItem(key: "k1", name: "n1", api: "https://api")],
            adultUnlocked: true
        )
        return archive
    }

    private func roundTrip(_ archive: AppBackup.Archive) throws -> AppBackup.Archive {
        let segments = try Sync2Archive.split(archive)
        return try AppBackup.decodeArchive(try Sync2Archive.join(segments))
    }
}


/// 压缩层：raw deflate 往返、边解压边限长、损坏输入不崩溃。
final class Sync2CodecTests: XCTestCase {
    func testDeflateRoundTripMatchesV1Flavor() throws {
        let text = Data(String(repeating: "i短剧 sync v2 ", count: 5000).utf8)
        let raw = try Sync2Codec.deflate(text)
        XCTAssertLessThan(raw.count, text.count)
        XCTAssertEqual(try Sync2Codec.inflate(raw, limit: text.count), text)
        XCTAssertEqual(try (raw as NSData).decompressed(using: .zlib) as Data, text, "与 v1 归档同一种 raw deflate")
    }

    func testInflateStopsAtLimitWithoutDecodingEverything() throws {
        let big = Data(repeating: 0x41, count: 2 << 20)
        let raw = try Sync2Codec.deflate(big)
        XCTAssertThrowsError(try Sync2Codec.inflate(raw, limit: 1 << 20)) { error in
            XCTAssertEqual(error as? Sync2Error, .tooLarge("单段超过 1048576 字节"))
        }
        XCTAssertEqual(try Sync2Codec.inflate(raw, limit: big.count).count, big.count)
    }

    func testEmptyDeflateStreamIsValid() throws {
        XCTAssertEqual(try Sync2Codec.inflate(Data([0x03, 0x00]), limit: 16), Data(), "03 00 是合法的空 raw deflate 流")
        XCTAssertEqual(try Sync2Codec.deflate(Data()), Data([0x03, 0x00]))
    }

    func testCorruptDeflateThrowsInsteadOfCrashing() {
        for bytes in [Data(), Data([0x00]), Data([0xFF, 0xFF, 0xFF]), Data("not deflate".utf8)] {
            XCTAssertThrowsError(try Sync2Codec.inflate(bytes, limit: 1 << 20))
        }
    }
}

import XCTest
@testable import STV

/// `IDJS` 文件集容器：排序、路径校验、长度与尾随字节防护（外部数据绝不能崩溃）。
final class Sync2FileSetTests: XCTestCase {
    func testRoundTripKeepsEveryFile() throws {
        let files = ["b/x.js": Data("bee".utf8), "a.json": Data("{}".utf8), "deep/dir/c.txt": Data("c".utf8)]
        let decoded = try Sync2FileSet.decode(Sync2FileSet.encode(files))
        XCTAssertEqual(decoded, files)
    }

    func testEncodingSortsPathsByUTF8Bytes() throws {
        let raw = try Sync2FileSet.encode(["b": Data([0]), "a": Data([1])])
        // 跳过 4 字节头 + 1 字节版本 + 4 字节文件数 + 4 字节路径长度 + 8 字节内容长度
        let firstPathByte = Data(raw.dropFirst(21)).first
        XCTAssertEqual(firstPathByte, UInt8(ascii: "a"), "路径按 UTF-8 字节升序")
    }

    func testEmptySetRoundTrips() throws {
        XCTAssertEqual(try Sync2FileSet.decode(Sync2FileSet.encode([:])), [:])
    }

    func testUnsafePathsAreRejectedOnEncode() {
        for path in ["", "/abs", "a//b", "a/./b", "a/../b", "a\\b", "a\0b"] {
            XCTAssertThrowsError(try Sync2FileSet.encode([path: Data([0])]), "路径 \(path) 必须被拒绝")
        }
    }

    func testTrailingBytesAreRejected() throws {
        var raw = try Sync2FileSet.encode(["a": Data([1])])
        raw.append(0)
        XCTAssertThrowsError(try Sync2FileSet.decode(raw))
    }

    func testDuplicatePathsAreRejected() {
        let raw = container([("a", Data([1])), ("a", Data([2]))])
        XCTAssertThrowsError(try Sync2FileSet.decode(raw))
    }

    func testOversizedContentLengthIsRejectedWithoutCrash() {
        var raw = Data("IDJS".utf8)
        raw.append(2)
        raw.append(contentsOf: [0, 0, 0, 1])
        raw.append(contentsOf: [0, 0, 0, 1])
        raw.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        raw.append(Data("a".utf8))
        XCTAssertThrowsError(try Sync2FileSet.decode(raw))
    }

    func testFileCountAboveLimitIsRejected() {
        var raw = Data("IDJS".utf8)
        raw.append(2)
        raw.append(contentsOf: [0, 0, 0x27, 0x11]) // 10001
        XCTAssertThrowsError(try Sync2FileSet.decode(raw))
    }

    func testUnknownVersionAndHeaderAreRejected() {
        XCTAssertThrowsError(try Sync2FileSet.decode(Data("XXXX".utf8)))
        var wrongVersion = Data("IDJS".utf8)
        wrongVersion.append(3)
        XCTAssertThrowsError(try Sync2FileSet.decode(wrongVersion))
    }

    // MARK: 工具

    private func container(_ entries: [(String, Data)]) -> Data {
        var raw = Data("IDJS".utf8)
        raw.append(2)
        raw.append(contentsOf: bigEndian(UInt64(entries.count), width: 4))
        for (path, content) in entries {
            raw.append(contentsOf: bigEndian(UInt64(path.utf8.count), width: 4))
            raw.append(contentsOf: bigEndian(UInt64(content.count), width: 8))
            raw.append(Data(path.utf8))
            raw.append(content)
        }
        return raw
    }

    private func bigEndian(_ value: UInt64, width: Int) -> [UInt8] {
        (0..<width).reversed().map { UInt8((value >> (UInt64($0) * 8)) & 0xFF) }
    }
}

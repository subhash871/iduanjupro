import XCTest
@testable import STV

/// 三端共用的三方合并用例（`shared/sync/three-way-cases.json`），iOS 引擎必须全部通过。
final class SyncThreeWayCaseTests: XCTestCase {
    private static let expectedCaseCount = 23

    private static var casesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("shared/sync/three-way-cases.json")
    }

    func testSharedCasesAllPass() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.casesURL)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, Self.expectedCaseCount)
        let engine = SyncThreeWay(
            nowMs: try XCTUnwrap((root["nowMs"] as? NSNumber)?.int64Value),
            tombstoneTtlMs: try XCTUnwrap((root["tombstoneTtlMs"] as? NSNumber)?.int64Value),
            tombstoneLimit: try XCTUnwrap(root["tombstoneLimit"] as? Int)
        )
        var passed = 0
        for testCase in cases {
            let name = testCase["name"] as? String ?? "?"
            let merged = engine.merge(local: doc(testCase["local"]), base: base(testCase["base"]), remote: doc(testCase["remote"]))
            let expected = SyncValue(foundation: testCase["expected"] ?? NSNull()).canonicalJSON
            let actual = Self.outputShape(merged).canonicalJSON
            XCTAssertEqual(actual, expected, "用例 \(name) 不一致")
            if actual == expected { passed += 1 }
        }
        XCTAssertEqual(passed, Self.expectedCaseCount, "通过 \(passed)/\(cases.count)")
    }

    func testCanonicalJSONSortsKeysAndNormalizesIntegralDoubles() {
        let value = SyncValue.object(["b": .double(2.0), "a": .array([.string("x\n\"y\""), .bool(true), .null])])
        XCTAssertEqual(value.canonicalJSON, #"{"a":["x\n\"y\"",true,null],"b":2}"#)
        XCTAssertTrue(SyncValue.same(.int(2), .double(2.0)))
        let reordered = SyncValue.object(["a": .array([.string("x\n\"y\""), .bool(true), .null]), "b": .int(2)])
        XCTAssertEqual(value.sha256, reordered.sha256)
        XCTAssertEqual(value.sha256.count, 64)
    }

    func testCanonicalJSONExpandsExponentsToPlainDecimal() {
        XCTAssertEqual(SyncValue.double(1e-7).canonicalJSON, "0.0000001")
        XCTAssertEqual(SyncValue.double(-1e-7).canonicalJSON, "-0.0000001")
        XCTAssertEqual(SyncValue.double(1e20).canonicalJSON, "100000000000000000000")
        XCTAssertEqual(SyncValue.double(1.5e-8).canonicalJSON, "0.000000015")
        XCTAssertEqual(SyncValue.double(2.5e16).canonicalJSON, "25000000000000000")
    }

    func testTombstoneLimitKeepsNewest() {
        let engine = SyncThreeWay(nowMs: 1_000, tombstoneTtlMs: 1_000, tombstoneLimit: 2)
        var remote = SyncDoc()
        remote.tombstones = ["cmsSites": ["a": 10, "b": 30, "c": 20]]
        let merged = engine.merge(local: SyncDoc(), base: SyncBase(hashing: SyncDoc()), remote: remote)
        XCTAssertEqual(merged.tombstones, ["cmsSites": ["b": 30, "c": 20]])
    }

    func testBaseStoreTreatsTargetMismatchAsNoBase() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-base-\(UUID().uuidString).json")
        let store = SyncBaseStore(fileURL: url)
        defer { store.remove() }
        var doc = SyncDoc()
        doc.groups["prefs"] = SyncGroup(isComplete: true, values: ["speed": .int(2)])
        try store.save(SyncBase(hashing: doc), target: "a")
        XCTAssertEqual(store.load(target: "a"), SyncBase(hashing: doc))
        XCTAssertNil(store.load(target: "b"))
        store.remove()
        XCTAssertNil(store.load(target: "a"))
    }

    // MARK: 工具

    private func doc(_ raw: Any?) -> SyncDoc {
        SyncDoc(json: raw as? [String: Any] ?? [:])
    }

    private func base(_ raw: Any?) -> SyncBase? {
        guard let json = raw as? [String: Any] else { return nil }
        return SyncBase(hashing: SyncDoc(json: json))
    }

    /// 用例 `expected` 的形状：`{ groups: {g: values}, collections, tombstones }`。
    static func outputShape(_ doc: SyncDoc) -> SyncValue {
        let groups = doc.groups.mapValues { SyncValue.object($0.values) }
        let collections = doc.collections.mapValues { items in SyncValue.object(items.mapValues(SyncValue.object)) }
        let tombstones = doc.tombstones.mapValues { entries in SyncValue.object(entries.mapValues(SyncValue.int)) }
        return .object(["groups": .object(groups), "collections": .object(collections), "tombstones": .object(tombstones)])
    }
}

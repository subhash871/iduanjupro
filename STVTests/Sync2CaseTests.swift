import XCTest
@testable import STV

/// 三端共用传输规划用例（`shared/sync/sync-v2-cases.json`）：
/// 哈希 token 映射为 token 的 SHA-256，`bytes` 固定为 token 的 UTF-8 长度。
final class Sync2CaseTests: XCTestCase {
    private static let expectedCaseCount = 6

    private static var casesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("shared/sync/sync-v2-cases.json")
    }

    func testSharedCasesAllPass() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.casesURL)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(Sync2Segment.allCases.map(\.rawValue), root["segmentNames"] as? [String])
        XCTAssertEqual(cases.count, Self.expectedCaseCount, "共用用例条数与规格不符")
        for testCase in cases {
            let name = try XCTUnwrap(testCase["name"] as? String)
            switch name {
            case "two-generations-delete-only-orphans": try checkGenerations(testCase, name)
            case "default-excludes-large-local-content": try checkExclusions(testCase, name)
            case "manifest-missing-reads-v1": try checkV1Fallback(testCase, name)
            default: try checkPlan(testCase, name)
            }
        }
    }

    func testCanonicalCasesMatchSharedGolden() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.casesURL)) as? [String: Any])
        let cases = try XCTUnwrap(root["canonicalCases"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for testCase in cases {
            let name = testCase["name"] as? String ?? "?"
            let expected = try XCTUnwrap(testCase["expected"] as? String)
            let actual = SyncValue(foundation: testCase["value"] ?? NSNull()).canonicalJSON
            XCTAssertEqual(actual, expected, "用例 \(name) 的规范化 JSON 不一致")
        }
    }

    // MARK: 用例类型

    private func checkPlan(_ testCase: [String: Any], _ name: String) throws {
        let plan = Sync2Planner.plan(remote: infos(testCase["remote"]),
                                     local: infos(testCase["local"]),
                                     cached: Set((testCase["cached"] as? [String] ?? []).map(Self.sha)))
        XCTAssertEqual(plan.uploads.map(\.rawValue), testCase["expectedUpload"] as? [String] ?? [], "用例 \(name) 上传段不一致")
        XCTAssertEqual(plan.downloads.map(\.rawValue), testCase["expectedDownload"] as? [String] ?? [], "用例 \(name) 下载段不一致")
        XCTAssertEqual(plan.manifestPut, testCase["expectedManifestPut"] as? Bool ?? true, "用例 \(name) manifest 判定不一致")
    }

    private func checkV1Fallback(_ testCase: [String: Any], _ name: String) throws {
        XCTAssertEqual(testCase["manifestStatus"] as? Int, 404)
        XCTAssertEqual(testCase["expectedRead"] as? String, "v1")
        let local = Sync2Segment.allCases.reduce(into: [Sync2Segment: Sync2SegmentInfo]()) { out, segment in
            out[segment] = Self.info("v1-\(segment.rawValue)")
        }
        let plan = Sync2Planner.plan(remote: nil, local: local, cached: [])
        XCTAssertEqual(plan.uploads.map(\.rawValue), testCase["expectedUpload"] as? [String] ?? [], "用例 \(name) 上传段不一致")
        XCTAssertTrue(plan.manifestPut, "用例 \(name) 首次创建必须写 manifest")
    }

    private func checkGenerations(_ testCase: [String: Any], _ name: String) throws {
        let previous = try XCTUnwrap(infos(testCase["previous"]))
        let current = try XCTUnwrap(infos(testCase["remote"]))
        let merged = try XCTUnwrap(infos(testCase["local"]))
        let deleted = Set(Sync2Planner.blobsToDelete(previous: previous, current: current, merged: merged))
        let expectedDeleted = Set((testCase["expectedDeletedTokens"] as? [String] ?? []).map(Self.sha))
        XCTAssertEqual(deleted, expectedDeleted, "用例 \(name) 回收集合不一致")
        let retained = Set((testCase["expectedRetainedTokens"] as? [String] ?? []).map(Self.sha))
        XCTAssertTrue(retained.isDisjoint(with: deleted), "用例 \(name) 删掉了仍被引用的段")
    }

    private func checkExclusions(_ testCase: [String: Any], _ name: String) throws {
        var archive = AppBackup.Archive(appVersion: "case")
        let sample = Data("x".utf8).base64EncodedString()
        archive.tvboxFiles = (testCase["tvboxPaths"] as? [String] ?? []).reduce(into: [:]) { $0[$1] = sample }
        archive.novelFiles = (testCase["novelPaths"] as? [String] ?? []).reduce(into: [:]) { $0[$1] = sample }
        let segments = try Sync2Archive.split(archive)
        let tvbox = Set(try Sync2FileSet.decode(try XCTUnwrap(segments[.tvbox])).keys)
        let novels = Set(try Sync2FileSet.decode(try XCTUnwrap(segments[.novels])).keys)
        XCTAssertEqual(tvbox, Set(testCase["expectedTvboxPaths"] as? [String] ?? []), "用例 \(name) TVBox 段路径不一致")
        XCTAssertEqual(novels, Set(testCase["expectedNovelPaths"] as? [String] ?? []), "用例 \(name) 小说段路径不一致")
    }

    // MARK: 适配

    private func infos(_ raw: Any?) -> [Sync2Segment: Sync2SegmentInfo]? {
        guard let map = raw as? [String: String] else { return nil }
        var out: [Sync2Segment: Sync2SegmentInfo] = [:]
        for (name, token) in map {
            guard let segment = Sync2Segment(rawValue: name) else { continue }
            out[segment] = Self.info(token)
        }
        return out
    }

    private static func info(_ token: String) -> Sync2SegmentInfo {
        Sync2SegmentInfo(sha256: sha(token), bytes: Data(token.utf8).count)
    }

    private static func sha(_ token: String) -> String {
        Sync2Codec.sha256(Data(token.utf8))
    }
}

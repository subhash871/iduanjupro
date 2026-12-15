import XCTest
@testable import STV

final class AppUpdaterTests: XCTestCase {
    private func makeReleaseJSON(
        tag: String,
        ipa: Bool = true,
        draft: Bool = false
    ) -> String {
        let asset = ipa
            ? #"{"name":"iDuanJu-\#(tag).ipa","size":20971520,"digest":"sha256:AABBCC","browser_download_url":"https://github.com/my-name-is-alan/iDuanJu/releases/download/\#(tag)/iDuanJu-\#(tag).ipa"}"#
            : #"{"name":"iDuanJu-\#(tag).apk","size":1024,"browser_download_url":"https://github.com/my-name-is-alan/iDuanJu/releases/download/\#(tag)/iDuanJu.apk"}"#
        return """
        {"tag_name":"\(tag)","name":"i短剧 \(tag)","draft":\(draft ? "true" : "false"),"prerelease":false,"body":"### 更新\\n- **支持更新检测**\\n\\n### 校验\\n```\\nsha256\\n```","html_url":"https://github.com/my-name-is-alan/iDuanJu/releases/tag/\(tag)","assets":[\(asset)]}
        """
    }

    func testParseAndCompareVersions() {
        XCTAssertEqual(AppReleaseInfo.parseVersion("v1.0.19-release"), [1, 0, 19])
        XCTAssertEqual(AppReleaseInfo.parseVersion("1.2.3"), [1, 2, 3])
        XCTAssertNil(AppReleaseInfo.parseVersion("release-only"))
        XCTAssertEqual(AppReleaseInfo.compare([1, 0, 19], [1, 0, 18]), 1)
        XCTAssertEqual(AppReleaseInfo.compare([1, 0], [1, 0, 0]), 0)
        XCTAssertEqual(AppReleaseInfo.compare([1, 0, 9], [1, 0, 10]), -1)
    }

    func testNewestIOSFiltersDraftAndroidAndRequiresIPA() {
        let payload = "[" + [
            makeReleaseJSON(tag: "v1.0.21-android", ipa: true),
            makeReleaseJSON(tag: "v1.0.20", ipa: false),
            makeReleaseJSON(tag: "v1.0.22", ipa: true, draft: true),
            makeReleaseJSON(tag: "v1.0.19-release", ipa: true),
            makeReleaseJSON(tag: "v1.0.18", ipa: true),
        ].joined(separator: ",") + "]"
        let latest = AppReleaseInfo.newestIOS(from: Data(payload.utf8))
        XCTAssertEqual(latest?.tag, "v1.0.19-release")
        XCTAssertEqual(latest?.versionName, "1.0.19")
        XCTAssertEqual(latest?.sha256, "aabbcc")
        XCTAssertEqual(AppReleaseInfo.plainNotes(latest?.notes ?? ""), "更新\n- 支持更新检测")
    }

    func testMirrorPrefixValidationAndRewrite() throws {
        XCTAssertNil(try AppReleaseInfo.normalizeMirrorPrefix("   "))
        XCTAssertEqual(try AppReleaseInfo.normalizeMirrorPrefix("https://gh-proxy.com/#"), "https://gh-proxy.com/")
        XCTAssertThrowsError(try AppReleaseInfo.normalizeMirrorPrefix("http://gh-proxy.com/"))
        XCTAssertThrowsError(try AppReleaseInfo.normalizeMirrorPrefix("https://127.0.0.1/"))
        XCTAssertThrowsError(try AppReleaseInfo.normalizeMirrorPrefix("https://user:pass@gh-proxy.com/"))

        XCTAssertEqual(
            AppReleaseInfo.applyMirror("https://api.github.com/repos/my-name-is-alan/iDuanJu/releases", mirrorPrefix: "https://gh-proxy.com/"),
            "https://gh-proxy.com/https://api.github.com/repos/my-name-is-alan/iDuanJu/releases"
        )
        XCTAssertEqual(
            AppReleaseInfo.applyMirror("https://example.com/file.ipa", mirrorPrefix: "https://gh-proxy.com/"),
            "https://example.com/file.ipa"
        )
    }

    @MainActor
    func testAutoCheckRespectsToggleThrottleAndIgnoreWhileManualAlwaysChecks() async {
        let suiteName = "AppUpdaterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let payload = Data(("[" + makeReleaseJSON(tag: "v1.0.19") + "]").utf8)
        var fetchCount = 0
        var now: TimeInterval = 100_000

        let updater = AppUpdater(
            defaults: defaults,
            currentVersionProvider: { "1.0.18" },
            nowProvider: { now },
            fetcher: { _ in
                fetchCount += 1
                return (payload, 200)
            }
        )

        XCTAssertTrue(updater.autoCheckEnabled)

        // Turning off auto-check prevents any network request at launch.
        updater.setAutoCheckEnabled(false)
        await updater.autoCheck()
        XCTAssertEqual(fetchCount, 0)
        XCTAssertNil(updater.offer)

        // Manual check still works even when auto-check is turned off.
        let manualMsg = await updater.manualCheck()
        XCTAssertNil(manualMsg)
        XCTAssertEqual(fetchCount, 1)
        XCTAssertEqual(updater.offer?.tag, "v1.0.19")

        // Ignoring this release suppresses future auto-check prompts for the same tag.
        updater.ignore(updater.offer!)
        XCTAssertNil(updater.offer)
        updater.setAutoCheckEnabled(true)

        // Throttled within 6h window: no fetch.
        now += 60
        await updater.autoCheck()
        XCTAssertEqual(fetchCount, 1)

        // After 6h window: fetches, but skips ignored tag.
        now += AppUpdater.autoInterval + 10
        await updater.autoCheck()
        XCTAssertEqual(fetchCount, 2)
        XCTAssertNil(updater.offer)

        // Manual check still presents ignored tag when user explicitly taps 检查更新.
        let manualAgain = await updater.manualCheck()
        XCTAssertNil(manualAgain)
        XCTAssertEqual(fetchCount, 3)
        XCTAssertEqual(updater.offer?.tag, "v1.0.19")
    }
}

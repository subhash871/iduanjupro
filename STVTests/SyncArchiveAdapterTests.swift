import XCTest
@testable import STV

/// iOS 适配层：归档 → 文档、合并结果写回 R'、待删条目，以及归档解码容错。
final class SyncArchiveAdapterTests: XCTestCase {
    private typealias Portable = AppBackup.PortableData
    private static let nowMs: Int64 = 1_800_000_000_000
    private static let olderTombstoneMs: Int64 = 1_799_000_000_000

    // MARK: 原生设置

    func testLocalDefaultsChangeSurvivesAndRemoteChangeIsPulled() throws {
        let base = archive(defaults: ["stv.player.rate": 1.0, "stv.dm.opacity": 0.85, "stv.sources.lock": false])
        let local = archive(defaults: ["stv.player.rate": 2.0, "stv.dm.opacity": 0.85, "stv.sources.lock": true])
        let remote = archive(defaults: ["stv.player.rate": 1.0, "stv.dm.opacity": 0.5, "stv.sources.lock": false])
        let (restored, removals) = try plan(local: local, base: base, remote: remote)
        let plist = try XCTUnwrap(SyncArchiveDoc.defaultsPlist(restored))
        XCTAssertEqual(plist["stv.player.rate"] as? Double, 2.0, "本机改过的设置不能被云端旧值覆盖")
        XCTAssertEqual(plist["stv.dm.opacity"] as? Double, 0.5, "只有云端改了的设置照常拉下来")
        XCTAssertEqual(plist["stv.sources.lock"] as? Bool, true, "本机刚开启的成人锁不能被云端旧值关掉")
        XCTAssertTrue(removals.isEmpty)
    }

    func testLocallyRemovedKeyStaysRemovedAndRemoteRemovalApplies() throws {
        let base = archive(defaults: ["stv.tg.mode": "fold", "stv.dm.blockWords": "a"])
        let local = archive(defaults: ["stv.dm.blockWords": "a"])
        let remote = archive(defaults: ["stv.tg.mode": "fold"])
        let (restored, removals) = try plan(local: local, base: base, remote: remote)
        let plist = SyncArchiveDoc.defaultsPlist(restored) ?? [:]
        XCTAssertNil(plist["stv.tg.mode"], "本机删除的键不被写回")
        XCTAssertNil(plist["stv.dm.blockWords"], "云端完整快照里删除的键本机跟着删")
        XCTAssertEqual(removals.defaultsKeys, ["stv.dm.blockWords"])
    }

    func testDeviceLocalAndPortableBackedKeysStayOutOfDefaultsGroup() throws {
        let remote = archive(defaults: ["stv.player.engine": "mpv", "stv.cms.sites": Data("[]".utf8), "stv.progress": Data("{}".utf8), "stv.dm.speed": "fast"])
        let doc = SyncArchiveDoc.extract(remote)
        XCTAssertEqual(doc.groups[SyncArchiveDoc.GroupName.defaults]?.values.keys.sorted(), ["stv.dm.speed"])
        let (restored, _) = try plan(local: archive(defaults: [:]), base: nil, remote: remote)
        let plist = SyncArchiveDoc.defaultsPlist(restored) ?? [:]
        XCTAssertNil(plist["stv.player.engine"], "设备本地键不导入")
        XCTAssertNil(plist["stv.cms.sites"], "采集站只认 portable 一个来源")
        XCTAssertNotNil(plist["stv.progress"], "按时间戳合并的键交给原有逻辑")
        XCTAssertEqual(plist["stv.dm.speed"] as? String, "fast")
    }

    // MARK: portable

    func testSwitchTurnedOffLocallyIsNotReopened() throws {
        let base = archive(home: Portable.HomePrefs(showTVBoxTab: true, adultChannels: true), adultUnlocked: true)
        let local = archive(home: Portable.HomePrefs(showTVBoxTab: true, adultChannels: false), adultUnlocked: false)
        let remote = archive(home: Portable.HomePrefs(showTVBoxTab: false, adultChannels: true), adultUnlocked: true)
        let (restored, _) = try plan(local: local, base: base, remote: remote)
        XCTAssertEqual(restored.portable?.homePrefs?.adultChannels, false, "本机关掉的成人频道开关不能被重新打开")
        XCTAssertEqual(restored.portable?.adultUnlocked, false, "本机关掉的黄果开关不能被重新打开")
        XCTAssertEqual(restored.portable?.homePrefs?.showTVBoxTab, false, "云端改的 Tab 开关照常拉下来")
    }

    func testHomeOrderResetOnOtherDevicePropagates() throws {
        let custom = Portable.HomePrefs(homeOrder: ["a", "b"], homeHidden: ["c"])
        let reset = Portable.HomePrefs(homeOrder: [], homeHidden: [])
        let (restored, _) = try plan(local: archive(home: custom, adultUnlocked: false), base: archive(home: custom, adultUnlocked: false),
                                     remote: archive(home: reset, adultUnlocked: false))
        XCTAssertEqual(restored.portable?.homePrefs?.homeOrder, [], "对端「恢复默认排序」要同步过来")
        XCTAssertEqual(restored.portable?.homePrefs?.homeHidden, [])
    }

    func testRemoteTombstoneDeletesCMSSiteAndLocalDeletionWritesTombstone() throws {
        let sites = [cms("a"), cms("b")]
        let subs = [Portable.PluginSubItem(url: "https://s1"), Portable.PluginSubItem(url: "https://s2")]
        let base = archive(cms: sites, subs: subs)
        let local = archive(cms: sites, subs: [subs[0]])
        var remote = archive(cms: [cms("a")], subs: subs)
        remote.portable?.configTombstones = ["cmsSites": ["b": Self.olderTombstoneMs]]
        let (restored, removals) = try plan(local: local, base: base, remote: remote)
        XCTAssertEqual(restored.portable?.cmsSites?.map(\.key), ["a"])
        XCTAssertEqual(removals.ids(in: SyncArchiveDoc.CollectionName.cmsSites), ["b"])
        XCTAssertEqual(restored.portable?.pluginSubscriptions?.map(\.url), ["https://s1"])
        XCTAssertEqual(restored.portable?.configTombstones?["cmsSites"]?["b"], Self.olderTombstoneMs)
        XCTAssertEqual(restored.portable?.configTombstones?["pluginSubscriptions"]?["https://s2"], Self.nowMs)
    }

    func testPluginBundleFieldMergeKeepsLocalDisableAndRemoteScript() throws {
        let item = Portable.PluginBundleItem(id: "p1", enabled: true, bundleText: "v1")
        var localItem = item
        localItem.enabled = false
        var remoteItem = item
        remoteItem.bundleText = "v2"
        remoteItem.cookies = [Portable.PortableCookie(name: "c", value: "1", domain: "x", path: "/", secure: true)]
        let (restored, _) = try plan(local: archive(bundles: [localItem]), base: archive(bundles: [item]), remote: archive(bundles: [remoteItem]))
        let merged = try XCTUnwrap(restored.portable?.pluginBundles?.first)
        XCTAssertEqual(merged.enabled, false)
        XCTAssertEqual(merged.bundleText, "v2")
        XCTAssertEqual(merged.cookies?.first?.name, "c", "cookies 不参与比较，原样带上云端的")
    }

    func testPluginBundleClearedSettingsAndDomainsPropagate() throws {
        let baseItem = Portable.PluginBundleItem(id: "p1", enabled: true, bundleText: "v1", storageJson: "{\"k\":1}", settings: ["q": "1080"], extraDomains: ["a.example"])
        let remoteItem = Portable.PluginBundleItem(id: "p1", enabled: true, bundleText: "v1", storageJson: "", settings: [:], extraDomains: [])
        let (restored, _) = try plan(local: archive(bundles: [baseItem]), base: archive(bundles: [baseItem]), remote: archive(bundles: [remoteItem]))
        let merged = try XCTUnwrap(restored.portable?.pluginBundles?.first)
        XCTAssertEqual(merged.settings, [:], "对端清空非 secret 设置要同步为显式空字典")
        XCTAssertEqual(merged.extraDomains, [], "对端清空 extraDomains 要同步为空数组")
        XCTAssertEqual(merged.storageJson, "", "对端清空 storageJson 要同步为空字符串")
    }

    func testMixedCaseTGChannelOrderAndRemovalIDs() throws {
        let zChan = Portable.TGChannelItem(username: "ZebraChan", title: "Z", isAdult: false)
        let aChan = Portable.TGChannelItem(username: "AlphaChan", title: "A", isAdult: false)
        let dropChan = Portable.TGChannelItem(username: "DropMeChan", title: "D", isAdult: false)
        var base = AppBackup.Archive(appVersion: "test")
        base.portable = Portable(tgChannels: [zChan, aChan, dropChan])
        var remote = AppBackup.Archive(appVersion: "test")
        remote.portable = Portable(tgChannels: [zChan, aChan], configTombstones: ["tgChannels": ["dropmechan": Self.olderTombstoneMs]])
        let (restored, removals) = try plan(local: base, base: base, remote: remote)
        XCTAssertEqual(restored.portable?.tgChannels?.map(\.username), ["ZebraChan", "AlphaChan"], "混合大小写频道要保持原有顺序")
        XCTAssertEqual(removals.ids(in: SyncArchiveDoc.CollectionName.tgChannels), ["dropmechan"])
    }

    func testTVBoxStateMergesReposAndKeepsLocalLatency() throws {
        let repos: [[String: Any]] = [["id": "r1", "name": "R1", "url": "https://r1"], ["id": "r2", "name": "R2", "url": "https://r2"]]
        let base = archive(tvbox: ["repos": repos, "active": "r1", "latency": [String: Int]()])
        let local = archive(tvbox: ["repos": repos, "active": "r2", "latency": ["r1": 120]])
        var remote = archive(tvbox: ["repos": [repos[0]], "active": "r1", "latency": ["r1": 999]])
        remote.portable?.configTombstones = ["tvboxRepos": ["r2": Self.olderTombstoneMs]]
        let (restored, removals) = try plan(local: local, base: base, remote: remote)
        let state = try XCTUnwrap(SyncArchiveDoc.tvboxState(restored))
        XCTAssertEqual((state["repos"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["r1"], "云端删除记录生效")
        XCTAssertEqual(removals.ids(in: SyncArchiveDoc.CollectionName.tvboxRepos), ["r2"])
        XCTAssertEqual(state["active"] as? String, "r2", "本机切换的配置保留")
        XCTAssertEqual((state["latency"] as? [String: Int])?["r1"], 120, "测速结果只属于本机")
    }

    // MARK: 解码容错

    func testDesktopMusicFavoritesDoNotFailWholeArchive() throws {
        let valid: [String: Any] = ["id": "t1", "source": "netease", "sourceTrackId": "1", "title": "A", "artist": "B",
                                    "album": "C", "coverURL": "", "durationSec": 1.5]
        let desktop: [String: Any] = ["id": "t2", "title": "桌面端格式"]
        let json: [String: Any] = [
            "magic": AppBackup.magicString, "version": 1, "createdAt": 0, "appVersion": "desktop",
            "portable": [
                "cmsSites": [["key": "k", "name": "n", "api": "https://api"]],
                "music": ["favorites": [valid, desktop], "playlists": [["id": "p", "name": "n", "subtitle": "", "createdAtMs": 1, "tracks": [desktop, valid]]]]
            ] as [String: Any]
        ]
        let decoded = try AppBackup.decodeArchive(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.portable?.music?.favorites?.map(\.id), ["t1"])
        XCTAssertEqual(decoded.portable?.music?.playlists?.first?.tracks.map(\.id), ["t1"])
        XCTAssertEqual(decoded.portable?.cmsSites?.first?.key, "k", "其余字段不受影响")
    }

    // MARK: 工具

    private func plan(local: AppBackup.Archive, base: AppBackup.Archive?, remote: AppBackup.Archive) throws -> (AppBackup.Archive, SyncRemovals) {
        let baseData = try base.map { try AppBackup.encodeArchive($0) }
        let hashed = try baseData.map { SyncBase(hashing: SyncArchiveDoc.extract(try AppBackup.decodeArchive($0))) }
        let plan = try WebDAVSync.makePlan(local: AppBackup.encodeArchive(local), remote: AppBackup.encodeArchive(remote), base: hashed, nowMs: Self.nowMs)
        return (try AppBackup.decodeArchive(plan.restoreData), plan.removals)
    }

    private func archive(defaults: [String: Any]) -> AppBackup.Archive {
        var out = AppBackup.Archive(appVersion: "test")
        out.portable = Portable()
        if let data = try? PropertyListSerialization.data(fromPropertyList: defaults, format: .binary, options: 0) {
            out.defaultsPlistBase64 = data.base64EncodedString()
        }
        return out
    }

    private func archive(home: Portable.HomePrefs, adultUnlocked: Bool) -> AppBackup.Archive {
        var out = AppBackup.Archive(appVersion: "test")
        out.portable = Portable(homePrefs: home, adultUnlocked: adultUnlocked)
        return out
    }

    private func archive(cms: [Portable.CMSSiteItem] = [], subs: [Portable.PluginSubItem] = [], bundles: [Portable.PluginBundleItem] = []) -> AppBackup.Archive {
        var out = AppBackup.Archive(appVersion: "test")
        out.portable = Portable(cmsSites: cms, pluginSubscriptions: subs, pluginBundles: bundles)
        return out
    }

    private func archive(tvbox state: [String: Any]) -> AppBackup.Archive {
        var out = AppBackup.Archive(appVersion: "test")
        out.portable = Portable()
        if let data = try? JSONSerialization.data(withJSONObject: state) {
            out.tvboxFiles[SyncArchiveDoc.tvboxStateFile] = data.base64EncodedString()
        }
        return out
    }

    private func cms(_ key: String) -> Portable.CMSSiteItem {
        Portable.CMSSiteItem(key: key, name: key.uppercased(), api: "https://\(key).example/api", enabled: true)
    }
}

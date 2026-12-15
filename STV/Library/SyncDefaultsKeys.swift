import Foundation

/// iOS `UserDefaults` 键在 WebDAV 同步中的归属。
enum SyncDefaultsKeys {
    /// 只属于本机的键：不导出，也不导入（设备 ID、播放内核、引导页、下载与登录会话）。
    static let deviceLocalKeys: Set<String> = [
        "stv.downloads",
        "stv.tdlib.loggedIn",
        "stv.danmaku.did", "stv.danmaku.iid",
        "stv.music.client.deviceid",
        "stv.music.qq.qimei36", "stv.music.qq.qimei36.ts",
        "stv.hg.purePlayerDevice",
        "stv.player.engine",
        "stv.onboarding.done",
        "stv.manga.offline"
    ]
    /// 以这些前缀开头的键同样只属于本机：WebDAV 凭据、红果登录（走 `portable.hongguoAccount`）、
    /// 与本机 Cloudflare 验证绑定的 UA。
    static let deviceLocalPrefixes = ["stv.webdav.", "stv.hg.web.", "stv.site.ua."]

    /// 已按时间戳或自有规则合并的键：不参与三方合并，恢复时交给原有合并逻辑。
    static let selfMergingKeys: Set<String> = [
        "stv.progress", "stv.progressMeta",
        "stv.favorites", "stv.favoritesMeta",
        "stv.searchHistory", "stv.searchHistoryMeta",
        "stv.manga.favorites", "stv.manga.favMeta",
        "stv.manga.progress", "stv.manga.progressMeta",
        "stv.novel.books", "stv.novel.progress", "stv.novel.readTime", "stv.novel.meta",
        "stv.music.favorites", "stv.music.recents", "stv.music.playlists", "stv.music.nas",
        "stv.music.sources", "stv.music.syncMeta",
        "stv.contentFilter.cjk", "stv.contentFilter.latin", "stv.contentFilter.nonConsent", "stv.contentFilter.updatedAt",
        "stv.legado.state", "stv.legado.cookies.v1", "stv.legado.vars",
        "stv.plugin.account.profiles"
    ]

    /// `portable.homePrefs` 字段 → 对应的本机键。
    static let homePrefsKeys: [String: String] = [
        "homeOrder": "stv.home.sourceOrder",
        "homeHidden": "stv.home.hiddenSources",
        "homeAliases": "stv.home.sourceAliases",
        "pinnedSearchSources": "stv.search.pinnedSources",
        "showChannelsTab": "stv.home.showChannels",
        "showMangaTab": "stv.home.showManga",
        "showNovelTab": "stv.home.showNovel",
        "showMusicTab": "stv.home.showMusic",
        "showTVBoxTab": "stv.home.showTVBox",
        "enableCMS": "stv.sources.enableCMS",
        "adultChannels": "stv.sources.adultChannels",
        "adultManga": "stv.sources.adultManga"
    ]

    /// `portable` 顶层标量（分组 `portable`）→ 对应的本机键。
    static let portableScalarKeys: [String: String] = [
        "adultUnlocked": "stv.sources.huangguo",
        "adStripEnabled": HLSAdFilter.defaultsKey,
        "music.preferLXSource": "stv.music.lx.prefer"
    ]

    /// 同时出现在 portable 段的键：同步恢复只认 portable，原生段里的副本不再导入。
    static let portableBackedKeys: Set<String> = Set(homePrefsKeys.values)
        .union(portableScalarKeys.values)
        .union(["stv.home.folders", "stv.cms.sites", "stv.plugins.subscriptions", "stv.tg.channels"])

    static func isDeviceLocal(_ key: String) -> Bool {
        deviceLocalKeys.contains(key) || deviceLocalPrefixes.contains { key.hasPrefix($0) }
    }

    /// 参与三方合并（分组 `ios:defaults`）的键。
    static func isThreeWay(_ key: String) -> Bool {
        !isDeviceLocal(key) && !selfMergingKeys.contains(key) && !portableBackedKeys.contains(key)
    }
}

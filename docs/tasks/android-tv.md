# Android TV 正式端实现计划（M0）

> 依据：`docs/ANDROID-TV-HANDOFF.md`（下称「开发说明」）与 `prototypes/android-tv/`。本文件是后续 M1–M6 的施工图；实现与计划不一致处，在最终报告中说明。

## 1. 范围与原则

- 同一个 APK：新增 `TvActivity`（`app.iduanju`），代码全部放在 `app.iduanju.ui.tv`，手机端 `MainActivity`、`RootScreen` 不动。
- 界面用 Compose + `androidx.tv:tv-material:1.0.0`（与 Compose BOM `2024.12.01` / Compose 1.7.6 兼容）；列表用 foundation `LazyRow` / `LazyColumn`，不用已废弃的 `TvLazy*`。
- 数据层全部复用：`IdjApp.instance.{settings,library,plugins,cms,webdav}`、`PluginVideo`、`Catalog`、`LibraryStore`、`PlayerSession`、`WebDAVSync`。唯一重构是首页数据层抽成 `HomeFeedState`（§7）。
- 原型是交互与视觉标准：testTag 一律沿用原型的焦点 key；`TvMainPathTest` / `TvSyncFlowTest` 与原型的两份键盘测试逐步对应。
- 代码规范：Kotlin 函数 ≤20 行、类 ≤200 行、文件 ≤300 行、嵌套 ≤3 层；不用 `!!`；注释中文、标识符英文；不留注释掉的代码。

## 2. 包结构与文件清单

```
android/app/src/main/AndroidManifest.xml               uses-feature(leanback / touchscreen, required=false)、TvActivity(LEANBACK_LAUNCHER)、android:banner
android/app/src/main/res/drawable-xhdpi/tv_banner.png  320×180 电视横幅
android/app/src/main/res/values/themes.xml             新增 Theme.Idj.Tv（Leanback 深色、无标题栏）
android/app/build.gradle.kts                           + androidx.tv:tv-material、androidTestImplementation mockwebserver

app/src/main/java/app/iduanju/ui/tv/
  TvActivity.kt            Activity 入口：横屏、全屏、keepScreenOn；setContent { TvApp() }
  TvApp.kt                 根组合：TvTheme(dark) + TvRoot
  TvRoot.kt                Row(侧栏 + NavHost) + 弹层宿主 + Toast；BackHandler 分发
  TvRoutes.kt              路由常量：tv-home / tv-search / tv-discover / tv-mine / history / favorites / collection / sources / sync；detail 与 player 复用 ui/Routes.kt
  TvNavHost.kt             NavHost：一级 Tab 用 saveState / restoreState；二级页压栈
  TvRail.kt                侧栏：搜索 / 首页 / 找剧 / 我的（rail:<name>）
  TvBack.kt                返回层级：弹层 → 播放控件 → 播放器 → 上一页 → 侧栏 → 首页（再按一次退出）
  TvAutoSync.kt            启动与切后台时 webdav.autoSyncIfNeeded()
  TvKeys.kt                KeyEvent → TvKey（方向 / OK / 返回 / 媒体键）映射

  focus/TvFocusable.kt     Modifier.tvFocus(key, zone, …)：focusable + testTag(key) + bounds 上报 + 焦点样式
  focus/TvFocusRegistry.kt 当前页面内 key → requester / bounds / zone 的注册表（含 catch-all 标记）
  focus/TvFocusEngine.kt   方向键空间导航：行记忆、横向需纵向重叠、被裁掉的卡片不参与、显式 nav 覆盖
  focus/TvFocusHost.kt     根 onPreviewKeyEvent：先引擎，再页面 onKey，再默认
  focus/TvMemory.kt        页面栈记忆：每页 focusKey + 各 zone 停留 key + 滚动位置
  focus/TvScopes.kt        CompositionLocal：当前页面作用域（弹层打开时只剩弹层）

  theme/TvDimens.kt        原型 rem → dp（1rem = 8dp）与字号（最小取 Material for TV 层级）
  theme/TvTheme.kt         固定深色 IdjTheme(dark = true)，MaterialTheme 供 Material 组件使用

  components/TvText.kt     SectionHeader、Tag、EmptyState、Kicker
  components/TvButtons.kt  PrimaryButton / GlassButton / LightButton / DangerButton（btn.is-*）
  components/TvChip.kt     Chip、ChipRow（zone 记忆）
  components/TvCards.kt    PosterCard、ContinueCard、ShelfMoreTile、RankBadge
  components/TvShelf.kt    Shelf：标题 + 横向货架（行尾「全部」卡片）
  components/TvListRow.kt  ListRow、ToggleSwitch、HealthCard、PosterGrid
  components/TvOverlay.kt  OverlayHost：侧栏 sheet / 居中 sheet / 菜单 / 确认（焦点只在弹层内）
  components/TvToast.kt    Toast（2.6 秒）
  components/TvImage.kt    海报图（无图时用标题占位块，不用 CSS 渐变海报）
  components/TvPoster.kt   海报占位与 RankBadge 配色

  resume/TvResume.kt       resumeTarget 三态文案（开始播放 / 继续第 N 集 / 继续播放 mm:ss）与续播判断

  home/TvHomeScreen.kt     首页骨架：片源 Tab、频道按钮、子榜 Chip、Hero、继续观看、货架
  home/TvHomeHero.kt       Hero 轮播（6 秒，焦点在内时暂停）、热播速览
  home/TvHomeTabs.kt       片源 Tab（home:tab:<source>）与子榜 Chip（home:board:<board>）
  discover/TvDiscoverScreen.kt   找剧：榜单 / 筛选找片 两种模式（discover:tab:<mode>）
  discover/TvDiscoverRank.kt     榜单：片源行、子榜行、前三名大海报、第 4 名起列表
  discover/TvDiscoverFilter.kt   筛选找片：维度行、汇总、结果网格
  detail/TvDetailScreen.kt       详情：信息区 + 主按钮三态 + 收藏 + 简介 + 选集区
  detail/TvEpisodePicker.kt      选集：线路 → 区间 → 正序 / 倒序 → 网格（detail:line / range / order / ep）
  player/TvPlayerScreen.kt       播放器：复用 PlayerSession，重写控件层
  player/TvPlayerChrome.kt       顶栏徽标、中央状态、底栏控件与进度条
  player/TvPlayerPanels.kt       选集 / 倍速 / 画质与线路 面板
  player/TvPlayerKeys.kt         控件隐藏时的按键分流、5 秒自动隐藏、媒体键
  search/TvSearchScreen.kt       搜索：左栏输入 + 系统 IME，右栏秒选片源条 + 落地页 / 结果
  search/TvSearchPanels.kt       历史搜索、搜索发现、实时排行、结果网格
  mine/TvMineScreen.kt           我的：账号卡、继续观看、我的收藏、功能分组
  mine/TvLibraryScreens.kt       观看历史（history:row / remove / clear）、收藏（favorites:<sid> + 菜单）
  sources/TvSourcesScreen.kt     片源管理：健康卡、按类型分组、全开 / 全停、行内开关
  sync/TvSyncScreen.kt           WebDAV 同步：左栏状态 / 操作 / 最近合并，右栏配置
  sync/TvTextEntry.kt            屏幕键盘弹层（text:key / text:shift / backspace / clear / done）
  sync/TvSyncPresets.kt          快捷填充、字段定义

app/src/main/java/app/iduanju/ui/home/HomeFeedState.kt   首页数据层 ViewModel（§7）
app/src/main/java/app/iduanju/ui/home/HomeFeedModel.kt   HomeFeedState 的模型（HomeFeedPage / HomeFeedTab）

app/src/debug/java/app/iduanju/debug/TvFixture.kt       Debug 夹具片源「本地样例」：固定榜单、详情、播放全部走本地彩条

app/src/androidTest/java/app/iduanju/tv/TvMainPathTest.kt     对应 keyboard-flow.test.mjs
app/src/androidTest/java/app/iduanju/tv/TvSyncFlowTest.kt     对应 sync-flow.test.mjs
app/src/androidTest/java/app/iduanju/tv/support/TvKeys.kt     performKeyInput 封装：pressUntil / assertSingleFocus
app/src/androidTest/java/app/iduanju/tv/support/MockWebDav.kt MockWebServer Dispatcher：PROPFIND / MKCOL / GET / PUT + Basic 认证
app/src/androidTest/java/app/iduanju/tv/support/TvLaunch.kt   createAndroidComposeRule<TvActivity> 启动与夹具准备
```

## 3. 焦点基础设施（M1 核心）

Compose 自带的方向焦点搜索不满足契约 §4 第 2、3、5、6 条（行记忆、横向需纵向重叠、被裁掉的卡片不参与）。因此电视端自己实现空间导航，Compose 的焦点系统只负责「恰好一个焦点」与焦点事件：

```kotlin
// 每个可聚焦元素的统一入口；testTag == key，与原型 data-focus 一致
@Composable
fun Modifier.tvFocus(
    key: String,                       // 稳定 key，例如 detail:play、home:shelf:hot:s09
    zone: String? = null,              // 分区（行）名，上下换行时记住每行停留位置
    nav: Map<TvDirection, String> = emptyMap(),   // 显式方向目标（原型 data-nav-*）
    isCatchAll: Boolean = false,       // data-nav-catch-all：只能横向进入，内部上下不越界
    style: TvFocusStyle = TvFocusStyle.Solid,     // Solid（白底深字） / Scale（卡片放大 1.08 + accent 环）
    onClick: () -> Unit,
): Modifier
```

- `TvFocusRegistry`：页面作用域内的注册表，`onGloballyPositioned` 上报 `boundsInRoot`，并记录元素所属的横向滚动容器，用于判定「已滚出屏幕」。
- `TvFocusEngine.move(dir)`：按原型 `focus.js` 的打分复刻——主轴距离 + 交叉间隙 ×4 + 中心偏移 ×0.15；候选须在目标方向（容差 12px）；横向移动要求纵向重叠（gap = 0），除非目标或当前元素在 catch-all 容器内；从区外进入时优先回到该区上次停留的 key；显式 `nav` 覆盖优先。
- `TvFocusHost`：挂在 `TvRoot` 根节点的 `onPreviewKeyEvent`，顺序：弹层内移动 → 页面 `onKey`（播放器、搜索键盘）→ 引擎移动 → 返回 false 交给 Compose。
- `TvMemory`：每个 NavBackStackEntry 保存 `focusKey`、`zones: Map<zone, key>`、`scroll: Map<scrollKey, Int>`；页面离开时快照，返回时重组后按 key 恢复焦点与滚动。

返回层级由 `TvBack` 统一处理（`BackHandler`），页面通过 `TvPageBackHandler` 声明页内优先消费的返回（弹层、播放控件）。

## 4. 导航与状态

- 一级 Tab：`tv-home`（起始页）、`tv-search`、`tv-discover`、`tv-mine`。切换用 `popUpTo(start) { saveState = true } + launchSingleTop + restoreState`，各 Tab 的页内状态、焦点、滚动由 `TvMemory` 与页面级 `ViewModel`（Activity 作用域）保留。
- 二级页：`Routes.detail(sid)`、`Routes.player(sid, ep)`、`history`、`favorites`、`collection/{title}/{ids}`、`sources`、`sync`。进入二级页时侧栏隐藏（原型 `rail.hidden = !isAtTabRoot()`）。
- 页内状态（找剧的模式 / 片源 / 筛选条件、选集的线路 / 区间 / 倒序、搜索的查询与秒选片源）放在 Activity 作用域的 `TvPageStates`，返回时原样恢复。

## 5. 页面与 testTag 对照

| 页面 | testTag（沿用原型） | 要点 |
| --- | --- | --- |
| 侧栏 | `rail:search` `rail:home` `rail:discover` `rail:mine` | catch-all；当前项白 11% 胶囊 + accent 粗体；从内容区左键进入落在当前 Tab |
| 首页 | `home:tab:<source>` `home:channels` `home:board:<board>` `home:hero:detail` `home:hero:play` `home:continue:<sid>` `home:continue:all` `home:shelf:<board>:<sid>` `home:shelf:<board>:all` `home:empty:install` | Tab 下移固定落到选中子榜；子榜上移回到选中 Tab；Hero 按钮上移回子榜；热播速览只展示 |
| 搜索 | `search:source:<id|all>` `search:history:<term>` `search:history:clear` `search:discovery:<i>` `search:rank:<sid>` `search:result:<sid>` | 输入框 OK 调起系统输入法（§8 第 3 条），不做 A–Z 屏幕键盘 |
| 找剧 | `discover:tab:rank` `discover:tab:filter` `discover:source:<id>` `discover:board:<board>` `discover:rank:<sid>` `discover:filter:<dim>:<value>` `discover:filter:reset` `discover:grid:<sid>` | 返回时保留模式、片源、筛选、焦点 |
| 详情 | `detail:play` `detail:favorite` `detail:intro` `detail:line:<id>` `detail:range:<i>` `detail:order` `detail:ep:<n>` `intro:close` | 初始焦点主按钮；下移进入选集区；简介弹层 |
| 播放 | `player:back10` `player:toggle` `player:forward10` `player:episodes` `player:speed` `player:quality` `player:favorite` `player:seek` `player-ep:ep:<n>` | 控件隐藏时 ←/→ 快进退 10 秒、OK 播放暂停、↑↓ 唤出；5 秒自动隐藏；媒体键 |
| 我的 | `mine:continue:<sid>` `mine:continue:all` `mine:fav:<sid>` `mine:fav:all` `mine:row:webdav/export/restore/history/favorites/sources/update` | 「演示数据」分组不做 |
| 历史 / 收藏 | `history:row:<sid>` `history:remove:<sid>` `history:clear` `history:empty:home` `favorites:<sid>` `favorites:empty:home` `confirm:cancel/ok` `menu:play/detail/remove` | 删除 / 清空后焦点落相邻项 |
| 片源管理 | `sources:toggle:<id>` `sources:group:<kind>:on/off` `sources:speed` `sources:autonext` `sources:add:url` | Enter 切换且焦点不动 |
| 同步 | `sync:now` `sync:test` `sync:push` `sync:pull` `sync:preset:jianguoyun/nas` `sync:field:<name>` `sync:auto` `sync:clear` `sync:pulled:<sid>` `text:key:<c>` `text:shift` `text:backspace` `text:clear` `text:done` `text:snippet:<i>` | 两栏 catch-all，左右跨栏回上次位置；「最近一次从云端合并」Enter 续播 |

## 6. 视觉规格落地

- 颜色：`IdjTheme(dark = true)`，直接用 `IdjThemeColors`（bg / surface / elevated / text / secondary / accent / accentWarm / accentLine / favorite / danger 与原型 tokens 一一对应）。
- 尺寸：`TvDimens` 中 `REM = 8.dp`；海报 104dp、继续观看卡 192dp、焦点环 2dp、焦点放大 1.08、安全区左右 48dp / 上下 27dp。
- 字号：原型 1.5 / 1.25 / 1.125rem = 12 / 10 / 9sp，低于 Material for TV 正文 14sp 的部分以 Material for TV 为准：正文 14sp、次要信息 12sp、最小字号（按键提示等）12sp；区块标题 16sp、详情标题 28sp、Hero 标题 22sp（原型 2.75rem = 22sp）。

## 7. HomeFeedState 重构边界（M3）

现状：`HomeScreen.kt` 中首页的数据加载与 Tab 结构写在 Composable 里——`allManageableHomePages()` / `homePages()` / `homeTopBarEntries()`（页面列表）、`FeedPage` 的 `subs` / `boards` / `BoardCache.load`、`PluginEditorialPage` 的 `bootstrap()`（拉首页 + 分类）、`buildPluginSubTabs()`。

抽取：

```kotlin
data class HomeFeedTab(val id: String, val label: String, val boards: List<BoardSpec>)
data class HomeFeedPage(val key: String, val label: String, val target: HomeFeedTarget)   // BuiltIn / Plugin / Cms / Feature
sealed interface HomeFeedTarget { data class BuiltIn(val source: HomeSource); data class Plugin(val plugin: PluginStore.Installed); data class Cms(val site: CMSSite); data class Feature(val key: String) }

class HomeFeedState : ViewModel() {
    val pages: StateFlow<List<HomeFeedPage>>                     // 当前首页应显示的页面（原 homePages()）
    val tabs: StateFlow<Map<String, List<HomeFeedTab>>>          // 每页的子榜 Tab（原 subs() 与 buildPluginSubTabs()）
    val selectedTab: MutableStateFlow<Map<String, Int>>          // 每页选中的子榜（原 HomeSubSel.map / PluginEditorialCache.selectedTab）
    val bootstrapError: StateFlow<Map<String, String?>>          // 插件首页拉取失败原因
    fun pagesForBar(): List<HomeTopEntry>                        // 顶栏条目（文件夹 + 源），手机端 ChannelBar 使用
    fun bootstrap(pluginId: String)                              // 原 bootstrap()：list("",1) + categories + BoardCache.seed
    fun selectTab(pageKey: String, index: Int)
    fun refresh(boards: List<BoardSpec>)                         // 原 GlassPullToRefresh 的 force 加载
}
```

- 手机端 `FeedPage` / `PluginEditorialPage` / `HomeScreen` 改为读 `HomeFeedState`，行为（Tab 顺序、缓存键、下拉刷新、骨架屏）保持不变；`BoardCache`、`PluginEditorialCache` 保留为底层缓存，由 `HomeFeedState` 调用。
- `allManageableHomePages()` / `homePages()` / `homeTopBarEntries()` 移到 `HomeFeedModel.kt` 并改为 `internal`，`HomeScreen.kt` 直接调用，不改逻辑。
- 电视端只消费 `pages` / `tabs` / `selectedTab` / `bootstrap`，渲染自己的布局；TG 文件夹只读展示（§8 第 4 条）。

## 8. 测试策略

- `TvMainPathTest`（对应 keyboard-flow）：找剧 → 选集 → 播放 → 返回 → 续看 → 逐级返回 → 首页继续观看。断言与原型逐步对应：`assertIsFocused()`、主按钮文案、进度 `> 3s`、续播到记录位置（容差 1.5s）、返回后回到那一集、再返回回到找剧原卡片、再返回落到 `rail:discover`。
- `TvSyncFlowTest`（对应 sync-flow）：我的 → WebDAV（未配置）→ 快捷填充 → 屏幕键盘填账号密码 → 测试并保存（`WebDAV 连接正常`）→ 双向同步（`双向合并完成`）→ `sync:pulled:<sid>` 出现 → Enter 续播到对端位置 → 返回恢复焦点 → 仅上传后云端拿到电视进度 → 开启自动同步 → 返回「我的」落在 `mine:row:webdav`。
- WebDAV：OkHttp `MockWebServer`（`androidTestImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")`）在插桩进程内，`Dispatcher` 处理 `PROPFIND`(Depth 0) / `MKCOL` / `GET` / `PUT`，校验 `Authorization: Basic`，`sync.idjbackup` 存内存；初始文件用 `AppBackup.encodeArchive` + 便携 JSON（`progress` 中带「另一台设备」的进度）生成；`@After` 关闭。
- 测试数据：debug 夹具 `TvFixture`——无任何已安装片源时，首页 / 搜索 / 找剧提供「本地样例」片源（sid `ui-tv-1…8`，固定榜单与筛选维度），详情由夹具生成（48 集），播放走 `PlayerSession` 已有的本地彩条分支（把 fixture 判定扩为 `ui-color-bars` 或 `ui-tv-` 前缀）。不依赖线上片源。
- 每个里程碑：`./gradlew :app:assembleDebug`、`./gradlew :core:test`、`./gradlew :app:connectedDebugAndroidTest`（手机端原有测试全部通过）、`adb shell input keyevent` 走查 §4、截图与原型并排。

## 9. 里程碑

| 里程碑 | 内容 | 提交 |
| --- | --- | --- |
| M0 | 本计划 | `docs(tv): 新增 Android TV 正式端实现计划` |
| M1 | manifest / banner / 主题 / `TvActivity` / 焦点引擎 / 记忆 / 返回 / 侧栏 / 空 Tab 页 | `feat(tv): 新增电视端外壳与焦点框架` |
| M2 | 找剧 / 详情 / 选集 / 播放 + `TvMainPathTest` | `feat(tv): 实现找剧、详情、选集与播放主路径` |
| M3 | `HomeFeedState` 抽取 + 电视首页 | `feat(tv): 抽出 HomeFeedState 并实现电视首页` |
| M4 | 搜索页 | `feat(tv): 实现搜索页与秒选片源` |
| M5 | 我的 / 历史 / 收藏 / 片源管理 | `feat(tv): 实现我的、观看历史、收藏与片源管理` |
| M6 | 同步页 / 屏幕键盘 / 自动同步 / 接着看 + `TvSyncFlowTest` | `feat(tv): 实现 WebDAV 多端同步与屏幕键盘` |

## 10. 已知差异（实现时照开发说明执行）

- 搜索页不做 A–Z 屏幕键盘，用系统输入法 + `PluginVideo.suggestions` 联想（§8 第 3 条）。
- 不显示「来自 iPhone」来源设备（§8 第 1 条）。
- 原型「我的 → 演示数据 / 重置演示数据」「同步页的演示分组」「导出完整备份下载」是演示专用，电视端不做；「从备份文件恢复」在电视上提示使用 WebDAV。
- 原型 CSS 渐变海报在电视端改为真实封面 + 无图占位块。

## 11. 实际落地（M1–M6 完成后回填）

与 §2 计划的差异及原因：

- 焦点引擎按计划落在 `focus/`（`TvFocusable` / `TvFocusRegistry` / `TvFocusEngine` / `TvScopes` / `TvMemory`），页面容器 `TvPage`、页面骨架 `TvPageShell` 也放在 `focus/`，没有单独的 `TvFocusHost.kt`：根节点按键分发 `TvKeyDispatcher` 与 CompositionLocal 都在 `TvScopes.kt`。
- `HomeFeedState` 的边界：`HomeFeedModel.kt` 承接原 `HomeScreen.kt` 的页面列表（`homePages` / `allManageableHomePages` / `homeTopBarEntries`）与插件子榜（`buildPluginSubTabs` / `PluginEditorialCache`）；`HomeFeedState`（ViewModel）对外提供页面、子榜、选中子榜、插件首页引导与榜单加载。手机端只把 `PluginEditorialPage.bootstrap()` 改为调用 `feed.bootstrap()`，其余组合逻辑不动。
- 电视首页不承载的页面：频道工作台、漫画、小说（§1 不做）；采集站 / 黄果首页在电视端给出提示并引导到找剧 / 搜索（它们的货架数据不在 `BoardSpec` 体系内）。
- 搜索页的输入：系统输入法通过 `BasicTextField` + `SoftwareKeyboardController`；模拟器的 LatinIME 在电视镜像上不弹出，因此额外提供「屏幕键盘」入口（英文与数字）作为兜底，中文仍依赖系统输入法。
- 同步页的「演示」「模拟 iPhone 观看新进度」「导出完整备份下载」是原型演示专用，电视端不做；`AppBackup.restore` 的 `RestoreSummary` 增加 `pulled` 字段带出本次拉下来的进度，`WebDAVSync.lastPulled` 暴露给同步页。
- 片源管理在夹具环境（无插件）下分组列表为空，只剩「添加片源」与「播放设置」；按类型分组与全开 / 全停逻辑已实现，但只在装有插件时可见。

实际文件清单见最终报告 §5。

## 12. 最低版本降到 Android 5.0（minSdk 26 → 21）

起因：老电视盒子多为 Android 5.x，此前 `minSdk = 26`（Android 8.0）装不上。先在临时 worktree 把 `minSdk` 改成 21 实测：全部第三方库与原生库（QuickJS、FFmpeg，均含 `armeabi-v7a`）声明 minSdk ≤ 21，manifest merger 通过；真正的障碍是 Chaquopy 16.1 要求 minSdk 24、Compose 1.9 / lifecycle 2.9 的 AAR 元数据要求 AGP ≥ 8.6.0、lint NewApi 163 处，以及 `:core` 里 lint 扫不到的高版本 JDK API。

### 12.1 工具链

- AGP 保持 8.7.3：先试过 8.5.2（Chaquopy 15 官方支持上限）被 Compose 1.9.4 / lifecycle 2.9.4 的 AAR 元数据拒绝（要求 ≥ 8.6.0），8.6.1 能配置但 `lintVitalRelease` 对工程自带的 `org.json` 报 `DuplicatePlatformClasses` 让 release 构建失败（基线 8.7.3 的 `lintVitalRelease` 通过），于是回到 8.7.3；Chaquopy 15.0.1 在 8.7.3 上实测配置与 pip 安装正常。
- Chaquopy 16.1.0 → 15.0.1（最后一个 minSdk 21 的版本，官方标称支持到 AGP 8.5，实测 8.7.3 可用）；内嵌 Python 3.11 → 3.8：Chaquopy 仓库里 3.9+ 的 lxml / pycryptodome wheel 都是 `android_24` 标签，minSdk 21 的构建会退回 PyPI 源码包（实测 pip 下载 `lxml-6.2.1.tar.gz` 后无法完成），3.8 才有 `android_21` 的 lxml 4.6.3 / pycryptodome 3.9.4，因此这两个包在 `pip` 里锁定版本（否则 pip 会选 PyPI 上更新的源码包去编译）；`pyquery==1.4.3` 同理锁定（2.x 依赖的 `cssselect>=1.5` 只有 PyPI 源码包）。`shared/tvbox/py` 的脚本没有用到 3.9+ 语法。pip 另加 `--timeout 120 --retries 10`（Chaquo 仓库与 PyPI 在慢网络下常超时）。
- `isCoreLibraryDesugaringEnabled = true` + `desugar_jdk_libs_nio:2.1.5`：覆盖 `java.nio.file`、`java.time`、`String.codePoints`、集合默认方法（`forEach` / `computeIfAbsent` / `removeIf` 等）。
- `gradle.properties`：`android.suppressUnsupportedCompileSdk=35`。

### 12.2 低版本回落（API ≥ 目标版本时行为不变）

| 能力 | 引入版本 | 低版本回落 |
| --- | --- | --- |
| 画中画（`PlayerPip` / `PlayerScreen`） | 24 / 26 | 视为未进入 / 不支持，提示「当前设备不支持画中画」 |
| 宽色域窗口（`Window.setColorMode`） | 26 | 跳过 |
| 通知渠道、`Notification.Builder(ctx, channel)`、`Action.Builder(Icon)` | 26 / 26 / 23 | 无参 Builder + int 图标 Action，不建渠道 |
| `StaticLayout.Builder`、两端对齐（小说阅读器） | 23 / 26 | API 1 旧构造函数；23–25 不两端对齐 |
| `KeyGenParameterSpec`（WebDAV 应用密码加密） | 23 | 走原有 `KEY_PASS_FALLBACK` 明文 Base64 分支 |
| `PixelCopy`（debug QA 截图） | 26 | 跳过截屏 |
| ICU 简繁 / 拼音（`TVBoxStore` / `SearchScreen`） | 29 | 不转换，原样匹配 |
| `WebResourceError#getDescription` | 23 | 固定文案「加载失败」 |
| `layoutInDisplayCutoutMode` 字段 / 主题属性 | 27 | 字段读写整段跳过；`Base.Theme.Idj.Tv` + `values-v27` 同名样式补刘海项 |
| 泛型 `getSystemService(Class)`（4 处） | 23 | 改字符串版本（`ACTIVITY_SERVICE` / `CLIPBOARD_SERVICE` / `WINDOW_SERVICE`） |

`:core`（JVM 模块，lint 不扫）：`java.util.Base64` → 自研 `Base64Codec`（15 个文件，`Base64CodecTest` 12 条与 JDK 差分）；`HongguoClient.detail` 的 4 处 `CompletableFuture.supplyAsync` → `ExecutorService.submit(Callable)` + `Future.get(timeout)`；`ScriptSpiders` 的 `newKeySet()` → `Collections.newSetFromMap`。

### 12.3 lint

- AGP 8.7.3 的 lint 全量会崩（Compose 的 `FrequentlyChangingValueDetector` / `RememberInCompositionDetector` 与 Kotlin Analysis API 不兼容，工程里已有同类 `disable`），要用 `checkOnly += setOf("NewApi", "InlinedApi")` 只跑这两项。开 desugaring 之前 lint 把 Kotlin 内联的 `forEach {}` 误报 118 条（API 24 的 `Iterable#forEach`；字节码核对 `app` + `core` 的 3578 个 class 中没有任何 `java/util/function/Consumer` 引用）；开启 core library desugaring 后 lint 不再报，只剩 2 条 `InlinedApi` 警告（编译期常量内联，均在版本判断之后），NewApi 0 错误。
- `lintVitalRelease`：minSdk 26 时通过，minSdk 21 起对工程自带的 `org.json` 报 `DuplicatePlatformClasses`（APK 内的类优先于平台，运行时无影响；AGP 8.6.1 连 minSdk 26 都报）。连同两条 `InlinedApi` 警告一起记入 `app/lint-baseline.xml`，`lint { baseline = file("lint-baseline.xml") }`；新增问题仍会报出。
- lint 不等于安全：`getSystemService(Class)` 4 处 lint 没报，Android 5 上进播放页即 `NoSuchMethodError`。补了一个 dex 审计脚本 `docs/tasks/android-tv-api-audit.py`（对照 `platforms/android-21/android.jar` 检查 `app.iduanju.*` 类里的 `android.*` 方法 / 字段 / 类型引用，androidx 等库内部的版本判断不在范围内），最终只剩上表中已受保护的引用。

### 12.4 验证（API 21 ARM64 模拟器 `tv21`，Android 5.0.2）

- 安装 40 MB debug APK 成功；`MainActivity` 与 `TvActivity` 启动无崩溃。
- 走查：侧栏（左进落当前 Tab、上下不越界、右回内容区）、首页 Hero 与货架、找剧（纵向换行、Top 3 横向、行尾不跳行、向左进侧栏）、详情（主按钮 / 收藏左右、选集网格上下换行、行尾不跳行）、播放（选集进入、控件 5 秒自动隐藏、隐藏时右键 +10s、上键唤出、OK 暂停 / 继续、进度条上左右拖动、媒体键快进 / 快退 / 播放暂停）、逐级返回（控件 → 详情同一集 → 找剧原卡片 → 侧栏）、搜索（屏幕键盘输入 → 完成 → 实时结果；系统输入法在模拟器上同样不弹出）、我的、两个空状态子页、WebDAV 同步页入口。
- 夹具视频：原 `player_landscape.mp4` 是 H.264 High Profile，API 21 模拟器的 `OMX.google.h264.decoder` 直接「Decoder failed」→ ExoPlayer `ERROR_CODE_TIMEOUT`；debug 源集新增 Baseline Profile 的 `player_landscape_baseline.mp4`，由 `TvFixture.install()` 通过 `PlayerFixture.videoAsset` 切换（手机端夹具不变）。
  - 夹具视频去掉音轨：带音轨时 API 21 模拟器的 `AudioTrack` 播放头不推进，ExoPlayer 以音频为时钟整段停在 0:00（`DecoderProbe` 对照：SurfaceView / TextureView 首帧都正常，问题只在音频时钟）；去掉音轨后走系统时钟，播放时间正常推进。真机有音频输出不受影响。
- 插桩（`-Pandroid.testInstrumentationRunnerArguments.class=…TvMainPathTest,…TvSyncFlowTest`）：**2 / 2 通过**（API 21 模拟器，最终配置下复跑）。
- `:core:test`：251 用例 / 249 通过 / 2 条预存失败（`PluginHostTest.loginUrlCookieShareAndSessionPersistence`、`manifestAndBundle`，与基线一致）。
- `assembleDebug`、`assembleRelease -Pidj.python=true`、`lintVitalRelease` 通过；lint（只跑 `NewApi` / `InlinedApi`）NewApi 0 错误。
- 截图（`docs/tasks/android-tv-screens/api21-*.jpg`）：home / discover / detail / player / search / screenkey / mine / sync。

### 12.5 已知问题

- **带 Python 的 release 包**：`assembleRelease -Pidj.python=true` 通过（两个 ABI 的 pip 安装、`lintVitalRelease`、打包）。本机到 PyPI 只有 ~7 KB/s，首轮 pip 反复超时，期间发现并修正了三个问题：Chaquopy 的 pip 以 PyPI 为主索引时会选到 lxml / pycryptodome 更新版本的源码包（锁定版本并把 Chaquo 仓库设为主索引）、Python 3.11 没有 `android_21` wheel（改 3.8）、pyquery 2.x 的 `cssselect>=1.5` 只有源码包（锁定 1.4.3）。Chaquopy 15.0.1 在 AGP 8.7.3 上官方未测试。
- 内嵌 Python 从 3.11 降到 3.8、lxml 4.6.3 / pycryptodome 3.9.4 / pyquery 1.4.3 都是 2020–2021 年的版本：这是 minSdk 21 下 Chaquopy 仓库的现状；需要新版本的 Python 生态就得接受带 Python 的包最低 Android 7.0（Chaquopy 16.1+）。
- 模拟器（API 21 ARM64，`swiftshader_indirect`）的 `OMX.google.h264.decoder` 不支持 High Profile；每次释放播放器后 `mediaserver` 会占满一个核（老镜像与新版 emulator 的 OMX 兼容问题），需要重启模拟器才能恢复，不影响真机判断。
- Android 5.0 首次安装 40 MB APK 时 `dex2oat` 很慢（空闲模拟器 8 秒，`mediaserver` 卡死时 8 分钟以上），真机表现需实测。
- 「我的」页在有「继续观看」记录后，底部「数据备份与迁移」（WebDAV 入口）被挤出屏幕，遥控器无法滚到（焦点引擎不选被裁剪节点）；tv34 上同样会出现，属 M5 布局缺陷，本次未改。

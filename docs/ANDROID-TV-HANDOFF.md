# Android TV 端开发说明

> 这份说明交给负责实现的模型。目标是按 `prototypes/android-tv/` 原型，在现有 Android 工程里做出正式的电视端。
> 开工前先读：仓库根 `AGENTS.md` → 本文 → 原型 `prototypes/android-tv/README.md`。然后在浏览器打开 `prototypes/android-tv/index.html`，用键盘把每个页面实际走一遍。

## 0. 原型在本项目里的定位

- 原型是**交互与视觉的标准**：页面结构、焦点行为、返回层级、文案、配色和尺寸比例都以原型为准。
- 原型**不是实现参考**：以下几样只为演示，不要搬进 App：
  - 演示数据 `js/data/catalog.js`；
  - CSS 生成的海报；
  - 模拟云端 `js/data/sync-engine.js`；
  - 拼音首字母搜索（见 §8 第 3 条）。
- 原型代码不要改。对原型有疑问的，写进最终报告。
- 原型测试 `node --test 'prototypes/android-tv/tests/*.test.mjs'` 描述的行为，就是电视端插桩测试要复刻的行为（§6）。

## 1. 范围

**要做**（与原型一致）：
- 侧栏
- 首页、搜索、找剧、详情、选集、播放
- 我的、观看历史、收藏
- 片源管理
- WebDAV 多端同步

**不做**：
- 弹幕、音轨字幕
- 漫画、小说、音乐、TVBox 配置页
- 插件账号登录
- 频道工作台、TG 文件夹的编辑功能
- 下载

**手机端界面与行为保持不变。** 现有 `android/app/src/androidTest` 测试必须继续通过。

原型里有几处是电视端新增的设计，原版没有，实现时照原型做：
- 侧栏：沿用原版宽屏 ≥840dp 时的侧栏形态，带搜索按钮。
- 货架的「全部」放在行尾，作为最后一张卡片。
- 简介用弹层显示全文。
- 同步页有「最近一次从云端合并 · 接着看」。
- 屏幕键盘。

## 2. 已定的技术决策

这些决策不要自行改动。有异议的写进最终报告，实现时仍按这里执行。

1. **同一个 APK。**
   - 在 `:app` 新增 `TvActivity`，代码放在 `app.iduanju.ui.tv` 包下。手机端的 `MainActivity` 不动。
   - `AndroidManifest.xml` 要加三处：
     - `android.software.leanback` 与 `android.hardware.touchscreen` 两个 `uses-feature`，都设 `required="false"`；
     - `TvActivity` 声明 `LEANBACK_LAUNCHER` 入口；
     - `android:banner`，尺寸 320×180（放 xhdpi 目录）。
2. **界面用 Compose。**
   - 引入 `androidx.tv:tv-material`，用 1.0.x。引入后用 gradle 同步确认它和现有 Compose BOM `2024.12.01` 兼容。
   - 列表用 foundation 的 `LazyRow` / `LazyColumn`。tv-foundation 里的 TvLazy 系列已经废弃，不要用。
   - 焦点处理用 `Modifier.focusRestorer`、`focusGroup`、`FocusRequester`、`onPreviewKeyEvent`；返回键用 `BackHandler`。
3. **数据层全部复用，不另起炉灶。**
   - 全局 Store：`IdjApp.instance.settings`、`.library`、`.plugins`、`.cms`、`.webdav`。
   - 插件内容：`PluginVideo` 的 `listBoard`、`filterPanel`、`filteredList`、`search`、`suggestions`、`detail`、`resolve`，位于 `android/core/src/main/kotlin/app/iduanju/core/plugin/PluginVideo.kt`。
   - 详情：`data/Catalog.kt` 的 `load` / `detail`。
   - 进度与收藏：`data/LibraryStore.kt` 的 `record`、`progress`、`toggleFavorite`、`removeProgress`、`clearHistory`。
   - 播放器沿用 `ui/player/PlayerSession.kt`，电视端只重写控件层。续播规则已经在 `resumeFor` 里实现：同一集、超过 3 秒、未到 95% 时续播。
   - 同步直接用 `data/WebDAVSync.kt` 的 `testConnection`、`syncNow`、`pushOnly`、`pullOnly`、`autoSyncIfNeeded`。
4. **允许、且只允许的一处重构：首页数据层。**
   - 现状：`ui/home/HomeScreen.kt` 约 2800 行，首页的数据加载（片源 Tab、子榜、Hero、货架）写在 Composable 里，电视端没法复用。
   - 要求：把这部分抽成 `HomeFeedState`（ViewModel），手机端和电视端共用；手机端行为不能有任何变化。
   - 不在此列的页面不需要抽：搜索、找剧已经有 `SearchState`（`ui/search/SearchScreen.kt:112`）、`CategoryState`（`ui/category/CategoryScreen.kt:540`）、`BoardState`（`ui/category/BoardScreen.kt:34`），直接复用。
5. **导航。** 电视端用独立的 NavHost（navigation-compose 2.8.5）。路由字符串复用 `ui/Routes.kt` 里的 `detail`、`player`、`resume`。

## 3. 页面对照表

| 页面 | 原型文件 | 原版数据与逻辑 | 电视端要点 |
| --- | --- | --- | --- |
| 侧栏 | `js/ui/rail.js` | `ui/RootScreen.kt:491-627`（宽屏侧栏） | 依次为搜索 / 首页 / 找剧 / 我的；当前项用白 11% 胶囊 + accent 粗体 |
| 首页 | `js/screens/home.js`、`home-hero.js` | `HomeScreen.kt`：Tab 在 2043-2153，插件页在 2342-2547，货架在 2612-2690，继续观看在 2698-2800 | 片源 Tab 加手绘下划线、子榜 Chip、Hero（6 秒轮播，焦点在内时暂停）、继续观看、榜单货架 |
| 搜索 | `js/screens/search*.js` | `SearchScreen.kt` + `SearchState`、`PluginVideo.suggestions` | 左边输入加键盘，右边落地页或结果；秒选片源；输入方式见 §8 第 3 条 |
| 找剧 | `js/screens/discover*.js` | `CategoryScreen.kt` + `CategoryState`、`BoardState`、`filterPanel` / `filteredList` | 「榜单 / 筛选找片」两个模式；返回时保留模式、筛选条件和焦点 |
| 详情 | `js/screens/detail.js` | `ui/detail/DetailScreen.kt`：主按钮三态在 193-198，线路与选集在 921-949 | 主按钮显示开始播放 / 继续第 N 集 / 继续播放 mm:ss；下移进入选集区 |
| 选集 | `js/ui/episode-grid.js` | `DetailScreen.kt:75-91`（分组规则）、`ui/components/EpisodeGrid.kt` | 顺序为线路 → 区间 → 正序 / 倒序 → 网格；当前集有标记 |
| 播放 | `js/screens/player*.js` | `PlayerScreen.kt`、`PlayerSession.kt`、`PlayerChrome.kt`、`PlayerPanels.kt` | 按键规则见 §4；面板有选集、倍速、画质与线路、收藏 |
| 我的 / 历史 / 收藏 | `js/screens/mine.js`、`library.js` | `ui/profile/ProfileScreen.kt`、`ui/library/LibraryListScreen.kt` | 历史可删除、可清空（需确认）；收藏按 Enter 弹出 立即播放 / 查看详情 / 移出收藏 |
| 片源管理 | `js/screens/sources*.js` | `ui/profile/PluginsScreen.kt`、`SourcesScreen.kt`、`PluginStore.setEnabled` / `setEnabledBatch` / `install` | 按类型分组，支持全开 / 全停；行内开关，按 Enter 切换且焦点不动 |
| 多端同步 | `js/screens/sync.js`、`js/ui/text-entry.js` | `ui/profile/WebDAVSyncScreen.kt`、`data/WebDAVSync.kt`；入口在 `ProfileScreen.kt:195-218` | 两栏布局；屏幕键盘填写配置；电视端也要接入自动同步：启动时，以及切到后台时 |

## 4. 交互契约

验收时逐条检查。原型就是可运行的参照，有疑问就去原型里按一下。

**焦点**
1. 任何时刻都恰好有一个可见焦点。焦点样式有两种：
   - 卡片放大 1.08 倍，加 accent 焦点环；
   - 按钮、Chip、列表行变成白底深字。
2. 左右键在一行内移动。上下键换行时，落到目标行上次停留的位置。
3. 在行尾按右键不会跳到别的行。只有纵向上与当前元素有重叠的目标，才能横向到达。
4. 侧栏只能从左边进入，进入时落在当前 Tab 上；在侧栏内上下移动不会越界；按右键回到内容区上次的位置。
5. 已经横向滚出屏幕的卡片，不参与上下移动的落点计算。
6. 搜索页的屏幕键盘与右栏、同步页的左右两栏，都可以用左右键跨栏，并回到另一栏上次停留的位置。

**返回**

7. 返回的层级顺序：关闭弹层 → 收起播放控件 → 退出播放器 → 上一页 → 侧栏 → 首页。在首页按返回的行为见 §8 第 5 条。
8. 返回后恢复焦点、各行的停留位置和滚动位置。页面内的状态也要保留，包括 Tab、筛选条件、选集区间和输入内容。

**播放**

9. 控件隐藏时：
   - ← / → 快退 / 快进 10 秒；
   - OK 键播放或暂停；
   - ↑ / ↓ 唤出控件。
10. 控件在 5 秒无操作后自动隐藏；暂停中或有弹层打开时不隐藏。焦点在进度条上时，← / → 用来拖动进度。
11. 媒体键 `KEYCODE_MEDIA_PLAY_PAUSE`、`MEDIA_FAST_FORWARD`、`MEDIA_REWIND` 都要生效。
12. 进度在以下时机记录：每 5 秒一次，切换集数、暂停、退出时各一次。都由 `PlayerSession` 负责，电视端不要自己另写。

**同步**

13. 「最近一次从云端合并」列出这次拉下来的进度，按 Enter 直接续播。这需要 `WebDAVSync` / `AppBackup.restore` 把拉取的条目带出来，目前只返回文案，需要小幅扩展。
14. 冲突时以较新的记录为准，删除的记录不会被同步回来。这是 `AppBackup` 现有的规则，不要改。

## 5. 视觉规格

- 颜色复用 `IdjThemeColors`，电视端固定使用深色主题。原型 `css/tokens.css` 里的值与 `ui/theme/Theme.kt` 一一对应：

| 原型 token | 值 | 原版 |
| --- | --- | --- |
| `--color-bg` | `#0A0A0C` | bg（深色） |
| `--color-surface` / `--color-elevated` | `#141418` / `#26272D` | surface / elevated |
| `--color-text` / `--color-text-secondary` | `#F4F4F6` / `#9A9CA6` | text / secondary |
| `--color-accent` / `--gradient-play` | `#C8F542` → `#A8DF28` | accent / 播放按钮渐变 |
| `--color-accent-soft` / `--color-accent-line` | accent 的 15% / 44% 透明度 | accentSoft / accentLine |
| `--color-accent-warm` | `#F2B55C` | accentWarm（Hero 上的小标题） |
| `--color-favorite` / `--color-danger` | `#FF5FA8` / `#FF6B6B` | favorite / danger |

- 尺寸换算：原型舞台宽 1920px、1rem = 16px。电视 1080p 对应 960×540dp，所以 **1rem = 8dp（字号为 8sp）**。原型常用的几个尺寸：

| 用途 | 原型 | 电视端 |
| --- | --- | --- |
| 海报宽（3:4） | 13rem | 104dp |
| 继续观看卡宽（16:9） | 24rem | 192dp |
| 正文 / 次要信息 / 最小字号 | 1.5 / 1.25 / 1.125rem | 12 / 10 / 9sp |
| 区块标题 / 详情标题 | 2 / 3.5rem | 16 / 28sp |
| 焦点放大倍数 / 焦点环宽度 | 1.08 / 0.25rem | 1.08 / 2dp |

- 字号如果小于 Material for TV 对应层级（正文 14sp、标题 22sp），以 Material for TV 为准，并在计划里说明。
- 安全区以 Android TV 规范为准：左右各 48dp，上下各 27dp。

## 6. 测试与验收

- 构建与测试命令（在 `android/` 下执行）：

```bash
./gradlew :app:assembleDebug
./gradlew :core:test
./gradlew :app:connectedDebugAndroidTest   # 需连上电视模拟器，手机端原有测试也要通过
```

- 电视模拟器：

```bash
sdkmanager "system-images;android-34;android-tv;arm64-v8a"
avdmanager create avd -n tv34 -k "system-images;android-34;android-tv;arm64-v8a" -d tv_1080p
adb shell input keyevent KEYCODE_DPAD_DOWN   # 手动走查：DPAD_* / DPAD_CENTER / BACK
```

- **testTag 一律用原型的焦点 key**，例如 `detail:play`、`detail:ep:3`、`player:seek`、`sync:now`、`rail:discover`。插桩测试用 `createAndroidComposeRule<TvActivity>()`，配合 `performKeyInput { pressKey(Key.DirectionDown) }` 发方向键，再用 `assertIsFocused()` 断言，测试结构与原型测试一一对应：
  - `TvMainPathTest`：对应 `keyboard-flow.test.mjs`。路径是 找剧 → 选集 → 播放 → 返回 → 续看，要断言返回后焦点回到那一集、续播秒数正确、逐级返回到找剧里原来那张卡。
  - `TvSyncFlowTest`：对应 `sync-flow.test.mjs`。**不使用 Docker**：WebDAV 服务器用 OkHttp `MockWebServer`（`androidTestImplementation`，版本与工程里的 OkHttp 一致）在插桩测试进程内模拟。
    - 用 Dispatcher 处理 `PROPFIND` / `MKCOL` / `GET` / `PUT`，`sync.idjbackup` 存在内存里，并校验 Basic 认证；
    - 云端初始文件用 `AppBackup` 生成：内容是一份带有「另一台设备」进度的快照，用来复刻原型里 iPhone 那条进度；
    - 测试结束时关闭服务器。
- 测试数据必须固定：用仓库自带的示例插件或 debug 夹具（参考 `android/app/src/debug/java/app/iduanju/debug/`），不要依赖线上片源。
- 每个里程碑都要附上模拟器截图，至少包括首页、详情选集、播放控件、同步页，与原型对应页面并排对比。

## 7. 里程碑

每个里程碑单独提交，并且能独立验收：

| 里程碑 | 内容 | 验收 |
| --- | --- | --- |
| M0 计划 | 先把实现计划写到 `docs/tasks/android-tv.md`：文件清单、关键类签名、`HomeFeedState` 重构的边界。写完直接进入 M1，不必等待审阅 | 计划文件存在，后续实现与计划一致 |
| M1 外壳 | `TvActivity`、manifest、TV 主题、TV NavHost、侧栏、焦点与返回的基础设施 | 模拟器的电视桌面出现入口；侧栏 4 项能切换；§4 第 4、7 条通过 |
| M2 主路径 | 找剧、详情、选集、播放 | `TvMainPathTest` 通过；§4 第 1-3、5、8-12 条通过 |
| M3 首页 | 抽出 `HomeFeedState`，实现电视首页 | 手机端 `HomeHeroLayoutTest` 等原有测试全部通过；电视首页与原型一致 |
| M4 搜索 | 搜索页、秒选片源、历史与发现 | 输入、结果、返回时保留输入内容 |
| M5 我的 | 我的、历史、收藏、片源管理 | 删除 / 清空 / 开关后焦点落在相邻项；停用的片源在首页、搜索、找剧同步隐藏 |
| M6 同步 | 同步页、屏幕键盘、自动同步、「接着看」 | `TvSyncFlowTest` 通过 |

## 8. 已定的产品决定

以下决定已经确认，照此实现：

1. **来源设备标注：第一版不做。** 原型会在继续观看上标「来自 iPhone」，但 `WatchProgress` 没有设备字段，加字段要改 `.idjbackup` 的跨端格式，iOS 也得跟着改。所以不改格式，也不显示「来自 iPhone」。
2. **WebDAV 配置输入：沿用原型的屏幕键盘。** 保留快捷填充与快捷片段。不做扫码传配置。
3. **搜索的中文输入：用系统输入法加联想。**
   - 原型的拼音首字母匹配只对演示数据有效，真实插件的 `search` 接收中文关键词。
   - 做法：搜索框获得焦点后按 OK，调起系统输入法；输入过程中用 `PluginVideo.suggestions` 给出联想；历史、搜索发现、秒选片源都沿用原型。
   - 原型里的 A–Z 屏幕键盘不做。最终报告里要说明这一处与原型的差异。
4. **TG 文件夹与频道工作台：只读展示。** 电视首页照常显示文件夹 Tab 与成员条，但不提供编辑、排序、隐私锁这些操作。
5. **在首页按返回：再按一次退出。** 第一次按返回提示「再按一次返回键退出」，2 秒内再按一次才退出应用。

## 9. 规范与提交

- 代码规范：
  - Kotlin 函数不超过 20 行，类不超过 200 行、公共方法不超过 10 个，文件不超过 300 行，嵌套不超过 3 层；
  - 不用 `!!`，状态用 `StateFlow`，不写魔法数字；
  - 新增代码的注释用中文，标识符用英文。
- 分支：从最新 `main` 拉 `feat/android-tv`。
- 提交：
  - 格式为 `<type>(<scope>): <中文主题>`，例如 `feat(tv): 新增电视端侧栏与焦点框架`；
  - 用 `git add <路径>` 显式暂存，不要 `git add -A`；
  - 提交信息和 PR 里不得提及 AI、Claude，也不要加 `Co-Authored-By`。
- 不要改动原型、iOS（`STV/`）和桌面端（`desktop/`）。

## 10. 原型速查

| 原型文件 | 内容 |
| --- | --- |
| `js/core/focus.js` | 空间导航的完整规则：行记忆、`data-nav-catch-all`、横向要求纵向重叠、被裁掉的卡片不参与 |
| `js/core/router.js` | 页面栈；返回时按焦点 key、`data-zone`、`data-scroll-key` 恢复位置 |
| `js/screens/player.js` | 播放器的按键分流、控件隐藏、续播与进度记录 |
| `js/data/sync-merge.js` | 原型里的合并规则（与 `AppBackup` 一致，正式实现直接用 `AppBackup`） |
| `tests/keyboard-flow.test.mjs`、`tests/sync-flow.test.mjs` | 验收路径与断言，插桩测试要对齐这两份 |

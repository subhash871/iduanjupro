# 小说插件化落地记录（idj1 `type: "novel"`）

> 对应评估文档：`novel-plugin-evaluation.md`（2026-11-30）
> 本文件记录**已落地**的实现与**剩余 UI 阶段**的任务清单，避免二次评估。

## 1. 已落地（本切片）

| 层 | 改动 | 验证 |
| :--- | :--- | :--- |
| 规范 | `docs/plugins/SPEC_ZH.md` §2/§3 增加 `type: "novel"`，新增 **§6.6 小说插件标准导出接口**（必需 `detail`+`chapters`+`content`；可选发现/检索、`contentBatch`、`reviews`、`paragraphComments`、`audioPlay`；账号 `accountBookshelf`/`accountSetBookshelf`/`accountReportNovelProgress`），并写清章节排序、正文段落、只读评论、缓存与"不导出 TXT/EPUB"边界 | 文档评审 |
| 参考插件 | `PluginsSrc/wikisource/`（维基文库，公有领域）：`home/category/search/suggestions/detail/chapters/content`，目录按 `<书名>/第00X回` 子页面分章，正文按章单独拉取 | 用临时 Node 探针（同款 `host.http` 语义 + 仅覆盖该插件用到的选择器的 HTML 桩）连真实 MediaWiki API 跑通：紅樓夢 目录 120 章、第 001 回 38 段；`scripts/pack-plugins.py` 产出 `local-plugins/wikisource.idjplugin`，iOS/Android 的 local-plugins 校验测试通过 |
| PC（屏幕，含只读评论/听书/插图/缓存） | 新增 `desktop/lib/screens/novel_screen.dart`：左侧「最近阅读」书架（本地行 = `pluginId + bookId` + 阅读章节）、中间分组/分类 + 书目网格 + 搜索、右侧详情/目录、全屏正文阅读（上一章/下一章、滚动复位）；`NavTab.novel` + 新 `novel` 图标，仅在装了小说插件时出现 | 右栏「目录 / 书评」切换、阅读器逐段段评（点段落 → 侧栏只读评论）、**听书条**（`novel.audio` + media_kit，进度/音色）、**插图渲染**、**宽屏双栏**（≥1180px 按字数均衡分栏）、**章节缓存 + 清理**（`data_dir/novels`，`novel.clear_cache`）；`flutter analyze` 0 issue，`flutter test` 5/5 |
| PC Rust Core | `models.rs` 增加 `PluginType::Novel` + 全套小说模型；`security.rs` 按类型校验必需能力；新增 `novel.rs`（`novel.home/category/search/detail/chapters/content/reviews/paragraph_comments/audio/bookshelf/set_bookshelf/report_progress` 12 个 RPC，含封面/插图代理、播放地址 SSRF 校验、`ok:false` 不当成功） | `cargo test`：新增 `test_idj1_novel_plugin_end_to_end`（安装→发现→搜索→详情→目录→正文→书评→段评→云端书架→上报进度，并断言缺 `chapters` 的 manifest 被拒）+ `novel::tests` 3 项映射单测 |
| iOS（发现 + 详情 + 听书 + 阅读器） | `PluginNovelViews.swift`：`PluginNovelBrowseView`（插件选择、分组/分类、书目、搜索、云端书架待加入条）、`PluginNovelDetailView`（详情、目录、只读书评/段评、加入书架并开读）、`ReviewsSheet`、`PluginNovelAudioView`、`PluginNovelImageView`（`idjimg://` 插图）；`NovelReader` 新增「段评」面板（段评/书评切换）与插件插图分支；`NovelViews` 书架分组 chips（`pluginGroup`）与 pinned/sortOrder 排序；`NovelSearchView` 并行搜索插件书源并单列分区；quick strip 新增「插件书源」入口 | `xcodebuild build` 通过；`PluginNovelTests` **8 项**通过（新增置顶/排序/分组用例） |
| iOS（运行时） | `PluginManifest.swift` 增加 `.novel`（必需能力）；新增 `PluginNovel.swift`（`PluginNovelSource` 键、`PluginNovelOut` 纯映射、`JSNovelProvider`、`PluginNovelText`）；`PluginRuntime` 导出探测名单补小说导出；`NovelStore` 增加 `addPluginBook/updatePluginToc/mergeCloudShelf/cloudShelfRows` 与进度上报钩子；`NovelWebLoader` 增加插件章节加载与刷新目录分支；`PluginAccountManager` 增加 `syncNovelShelf/syncNovelShelfItemAsync/reportNovelProgressAsync` 并并入 `syncAccount`；`PluginStore.novelPlugins` | `xcodebuild test -only-testing:STVTests/PluginNovelTests`：7 项通过（含云端书架 LWW 墓碑合并）；`PluginTests.testNoBundledPluginsAndLocalPacksValidate` 通过 |
| Android（分类 + 云端书架 + 阅读器） | `NovelSources.categories()` 插件分支；`PluginAccountManager.cloudShelf/adoptCloudShelfItem`（补目录 → `NovelCache` → 写进度 → 清待加入），书架顶部「云端书架」条；`PluginNovelPanels.kt`：**只读段评/书评抽屉**（`PluginNovelCommentsSheet`）与**听书播放条**（ExoPlayer + 插件请求头 + 音色 + 音频焦点 `NOVEL_AUDIO`）；阅读器菜单加「段评/书评」、听书面板内嵌插件音源；插件插图走 `NovelInlineImage` 的 `idjimg://` 分支（Coil）；书架支持 `groupName` 分组 chips 与 pinned/sortOrder 排序（`NovelCache.updateShelfMeta`） | `:app:compileDebugKotlin` 通过；`core` 小说测试 **9 项**全过 |
| Android | `PluginManifest.kt` 增加 `novel`（必需 `detail`+`chapters`+`content`）；新增 `PluginNovel.kt`（`PluginNovelSource`/`PluginNovelOut`/`PluginNovelContent`/书架模型/`PluginNovel` 运行时 + `PluginNovelBridge` 接缝）；`NovelSources.kt` 以 `_idjPlugin` 标记路由 `search/details/content`（`contentBatch` 逐章回退）并加 `onProgress`/`onChapterLoaded` 钩子；`PluginStore` 增加 `novel()/novelPlugins()` 与导出探测名单；`PluginAccountManager` 增加云端书架 LWW 合并 + 进度上报；`NovelScreen` 把已启用小说插件注入书源列表（书源选择器里直接出现，搜索→目录→正文全链路可用）；`NovelProgressStore.record` 触发上报 | JDK 21 下 `:app:compileDebugKotlin` 构建通过；`core` 新增 `PluginNovelTest`（8 项）全部通过（既有失败用例见 §3） |

## 2. 契约要点（实现时踩过的坑）

1. **导出探测是白名单**：iOS `PluginInstance.exported` 与 Android `KNOWN_OPTIONAL_EXPORTS` 都是硬编码函数名列表，新增导出必须同时登记，否则安装期会被判「脚本没有实现 chapters()」。
2. **段落索引必须连续**：`paragraphComments(paraIndex)` 绑定段落 `index`，宿主对缺失 `index` 的行按已接受行数补齐（不是按原始行号），否则段评会错位。
3. **目录顺序**：插件返回顺序即阅读顺序（旧→新），宿主不再按 `index` 重排；缺 `index` 时取上一行 +1。
4. **插图**：`content.images` 保留为 `idjimg://` 引用，但纯文本阅读器不内联打印 `<img>`；插图渲染随下阶段 UI 一起做。
5. **云端书架合并**：`accountBookshelf` 行只对**已在本机书架**的书应用 LWW 阅读位置；本机没有的书进入「云端待加入」列表；本机删除墓碑（`web|plugin:<id>|<bookId>`）优先于云端更旧的记录。

## 3. 已知环境限制与既有失败

- 默认 `java` 是 JDK 27，Gradle 8.11.1 拒绝启动；Android 验证统一用 `JAVA_HOME=/opt/homebrew/opt/openjdk@21`。
- `PluginHostTest.loginUrlCookieShareAndSessionPersistence` 在**纯净 HEAD**（`git worktree` 对照）上同样失败：`private_only` Cookie 被转发到 `api.example.com`。与本切片无关，未在本轮修复，留作独立问题。
- `PluginsSrc/`、`local-plugins/` 被 `.gitignore`（第三方源不进仓库）。参考插件因此镜像一份到 `examples/plugins/novel-wikisource/` 供审阅；打包仍从 `PluginsSrc/wikisource/` 生成，两份需同步。
- `desktop/rust/target/release/libidj_core.dylib` 若早于 `APP_VERSION` 变更（例如仍是 1.0.4），`flutter test` 的 FFI 用例会报 `appVersion` 不一致——先 `cargo build --release` 再跑测试。

## 4. 剩余阶段（UI 与产物）

### 阶段 A · iOS 小说 UI
- [x] 「插件书源」入口（`NovelHomeView` quick strip）+ `PluginNovelBrowseView`（插件选择、分组/分类、书目、搜索）
- [x] `PluginNovelDetailView`：`detail()` + `chapters()` + 加入书架（`NovelStore.addPluginBook` + `syncNovelShelfItemAsync`）+ 只读书评/段评抽屉（`ReviewsSheet`）
- [x] 云端书架区块：`NovelStore.cloudShelfRows(pluginID:)` → 「云端书架」横条，点一下补目录并入架 + 同步回站点
- [x] 听书：详情页「听书」→ `PluginNovelAudioView`（`audioPlay` + AVPlayer）
- [x] 阅读器内段评面板（段评/书评切换，按段落取 `paragraphComments`）
- [x] `PluginNovelText` 插图渲染（`PluginNovelImageView` + `idjimg://`）
- [x] 书架排序/分组：`pluginPinned` / `pluginSortOrder` / `pluginGroup` + 分组 chips
- [x] 搜索并入全局「搜书」（`NovelSearchView` 并行搜插件，结果单列分区）

### 阶段 B · Android 小说 UI
- [x] 插件书源进入书源选择器 + 发现页分类（`NovelSources.categories()` 插件分支）
- [x] 搜索 / 详情 / 目录 / 正文 / App 内缓存 / 阅读进度上报（复用现有 `NovelScreen`、`NovelReaderScreen`、`NovelCache`）
- [x] 云端书架「待加入」条（书架页顶部；`adoptCloudShelfItem` 补目录 + 写进度）
- [x] `PluginNovel.audio()` 运行时 API（听书播放器接线未做）
- [x] 阅读器段评抽屉（`PluginNovelCommentsSheet`，段评/书评）
- [x] 听书播放条（ExoPlayer + 插件 headers + 音色 + 音频焦点）
- [x] 插图渲染（滚动阅读器图片段走 Coil `idjimg://`）
- [x] 书架分组与排序（`groupName` chips + pinned/sortOrder）

### 阶段 C · PC（Rust + Flutter）
- [x] `NavTab.novel` + `NovelScreen`（书架 / 分类书目 / 详情目录 / 正文阅读 / 书评栏 / 逐段段评）+ `novel.*` RPC 全量接入
- [x] `library.rs` 持久化 `novel_shelf`（`pluginId + bookId` 为键，最多 500 行；LWW 按 `updatedAtMs`）
- [x] `.idjbackup` 导出 `portable.novelShelf` 并在导入时 LWW 合并（手机端忽略该键）
- [x] 双栏/宽屏排版（≥1180px 双栏）与插图渲染（`Image.network` + Rust 图片代理）
- [x] 评论侧栏：详情页「目录 / 书评」切换 + 阅读器点段落看段评（只读）
- [x] 听书条（`novel.audio` + media_kit：播放/暂停、进度拖动、音色切换）
- [x] 章节正文本地缓存（`data_dir/novels`，按 `plugin|book|chapter` 哈希）+ `novel.clear_cache` + 书架面板清理按钮

### 阶段 D · 账号与同步收尾
- [x] 登录态差异提示：iOS「插件书源」页与 Android 书架都以 `lastSyncNote` 文案呈现失败原因（「同步未生效：…」）。
- [x] 累计阅读时长不可靠：契约与三端 UI 都只同步章节位置（不提供刷时长能力，听书/阅读面板无时长上报）。
- [x] `audioPlay` 三端均已接线：iOS `PluginNovelAudioView`（AVPlayer）、Android `PluginNovelListenPanel`（ExoPlayer）、PC 听书条（media_kit）。

## 5. 最终验证（本轮收口）

| 层 | 命令 | 结果 |
| :--- | :--- | :--- |
| Rust | `cd desktop/rust && cargo build --release && cargo test` | release 构建通过；**16 tests passed**（含 `test_idj1_novel_plugin_end_to_end`：安装→发现→搜索→详情→目录→正文缓存→清理→书评→段评→听书→云端书架→进度；缺 `chapters` 的 manifest 被拒） |
| 桌面壳 | `flutter analyze --no-pub && flutter test --no-pub` | **0 issue / 5 tests passed**（FFI RPC + 小说载荷/书评解析） |
| iOS | `xcodebuild test -only-testing:STVTests/PluginNovelTests -only-testing:STVTests/PluginTests` | **TEST SUCCEEDED（44 个用例通过）**，其中 `PluginNovelTests` 8 项 |
| Android | `./gradlew :core:test --tests 'app.iduanju.core.plugin.*' :app:compileDebugKotlin` | 小说测试 **9 项全过**，`:app:compileDebugKotlin` 通过；`PluginHostTest.loginUrlCookieShareAndSessionPersistence` 为既有失败（纯净 HEAD 同样失败，见 §3） |

参考插件共两个：`examples/plugins/novel-wikisource/`（维基文库，公有领域古籍）与
`examples/plugins/novel-fanqie/`（番茄小说：书城/榜单/详情/目录/正文走 SSR，正文的字体混淆在插件内解码；
搜索走 App 读接口——内置 `openfanqie` 协议模块做匿名设备注册与 gorgon/medusa 签名，实测可返回搜索结果；
另附 `tools/fanqie_font_map.py` 重建解码表，`docs/plugins/FANQIE-SIGN-RESEARCH_ZH.md` 记录了 Web 签名
（a_bogus）为什么走不通以及最终方案）。参考插件没有段评/书评/听书能力，所以这三条链路由 PC 的端到端测试（fixture 插件声明 `reviews`/`paragraphComments`/`audioPlay`）与三端编译/单测覆盖；真实站点验证走各端「插件调试」与本文档 §6 的手工清单。

## 6. 自测命令

```bash
# 打包（同时重算 integrity；iOS/Android 的 local-plugins 测试会逐个校验 manifest + 导出）
python3 scripts/pack-plugins.py

# PC：后端 + 桌面壳（Flutter 侧需先有 release dylib）
cd desktop/rust && cargo build --release && cargo test
cd .. && flutter analyze --no-pub && flutter test --no-pub

# iOS
IDJ_PYTHON=0 xcodegen generate
IDJ_PYTHON=0 xcodebuild test -project STV.xcodeproj -scheme STV \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:STVTests/PluginNovelTests -only-testing:STVTests/PluginTests

# Android（需 JDK 21）
cd android && ./gradlew :core:test --tests 'app.iduanju.core.plugin.*'
```

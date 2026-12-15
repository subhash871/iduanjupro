# i短剧 (iDuanJu) PC 桌面端（Rust Core + Flutter Desktop）

面向 **macOS / Windows / Linux** 的纯净插件驱动桌面影音中心（GPL-3.0，零内置第三方片源，不含小说模块）。

## 架构概览

- **Rust 引擎层（`desktop/rust/` · `idj_core`）**：
  - `idj1` QuickJS 插件沙箱（完整实现 `host.http` 域名白名单 + 防内网 SSRF、`host.html` CSS 解析、`host.crypto` AES/HMAC/RSA/Hash、`host.codec`、`host.m3u8`、1MB 私有 KV 存储与实时日志）。
  - **本地流媒体代理（Axum `127.0.0.1:<port>`）**：自定义请求头转发、HLS 去假头（`stripFakeHeader`）与 Key 覆写、ISO/IEC 23001-7 **CENC AES-128-CTR MP4 解密**、漫画条纹拼图（`stripes`）与 AES 图片解密。
  - **无服务端音乐运行时**：MusicFree 单插件 / `plugins.json` 订阅、洛雪自定义音源、公网 LRCLIB 同步歌词兜底、Navidrome（OpenSubsonic）NAS 直连。
  - **可选扩展（默认关闭，对齐 v1.0.0）**：MacCMS 采集站、M3U/M3U8 IPTV 直播与 TVBox JSON 配置导入。
  - **跨端同步**：`.idjbackup` 导出/导入与 WebDAV 双向同步（自动保留 iOS/Android 原生快照与小说书架 `remoteCarryover`，PC 同步绝不覆盖手机端小说数据）。
- **Flutter Desktop UI（`desktop/lib/`）**：
  - 1:1 延续现行 iOS/Android **黑曜石涂鸦设计体系**（深黑曜石 `#0A0A0C` / 暖纸昼光 `#F6F5F1` + 电光酸橙 `#C8F542` / `#4F6B00` + `YMControlSurface` / `YMDockSurface` 深墨圆头细虚线控件 + 双笔蜡笔图标 + 四角星标题 + 手绘波浪开关 + 打孔「今日乐签」）。
  - `media_kit`（`libmpv` GPU 纹理零拷贝硬解）：支持 `16:9 影院` ↔ `9:16 竖屏短剧`（漫射光晕 + 鼠标滚轮切集）、顶部安全区弹幕、快捷键（`Space` / `←→` / `[]` / `D` / `P`）与 **9:16 置顶摸鱼小窗**（`window_manager`）。
  - 支持全局文件拖拽（`.idjplugin` / `.js` / `.m3u` / `.json` / `.idjbackup` / 本地 `.mp4` `.mkv`）与 `⌘K` / `Ctrl+K` 全局命令面板。

## 快速构建与运行

### macOS
```bash
./desktop/scripts/build_macos.sh
open desktop/build/macos/Build/Products/Release/iduanju_desktop.app
```

### Windows / Linux
```bash
# 1. 编译 Rust 核心动态库
cd desktop/rust && cargo build --locked --release
# 2. 运行或打包 Flutter 桌面端（确保生成的 idj_core.dll / libidj_core.so 位于可执行文件同级或 rust/target/release/）
cd .. && flutter run -d windows   # 或 -d linux
```

## 测试
```bash
cd desktop/rust && cargo test --locked
cd desktop && flutter analyze && flutter test
```

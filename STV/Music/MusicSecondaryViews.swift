import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

// MARK: - 1. Dedicated Music & Sources Settings Page (Mounted in 我的 -> 音乐与音源设置)

struct MusicSettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var lxStore = LXMusicSourceStore.shared
    @ObservedObject private var mfStore = MusicFreePluginStore.shared
    @ObservedObject private var fxStore = MusicFXStore.shared
    @ObservedObject private var audioRoute = MusicAudioRoute.shared
    @ObservedObject private var arbiter = AppAudioArbiter.shared
    @ObservedObject private var player = MusicPlayerEngine.shared
    @ObservedObject private var pluginStore = PluginStore.shared
    @ObservedObject private var accounts = PluginAccountManager.shared

    @State private var loginPluginID: String?
    @State private var showAddNAS = false
    @State private var showImportLX = false
    @State private var showImportMF = false
    @State private var showEffects = false
    @State private var toast: String?

    private var pad: CGFloat { layout.pagePadding }
    private var musicPlugins: [InstalledPlugin] {
        pluginStore.plugins.filter { $0.manifest.type == .music }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header explainer
                VStack(alignment: .leading, spacing: 6) {
                    Text("单软件无服务端 · 纯净本机架构")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(YMTheme.fg(scheme))
                    Text("App 保持纯净，不内置第三方在线音乐平台。支持通过外部音乐插件（.idjplugin）、MusicFree 插件（.js / 订阅）、洛雪自定义音源（.js）以及个人 NAS（Navidrome / Emby / 飞牛音乐）自由扩展，所有凭证与曲库均保存在本机。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(YMTheme.secondary(scheme))
                        .lineSpacing(3)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ymCard(radius: 20)

                // 1. Installed External Music Plugins & Universal Account Login
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionTitle("外部音乐插件与账号", subtitle: "通过插件管理导入 .idjplugin 音乐源")
                        Spacer()
                        Button { Router.push(.plugins) } label: {
                            Label("插件管理", systemImage: "puzzlepiece.extension")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(YMTheme.accent(scheme))
                        }
                        .buttonStyle(.plain)
                    }
                    if musicPlugins.isEmpty {
                        let hasLX = lxStore.sources.contains(where: \.enabled)
                        Button { Router.push(.plugins) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "puzzlepiece.extension")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(YMTheme.accent(scheme))
                                    .frame(width: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(hasLX ? "还需安装音乐曲库插件" : "暂未安装音乐插件")
                                        .font(.system(size: 14.5, weight: .bold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                    Text(
                                        hasLX
                                            ? "洛雪 .js 仅解析音频直链；前往「插件管理」导入音乐目录插件（.idjplugin）即可开启搜歌、榜单并联动下方洛雪音源"
                                            : "前往「插件管理」导入 .idjplugin 或添加订阅，支持搜歌、榜单、歌词与通用扫码登录"
                                    )
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .lineSpacing(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                            .padding(14)
                            .ymCard(radius: 18)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(musicPlugins) { rec in
                            let prof = accounts.profile(for: rec.id)
                            let allowsLogin = rec.manifest.allowsLogin
                            let isSyncing = accounts.syncing.contains(rec.id)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 12) {
                                    if let av = prof?.avatarUrl, !av.isEmpty {
                                        YMCoverImage(url: av, isCircle: true)
                                            .frame(width: 40, height: 40)
                                    } else {
                                        Circle()
                                            .fill(prof != nil ? YMTheme.accent(scheme).opacity(0.20) : YMTheme.fill(scheme))
                                            .frame(width: 40, height: 40)
                                            .overlay(
                                                Image(systemName: prof != nil ? "person.crop.circle.badge.checkmark" : "music.note")
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(prof != nil ? YMTheme.accent(scheme) : YMTheme.secondary(scheme))
                                            )
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(rec.manifest.name)
                                                .font(.system(size: 15, weight: .bold))
                                                .foregroundStyle(YMTheme.fg(scheme))
                                            if prof != nil {
                                                Text("已登录")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(scheme == .dark ? .black : .white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Capsule().fill(YMTheme.accent(scheme)))
                                            }
                                        }
                                        Text(prof?.nickname ?? (MusicSourceKind.fromPluginID(rec.id).map { sourceLoginSubtitle($0) } ?? (rec.manifest.description ?? "v\(rec.manifest.version)")))
                                            .font(.system(size: 12))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { rec.enabled },
                                        set: { pluginStore.setEnabled(rec.id, $0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(YMToggleStyle())
                                }
                                if allowsLogin && rec.enabled {
                                    HStack(spacing: 8) {
                                        if prof != nil {
                                            Button(isSyncing ? "同步中…" : "同步云歌单") {
                                                Task {
                                                    await accounts.syncAccount(rec.id, force: true)
                                                    if let note = accounts.lastSyncNote[rec.id] { showToast(note) }
                                                }
                                            }
                                            .disabled(isSyncing)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(YMTheme.fg(scheme))
                                            .padding(.horizontal, 11).frame(height: 28)
                                            .background(Capsule().fill(YMTheme.fill(scheme)))
                                            .buttonStyle(.plain)

                                            Button("退出") {
                                                Task {
                                                    await accounts.logout(rec.id)
                                                    showToast("已退出 \(rec.manifest.name)")
                                                }
                                            }
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                            .padding(.horizontal, 11).frame(height: 28)
                                            .background(Capsule().fill(YMTheme.fill(scheme)))
                                            .buttonStyle(.plain)
                                        }
                                        Spacer()
                                        Button(prof != nil ? "重新登录" : "账号登录") {
                                            loginPluginID = rec.id
                                        }
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(scheme == .dark ? .black : .white)
                                        .padding(.horizontal, 13).frame(height: 28)
                                        .background(Capsule().fill(YMTheme.fg(scheme)))
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(14)
                            .ymCard(radius: 18)
                        }
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("失败自动换源")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(YMTheme.fg(scheme))
                            Text("优先匹配个人 NAS 原声，再在已安装的音乐插件间自动补全")
                                .font(.system(size: 11.5))
                                .foregroundStyle(YMTheme.secondary(scheme))
                        }
                        Spacer()
                        Toggle("", isOn: $store.settings.autoFallback)
                            .labelsHidden()
                            .toggleStyle(YMToggleStyle())
                    }
                    .padding(14)
                    .ymCard(radius: 16)
                }

                // 1.4 Yimeng 10-Band Equalizer & Live Audio Route
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("译梦音效与均衡器", subtitle: audioRoute.capabilityNote)
                    Button { showEffects = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(fxStore.settings.on ? YMTheme.accent(scheme) : YMTheme.secondary(scheme))
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fxStore.settings.on ? "10 段均衡器 · \(fxStore.settings.preset)" : "10 段图形均衡器（关闭 · 原始直通）")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("11 种预设曲线 · 低音增强 · 人声清晰 · 防削波峰值限制器")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12))
                                .foregroundStyle(YMTheme.secondary(scheme))
                        }
                        .padding(14)
                        .ymCard(radius: 16)
                    }
                    .buttonStyle(.plain)
                }

                // 1.5 Preferred Audio Quality
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("全局首选播放音质", subtitle: "按已安装音乐插件、洛雪音源与个人 NAS 实际支持档位自动匹配")
                    VStack(spacing: 8) {
                        ForEach(MusicAudioQuality.allCases) { q in
                            let selected = store.settings.preferredQuality == q
                            Button {
                                MusicPlayerEngine.shared.switchQuality(to: q)
                                showToast("默认音质已设为 \(q.label)")
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(q.label)
                                                .font(.system(size: 14.5, weight: .bold))
                                                .foregroundStyle(selected ? YMTheme.accent(scheme) : YMTheme.fg(scheme))
                                            if q == .hires || q == .lossless {
                                                Text(q == .hires ? "HR" : "SQ")
                                                    .font(.system(size: 9.5, weight: .black))
                                                    .foregroundStyle(scheme == .dark ? .black : .white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Capsule().fill(YMTheme.accent(scheme)))
                                            }
                                        }
                                        Text(q.detail)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                    }
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(YMTheme.accent(scheme))
                                    }
                                }
                                .padding(12)
                                .ymCard(radius: 16)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 2.2 MusicFree plugins & subscriptions (.js / plugins.json)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionTitle("MusicFree 音乐插件（.js / 订阅）", subtitle: "本机 QuickJS 沙箱 · 自带搜歌/榜单/歌单/播放")
                        Spacer()
                        Button {
                            showImportMF = true
                        } label: {
                            Label("导入", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(scheme == .dark ? .black : .white)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(YMTheme.fg(scheme)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("music.mf.import")
                    }

                    if !mfStore.subscriptions.isEmpty {
                        ForEach(mfStore.subscriptions) { sub in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("订阅 · \(sub.name)")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                        .lineLimit(1)
                                    Text("共 \(sub.pluginCount) 个插件 · \(sub.url)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    Task {
                                        do {
                                            let res = try await mfStore.refreshSubscription(sub)
                                            showToast("订阅已更新：导入 \(res.plugins.count) 个插件")
                                        } catch {
                                            showToast("订阅更新失败：\(error.localizedDescription)")
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .frame(width: 28, height: 28)
                                        .background(Circle().fill(YMTheme.fill(scheme)))
                                }
                                .buttonStyle(.plain)
                                Button {
                                    mfStore.removeSubscription(sub.id)
                                    showToast("已移除订阅")
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .ymCard(radius: 14)
                        }
                    }

                    if mfStore.plugins.isEmpty {
                        Button { showImportMF = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(YMTheme.accent(scheme))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("导入 MusicFree 插件或订阅链接")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                    Text("支持单文件 .js 与 plugins.json 订阅，装完即可直接搜歌、看榜、播歌并联动洛雪音源")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(YMTheme.secondary(scheme))
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(Array(mfStore.plugins.enumerated()), id: \.element.id) { idx, cfg in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(cfg.name)
                                                .font(.system(size: 14.5, weight: .bold))
                                                .foregroundStyle(YMTheme.fg(scheme))
                                                .lineLimit(1)
                                            Text("v\(cfg.version)")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(YMTheme.accent(scheme))
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Capsule().fill(YMTheme.accent(scheme).opacity(0.14)))
                                        }
                                        Text(cfg.author.isEmpty ? "MusicFree 社区插件" : cfg.author)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if idx > 0 {
                                        Button {
                                            withAnimation(.snappy) { mfStore.promote(cfg.id) }
                                            showToast("已置顶 \(cfg.name)")
                                        } label: {
                                            Image(systemName: "arrow.up.to.line")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .frame(width: 28, height: 28)
                                                .background(Circle().fill(YMTheme.fill(scheme)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if (cfg.sourceURL ?? cfg.srcUrl)?.isEmpty == false {
                                        Button {
                                            Task {
                                                do {
                                                    let updated = try await mfStore.refresh(cfg)
                                                    showToast("已更新 \(updated.name) v\(updated.version)")
                                                } catch {
                                                    showToast("更新失败：\(error.localizedDescription)")
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "arrow.clockwise")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .frame(width: 28, height: 28)
                                                .background(Circle().fill(YMTheme.fill(scheme)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Toggle("", isOn: Binding(
                                        get: { cfg.enabled },
                                        set: { mfStore.setEnabled(cfg.id, $0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(YMToggleStyle())
                                    Button {
                                        mfStore.remove(cfg.id)
                                        showToast("已移除 \(cfg.name)")
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                    }
                                    .buttonStyle(.plain)
                                }
                                if !cfg.capabilityBadges.isEmpty {
                                    HStack(spacing: 6) {
                                        ForEach(cfg.capabilityBadges, id: \.self) { badge in
                                            Text(badge)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                                .background(Capsule().fill(YMTheme.fill(scheme)))
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                    }
                }

                // 2.5 LX Music (洛雪音乐) Custom Source JS Scripts
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionTitle("洛雪自定义音源（LX Music .js）", subtitle: "本机 QuickJS 沙箱运行 · 兼容洛雪 v2 协议")
                        Spacer()
                        Button {
                            showImportLX = true
                        } label: {
                            Label("导入", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(scheme == .dark ? .black : .white)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(YMTheme.fg(scheme)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("music.lx.import")
                    }

                    if lxStore.sources.isEmpty {
                        Button { showImportLX = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "curlybraces.square")
                                    .font(.system(size: 18))
                                    .foregroundStyle(YMTheme.accent(scheme))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("导入洛雪音乐自定义音源脚本（.js）")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                    Text("支持链接、剪贴板或本地 .js 文件，未登录或仅试听时自动补全完整直链与无损")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(YMTheme.secondary(scheme))
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("优先使用洛雪音源解析")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("关闭时仅在官方直连失败或仅返 30 秒试听时自动启用洛雪源")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                            Spacer()
                            Toggle("", isOn: $lxStore.preferLXSource)
                                .labelsHidden()
                                .toggleStyle(YMToggleStyle())
                        }
                        .padding(14)
                        .ymCard(radius: 16)

                        ForEach(Array(lxStore.sources.enumerated()), id: \.element.id) { idx, cfg in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(cfg.name)
                                                .font(.system(size: 14.5, weight: .bold))
                                                .foregroundStyle(YMTheme.fg(scheme))
                                                .lineLimit(1)
                                            Text("v\(cfg.version)")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(YMTheme.accent(scheme))
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Capsule().fill(YMTheme.accent(scheme).opacity(0.16)))
                                        }
                                        let metaLine = [cfg.author.isEmpty ? nil : cfg.author, cfg.qualitySummary].compactMap { $0 }.joined(separator: " · ")
                                        Text(metaLine)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if idx > 0 {
                                        Button {
                                            withAnimation(.snappy) { lxStore.promote(cfg.id) }
                                        } label: {
                                            Image(systemName: "arrow.up.to.line")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .frame(width: 28, height: 28)
                                                .background(Circle().fill(YMTheme.fill(scheme)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if cfg.sourceURL != nil {
                                        Button {
                                            Task {
                                                do {
                                                    let updated = try await lxStore.refresh(cfg)
                                                    showToast("已更新 \(updated.name) v\(updated.version)")
                                                } catch {
                                                    showToast("更新失败：\(error.localizedDescription)")
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "arrow.clockwise")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .frame(width: 28, height: 28)
                                                .background(Circle().fill(YMTheme.fill(scheme)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Toggle("", isOn: Binding(
                                        get: { cfg.enabled },
                                        set: { lxStore.setEnabled(cfg.id, $0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(YMToggleStyle())
                                    Button {
                                        lxStore.remove(cfg.id)
                                        showToast("已移除 \(cfg.name)")
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                    }
                                    .buttonStyle(.plain)
                                }
                                if !cfg.platformBadges.isEmpty {
                                    HStack(spacing: 6) {
                                        ForEach(cfg.platformBadges, id: \.self) { badge in
                                            Text(badge)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(YMTheme.secondary(scheme))
                                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                                .background(Capsule().fill(YMTheme.fill(scheme)))
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                    }
                }

                // 3. Personal NAS direct servers
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionTitle("个人曲库直连（NAS）", subtitle: "Navidrome · Emby · 飞牛音乐")
                        Spacer()
                        Button {
                            showAddNAS = true
                        } label: {
                            Label("添加", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(scheme == .dark ? .black : .white)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(YMTheme.fg(scheme)))
                        }
                        .buttonStyle(.plain)
                    }

                    if store.nasConfigs.isEmpty {
                        Button { showAddNAS = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "externaldrive.connected.to.line.below")
                                    .font(.system(size: 18))
                                    .foregroundStyle(YMTheme.accent(scheme))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("直连你的 Navidrome / Emby / 飞牛音乐")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                    Text("手机直连家中 FLAC / ALAC 原流，无需中转服务器")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(YMTheme.secondary(scheme))
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(store.nasConfigs) { cfg in
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(YMTheme.accent(scheme))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(cfg.name) · \(cfg.kind.label)")
                                        .font(.system(size: 14.5, weight: .bold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                    Text(cfg.serverURL)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(YMTheme.secondary(scheme))
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("同步") {
                                    showToast("正在直连 \(cfg.name)…")
                                    Task {
                                        let tracks = await MusicProviderHub.shared.fetchNASTracks(config: cfg)
                                        store.setNASTracks(tracks, for: cfg.id)
                                        showToast(tracks.isEmpty ? "连接失败，请检查地址与账号" : "已加载 \(tracks.count) 首曲目")
                                    }
                                }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(YMTheme.accent(scheme))
                                .buttonStyle(.plain)
                                Button {
                                    store.deleteNAS(id: cfg.id)
                                    showToast("已移除 \(cfg.name)")
                                } label: {
                                    Image(systemName: "trash").font(.system(size: 13)).foregroundStyle(YMTheme.secondary(scheme))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(14)
                            .ymCard(radius: 16)
                        }
                    }
                }

                // 4. Video / Audiobook interruption resume policy
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("看视频 / 听书打断后的续播策略", subtitle: "拔出耳机一律不自动外放")
                    VStack(spacing: 8) {
                        ForEach(MusicResumePolicy.allCases) { p in
                            let selected = arbiter.resumePolicy == p
                            Button {
                                arbiter.resumePolicy = p
                                DS.tick()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.label)
                                            .font(.system(size: 14.5, weight: .bold))
                                            .foregroundStyle(selected ? YMTheme.accent(scheme) : YMTheme.fg(scheme))
                                        Text(p.detail)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(YMTheme.secondary(scheme))
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(YMTheme.accent(scheme))
                                    }
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(selected ? YMTheme.accent(scheme).opacity(0.12) : YMTheme.fill(scheme).opacity(0.45))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .ymCard(radius: 18)
                }

                // 5. Lyrics & Offline LRU Cache
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("歌词与本机缓存", subtitle: nil)
                    VStack(spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("LRCLIB 社区逐行歌词补全")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("外语/独立歌曲缺词时直连 LRCLIB 补齐")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                            Spacer()
                            Toggle("", isOn: $store.settings.lrclibEnabled)
                                .labelsHidden()
                                .toggleStyle(YMToggleStyle())
                        }
                        Divider().background(YMTheme.divider(scheme))
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("离线音频缓存（LRU）")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("已缓存 \(store.cachedCount) 首 · \(store.formattedCacheSize)（上限 \(store.settings.maxCacheMB) MB）")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                            Spacer()
                            Button("清空") {
                                store.clearAudioCache()
                                showToast("已清空离线音乐缓存")
                            }
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(YMTheme.heart)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(YMTheme.heart.opacity(0.14)))
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .ymCard(radius: 18)
                }
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, player.shouldShowGlobalMiniBar ? 96 : 36)
        }
        .scrollIndicators(.hidden)
        .background(YMTheme.base(scheme).ignoresSafeArea())
        .dsNavigation("音乐与音源设置")
        .dsToast($toast, icon: "checkmark.circle.fill", bottom: player.shouldShowGlobalMiniBar ? 78 : 18)
        .sheet(isPresented: Binding(get: { loginPluginID != nil }, set: { if !$0 { loginPluginID = nil } })) {
            if let pid = loginPluginID {
                if let kind = MusicSourceKind.fromPluginID(pid) {
                    MusicSourceLoginSheet(pluginID: pid, kind: kind) { msg in
                        showToast(msg)
                    }
                } else {
                    PluginLoginSheet(pluginID: pid) {
                        showToast("登录成功")
                        Task { _ = await store.syncCloudPlaylists() }
                    }
                }
            }
        }
        .sheet(isPresented: $showEffects) {
            MusicEffectsSheet()
        }
        .sheet(isPresented: $showAddNAS) {
            MusicAddNASSheet { cfg in
                store.saveNAS(cfg)
                showToast("已保存 \(cfg.kind.label) 直连配置")
                Task {
                    let tracks = await MusicProviderHub.shared.fetchNASTracks(config: cfg)
                    store.setNASTracks(tracks)
                    if !tracks.isEmpty { showToast("已直连 \(cfg.name)：加载 \(tracks.count) 首曲目") }
                }
            }
        }
        .sheet(isPresented: $showImportLX) {
            MusicImportLXSheet { msg in showToast(msg) }
        }
        .sheet(isPresented: $showImportMF) {
            MusicImportMFSheet { msg in showToast(msg) }
        }
    }

    private func sectionTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(YMTheme.fg(scheme))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(YMTheme.secondary(scheme))
            }
        }
    }

    private func sourceLoginSubtitle(_ kind: MusicSourceKind) -> String {
        switch kind {
        case .netease: return "手机号 / 邮箱 / 扫码 / 桌面网页 / Cookie"
        case .qq: return "QQ与微信扫码 / 手机号 / 桌面网页 / Cookie"
        case .kugou: return "手机号 / 酷狗与微信扫码 / 桌面网页 / Cookie"
        case .qishui: return "抖音扫码 / 桌面网页 / Cookie（免登录也可播）"
        default: return "支持内置网页登录与 Cookie 导入"
        }
    }

    private func showToast(_ msg: String) {
        toast = msg
    }
}

private struct MusicImportLXSheet: View {
    let onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var rawScript = ""
    @State private var busy = false
    @State private var errorMsg: String?

    var body: some View {
        DSSheet("导入洛雪自定义音源", subtitle: "支持 LX Music 标准 .js 脚本链接、剪贴板或本地文件", onClose: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("通过链接导入（.js）")
                        .dsFont(13, .semibold, relativeTo: .footnote).foregroundStyle(STVTheme.secondary)
                    HStack(spacing: 8) {
                        DSTextField("https://example.com/lx-source.js", text: $urlText, icon: "link")
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button {
                            urlText = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        } label: { MiniButtonLabel(title: "粘贴") }
                        .buttonStyle(PressScale())
                    }
                    Button {
                        Task { await submitURL() }
                    } label: {
                        ZStack {
                            PillButtonLabel(title: busy ? "" : "下载并校验导入", tone: .accent, expand: true)
                            if busy { DSSpinner(size: 18, tint: STVTheme.onAccent) }
                        }
                    }
                    .buttonStyle(PressScale(scale: 0.98)).disabled(busy || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    VStack(spacing: 0) {
                        Button {
                            Task { await importFromClipboard() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.on.clipboard").foregroundStyle(STVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("从剪贴板导入").font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
                                    Text("自动识别链接或完整洛雪 JS 脚本源码").font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                            }
                            .padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(busy)
                        Hairline()
                        Button {
                            Task { await pickJSFile() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder").foregroundStyle(STVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("从本地文件导入").font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
                                    Text("选择 .js / .txt 洛雪音源脚本文件").font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                            }
                            .padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(busy)
                    }
                    .padding(.horizontal, 14)
                    .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DSTone.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DSTone.dangerSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Text("说明：洛雪音乐源（LX Music 自定义音源）是符合 globalThis.lx 规范的社区 JS 解析脚本。本软件不内置第三方音源，导入后仅在本机 QuickJS 沙箱中执行，禁止访问局域网/本机地址。")
                        .font(.system(size: 12)).foregroundStyle(STVTheme.tertiary).lineSpacing(4)
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
            }
        }
        .dsSheetChrome([.medium, .large])
    }

    private func submitURL() async {
        busy = true; errorMsg = nil
        do {
            let cfg = try await LXMusicSourceStore.shared.importFromURL(urlText)
            busy = false
            onDone("已导入洛雪源「\(cfg.name)」(\(cfg.platformBadges.joined(separator: "/")))")
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }

    private func importFromClipboard() async {
        let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clip.isEmpty else { errorMsg = "剪贴板为空"; return }
        if clip.hasPrefix("http://") || clip.hasPrefix("https://"), !clip.contains("\n") {
            urlText = clip
            await submitURL()
            return
        }
        busy = true; errorMsg = nil
        do {
            let cfg = try await LXMusicSourceStore.shared.importScript(clip)
            busy = false
            onDone("已导入洛雪源「\(cfg.name)」(\(cfg.platformBadges.joined(separator: "/")))")
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }

    private func pickJSFile() async {
        let urls = await SystemFilePicker.pick(types: [.javaScript, .sourceCode, .plainText, .text, .data, .item])
        guard let u = urls.first else { return }
        busy = true; errorMsg = nil
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try SystemFilePicker.readAndClean(u, maxBytes: 4 << 20)
            }.value
            let text = String(decoding: loaded.data, as: UTF8.self)
            let fallback = u.deletingPathExtension().lastPathComponent
            let cfg = try await LXMusicSourceStore.shared.importScript(text, sourceURL: nil, fallbackName: fallback)
            busy = false
            onDone("已导入洛雪源「\(cfg.name)」(\(cfg.platformBadges.joined(separator: "/")))")
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }
}

// MARK: - 1.6 MusicFree Plugin & Subscription Importer Sheet

struct MusicImportMFSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var busy = false
    @State private var errorMsg: String?
    var onDone: (String) -> Void

    var body: some View {
        DSSheet("导入 MusicFree 插件 / 订阅", subtitle: "兼容标准 MusicFree .js 插件与 plugins.json 订阅，本机沙箱运行") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("方式一：通过插件链接或订阅链接导入")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.secondary)
                    HStack(spacing: 8) {
                        TextField("https://.../plugins.json 或 index.js", text: $urlText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.system(size: 14))
                            .padding(.horizontal, 12).frame(height: 44)
                            .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                urlText = clip
                            }
                        } label: {
                            Text("粘贴").font(.system(size: 13.5, weight: .semibold))
                                .padding(.horizontal, 12).frame(height: 44)
                                .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PressScale())
                    }
                    Button {
                        Task { await submitURL() }
                    } label: {
                        ZStack {
                            PillButtonLabel(title: busy ? "" : "下载并校验导入", tone: .accent, expand: true)
                            if busy { DSSpinner(size: 18, tint: STVTheme.onAccent) }
                        }
                    }
                    .buttonStyle(PressScale(scale: 0.98)).disabled(busy || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    VStack(spacing: 0) {
                        Button {
                            Task { await importFromClipboard() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.on.clipboard").foregroundStyle(STVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("从剪贴板导入").font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
                                    Text("自动识别插件/订阅链接或完整 JS 插件源码").font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                            }
                            .padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(busy)
                        Hairline()
                        Button {
                            Task { await pickFile() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder").foregroundStyle(STVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("从本地文件导入").font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
                                    Text("选择 .js MusicFree 插件文件").font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                            }
                            .padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(busy)
                    }
                    .padding(.horizontal, 14)
                    .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DSTone.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DSTone.dangerSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Text("说明：兼容社区 MusicFree（CommonJS module.exports）插件与 plugins.json 订阅，内置 axios / cheerio / crypto-js / dayjs / he / qs / big-integer 沙箱运行时，禁止访问局域网与本机地址。")
                        .font(.system(size: 12)).foregroundStyle(STVTheme.tertiary).lineSpacing(4)
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
            }
        }
        .dsSheetChrome([.medium, .large])
    }

    private func submitURL() async {
        busy = true; errorMsg = nil
        do {
            let res = try await MusicFreePluginStore.shared.importFromURL(urlText)
            busy = false
            if res.subscription != nil {
                onDone("已导入 MusicFree 订阅：成功 \(res.plugins.count) 个" + (res.failedCount > 0 ? "（跳过 \(res.failedCount) 个）" : ""))
            } else if let first = res.plugins.first {
                onDone("已导入 MusicFree「\(first.name)」(\(first.capabilityBadges.joined(separator: "/")))")
            }
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }

    private func importFromClipboard() async {
        let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clip.isEmpty else { errorMsg = "剪贴板为空"; return }
        if clip.hasPrefix("http://") || clip.hasPrefix("https://"), !clip.contains("\n") {
            urlText = clip
            await submitURL()
            return
        }
        busy = true; errorMsg = nil
        do {
            let cfg = try await MusicFreePluginStore.shared.importScript(clip)
            busy = false
            onDone("已导入 MusicFree「\(cfg.name)」(\(cfg.capabilityBadges.joined(separator: "/")))")
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }

    private func pickFile() async {
        let urls = await SystemFilePicker.pick(types: [.javaScript, .sourceCode, .plainText, .text, .data, .item])
        guard let u = urls.first else { return }
        busy = true; errorMsg = nil
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try SystemFilePicker.readAndClean(u, maxBytes: 4 << 20)
            }.value
            let text = String(decoding: loaded.data, as: UTF8.self)
            let fallback = u.deletingPathExtension().lastPathComponent
            let cfg = try await MusicFreePluginStore.shared.importScript(text, sourceURL: nil, fallbackName: fallback)
            busy = false
            onDone("已导入 MusicFree「\(cfg.name)」(\(cfg.capabilityBadges.joined(separator: "/")))")
            dismiss()
        } catch {
            busy = false
            errorMsg = error.localizedDescription
        }
    }
}


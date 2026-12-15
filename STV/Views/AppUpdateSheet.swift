import SwiftUI

/// Sheet shown when a newer iOS release is available on GitHub Releases.
struct AppUpdateSheet: View {
    let release: AppReleaseInfo
    @ObservedObject var updater: AppUpdater
    @Environment(\.openURL) private var openURL

    private var notesText: String {
        let plain = AppReleaseInfo.plainNotes(release.notes)
        return plain.isEmpty ? release.name : plain
    }

    private var metaLine: String {
        var parts = ["当前 \(updater.currentVersionString)"]
        if release.ipaSize > 0 {
            let mb = Double(release.ipaSize) / 1_048_576.0
            parts.append(String(format: "IPA %.1f MB", mb))
        }
        if !updater.mirrorPrefix.isEmpty {
            parts.append("镜像加速")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        IconWell(systemName: "arrow.down.app.fill", size: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("发现新版本 \(release.versionName)")
                                .dsFont(20, .bold, relativeTo: .title3)
                                .foregroundStyle(STVTheme.text)
                            Text(metaLine)
                                .dsFont(13, relativeTo: .footnote)
                                .foregroundStyle(STVTheme.secondary)
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("更新内容")
                            .dsFont(13, .semibold, relativeTo: .footnote)
                            .foregroundStyle(STVTheme.secondary)
                        Text(notesText)
                            .dsFont(14, relativeTo: .body)
                            .foregroundStyle(STVTheme.text)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .dsCard(16)

                    Text("下载 IPA 后可通过 TrollStore 或自签工具覆盖安装；开启「自动检测更新」关闭后仅需在「我的 → 检查更新」手动检查。")
                        .dsFont(12, relativeTo: .caption)
                        .foregroundStyle(STVTheme.tertiary)
                        .lineSpacing(3)

                    VStack(spacing: 10) {
                        Button {
                            if let url = updater.downloadURL(for: release) {
                                openURL(url)
                            }
                            updater.dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                Text("下载 IPA 安装包")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .foregroundStyle(STVTheme.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(STVTheme.accent, in: Capsule())
                        }
                        .buttonStyle(PressScale(scale: 0.98))

                        if let pageURL = updater.releasePageURL(for: release) {
                            Button {
                                openURL(pageURL)
                                updater.dismiss()
                            } label: {
                                Text("前往 GitHub 发布页")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(STVTheme.text)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(STVTheme.glass, in: Capsule())
                                    .overlay(Capsule().strokeBorder(STVTheme.glassBorder, lineWidth: 1))
                            }
                            .buttonStyle(PressScale(scale: 0.98))
                        }

                        HStack(spacing: 16) {
                            Button("稍后提醒") { updater.dismiss() }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(STVTheme.secondary)
                            Text("·").foregroundStyle(STVTheme.tertiary)
                            Button("忽略此版本") { updater.ignore(release) }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(STVTheme.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    }
                }
                .padding(20)
            }
            .background(STVTheme.bg.ignoresSafeArea())
            .navigationTitle("版本更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { updater.dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Sheet for configuring the optional GitHub mirror prefix on iOS.
struct AppUpdateMirrorSheet: View {
    @ObservedObject var updater: AppUpdater
    var onSaved: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("留空则直连 GitHub；国内网络可填写公开 HTTPS 镜像前缀，仅对官方 GitHub 更新地址生效。")
                        .dsFont(13, relativeTo: .footnote)
                        .foregroundStyle(STVTheme.secondary)
                        .lineSpacing(3)

                    DSTextField("https://gh-proxy.com/（留空直连）", text: $draft, icon: "network", mono: true)

                    HStack(spacing: 8) {
                        presetChip("直连", value: "")
                        presetChip("gh-proxy.com", value: "https://gh-proxy.com/")
                        presetChip("ghfast.top", value: "https://ghfast.top/")
                    }

                    if let errorText {
                        Text(errorText)
                            .dsFont(13, relativeTo: .footnote)
                            .foregroundStyle(DSTone.danger)
                    }
                }
                .padding(20)
            }
            .background(STVTheme.bg.ignoresSafeArea())
            .navigationTitle("更新加速镜像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let err = updater.setMirrorPrefix(draft) {
                            errorText = err
                        } else {
                            let toast = updater.mirrorPrefix.isEmpty
                                ? "已恢复直连 GitHub 更新"
                                : "已保存更新加速镜像：\(updater.mirrorLabel)"
                            onSaved(toast)
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { draft = updater.mirrorPrefix }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func presetChip(_ label: String, value: String) -> some View {
        Button {
            draft = value
            errorText = nil
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(draft == value ? STVTheme.accent : STVTheme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(draft == value ? STVTheme.accentSoft : STVTheme.glass, in: Capsule())
                .overlay(Capsule().strokeBorder(draft == value ? STVTheme.accentLine : STVTheme.glassBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}


/// Sheet displaying all published iOS `.ipa` releases so users can manually download or roll back.
struct AppReleaseListSheet: View {
    @ObservedObject var updater: AppUpdater
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var loading = true
    @State private var errorMessage: String?
    @State private var releases: [AppReleaseInfo] = []

    var body: some View {
        NavigationStack {
            Group {
                if loading && releases.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在拉取 iOS 版本列表…")
                            .dsFont(13, relativeTo: .footnote)
                            .foregroundStyle(STVTheme.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage, releases.isEmpty {
                    VStack(spacing: 14) {
                        Text(errorMessage)
                            .dsFont(14, relativeTo: .body)
                            .foregroundStyle(STVTheme.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试") { Task { await reload() } }
                            .buttonStyle(.borderedProminent)
                            .tint(STVTheme.accent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if releases.isEmpty {
                    Text("暂无可用的 iOS 发布版本")
                        .dsFont(14, relativeTo: .body)
                        .foregroundStyle(STVTheme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(Array(releases.enumerated()), id: \.element.id) { idx, rel in
                                releaseCard(rel, isLatest: idx == 0)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(STVTheme.bg.ignoresSafeArea())
            .navigationTitle("iOS 版本列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading)
                }
            }
        }
        .task { await reload() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func releaseCard(_ rel: AppReleaseInfo, isLatest: Bool) -> some View {
        let cmp = AppReleaseInfo.compare(rel.version, updater.currentVersion)
        let isCurrent = cmp == 0
        let isOlder = cmp < 0
        let notes = AppReleaseInfo.plainNotes(rel.notes)
        let dateStr = String(rel.publishedAt.prefix(10))
        let mb = rel.ipaSize > 0 ? String(format: "%.1f MB", Double(rel.ipaSize) / 1_048_576.0) : ""

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("v\(rel.versionName)")
                    .dsFont(16, .bold, relativeTo: .headline)
                    .foregroundStyle(STVTheme.text)
                if isCurrent {
                    badge("当前版本")
                } else if isLatest {
                    badge("最新")
                }
                Spacer(minLength: 0)
                if !dateStr.isEmpty {
                    Text(dateStr)
                        .dsFont(12, relativeTo: .caption)
                        .foregroundStyle(STVTheme.tertiary)
                }
            }
            Text([rel.ipaName, mb].filter { !$0.isEmpty }.joined(separator: " · "))
                .dsFont(11, relativeTo: .caption2)
                .foregroundStyle(STVTheme.tertiary)
                .lineLimit(1)
            if !notes.isEmpty {
                Text(notes)
                    .dsFont(13, relativeTo: .subheadline)
                    .foregroundStyle(STVTheme.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 10) {
                if let pageURL = updater.releasePageURL(for: rel) {
                    Button("发布页") { openURL(pageURL) }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(STVTheme.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    if let url = updater.downloadURL(for: rel) {
                        openURL(url)
                    }
                } label: {
                    Text(isOlder ? "下载旧版 IPA" : (isCurrent ? "重新下载 IPA" : "下载 IPA"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(STVTheme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(STVTheme.accent, in: Capsule())
                }
                .buttonStyle(PressScale(scale: 0.97))
            }
            .padding(.top, 2)
        }
        .padding(14)
        .dsCard(16)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(STVTheme.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(STVTheme.accent.opacity(0.14), in: Capsule())
    }

    private func reload() async {
        loading = true
        errorMessage = nil
        do {
            releases = try await updater.fetchReleaseList()
        } catch {
            let hint = updater.mirrorPrefix.isEmpty ? "（国内网络可在「下载加速镜像」配置加速前缀）" : ""
            errorMessage = "获取版本列表失败：\(error.localizedDescription)\(hint)"
        }
        loading = false
    }
}

import SwiftUI
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins

extension PluginType {
    static let workbenchOrder: [PluginType] = [.shortdrama, .novel, .comic, .music, .video, .live]

    var iconName: String {
        switch self {
        case .shortdrama: "film.stack"
        case .video: "play.rectangle.fill"
        case .novel: "book.closed.fill"
        case .comic: "square.grid.2x2.fill"
        case .music: "music.note"
        case .live: "dot.radiowaves.left.and.right"
        }
    }

    var tintColor: Color {
        switch self {
        case .shortdrama: STVTheme.accent
        case .video: Color(red: 0.35, green: 0.56, blue: 0.96)
        case .novel: STVTheme.accentWarm
        case .comic: Color(red: 0.88, green: 0.42, blue: 0.55)
        case .music: STVTheme.ok
        case .live: Color(red: 0.62, green: 0.48, blue: 0.95)
        }
    }

    var softColor: Color {
        switch self {
        case .shortdrama: STVTheme.accentSoft
        case .video: Color(red: 0.35, green: 0.56, blue: 0.96).opacity(0.14)
        case .novel: STVTheme.warmSoft
        case .comic: Color(red: 0.88, green: 0.42, blue: 0.55).opacity(0.14)
        case .music: STVTheme.okSoft
        case .live: Color(red: 0.62, green: 0.48, blue: 0.95).opacity(0.14)
        }
    }
}

func resolvedSubManifestURL(_ manifest: String, base subURL: String?) -> String {
    guard let subURL, let base = URL(string: subURL), let abs = URL(string: manifest, relativeTo: base)?.absoluteString else { return manifest }
    return abs
}

func shortPluginOrigin(_ raw: String, subscriptions: [PluginSubscription]) -> String {
    if raw.hasPrefix("订阅：") {
        let u = String(raw.dropFirst(3))
        if let sub = subscriptions.first(where: { $0.url == u }), !sub.name.isEmpty { return sub.name }
        if let host = URL(string: u)?.host, !host.isEmpty { return host }
        return "订阅源"
    }
    if raw.hasPrefix("文件：") { return "本地文件" }
    if raw.hasPrefix("内置：") { return "内置" }
    if raw.hasPrefix("local-plugins/") { return "本地导入" }
    if let host = URL(string: raw)?.host, !host.isEmpty { return host }
    return raw.isEmpty ? "本地" : raw
}

private struct PluginSubUpdate: Equatable {
    let version: String
    let url: String
    let subURL: String
}

private struct PluginSubRowStats: Equatable {
    let visibleTotal: Int
    let installedCount: Int
    let updatableCount: Int
    let displayHost: String
}

/// Memoizes O(P + S×E) plugin/subscription indexing strictly by `(store.revision, gate.unlocked)`
/// so scrolling, searching, expanding buckets, and batch selection run in O(1) without redundant
/// `PluginStore.visiblePlugins` sorts, linear `store.plugin(_:)` scans, or per-row URL parsing.
@MainActor
private final class PluginWorkbenchIndexCache {
    struct Key: Equatable {
        let storeRevision: Int
        let pluginCount: Int
        let subscriptionCount: Int
        let gateUnlocked: Bool
    }

    struct Snapshot {
        let allVisible: [InstalledPlugin]
        let hiddenAdult: Int
        let installedIDs: Set<String>
        let enabledCount: Int
        let errorCount: Int
        let loginCount: Int
        let adultCount: Int
        let subUpdates: [String: PluginSubUpdate]
        let subStatsByURL: [String: PluginSubRowStats]
        let originByPluginID: [String: String]
        let deadSubCount: Int
        let updatableSubCount: Int
    }

    private var cachedKey: Key?
    private var cachedSnapshot: Snapshot?
    private var hostCache: [String: String] = [:]

    func cachedHost(for rawURL: String) -> String {
        if let hit = hostCache[rawURL] { return hit }
        let host = URL(string: rawURL)?.host ?? rawURL
        if hostCache.count > 512 { hostCache.removeAll(keepingCapacity: true) }
        hostCache[rawURL] = host
        return host
    }

    func snapshot(store: PluginStore, gateUnlocked: Bool) -> Snapshot {
        let key = Key(
            storeRevision: store.revision,
            pluginCount: store.plugins.count,
            subscriptionCount: store.subscriptions.count,
            gateUnlocked: gateUnlocked
        )
        if cachedKey == key, let cachedSnapshot {
            return cachedSnapshot
        }
        let built = build(store: store, gateUnlocked: gateUnlocked)
        cachedKey = key
        cachedSnapshot = built
        return built
    }

    private func build(store: PluginStore, gateUnlocked: Bool) -> Snapshot {
        let allVisible = store.visiblePlugins
        let hiddenAdult = max(0, store.plugins.count - allVisible.count)

        var installedByID: [String: InstalledPlugin] = [:]
        installedByID.reserveCapacity(store.plugins.count)
        for p in store.plugins {
            installedByID[p.id] = p
        }

        var subNameByURL: [String: String] = [:]
        subNameByURL.reserveCapacity(store.subscriptions.count)
        for sub in store.subscriptions where subNameByURL[sub.url] == nil {
            subNameByURL[sub.url] = sub.name
        }

        var subUpdates: [String: PluginSubUpdate] = [:]
        var subStatsByURL: [String: PluginSubRowStats] = [:]
        subStatsByURL.reserveCapacity(store.subscriptions.count)
        var deadSubCount = 0
        var updatableSubCount = 0

        for sub in store.subscriptions {
            if sub.error != nil { deadSubCount += 1 }
            var visibleTotal = 0
            var installedCount = 0
            var visibleUpdatableCount = 0

            for e in sub.plugins {
                let isVisible = !(e.adult ?? true) || gateUnlocked
                guard isVisible else { continue }
                visibleTotal += 1
                if let inst = installedByID[e.id], (!inst.manifest.adult || gateUnlocked) {
                    installedCount += 1
                    if let ver = e.version, PluginManifest.compare(ver, inst.manifest.version) > 0 {
                        visibleUpdatableCount += 1
                        if let prev = subUpdates[e.id], PluginManifest.compare(prev.version, ver) >= 0 {
                            continue
                        }
                        subUpdates[e.id] = PluginSubUpdate(
                            version: ver,
                            url: resolvedSubManifestURL(e.manifest, base: sub.url),
                            subURL: sub.url
                        )
                    }
                }
            }
            if visibleUpdatableCount > 0 { updatableSubCount += 1 }
            subStatsByURL[sub.url] = PluginSubRowStats(
                visibleTotal: visibleTotal,
                installedCount: installedCount,
                updatableCount: visibleUpdatableCount,
                displayHost: cachedHost(for: sub.url)
            )
        }

        var enabledCount = 0
        var errorCount = 0
        var loginCount = 0
        var adultCount = 0
        var originByPluginID: [String: String] = [:]
        originByPluginID.reserveCapacity(allVisible.count)

        for p in allVisible {
            if p.enabled { enabledCount += 1 }
            if p.disabledReason != nil || p.failures > 0 { errorCount += 1 }
            if p.manifest.allowsLogin { loginCount += 1 }
            if p.manifest.adult { adultCount += 1 }
            originByPluginID[p.id] = fastOrigin(p.origin, subNameByURL: subNameByURL)
        }

        return Snapshot(
            allVisible: allVisible,
            hiddenAdult: hiddenAdult,
            installedIDs: Set(installedByID.keys),
            enabledCount: enabledCount,
            errorCount: errorCount,
            loginCount: loginCount,
            adultCount: adultCount,
            subUpdates: subUpdates,
            subStatsByURL: subStatsByURL,
            originByPluginID: originByPluginID,
            deadSubCount: deadSubCount,
            updatableSubCount: updatableSubCount
        )
    }

    private func fastOrigin(_ raw: String, subNameByURL: [String: String]) -> String {
        if raw.hasPrefix("订阅：") {
            let u = String(raw.dropFirst(3))
            if let name = subNameByURL[u], !name.isEmpty { return name }
            let host = cachedHost(for: u)
            if !host.isEmpty && host != u { return host }
            return "订阅源"
        }
        if raw.hasPrefix("文件：") { return "本地文件" }
        if raw.hasPrefix("内置：") { return "内置" }
        if raw.hasPrefix("local-plugins/") { return "本地导入" }
        if !raw.isEmpty {
            let host = cachedHost(for: raw)
            if !host.isEmpty && host != raw { return host }
            return raw
        }
        return "本地"
    }
}

/// Isolated real-time subscription center entry card so background feed updates only refresh this badge
/// instead of invalidating the entire `PluginsView` list.
private struct SubscriptionCenterEntryCard: View {
    @ObservedObject private var realtimeSubs = RealtimeSubscriptionEngine.shared

    var body: some View {
        NavigationLink(value: Route.subscriptionCenter) {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("实时追更与源健康")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(STVTheme.text)
                        if realtimeSubs.visibleTotalUnreadCount > 0 {
                            DSStatus(text: "+\(realtimeSubs.visibleTotalUnreadCount) 新集", tone: .accent)
                        }
                    }
                    Text("自动检测收藏追更、订阅增量变更与节点延迟")
                        .font(.system(size: 11.5))
                        .foregroundStyle(STVTheme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("追更中心")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(STVTheme.accentSoft, in: Capsule())
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(STVTheme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(STVTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.985))
        .accessibilityIdentifier("plugins.sub.center")
    }
}

/// Lightweight virtualized plugin row with zero `PluginStore` scans, zero URL parsing, and zero disk I/O.
private struct PluginWorkbenchRowView: View {
    let plugin: InstalledPlugin
    let origin: String
    let isLoggedIn: Bool
    let isError: Bool
    let hasUpdate: Bool
    let updateVersion: String?
    let batchMode: Bool
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onOpenDetail: () -> Void
    let onUpdate: (() -> Void)?
    let onSetEnabled: (Bool) -> Void

    var body: some View {
        let dotColor: Color = isError ? DSTone.danger : (plugin.enabled ? STVTheme.ok : STVTheme.tertiary)

        HStack(spacing: 10) {
            if batchMode {
                Button {
                    DS.tick()
                    onToggleSelect()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(isSelected ? STVTheme.accent : STVTheme.tertiary)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(plugin.manifest.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text).lineLimit(1)
                                Text("v\(plugin.manifest.version)").font(.system(size: 11.5)).foregroundStyle(STVTheme.tertiary)
                                if plugin.manifest.adult { DSTag(text: "18+") }
                            }
                            Text("\(origin) · \(plugin.enabled ? "已启用" : "已停用")")
                                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onOpenDetail) {
                    HStack(spacing: 10) {
                        Circle().fill(dotColor).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(plugin.manifest.name).font(.system(size: 15, weight: .medium)).foregroundStyle(STVTheme.text).lineLimit(1)
                                Text("v\(plugin.manifest.version)").font(.system(size: 11.5)).foregroundStyle(STVTheme.tertiary)
                                if hasUpdate {
                                    DSStatus(text: "→ \(updateVersion ?? "新版")", tone: .accent)
                                }
                                if isLoggedIn { DSStatus(text: "已登录", tone: .ok) }
                                if plugin.manifest.adult { DSTag(text: "18+") }
                            }
                            Text(plugin.disabledReason ?? "\(origin) · \(plugin.manifest.author.name)")
                                .font(.system(size: 12))
                                .foregroundStyle(isError ? STVTheme.accentWarm : STVTheme.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(scale: 0.99))
                .accessibilityIdentifier("plugins.row.\(plugin.id)")

                if let onUpdate {
                    Button(action: onUpdate) { MiniButtonLabel(title: "更新") }
                        .buttonStyle(PressScale())
                }

                DSSwitchControl(
                    isOn: Binding(get: { plugin.enabled }, set: onSetEnabled),
                    label: "启用 \(plugin.manifest.name)"
                )
                .accessibilityIdentifier("plugins.toggle.\(plugin.id)")
            }
        }
        .padding(.vertical, 10)
    }
}

/// Lightweight virtualized subscription row driven strictly by precomputed `PluginSubRowStats`.
private struct SubscriptionSummaryRowView: View {
    let subscription: PluginSubscription
    let stats: PluginSubRowStats
    let onTap: () -> Void

    var body: some View {
        let missing = max(0, stats.visibleTotal - stats.installedCount)

        Button(action: onTap) {
            HStack(spacing: 12) {
                Circle()
                    .fill(subscription.error != nil ? DSTone.danger : STVTheme.ok)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(subscription.name.isEmpty ? stats.displayHost : subscription.name)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(STVTheme.text)
                            .lineLimit(1)
                        if stats.updatableCount > 0 { DSStatus(text: "\(stats.updatableCount) 更新", tone: .accent) }
                        if subscription.error != nil { DSStatus(text: "失败", tone: .warn) }
                        if let ms = subscription.lastLatencyMs, ms >= 0, subscription.error == nil {
                            DSStatus(text: "\(ms)ms", tone: ms < 800 ? .ok : (ms < 2000 ? .muted : .warn))
                        }
                    }
                    Text(subscription.error ?? "共 \(stats.visibleTotal) 个插件 · 已装 \(stats.installedCount) · 未装 \(missing)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(subscription.error != nil ? STVTheme.accentWarm : STVTheme.secondary)
                        .lineLimit(1)
                    if let diff = subscription.lastDiffSummary, !diff.isEmpty {
                        Text(diff)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(STVTheme.accent)
                            .lineLimit(1)
                    }
                    Text(subscription.url)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(STVTheme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STVTheme.tertiary)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.99))
    }
}

/// Lightweight virtualized MacCMS site row with precomputed host label.
private struct CMSSiteRowView: View {
    let site: CMSSite
    let hostLabel: String
    let latencyMs: Int?
    let onSetAdult: (Bool) -> Void
    let onRemove: () -> Void
    let onSetEnabled: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            IconWell(systemName: "server.rack", size: 32, corner: 10, tint: site.enabled ? STVTheme.accent : STVTheme.tertiary, ground: site.enabled ? STVTheme.accentSoft : STVTheme.glass)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(site.name).dsFont(15.5, .medium).foregroundStyle(STVTheme.text).lineLimit(1)
                    if site.adult { DSTag(text: "18+") }
                    if let lat = latencyMs {
                        DSStatus(text: lat > 0 ? "\(lat)ms" : "失效", tone: lat > 0 ? .ok : .warn)
                    }
                }
                Text("\(hostLabel) · \(site.categories.count) 个分类").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Toggle("成人内容（需片源管理解锁）", isOn: Binding(get: { site.adult }, set: onSetAdult))
                Button("删除", systemImage: "trash", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(STVTheme.secondary).frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
            DSSwitchControl(isOn: Binding(get: { site.enabled }, set: onSetEnabled), label: "启用 \(site.name)")
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugins.cms.\(site.key)")
    }
}

/// 我的 → 插件：方案 B 频道折叠工作台（健康总览 + 6 大内容频道虚拟化折叠抽屉 + 批量治理 + 两层订阅中心 + 采集站）。
struct PluginsView: View {
    private enum Mode: String, Hashable {
        case channels, subs, cms
    }
    private enum StatusFilter: String, CaseIterable {
        case all = "全部", on = "已启用", off = "已停用", updatable = "可更新", error = "异常", login = "需登录", adult = "18+"
    }
    private enum SubFilter: String, CaseIterable {
        case all = "全部", updates = "有更新", failed = "拉取失败"
    }
    private enum CMSFilter: String, CaseIterable {
        case all = "全部", on = "已启用", off = "已停用"
    }

    @ObservedObject private var store = PluginStore.shared
    @ObservedObject private var cms = CMSStore.shared
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var accounts = PluginAccountManager.shared

    @State private var indexCache = PluginWorkbenchIndexCache()
    @State private var mode: Mode = .channels
    @State private var query = ""
    @State private var statusFilter: StatusFilter = .all
    @State private var expandedTypes: Set<PluginType> = []
    @State private var didInitExpanded = false

    @State private var batchMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var confirmBatchUninstall = false
    @State private var activePluginID: String?
    @State private var activeSubURL: String?

    @State private var subQuery = ""
    @State private var subFilter: SubFilter = .all
    @State private var cmsQuery = ""
    @State private var cmsFilter: CMSFilter = .all
    @State private var cmsLatencyMs: [String: Int] = [:]
    @State private var testingCMS = false
    @State private var expandedCMSGroups: Set<String> = []
    @State private var didInitCMSGroups = false

    @State private var pending: PendingInstall?
    @State private var batch: BatchInstall?
    @State private var updates: [PendingInstall] = []
    @State private var busy: String?
    @State private var message: String?
    @State private var showURL = false
    @State private var urlText = ""
    @State private var showPaste = false
    @State private var showSub = false
    @State private var subText = ""
    @State private var showCMS = false
    @State private var bundled: [(name: String, manifest: PluginManifest, data: Data)] = []
    @State private var didLoadBundled = false

    private func availableModes(cmsCount: Int) -> [Mode] {
        var list: [Mode] = [.channels, .subs]
        if gate.enableCMS || cmsCount > 0 { list.append(.cms) }
        return list
    }

    private func isErrorPlugin(_ p: InstalledPlugin) -> Bool {
        p.disabledReason != nil || p.failures > 0
    }

    private func filterPlugins(
        _ snapshot: PluginWorkbenchIndexCache.Snapshot,
        updatableIDs: Set<String>
    ) -> [InstalledPlugin] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if statusFilter == .all && q.isEmpty {
            return snapshot.allVisible
        }
        return snapshot.allVisible.filter { p in
            switch statusFilter {
            case .all: break
            case .on: if !p.enabled { return false }
            case .off: if p.enabled { return false }
            case .updatable: if !updatableIDs.contains(p.id) { return false }
            case .error: if !isErrorPlugin(p) { return false }
            case .login: if !p.manifest.allowsLogin { return false }
            case .adult: if !p.manifest.adult { return false }
            }
            guard !q.isEmpty else { return true }
            let origin = snapshot.originByPluginID[p.id] ?? ""
            return p.manifest.name.localizedCaseInsensitiveContains(q)
                || p.id.localizedCaseInsensitiveContains(q)
                || p.manifest.author.name.localizedCaseInsensitiveContains(q)
                || (p.manifest.description ?? "").localizedCaseInsensitiveContains(q)
                || origin.localizedCaseInsensitiveContains(q)
                || p.manifest.httpDomains.contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    private func filterSubscriptions(_ snapshot: PluginWorkbenchIndexCache.Snapshot) -> [PluginSubscription] {
        let q = subQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if subFilter == .all && q.isEmpty {
            return store.subscriptions
        }
        return store.subscriptions.filter { s in
            switch subFilter {
            case .all: break
            case .updates: if (snapshot.subStatsByURL[s.url]?.updatableCount ?? 0) == 0 { return false }
            case .failed: if s.error == nil { return false }
            }
            guard !q.isEmpty else { return true }
            return s.name.localizedCaseInsensitiveContains(q) || s.url.localizedCaseInsensitiveContains(q)
        }
    }

    private func filterCMSSites(_ allSites: [CMSSite]) -> [CMSSite] {
        let q = cmsQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if cmsFilter == .all && q.isEmpty {
            return allSites
        }
        return allSites.filter { s in
            switch cmsFilter {
            case .all: break
            case .on: if !s.enabled { return false }
            case .off: if s.enabled { return false }
            }
            guard !q.isEmpty else { return true }
            return s.name.localizedCaseInsensitiveContains(q) || s.api.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let snapshot = indexCache.snapshot(store: store, gateUnlocked: gate.unlocked)
        let allVisible = snapshot.allVisible
        let allCMSSites = cms.visibleSites
        let modes = availableModes(cmsCount: allCMSSites.count)
        let pendingByID: [String: PendingInstall] = updates.isEmpty
            ? [:]
            : Dictionary(updates.map { ($0.manifest.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updIDs: Set<String> = pendingByID.isEmpty
            ? Set(snapshot.subUpdates.keys)
            : Set(snapshot.subUpdates.keys).union(pendingByID.keys)

        let filtered = mode == .channels ? filterPlugins(snapshot, updatableIDs: updIDs) : []
        let grouped = mode == .channels ? Dictionary(grouping: filtered, by: { $0.manifest.type }) : [:]
        let activeTypes = mode == .channels ? PluginType.workbenchOrder.filter { !(grouped[$0] ?? []).isEmpty } : []
        let autoExpand = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all

        List {
            // Top workspace header: Health Overview + Mode Switcher + Message Banner
            Group {
                healthStrip(snapshot: snapshot, updatableCount: updIDs.count)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                if modes.count > 1 {
                    SegmentedTabs(items: modes, selection: $mode, label: { modeTitle($0, subCount: store.subscriptions.count, cmsCount: allCMSSites.count) })
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                if let message {
                    banner(message).padding(.top, 12)
                }
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)

            switch mode {
            case .channels:
                channelsModeContent(
                    snapshot: snapshot,
                    filtered: filtered,
                    grouped: grouped,
                    activeTypes: activeTypes,
                    autoExpand: autoExpand,
                    updIDs: updIDs,
                    pendingByID: pendingByID
                )
            case .subs:
                subscriptionsModeContent(snapshot: snapshot)
            case .cms:
                cmsModeContent(allSites: allCMSSites)
            }

            // Footer note
            Group {
                if snapshot.hiddenAdult > 0 && mode == .channels {
                    note("另有 \(snapshot.hiddenAdult) 个成人插件已隐藏：在「片源管理」解锁后显示。").padding(.top, 12)
                }
                note("插件在独立沙箱里运行：无 eval、严控域名白名单与私网隔离，Cookie 与存储互不可见。")
                    .padding(.top, 10)
                    .padding(.bottom, batchMode ? 110 : 36)
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay(alignment: .bottom) { batchActionBar(filtered) }
        .navigationDestination(isPresented: Binding(get: { activePluginID != nil }, set: { if !$0 { activePluginID = nil } })) {
            if let id = activePluginID { PluginDetailView(id: id).toolbar(.hidden, for: .tabBar) }
        }
        .navigationDestination(isPresented: Binding(get: { activeSubURL != nil }, set: { if !$0 { activeSubURL = nil } })) {
            if let url = activeSubURL { PluginSubscriptionDetailView(subURL: url).toolbar(.hidden, for: .tabBar) }
        }
        .dsNavigation(batchMode ? "已选 \(selectedIDs.count) 项" : "插件") { navTrailing(allVisible: allVisible, updatableCount: updIDs.count) }
        .dsToast($message)
        .overlay { if busy == "prepare" { DSBusyOverlay(label: "正在准备插件…") } }
        .animation(DS.panel, value: busy)
        .animation(DS.panel, value: batchMode)
        .dsConfirm(
            "卸载所选的 \(selectedIDs.count) 个插件？",
            isPresented: $confirmBatchUninstall,
            message: "将同时清理它们的独立 Cookie 与私有存储，可在订阅源中重新安装。",
            confirm: "卸载"
        ) {
            let ids = selectedIDs
            store.uninstallBatch(ids)
            selectedIDs.removeAll()
            batchMode = false
            message = "已批量卸载 \(ids.count) 个插件"
        }
        .sheet(item: $pending) { p in
            PluginConsentSheet(pending: p) { ok in
                pending = nil
                guard ok else { return }
                do {
                    try store.commit(p)
                    updates.removeAll { $0.manifest.id == p.manifest.id }
                    message = "已安装 \(p.manifest.name) \(p.manifest.version)"
                } catch { message = error.localizedDescription }
            }
        }
        .sheet(item: $batch) { b in
            PluginBatchConsentSheet(batch: b) { ok in
                batch = nil
                guard ok else { return }
                var installed = 0
                var failures = b.failed
                for p in b.items {
                    do { try store.commit(p); installed += 1 }
                    catch { failures.append("\(p.manifest.name)：\(error.localizedDescription)") }
                }
                message = "已安装 \(installed) 个插件" + (failures.isEmpty ? "" : "；跳过 \(failures.count) 个：\(failures.joined(separator: "；"))")
            }
        }
        .dsDialog("插件或订阅网址", isPresented: $showURL, message: "支持 .idjplugin、manifest.json、订阅链接、M3U 与 TVBox 配置") {
            [.cancel(), .primary("下一步", disabled: { urlText.trimmingCharacters(in: .whitespaces).isEmpty }) { interpret(urlText) }]
        } extra: {
            DSTextField("https://…/subscription.json 或 .idjplugin", text: $urlText, icon: "link").textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        }
        .dsDialog("添加订阅地址", isPresented: $showSub) {
            [.cancel(), .primary("添加", disabled: { subText.trimmingCharacters(in: .whitespaces).isEmpty }) {
                Task { do { try await store.addSubscription(subText); message = "已添加订阅源" } catch { message = error.localizedDescription } }
            }]
        } extra: {
            DSTextField("https://…/subscription.json", text: $subText, icon: "link").textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        }
        .sheet(isPresented: $showPaste) { PasteSheet { text in showPaste = false; if let text { interpret(text) } } }
        .sheet(isPresented: $showCMS) { AddCMSSheet { showCMS = false; if let m = $0 { message = m } } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugins.root")
        .task {
            initDefaultExpansionIfNeeded()
            if !didLoadBundled {
                didLoadBundled = true
                bundled = await Task.detached(priority: .utility) { PluginInstaller.bundled() }.value
            }
        }
        .compatOnChange(of: mode) { next in
            if next != .channels && batchMode {
                batchMode = false
                selectedIDs.removeAll()
            }
        }
        #if DEBUG
        .task { if ProcessInfo.processInfo.environment["STV_PLUGIN_CONSENT_DEMO"] == "1", pending == nil { pending = DebugPlugins.demoPending(update: true) } }
        #endif
    }

    private func initDefaultExpansionIfNeeded() {
        guard !didInitExpanded else { return }
        didInitExpanded = true
        let all = indexCache.snapshot(store: store, gateUnlocked: gate.unlocked).allVisible
        if all.count <= 15 {
            expandedTypes = Set(all.map(\.manifest.type))
        } else {
            let grouped = Dictionary(grouping: all, by: { $0.manifest.type })
            expandedTypes = Set(grouped.compactMap { type, list in list.count <= 8 ? type : nil })
        }
    }

    private func modeTitle(_ m: Mode, subCount: Int, cmsCount: Int) -> String {
        switch m {
        case .channels: return "频道工作台"
        case .subs: return "订阅 (\(subCount))"
        case .cms: return "采集站 (\(cmsCount))"
        }
    }

    // MARK: - Nav Trailing Toolbar

    @ViewBuilder private func navTrailing(allVisible: [InstalledPlugin], updatableCount: Int) -> some View {
        HStack(spacing: 6) {
            if mode == .channels && !allVisible.isEmpty {
                Button {
                    DS.tick()
                    withAnimation(DS.select) {
                        batchMode.toggle()
                        if !batchMode { selectedIDs.removeAll() }
                    }
                } label: {
                    Text(batchMode ? "完成" : "批量")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(batchMode ? STVTheme.accent : STVTheme.text)
                        .padding(.horizontal, 11).frame(height: 36)
                        .background(Capsule().fill(batchMode ? STVTheme.accentSoft : STVTheme.glass))
                }
                .buttonStyle(PressScale())
                .accessibilityIdentifier("plugins.batch.toggle")
            }

            if !batchMode {
                Button { Task { await checkUpdates() } } label: {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if busy == "update" || busy == "subs" {
                                DSSpinner(size: 15)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(STVTheme.text)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(STVTheme.glass))
                        if updatableCount > 0 && busy == nil {
                            Circle().fill(STVTheme.accent)
                                .frame(width: 8, height: 8)
                                .offset(x: -4, y: 4)
                        }
                    }
                }
                .buttonStyle(PressScale())
                .disabled(busy != nil)
                .accessibilityLabel("检查更新")
                .accessibilityIdentifier("plugins.update")

                Menu {
                    Button { urlText = ""; showURL = true } label: {
                        Label("从网址 / 订阅添加", systemImage: "link")
                    }
                    .accessibilityIdentifier("plugins.add.url")
                    Button { Task { await pickPluginFile() } } label: {
                        Label(gate.showTVBoxTab ? "导入文件 / M3U / TVBox / 备份" : "导入文件 (.idjplugin / .m3u / 备份)", systemImage: "doc.badge.plus")
                    }
                    .accessibilityIdentifier("plugins.add.file")
                    Button { showPaste = true } label: {
                        Label("粘贴插件或订阅内容", systemImage: "doc.on.clipboard")
                    }
                    .accessibilityIdentifier("plugins.add.paste")
                    Divider()
                    Button { subText = ""; showSub = true } label: {
                        Label("添加订阅地址", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .accessibilityIdentifier("plugins.sub.add")
                    if gate.enableCMS {
                        Button { showCMS = true } label: {
                            Label("添加苹果 CMS 采集站", systemImage: "server.rack")
                        }
                        .accessibilityIdentifier("plugins.cms.add")
                    }
                    Divider()
                    Toggle("允许不安全的订阅/插件地址", isOn: Binding(
                        get: { PluginInstaller.allowInsecureURLs },
                        set: { PluginInstaller.allowInsecureURLs = $0 }
                    ))
                    .accessibilityIdentifier("plugins.allowInsecure")
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(STVTheme.onAccent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(STVTheme.accent))
                }
                .accessibilityLabel("导入插件或订阅")
                .accessibilityIdentifier("plugins.add.menu")
            }
        }
    }

    // MARK: - Health Overview Strip

    private func healthStrip(snapshot: PluginWorkbenchIndexCache.Snapshot, updatableCount: Int) -> some View {
        let enabledCount = snapshot.enabledCount
        let errPlugins = snapshot.errorCount
        let deadSubs = snapshot.deadSubCount
        let issueTotal = errPlugins + deadSubs

        return HStack(spacing: 10) {
            metricCard(
                label: "已启用",
                value: "\(enabledCount)",
                suffix: "/ \(snapshot.allVisible.count)",
                tint: STVTheme.text,
                active: mode == .channels && statusFilter == .all
            ) {
                DS.tick()
                withAnimation(DS.select) { mode = .channels; statusFilter = .all }
            }

            metricCard(
                label: "可更新",
                value: "\(updatableCount)",
                suffix: updatableCount > 0 ? "个" : "",
                tint: updatableCount > 0 ? STVTheme.accent : STVTheme.secondary,
                active: mode == .channels && statusFilter == .updatable
            ) {
                DS.tick()
                withAnimation(DS.select) {
                    mode = .channels
                    statusFilter = statusFilter == .updatable ? .all : .updatable
                }
            }

            metricCard(
                label: issueTotal > 0 ? "异常 / 失效" : "订阅源",
                value: issueTotal > 0 ? "\(issueTotal)" : "\(store.subscriptions.count)",
                suffix: issueTotal > 0 ? "项" : "正常",
                tint: issueTotal > 0 ? DSTone.danger : STVTheme.ok,
                active: (issueTotal > 0 && ((mode == .channels && statusFilter == .error) || (mode == .subs && subFilter == .failed))) || (issueTotal == 0 && mode == .subs)
            ) {
                DS.tick()
                withAnimation(DS.select) {
                    if errPlugins > 0 {
                        mode = .channels
                        statusFilter = statusFilter == .error ? .all : .error
                    } else if deadSubs > 0 {
                        mode = .subs
                        subFilter = .failed
                    } else {
                        mode = .subs
                    }
                }
            }
        }
    }

    private func metricCard(label: String, value: String, suffix: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 19, weight: .bold).monospacedDigit()).foregroundStyle(tint).lineLimit(1)
                    if !suffix.isEmpty {
                        Text(suffix).font(.system(size: 11.5, weight: .medium)).foregroundStyle(STVTheme.tertiary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(active ? STVTheme.accentSoft : STVTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? STVTheme.accentLine : STVTheme.cardBorder, lineWidth: 1))
        }
        .buttonStyle(PressScale(scale: 0.98))
    }

    // MARK: - Mode 1: Channel Workbench (6 Collapsible Buckets, Fully Virtualized)

    @ViewBuilder private func channelsModeContent(
        snapshot: PluginWorkbenchIndexCache.Snapshot,
        filtered: [InstalledPlugin],
        grouped: [PluginType: [InstalledPlugin]],
        activeTypes: [PluginType],
        autoExpand: Bool,
        updIDs: Set<String>,
        pendingByID: [String: PendingInstall]
    ) -> some View {
        let allVisible = snapshot.allVisible
        // Search + Filter Chips + Expand Controls
        Group {
            if !allVisible.isEmpty {
                DSTextField("搜索插件名 / ID / 作者 / 订阅来源…", text: $query, icon: "magnifyingglass")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 16).padding(.top, 12)

                statusFilterBar(snapshot: snapshot, updatableCount: updIDs.count)
                    .padding(.top, 10)

                if !updIDs.isEmpty && statusFilter == .all && query.isEmpty && !batchMode {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 15)).foregroundStyle(STVTheme.accent)
                        Text("\(updIDs.count) 个插件有新版本可更新").font(.system(size: 13, weight: .medium)).foregroundStyle(STVTheme.text)
                        Spacer(minLength: 4)
                        Button {
                            DS.tick()
                            withAnimation(DS.select) { statusFilter = .updatable }
                        } label: {
                            MiniButtonLabel(title: "查看更新")
                        }
                        .buttonStyle(PressScale())
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(STVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16).padding(.top, 10)
                }

                if batchMode {
                    HStack(spacing: 10) {
                        Text("已选 \(selectedIDs.count) / 当前 \(filtered.count)")
                            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(STVTheme.text)
                        Spacer(minLength: 4)
                        Button("全选当前") {
                            DS.tick()
                            selectedIDs.formUnion(filtered.map(\.id))
                        }
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(STVTheme.accent)
                        Button("反选") {
                            DS.tick()
                            for p in filtered {
                                if selectedIDs.contains(p.id) { selectedIDs.remove(p.id) } else { selectedIDs.insert(p.id) }
                            }
                        }
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(STVTheme.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16).padding(.top, 10)
                } else if !autoExpand && activeTypes.count > 1 {
                    HStack(spacing: 12) {
                        Text("按内容频道收纳（\(activeTypes.count) 组）")
                            .font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                        Spacer(minLength: 0)
                        Button("全部展开") {
                            DS.tick()
                            withAnimation(DS.select) { expandedTypes = Set(activeTypes) }
                        }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(STVTheme.secondary)
                        Button("全部收起") {
                            DS.tick()
                            withAnimation(DS.select) { expandedTypes.removeAll() }
                        }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(STVTheme.secondary)
                    }
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 2)
                }
            }
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)

        if allVisible.isEmpty {
            DSEmptyState(
                "还没有安装插件",
                systemImage: "puzzlepiece.extension",
                message: "点击右上角「+」通过订阅链接、网址或本地 .idjplugin 导入，App 保持零内置纯净。",
                actionTitle: "添加订阅 / 网址"
            ) { urlText = ""; showURL = true }
                .padding(.top, 36)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else if activeTypes.isEmpty {
            DSEmptyState(
                "没有匹配的插件",
                systemImage: "magnifyingglass",
                message: "可以清空搜索关键词或切回「全部」筛选。",
                actionTitle: "重置筛选"
            ) { query = ""; statusFilter = .all }
                .padding(.top, 28)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else {
            ForEach(activeTypes, id: \.self) { type in
                let bucketItems = grouped[type] ?? []
                let isOpen = autoExpand || expandedTypes.contains(type)
                let lastPluginID = bucketItems.last?.id

                // Bucket Header Row (standalone List item)
                bucketHeaderRow(type: type, items: bucketItems, isOpen: isOpen, updIDs: updIDs)
                    .padding(.horizontal, 14)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: isOpen ? 0 : 2, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(
                        CardSlice(first: true, last: !isOpen)
                            .padding(.top, 10)
                            .padding(.horizontal, 16)
                    )

                // Expanded Plugin Rows (EACH plugin is its own virtualized List cell!)
                if isOpen {
                    ForEach(bucketItems) { p in
                        let isLast = p.id == lastPluginID
                        let pu = pendingByID[p.id]
                        let su = snapshot.subUpdates[p.id]

                        PluginWorkbenchRowView(
                            plugin: p,
                            origin: snapshot.originByPluginID[p.id] ?? "本地",
                            isLoggedIn: p.manifest.allowsLogin && accounts.profile(for: p.id) != nil,
                            isError: isErrorPlugin(p),
                            hasUpdate: updIDs.contains(p.id),
                            updateVersion: pu?.manifest.version ?? su?.version,
                            batchMode: batchMode,
                            isSelected: selectedIDs.contains(p.id),
                            onToggleSelect: {
                                if selectedIDs.contains(p.id) { selectedIDs.remove(p.id) } else { selectedIDs.insert(p.id) }
                            },
                            onOpenDetail: { activePluginID = p.id },
                            onUpdate: pluginUpdateAction(pendingUpdate: pu, subUpdate: su),
                            onSetEnabled: { store.setEnabled(p.id, $0) }
                        )
                        .overlay(alignment: .top) { Hairline().padding(.leading, batchMode ? 44 : 28) }
                        .padding(.horizontal, 14)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: isLast ? 2 : 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(
                            CardSlice(first: false, last: isLast)
                                .padding(.horizontal, 16)
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !batchMode {
                                Button(role: .destructive) {
                                    store.uninstall(p.id)
                                    message = "已卸载 \(p.manifest.name)"
                                } label: { Label("卸载", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
        }

        // Bundled fallback (only if app bundle ships any)
        let rec = recommended
        if !rec.isEmpty && query.isEmpty && statusFilter == .all {
            let missingRec = rec.filter { !snapshot.installedIDs.contains($0.manifest.id) }
            let firstRecID = rec.first?.manifest.id
            let lastRecID = rec.last?.manifest.id
            Group {
                HStack {
                    Text("内置推荐").font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.secondary)
                    Spacer()
                    if missingRec.count > 1 {
                        Button("一键安装（\(missingRec.count)）") { installAllBundled(missingRec) }
                            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(STVTheme.accent)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 4)
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            ForEach(rec, id: \.manifest.id) { b in
                let isFirst = b.manifest.id == firstRecID
                let isLast = b.manifest.id == lastRecID
                HStack(spacing: 12) {
                    DSRowLabel(title: b.manifest.name, subtitle: b.manifest.description)
                    if snapshot.installedIDs.contains(b.manifest.id) {
                        Text("已安装").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                    } else {
                        Button { prepare { try PluginInstaller.prepare(bundle: b.data, origin: "内置：" + b.name) } } label: { MiniButtonLabel(title: "安装") }
                            .buttonStyle(PressScale())
                    }
                }
                .padding(.vertical, 10).padding(.horizontal, 14)
                .overlay(alignment: .top) { if !isFirst { Hairline() } }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(CardSlice(first: isFirst, last: isLast).padding(.horizontal, 16))
            }
        }
    }

    private func statusFilterBar(snapshot: PluginWorkbenchIndexCache.Snapshot, updatableCount: Int) -> some View {
        let total = snapshot.allVisible.count
        let onCount = snapshot.enabledCount
        let offCount = max(0, total - onCount)
        let errCount = snapshot.errorCount
        let loginCount = snapshot.loginCount
        let adultCount = snapshot.adultCount

        let chips: [(StatusFilter, String)] = [
            (.all, "全部 \(total)"),
            (.on, "已启用 \(onCount)"),
            (.off, "已停用 \(offCount)"),
        ] + (updatableCount > 0 ? [(.updatable, "可更新 \(updatableCount)")] : [])
          + (errCount > 0 ? [(.error, "异常 \(errCount)")] : [])
          + (loginCount > 0 ? [(.login, "支持登录 \(loginCount)")] : [])
          + (adultCount > 0 ? [(.adult, "18+ \(adultCount)")] : [])

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips, id: \.0) { f, title in
                    Button {
                        DS.tick()
                        withAnimation(DS.select) { statusFilter = f }
                    } label: { Text(title) }
                        .buttonStyle(ToneChipStyle(on: statusFilter == f, small: true))
                }
            }
            .padding(.horizontal, 16)
        }
        .compatScrollBounceBasedOnSize(axes: .horizontal)
        .mask(FadeMask())
    }

    private func bucketHeaderRow(type: PluginType, items: [InstalledPlugin], isOpen: Bool, updIDs: Set<String>) -> some View {
        var onCount = 0
        var updCount = 0
        var errCount = 0
        for item in items {
            if item.enabled { onCount += 1 }
            if updIDs.contains(item.id) { updCount += 1 }
            if isErrorPlugin(item) { errCount += 1 }
        }
        let preview = items.prefix(3).map(\.manifest.name).joined(separator: "、") + (items.count > 3 ? " 等 \(items.count) 个" : "")

        return HStack(spacing: 12) {
            Button {
                DS.tick()
                withAnimation(DS.select) {
                    if expandedTypes.contains(type) { expandedTypes.remove(type) } else { expandedTypes.insert(type) }
                }
            } label: {
                HStack(spacing: 12) {
                    IconWell(systemName: type.iconName, size: 34, corner: 10, tint: type.tintColor, ground: type.softColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(type.label).font(.system(size: 15.5, weight: .bold)).foregroundStyle(STVTheme.text)
                            Text("\(onCount) 启用 / \(items.count)")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(STVTheme.secondary)
                            if updCount > 0 { DSStatus(text: "\(updCount) 更新", tone: .accent) }
                            if errCount > 0 { DSStatus(text: "\(errCount) 异常", tone: .warn) }
                        }
                        if !isOpen {
                            Text(preview)
                                .font(.system(size: 12))
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !batchMode {
                Button {
                    DS.tick()
                    let targetOn = onCount == 0
                    store.setEnabledBatch(Set(items.map(\.id)), targetOn)
                    message = "已\(targetOn ? "启用" : "停用")全部\(type.label)插件（\(items.count) 个）"
                } label: {
                    Text(onCount > 0 ? "全停" : "全开")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(onCount > 0 ? STVTheme.secondary : STVTheme.accent)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(onCount > 0 ? STVTheme.glass : STVTheme.accentSoft))
                }
                .buttonStyle(PressScale())
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(STVTheme.tertiary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .animation(DS.select, value: isOpen)
                .allowsHitTesting(false)
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private func batchActionBar(_ filtered: [InstalledPlugin]) -> some View {
        ZStack {
            if batchMode {
                let emptySel = selectedIDs.isEmpty
                HStack(spacing: 8) {
                    Button {
                        let ids = selectedIDs
                        store.setEnabledBatch(ids, true)
                        selectedIDs.removeAll()
                        batchMode = false
                        message = "已批量启用 \(ids.count) 个插件"
                    } label: {
                        Text("启用").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(emptySel ? STVTheme.tertiary : STVTheme.text)
                            .frame(maxWidth: .infinity, minHeight: 42).contentShape(Capsule())
                    }
                    .disabled(emptySel)
                    Button {
                        let ids = selectedIDs
                        store.setEnabledBatch(ids, false)
                        selectedIDs.removeAll()
                        batchMode = false
                        message = "已批量停用 \(ids.count) 个插件"
                    } label: {
                        Text("停用").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(emptySel ? STVTheme.tertiary : STVTheme.text)
                            .frame(maxWidth: .infinity, minHeight: 42).contentShape(Capsule())
                    }
                    .disabled(emptySel)
                    Button { confirmBatchUninstall = true } label: {
                        Text(emptySel ? "卸载" : "卸载 (\(selectedIDs.count))")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(emptySel ? STVTheme.tertiary : DSTone.danger)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Capsule().fill(emptySel ? Color.clear : DSTone.dangerSoft))
                            .contentShape(Capsule())
                    }
                    .disabled(emptySel)
                }
                .buttonStyle(PressScale())
                .padding(6)
                .dsBar(30)
                .padding(.horizontal, 20).padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Mode 2: Two-Level Subscription Center

    @ViewBuilder private func subscriptionsModeContent(snapshot: PluginWorkbenchIndexCache.Snapshot) -> some View {
        let allSubs = store.subscriptions
        let list = filterSubscriptions(snapshot)
        let deadCount = snapshot.deadSubCount
        let updSubCount = snapshot.updatableSubCount
        let firstSubURL = list.first?.url
        let lastSubURL = list.last?.url

        Group {
            SubscriptionCenterEntryCard()
                .padding(.horizontal, 16)
                .padding(.top, 12)

            if !allSubs.isEmpty {
                let intervalLabel = store.autoRefreshIntervalMinutes >= 60
                    ? "\(store.autoRefreshIntervalMinutes / 60) 小时"
                    : "\(store.autoRefreshIntervalMinutes) 分钟"
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(STVTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动更新订阅源")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(STVTheme.text)
                            Text("每 \(intervalLabel) 静默 ETag 增量同步")
                                .font(.system(size: 11.5))
                                .foregroundStyle(STVTheme.tertiary)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: $store.autoRefreshSubscriptions)
                            .labelsHidden()
                            .tint(STVTheme.accent)
                    }

                    HStack(spacing: 8) {
                        Text("同步频率")
                            .font(.system(size: 12))
                            .foregroundStyle(STVTheme.secondary)
                        Spacer(minLength: 4)
                        ForEach([(15, "15分"), (60, "1小时"), (360, "6小时")], id: \.0) { mins, label in
                            Button {
                                DS.tick()
                                withAnimation(DS.select) { store.autoRefreshIntervalMinutes = mins }
                            } label: {
                                Text(label)
                            }
                            .buttonStyle(ToneChipStyle(on: store.autoRefreshIntervalMinutes == mins, small: true))
                        }
                    }
                    .opacity(store.autoRefreshSubscriptions ? 1 : 0.45)
                    .disabled(!store.autoRefreshSubscriptions)

                    Hairline()

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("安全小版本自动静默更新")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(STVTheme.text)
                            Text("权限与签名无变化的小版本自动静默升级")
                                .font(.system(size: 11.5))
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: $store.autoApplySafePluginUpdates)
                            .labelsHidden()
                            .tint(STVTheme.accent)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(STVTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 10)

                DSTextField("搜索订阅源名称或域名…", text: $subQuery, icon: "magnifyingglass")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 16).padding(.top, 10)

                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([
                                (SubFilter.all, "全部 \(allSubs.count)"),
                                (SubFilter.updates, "有更新 \(updSubCount)"),
                                (SubFilter.failed, "失败 \(deadCount)"),
                            ], id: \.0) { f, title in
                                Button {
                                    DS.tick()
                                    withAnimation(DS.select) { subFilter = f }
                                } label: { Text(title) }
                                    .buttonStyle(ToneChipStyle(on: subFilter == f, small: true))
                            }
                        }
                        .padding(.leading, 16)
                    }
                    .compatScrollBounceBasedOnSize(axes: .horizontal)

                    if deadCount > 0 {
                        Button("清失效") {
                            let n = store.removeFailedSubscriptions()
                            message = "已清理 \(n) 个失效订阅源"
                        }
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(DSTone.danger)
                    }

                    Button {
                        Task {
                            busy = "subs"
                            await store.refreshSubscriptions()
                            busy = nil
                            message = "已刷新全部 \(store.subscriptions.count) 个订阅源"
                        }
                    } label: {
                        Text(busy == "subs" ? "刷新中…" : "刷新全部")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(STVTheme.accent)
                            .padding(.trailing, 16)
                    }
                    .disabled(busy != nil)
                    .accessibilityIdentifier("plugins.sub.refresh")
                }
                .padding(.top, 10).padding(.bottom, 6)
            }
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)

        if allSubs.isEmpty {
            DSEmptyState(
                "还没有订阅源",
                systemImage: "antenna.radiowaves.left.and.right",
                message: "添加 subscription.json 订阅地址后，可以按分类挑装插件并一键检查更新。",
                actionTitle: "添加订阅地址"
            ) { subText = ""; showSub = true }
                .padding(.top, 36)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else if list.isEmpty {
            DSEmptyState("没有匹配的订阅源", systemImage: "magnifyingglass", actionTitle: "查看全部") {
                subQuery = ""; subFilter = .all
            }
            .padding(.top, 28)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else {
            ForEach(list) { s in
                let isFirst = s.url == firstSubURL
                let isLast = s.url == lastSubURL
                let stats = snapshot.subStatsByURL[s.url] ?? PluginSubRowStats(
                    visibleTotal: 0,
                    installedCount: 0,
                    updatableCount: 0,
                    displayHost: indexCache.cachedHost(for: s.url)
                )
                SubscriptionSummaryRowView(subscription: s, stats: stats) {
                    activeSubURL = s.url
                }
                .overlay(alignment: .top) { if !isFirst { Hairline().padding(.leading, 36) } }
                .padding(.horizontal, 14)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(CardSlice(first: isFirst, last: isLast).padding(.horizontal, 16))
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        store.removeSubscription(s.url)
                        message = "已移除订阅源"
                    } label: { Label("删除", systemImage: "trash") }
                }
            }
        }
    }

    private func pluginUpdateAction(pendingUpdate: PendingInstall?, subUpdate: PluginSubUpdate?) -> (() -> Void)? {
        if let pu = pendingUpdate {
            return { pending = pu }
        }
        if let su = subUpdate {
            return {
                prepare { try await PluginInstaller.prepare(manifestURL: su.url, origin: "订阅：" + su.subURL) }
            }
        }
        return nil
    }

    private func cmsSiteCounts(_ allSites: [CMSSite]) -> (enabled: Int, dead: Int) {
        var enabled = 0
        var dead = 0
        for s in allSites where s.enabled {
            enabled += 1
            if (cmsLatencyMs[s.key] ?? 1) < 0 { dead += 1 }
        }
        return (enabled, dead)
    }

    // MARK: - Mode 3: MacCMS Sites

    @ViewBuilder private func cmsModeContent(allSites: [CMSSite]) -> some View {
        let list = filterCMSSites(allSites)
        let counts = cmsSiteCounts(allSites)
        let enabledCMSCount = counts.enabled
        let deadCount = counts.dead
        let disabledCMSCount = max(0, allSites.count - enabledCMSCount)
        let grouped = Dictionary(grouping: list) { s -> String in
            if s.adult { return "18+ 采集站" }
            if s.origin.hasPrefix("订阅：") { return "订阅导入" }
            return "手动添加"
        }
        let groupOrder = ["订阅导入", "手动添加", "18+ 采集站"].filter { !(grouped[$0] ?? []).isEmpty }
        let autoExpand = !cmsQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cmsFilter != .all || list.count <= 12

        Group {
            if !allSites.isEmpty {
                DSTextField("搜索采集站名或接口域名…", text: $cmsQuery, icon: "magnifyingglass")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 16).padding(.top, 12)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach([
                            (CMSFilter.all, "全部 \(allSites.count)"),
                            (CMSFilter.on, "已启用 \(enabledCMSCount)"),
                            (CMSFilter.off, "已停用 \(disabledCMSCount)"),
                        ], id: \.0) { f, title in
                            Button {
                                DS.tick()
                                withAnimation(DS.select) { cmsFilter = f }
                            } label: { Text(title) }
                                .buttonStyle(ToneChipStyle(on: cmsFilter == f, small: true))
                        }

                        Button {
                            DS.tick()
                            Task { await runCMSSpeedTest(allSites) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "bolt.fill").font(.system(size: 11))
                                Text(testingCMS ? "测速中…" : "一键测速")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(STVTheme.accent)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(STVTheme.accentSoft, in: Capsule())
                        }
                        .buttonStyle(PressScale())
                        .disabled(testingCMS)

                        if deadCount > 0 {
                            Button {
                                DS.tick()
                                let deadKeys = allSites.filter { (cmsLatencyMs[$0.key] ?? 1) < 0 && $0.enabled }.map(\.key)
                                for k in deadKeys { cms.setEnabled(k, false) }
                                message = "已一键停用 \(deadKeys.count) 个超时/失效采集站"
                            } label: {
                                Text("停用失效 (\(deadCount))")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(DSTone.danger)
                                    .padding(.horizontal, 10).frame(height: 28)
                                    .background(DSTone.dangerSoft, in: Capsule())
                            }
                            .buttonStyle(PressScale())
                        }

                        Button("添加") { showCMS = true }
                            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(STVTheme.accent)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 10).padding(.bottom, 6)
            }
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)

        if allSites.isEmpty {
            DSEmptyState(
                "还没有采集站",
                systemImage: "server.rack",
                message: "采集站使用内置苹果 CMS v10 适配器，不运行脚本，仅播放 HTTPS 直链。",
                actionTitle: "添加采集站"
            ) { showCMS = true }
                .padding(.top, 36)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else {
            ForEach(groupOrder, id: \.self) { grp in
                let items = grouped[grp] ?? []
                let isOpen = autoExpand || expandedCMSGroups.contains(grp)
                let onCount = items.reduce(into: 0) { if $1.enabled { $0 += 1 } }
                let lastSiteKey = items.last?.key

                HStack(spacing: 10) {
                    Button {
                        guard !autoExpand else { return }
                        DS.tick()
                        withAnimation(DS.select) {
                            if isOpen { expandedCMSGroups.remove(grp) } else { expandedCMSGroups.insert(grp) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(grp).font(.system(size: 14.5, weight: .bold)).foregroundStyle(STVTheme.text)
                            Text("\(onCount)/\(items.count)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(STVTheme.secondary)
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        DS.tick()
                        let targetOn = onCount == 0
                        for s in items { cms.setEnabled(s.key, targetOn) }
                        message = "已\(targetOn ? "启用" : "停用")「\(grp)」全部 \(items.count) 个采集站"
                    } label: {
                        Text(onCount > 0 ? "全停" : "全开")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(onCount > 0 ? STVTheme.secondary : STVTheme.accent)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Capsule().fill(onCount > 0 ? STVTheme.glass : STVTheme.accentSoft))
                    }
                    .buttonStyle(PressScale())

                    if !autoExpand {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(STVTheme.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: isOpen ? 0 : 2, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(CardSlice(first: true, last: !isOpen).padding(.top, 10).padding(.horizontal, 16))

                if isOpen {
                    ForEach(items, id: \.key) { s in
                        let isLast = s.key == lastSiteKey
                        CMSSiteRowView(
                            site: s,
                            hostLabel: indexCache.cachedHost(for: s.api),
                            latencyMs: cmsLatencyMs[s.key],
                            onSetAdult: { cms.setAdult(s.key, $0) },
                            onRemove: { cms.remove(s.key) },
                            onSetEnabled: { cms.setEnabled(s.key, $0) }
                        )
                        .overlay(alignment: .top) { Hairline().padding(.leading, 56) }
                        .padding(.horizontal, 14)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: isLast ? 2 : 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(CardSlice(first: false, last: isLast).padding(.horizontal, 16))
                    }
                }
            }
        }
    }

    private func runCMSSpeedTest(_ sites: [CMSSite]) async {
        guard !testingCMS, !sites.isEmpty else { return }
        testingCMS = true
        defer { testingCMS = false }
        let chunk = 6
        for start in stride(from: 0, to: sites.count, by: chunk) {
            let slice = Array(sites[start..<min(start + chunk, sites.count)])
            await withTaskGroup(of: (String, Int).self) { group in
                for s in slice {
                    group.addTask {
                        let t0 = Date()
                        guard var comp = URLComponents(string: s.api) else { return (s.key, -1) }
                        var q = comp.queryItems ?? []
                        q.append(URLQueryItem(name: "ac", value: "list"))
                        comp.queryItems = q
                        guard let url = comp.url else { return (s.key, -1) }
                        var req = URLRequest(url: url, timeoutInterval: 6)
                        req.httpMethod = "GET"
                        do {
                            let (data, resp) = try await URLSession.shared.data(for: req)
                            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                            let ms = max(1, Int(Date().timeIntervalSince(t0) * 1000))
                            return (s.key, (200..<300).contains(code) && data.count > 20 ? ms : -1)
                        } catch {
                            return (s.key, -1)
                        }
                    }
                }
                for await (k, ms) in group {
                    cmsLatencyMs[k] = ms
                }
            }
        }
        let dead = sites.filter { (cmsLatencyMs[$0.key] ?? 1) < 0 }.count
        message = dead > 0 ? "采集站测速完成：发现 \(dead) 个超时或失效站，可一键停用" : "采集站测速完成：全部 \(sites.count) 个站连通正常"
    }

    // MARK: - Actions (preserved intact)

    private static let iosNativeBundledIDs: Set<String> = [
        "com.iduanju.hongguo", "com.iduanju.huangguo",
        "com.idj.bundled.jable", "com.idj.bundled.missav", "com.idj.bundled.hanime1", "com.idj.bundled.eporner",
        "com.idj.bundled.xvideos", "com.idj.bundled.xnxx", "com.idj.bundled.pornhub", "com.idj.bundled.youporn",
        "com.idj.bundled.redtube", "com.idj.bundled.hqporner",
    ]
    private var recommended: [(name: String, manifest: PluginManifest, data: Data)] {
        bundled.filter {
            !Self.iosNativeBundledIDs.contains($0.manifest.id)
                && (!$0.manifest.adult || ($0.manifest.type == .comic ? gate.showAdultManga : gate.unlocked))
        }
    }

    private func pickPluginFile() async {
        let urls = await SystemFilePicker.pick(types: [.json, .data, .plainText, .item])
        guard let url = urls.first else { return }
        busy = "prepare"; message = nil
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try SystemFilePicker.readAndClean(url, maxBytes: 64 << 20)
            }.value
            let d = loaded.data
            let file = loaded.name
            if AppBackup.isBackupData(d) {
                let summary = try await AppBackup.restore(from: d)
                busy = nil
                message = summary.toastText
                return
            }
            if let text = try? TVBoxDecoder.decode(d), TVBoxConfig.isConfig(text) {
                await importTVBox { try await TVBoxStore.shared.importLocal(d, fileName: file) }
                return
            }
            if let list = String(data: d, encoding: .utf8), M3UImport.isChannelList(list) {
                let baseName = (file as NSString).deletingPathExtension
                let p = try await Task.detached { try PluginInstaller.prepareM3U(list, url: nil, name: baseName, origin: "文件：" + file) }.value
                busy = nil
                pending = p
                return
            }
            let p = try await Task.detached { try PluginInstaller.prepare(bundle: d, origin: "文件：" + file) }.value
            busy = nil
            pending = p
        } catch CocoaError.fileReadTooLarge {
            busy = nil
            message = "文件过大（超过 64 MB）"
        } catch {
            busy = nil
            message = error.localizedDescription
        }
    }

    private func prepare(_ work: @escaping () async throws -> PendingInstall) {
        busy = "prepare"; message = nil
        Task {
            do { let p = try await Task.detached { try await work() }.value; pending = p }
            catch { message = error.localizedDescription }
            busy = nil
        }
    }

    private func installAllBundled(_ list: [(name: String, manifest: PluginManifest, data: Data)]) {
        busy = "prepare"; message = nil
        Task {
            var prepared: [PendingInstall] = []
            var failures: [String] = []
            for b in list {
                do { prepared.append(try await Task.detached { try PluginInstaller.prepare(bundle: b.data, origin: "内置：" + b.name) }.value) }
                catch { failures.append("\(b.manifest.name)：\(error.localizedDescription)") }
            }
            busy = nil
            if prepared.isEmpty { message = "全部安装失败：" + (failures.first ?? "未知错误"); return }
            batch = BatchInstall(items: prepared, failed: failures)
        }
    }

    private func interpret(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        busy = "prepare"; message = nil
        Task {
            do {
                let interpreted = try await Task.detached { try await PluginInstaller.interpret(t) }.value
                switch interpreted {
                case .plugin(let p): pending = p
                case .subscription(let u):
                    try await store.addSubscription(u)
                    mode = .subs
                    message = "已添加订阅源，点击可按分类挑装插件"
                case .tvbox(let text): await importTVBox { try await TVBoxStore.shared.importText(text) }
                }
            } catch { message = error.localizedDescription }
            busy = nil
        }
    }

    @MainActor private func importTVBox(_ work: @MainActor () async throws -> ImportResult) async {
        busy = "prepare"; message = nil
        do {
            switch try await work() {
            case .imported(let r): message = "已导入 TVBox「\(r.name)」：\(r.sites.count) 个点播站、\(r.lives.count) 个直播源，请到「TVBox」页使用"
            case .depot(let d, _): message = "已添加 TVBox 多仓「\(d.name)」（\(d.entries.count) 条线路），请到「TVBox」页选择"
            case .attachment(let name): message = "已保存文件 \(name)"
            }
        } catch { message = error.localizedDescription }
        busy = nil
    }

    private func checkUpdates() async {
        busy = "update"; message = nil
        await store.refreshSubscriptions()
        updates = await store.checkUpdates()
        busy = nil
        let snap = indexCache.snapshot(store: store, gateUnlocked: gate.unlocked)
        let totalUpd = Set(updates.map(\.manifest.id)).union(snap.subUpdates.keys).count
        message = totalUpd == 0 ? "所有插件都是最新版本" : "发现 \(totalUpd) 个插件可更新"
    }

    private func note(_ t: String) -> some View {
        Text(t).dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.tertiary).lineSpacing(3).padding(.horizontal, 20)
    }

    private func banner(_ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").font(.system(size: 15, weight: .medium)).foregroundStyle(STVTheme.accent)
            Text(t).dsFont(13.5, relativeTo: .subheadline).foregroundStyle(STVTheme.text).textSelection(.enabled).accessibilityIdentifier("plugins.message")
            Spacer(minLength: 0)
            Button { message = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(STVTheme.tertiary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("关闭")
        }
        .padding(13)
        .background(STVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .transition(.opacity)
    }
}


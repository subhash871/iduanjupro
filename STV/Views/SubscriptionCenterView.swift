import SwiftUI

/// 实时追更与片源订阅中心：追更动态流、我的追更管理、片源订阅热更策略与 CDN/节点健康矩阵。
struct SubscriptionCenterView: View {
    private enum Tab: String, CaseIterable, Hashable {
        case feed = "追更动态"
        case tracked = "我的追更"
        case sources = "片源订阅与健康"
    }

    private static let subRefreshOptions: [Int] = [15, 60, 360]
    private static let pollIntervalOptions: [Int] = [15, 30, 60, 180]

    @ObservedObject private var engine = RealtimeSubscriptionEngine.shared
    @ObservedObject private var pluginStore = PluginStore.shared
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var gate = SourceGate.shared

    @Environment(\.layoutMetrics) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.zoomNS) private var zoomNS

    @State private var tab: Tab = .feed
    @State private var message: String?
    @State private var hostHealth: [HostHealthMetric] = []
    @State private var lastProbeResults: [String: Int] = [:]
    @State private var isProbingHealth = false
    @State private var isRefreshingSubs = false
    @State private var confirmClearFeed = false
    @State private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var isBusyChecking: Bool {
        engine.isCheckingUpdates || isRefreshingSubs
    }

    private var failedSubscriptionCount: Int {
        pluginStore.subscriptions.filter { $0.error != nil }.count
    }

    private func openCircuitCount(now: Date) -> Int {
        hostHealth.filter { ($0.circuitOpenUntil ?? .distantPast) > now }.count
    }

    private var rollbackablePlugins: [InstalledPlugin] {
        pluginStore.visiblePlugins.filter { pluginStore.hasRollbackSnapshot($0.id) }
    }

    private var pageMaxWidth: CGFloat {
        switch layout.tier {
        case .expanded: 920
        case .medium: 740
        case .compact: .infinity
        }
    }

    var body: some View {
        let now = Date()
        let visibleTracked = engine.visibleTrackedDramas
        let visibleFeed = tab == .feed ? engine.visibleUpdateFeed : []
        let visibleUnreadCount = visibleTracked.reduce(0) { $0 + $1.unreadNewEpisodes }
        let activeTrackedCount = visibleTracked.reduce(0) { $0 + ($1.cadence != .paused && !$1.isCompleted ? 1 : 0) }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summaryBanner(
                    unreadCount: visibleUnreadCount,
                    activeCount: activeTrackedCount,
                    now: now
                )

                SegmentedTabs(
                    items: Tab.allCases,
                    selection: $tab,
                    label: \.rawValue,
                    idPrefix: "subcenter.tab"
                )
                .padding(.horizontal, 16)

                Group {
                    switch tab {
                    case .feed:
                        feedTabContent(
                            feedItems: visibleFeed,
                            trackedCount: visibleTracked.count,
                            unreadCount: visibleUnreadCount,
                            now: now
                        )
                    case .tracked:
                        trackedTabContent(trackedItems: visibleTracked, now: now)
                    case .sources:
                        sourcesTabContent(now: now)
                    }
                }
                .animation(DS.motion(DS.select, reduce: reduceMotion), value: tab)
            }
            .padding(.top, 8)
            .padding(.bottom, 36)
            .frame(maxWidth: pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await runToolbarCheck()
        }
        .dsNavigation("实时追更与订阅") {
            trailingCheckButton
        }
        .dsConfirm(
            "清空全部追更动态？",
            isPresented: $confirmClearFeed,
            message: "仅清空动态时间线，不会移除「我的追更」列表中的剧集。",
            confirm: "清空动态"
        ) {
            withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                engine.clearFeed()
            }
            message = "已清空追更动态"
        }
        .dsToast($message, icon: "checkmark.circle.fill", bottom: 16)
        .task {
            await loadHealthSnapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .compatOnChange(of: tab) { next in
            if next == .sources {
                Task { await loadHealthSnapshot() }
            }
        }
    }

    // MARK: - Trailing Navigation Control

    @ViewBuilder
    private var trailingCheckButton: some View {
        if isBusyChecking {
            HStack(spacing: 6) {
                DSSpinner(size: 14, tint: STVTheme.accent)
                Text("检查中")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 40)
            .liquidGlassCapsule(tone: .tinted(STVTheme.accentSoft))
            .accessibilityLabel("正在检查更新")
        } else {
            DSBarButton(title: "立即检查", tint: STVTheme.accent) {
                DS.tick()
                Task { await runToolbarCheck() }
            }
            .accessibilityIdentifier("subcenter.checkNow")
        }
    }

    // MARK: - Top Summary Banner

    private func summaryBanner(unreadCount: Int, activeCount: Int, now: Date) -> some View {
        let waveActive = isBusyChecking && !reduceMotion && !lowPowerMode && !ProcessInfo.processInfo.isLowPowerModeEnabled
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        YMDoodleSparkle()
                            .fill(STVTheme.accent)
                            .frame(width: 12, height: 12)
                            .rotationEffect(.degrees(10))
                        Text("实时追更与片源守护")
                            .dsFont(16, .bold, relativeTo: .headline)
                            .foregroundStyle(STVTheme.text)
                    }
                    HStack(spacing: 6) {
                        YMAnimatedWave(
                            waves: 3,
                            color: STVTheme.accent.opacity(0.65),
                            lineWidth: 1.6,
                            speed: 1.8,
                            active: waveActive
                        )
                        .frame(width: 32, height: 7)
                        Text(summarySubtitle(now: now))
                            .dsFont(12, relativeTo: .caption)
                            .foregroundStyle(STVTheme.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if unreadCount > 0 {
                    Button {
                        DS.tick()
                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                            engine.markAllRead()
                        }
                        message = "已将全部动态标为已读"
                    } label: {
                        MiniButtonLabel(title: "全部已读", tint: STVTheme.accent, ground: STVTheme.accentSoft)
                    }
                    .buttonStyle(PressScale())
                    .accessibilityIdentifier("subcenter.markAllRead")
                } else {
                    DSStatus(
                        text: isBusyChecking ? "检查中" : "实时就绪",
                        tone: isBusyChecking ? .accent : .ok
                    )
                }
            }

            HStack(spacing: 10) {
                summaryMetricTile(
                    value: "\(unreadCount)",
                    label: "未读新集",
                    tint: unreadCount > 0 ? STVTheme.accent : STVTheme.text,
                    highlighted: unreadCount > 0
                ) {
                    switchTab(.feed)
                }

                summaryMetricTile(
                    value: "\(activeCount)",
                    label: "追更中剧集",
                    tint: STVTheme.text,
                    highlighted: false
                ) {
                    switchTab(.tracked)
                }

                let health = healthBadgeSummary(now: now)
                summaryMetricTile(
                    value: health.value,
                    label: "订阅源健康",
                    tint: health.color,
                    highlighted: false
                ) {
                    switchTab(.sources)
                }
            }
        }
        .padding(14)
        .dsCard(20)
        .padding(.horizontal, 16)
    }

    private func summarySubtitle(now: Date) -> String {
        if isBusyChecking { return "正在检查剧集新集与订阅源变更…" }
        if let at = engine.lastFullCheckAt {
            return "上次全量检查 · \(SubTimeFmt.ago(at, relativeTo: now))"
        }
        return "前台每 \(formatMinutes(engine.foregroundPollMinutes)) 自动检测更新"
    }

    private func healthBadgeSummary(now: Date) -> (value: String, color: Color) {
        let totalSubs = pluginStore.subscriptions.count
        if totalSubs == 0 && hostHealth.isEmpty {
            return ("未配置", STVTheme.secondary)
        }
        let failed = failedSubscriptionCount
        if failed > 0 {
            return ("\(failed) 异常", DSTone.danger)
        }
        let openCircuits = openCircuitCount(now: now)
        if openCircuits > 0 {
            return ("\(openCircuits) 熔断", STVTheme.accentWarm)
        }
        if totalSubs > 0 {
            return ("\(totalSubs)/\(totalSubs) 正常", STVTheme.ok)
        }
        return ("\(hostHealth.count) 正常", STVTheme.ok)
    }

    private func summaryMetricTile(
        value: String,
        label: String,
        tint: Color,
        highlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            DS.tick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(value)
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(label)
                    .dsFont(11.5, .medium, relativeTo: .caption)
                    .foregroundStyle(STVTheme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(highlighted ? STVTheme.accentSoft : STVTheme.glass)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(highlighted ? STVTheme.accentLine : STVTheme.hairline, lineWidth: highlighted ? 1.0 : 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    // MARK: - Tab 1: 追更动态

    @ViewBuilder
    private func feedTabContent(feedItems: [DramaUpdateEvent], trackedCount: Int, unreadCount: Int, now: Date) -> some View {
        if feedItems.isEmpty {
            let hasFavorites = !library.favorites.isEmpty
            VStack(spacing: 10) {
                if trackedCount == 0 {
                    DSEmptyState(
                        "还没有追更动态",
                        systemImage: "bell.badge",
                        message: "将喜欢的剧集加入追更或一键同步收藏夹后，新集上线会实时推送到这里。",
                        actionTitle: hasFavorites ? "同步收藏夹剧集" : "立即检查更新"
                    ) {
                        DS.tick()
                        if hasFavorites {
                            importFavorites()
                        } else {
                            Task { await triggerDramaCheck(force: true) }
                        }
                    }
                    if hasFavorites {
                        Button {
                            DS.tick()
                            Task { await triggerDramaCheck(force: true) }
                        } label: {
                            MiniButtonLabel(title: "立即检查更新", tint: STVTheme.secondary, ground: STVTheme.glass)
                        }
                        .buttonStyle(PressScale())
                        .padding(.top, -22)
                    }
                } else {
                    DSEmptyState(
                        "暂时没有新集更新",
                        systemImage: "sparkles",
                        message: "正在监测 \(trackedCount) 部追更剧集，有新集时会第一时间展示在这里。",
                        actionTitle: engine.isCheckingUpdates ? "正在检查…" : "立即检查更新"
                    ) {
                        DS.tick()
                        Task { await triggerDramaCheck(force: true) }
                    }
                    if hasFavorites {
                        Button {
                            DS.tick()
                            importFavorites()
                        } label: {
                            MiniButtonLabel(title: "同步收藏夹剧集", tint: STVTheme.secondary, ground: STVTheme.glass)
                        }
                        .buttonStyle(PressScale())
                        .padding(.top, -22)
                    }
                }
            }
            .padding(.top, 8)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("共 \(feedItems.count) 条动态")
                        .dsFont(13, .semibold, relativeTo: .footnote)
                        .foregroundStyle(STVTheme.secondary)
                    if unreadCount > 0 {
                        DSStatus(text: "\(unreadCount) 未读", tone: .accent)
                    }
                    Spacer(minLength: 0)
                    Button {
                        DS.tick()
                        confirmClearFeed = true
                    } label: {
                        Text("清空动态")
                            .dsFont(12.5, .semibold, relativeTo: .footnote)
                            .foregroundStyle(STVTheme.tertiary)
                    }
                    .buttonStyle(PressScale())
                }
                .padding(.horizontal, 20)

                LazyVStack(spacing: 12) {
                    ForEach(feedItems, id: \.id) { event in
                        feedCard(event, now: now)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func feedCard(_ event: DramaUpdateEvent, now: Date) -> some View {
        let playIndex = max(0, min(event.previousCount, max(0, event.newCount - 1)))
        let nextEpisodeNumber = playIndex + 1
        let isReplacement = event.deltaCount == 0
        let updateBadgeText = isReplacement
            ? "剧集已更新 · 第 \(max(1, event.newCount)) 集"
            : "更新 +\(event.deltaCount) 集 · 第 \(event.newCount) 集"
        let landscape = event.series.isLandscapeCover
        let coverW: CGFloat = landscape ? 94 : 64
        let coverH: CGFloat = landscape ? 62 : 88

        return VStack(spacing: 0) {
            NavigationLink(value: Route.play(event.series, playIndex)) {
                HStack(alignment: .top, spacing: 12) {
                    CoverView(
                        url: event.series.cover,
                        corner: 10,
                        maxPixelSize: CoverPixels.thumb
                    )
                    .frame(width: coverW, height: coverH)
                    .continuityZoomSource(event.series.id, in: zoomNS)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if !event.isRead {
                                Circle()
                                    .fill(STVTheme.accent)
                                    .frame(width: 7, height: 7)
                                    .offset(y: -1)
                            }
                            Text(event.series.title)
                                .dsFont(15.5, .semibold, relativeTo: .headline)
                                .foregroundStyle(STVTheme.text)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(SubTimeFmt.ago(event.detectedAt, relativeTo: now))
                                .dsFont(11.5, relativeTo: .caption)
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .bold))
                                Text(updateBadgeText)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(event.isRead ? STVTheme.secondary : STVTheme.accent)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(
                                Capsule().fill(event.isRead ? STVTheme.glass : STVTheme.accentSoft)
                            )
                            .overlay(
                                Capsule().strokeBorder(event.isRead ? STVTheme.hairline : STVTheme.accentLine, lineWidth: 0.8)
                            )
                        }

                        if !event.latestEpisodeTitle.isEmpty {
                            Text(event.latestEpisodeTitle)
                                .dsFont(12.5, relativeTo: .caption)
                                .foregroundStyle(STVTheme.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            DSTag(text: event.series.source.label)
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text("从第 \(nextEpisodeNumber) 集播")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(STVTheme.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.985))
            .simultaneousGesture(TapGesture().onEnded {
                engine.markRead(event.series.id)
            })

            Hairline().padding(.horizontal, 12)

            HStack(spacing: 12) {
                NavigationLink(value: Route.series(event.series)) {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12, weight: .medium))
                        Text("查看剧集详情")
                            .dsFont(12.5, .medium, relativeTo: .caption)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(STVTheme.tertiary)
                    }
                    .foregroundStyle(STVTheme.secondary)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(scale: 0.98))
                .simultaneousGesture(TapGesture().onEnded {
                    engine.markRead(event.series.id)
                })

                Spacer(minLength: 0)

                if !event.isRead {
                    Button {
                        DS.tick()
                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                            engine.markRead(event.series.id)
                        }
                    } label: {
                        Text("标为已读")
                            .dsFont(12, .semibold, relativeTo: .caption)
                            .foregroundStyle(STVTheme.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(STVTheme.glass, in: Capsule())
                    }
                    .buttonStyle(PressScale())
                }
            }
            .padding(.horizontal, 12)
        }
        .dsCard(18)
    }

    // MARK: - Tab 2: 我的追更

    @ViewBuilder
    private func trackedTabContent(trackedItems: [TrackedDrama], now: Date) -> some View {
        let favoritesCount = library.favorites.count
        VStack(alignment: .leading, spacing: 18) {
            DSSection("追更自动化", separatorInset: 58) {
                DSToggleRow(
                    "收藏剧集自动加入追更",
                    isOn: $engine.autoTrackFavorites,
                    icon: "heart.text.square",
                    subtitle: "收藏新剧时自动加入实时追更队列"
                )
                DSToggleRow(
                    "发现新集自动预缓存",
                    isOn: $engine.autoPrefetchOnUpdate,
                    icon: "arrow.down.circle",
                    subtitle: "检测到剧集更新后自动预加载新集元数据"
                )
                DSRow(
                    title: "前台轮询间隔",
                    icon: "timer",
                    subtitle: "应用处于前台时自动巡检追更列表的基准间隔"
                ) {
                    Menu {
                        ForEach(Self.pollIntervalOptions, id: \.self) { minutes in
                            Button {
                                DS.tick()
                                engine.foregroundPollMinutes = minutes
                                message = "前台轮询间隔已设为每 \(formatMinutes(minutes))"
                            } label: {
                                if engine.foregroundPollMinutes == minutes {
                                    Label(formatMinutes(minutes), systemImage: "checkmark")
                                } else {
                                    Text(formatMinutes(minutes))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(formatMinutes(engine.foregroundPollMinutes))
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(STVTheme.accent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(STVTheme.accentSoft, in: Capsule())
                    }
                }
                DSRow(
                    "一键导入收藏夹",
                    icon: "square.and.arrow.down.on.square",
                    subtitle: favoritesCount == 0
                        ? "当前收藏夹为空，先去详情页点 ♥ 收藏剧集"
                        : "将当前 \(favoritesCount) 部收藏剧集同步到追更列表",
                    value: favoritesCount == 0 ? "暂无" : "同步 \(favoritesCount) 部",
                    chevron: favoritesCount > 0
                ) {
                    DS.tick()
                    importFavorites()
                }
                .disabled(favoritesCount == 0)
            }

            if trackedItems.isEmpty {
                DSEmptyState(
                    "还没有正在追更的剧集",
                    systemImage: "tv.badge.wifi",
                    message: "开启「收藏剧集自动加入追更」，或点上方按钮一键导入现有收藏夹。",
                    actionTitle: favoritesCount == 0 ? nil : "一键导入收藏夹"
                ) {
                    DS.tick()
                    importFavorites()
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    DSSectionHeader(title: "追更列表", note: "\(trackedItems.count) 部")

                    LazyVStack(spacing: 12) {
                        ForEach(trackedItems, id: \.id) { drama in
                            trackedDramaCard(drama, now: now)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func trackedDramaCard(_ drama: TrackedDrama, now: Date) -> some View {
        let landscape = drama.series.isLandscapeCover
        let coverW: CGFloat = landscape ? 88 : 58
        let coverH: CGFloat = landscape ? 58 : 80

        return VStack(spacing: 0) {
            NavigationLink(value: Route.series(drama.series)) {
                HStack(alignment: .top, spacing: 12) {
                    CoverView(
                        url: drama.series.cover,
                        corner: 9,
                        maxPixelSize: CoverPixels.thumb
                    )
                    .frame(width: coverW, height: coverH)
                    .continuityZoomSource(drama.series.id, in: zoomNS)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(drama.series.title)
                                .dsFont(15.5, .semibold, relativeTo: .headline)
                                .foregroundStyle(STVTheme.text)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if drama.unreadNewEpisodes > 0 {
                                Text("+\(drama.unreadNewEpisodes) 新集")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .frame(height: 20)
                                    .background(STVTheme.favorite, in: Capsule())
                            } else if drama.isCompleted {
                                DSStatus(text: "已完结", tone: .ok)
                            }
                        }

                        HStack(spacing: 6) {
                            DSTag(text: drama.series.source.label)
                            Text("共 \(drama.knownEpisodeCount) 集")
                                .dsFont(12, .medium, relativeTo: .caption)
                                .foregroundStyle(STVTheme.secondary)
                            if drama.cadence == .paused {
                                DSStatus(text: "已暂停", tone: .muted)
                            }
                        }

                        if let err = drama.lastError, !err.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                Text(err)
                                    .dsFont(11.5, relativeTo: .caption)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(DSTone.danger)
                        } else if !drama.latestEpisodeTitle.isEmpty {
                            Text("最新：\(drama.latestEpisodeTitle)")
                                .dsFont(12, relativeTo: .caption)
                                .foregroundStyle(STVTheme.secondary)
                                .lineLimit(1)
                        }

                        if let checked = drama.lastCheckedAt {
                            Text("上次检查 \(SubTimeFmt.ago(checked, relativeTo: now))")
                                .dsFont(11, relativeTo: .caption2)
                                .foregroundStyle(STVTheme.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.985))
            .simultaneousGesture(TapGesture().onEnded {
                if drama.unreadNewEpisodes > 0 {
                    engine.markRead(drama.series.id)
                }
            })

            Hairline().padding(.horizontal, 12)

            HStack(spacing: 8) {
                Menu {
                    ForEach(TrackingCadence.allCases) { option in
                        Button {
                            DS.tick()
                            engine.setCadence(drama.series.id, cadence: option)
                            message = "「\(drama.series.title)」频率已设为 \(option.label)"
                        } label: {
                            if drama.cadence == option {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: cadenceIcon(drama.cadence))
                            .font(.system(size: 11, weight: .semibold))
                        Text(drama.cadence.label)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(STVTheme.tertiary)
                    }
                    .foregroundStyle(cadenceTint(drama.cadence))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(cadenceGround(drama.cadence), in: Capsule())
                }

                Button {
                    DS.tick()
                    let next = !drama.autoPrefetchNewEpisodes
                    engine.setAutoPrefetch(drama.series.id, enabled: next)
                    message = next ? "已开启「\(drama.series.title)」自动预缓存" : "已关闭自动预缓存"
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: drama.autoPrefetchNewEpisodes ? "arrow.down.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("预缓存")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(drama.autoPrefetchNewEpisodes ? STVTheme.accent : STVTheme.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        Capsule().fill(drama.autoPrefetchNewEpisodes ? STVTheme.accentSoft : STVTheme.glass)
                    )
                }
                .buttonStyle(PressScale())

                Spacer(minLength: 4)

                if drama.unreadNewEpisodes > 0 {
                    let startIdx = max(0, drama.knownEpisodeCount - drama.unreadNewEpisodes)
                    NavigationLink(value: Route.play(drama.series, startIdx)) {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("追新")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(STVTheme.onAccent)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(STVTheme.accent, in: Capsule())
                    }
                    .buttonStyle(PressScale())
                    .simultaneousGesture(TapGesture().onEnded {
                        engine.markRead(drama.series.id)
                    })
                }

                Button {
                    DS.tick()
                    withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                        engine.untrack(drama.series.id)
                    }
                    message = "已取消追更「\(drama.series.title)」"
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DSTone.danger)
                        .frame(width: 28, height: 28)
                        .background(DSTone.dangerSoft, in: Circle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("取消追更 \(drama.series.title)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .dsCard(18)
    }

    // MARK: - Tab 3: 片源订阅与健康

    private func sourcesTabContent(now: Date) -> some View {
        let rollbackable = rollbackablePlugins
        return VStack(alignment: .leading, spacing: 20) {
            subscriptionSettingsSection
            subscriptionStatusSection(now: now)
            changeTimelineSection(now: now)
            if !rollbackable.isEmpty {
                rollbackSection(rollbackable)
            }
            healthMatrixSection(now: now)
        }
    }

    private var subscriptionSettingsSection: some View {
        let cadenceBinding = Binding<Int>(
            get: {
                Self.subRefreshOptions.min {
                    abs($0 - pluginStore.autoRefreshIntervalMinutes) < abs($1 - pluginStore.autoRefreshIntervalMinutes)
                } ?? 360
            },
            set: { newVal in
                pluginStore.autoRefreshIntervalMinutes = newVal
                message = "订阅自动刷新频率已设为每 \(formatMinutes(newVal))"
            }
        )

        let notificationBinding = Binding<Bool>(
            get: { engine.notificationsEnabled },
            set: { wantOn in
                if wantOn {
                    Task {
                        let granted = await engine.requestNotificationPermission()
                        message = granted ? "已开启系统更新通知提醒" : "未获通知权限，请在系统设置中允许通知"
                    }
                } else {
                    engine.notificationsEnabled = false
                    message = "已关闭系统更新通知提醒"
                }
            }
        )

        return DSSection("实时订阅与通知策略", separatorInset: 58) {
            DSToggleRow(
                "自动热更新订阅源",
                isOn: $pluginStore.autoRefreshSubscriptions,
                icon: "arrow.triangle.2.circlepath",
                subtitle: "支持 ETag 304 增量校验，无变更零流量开销"
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    IconWell(systemName: "clock.badge.checkmark", size: 32, corner: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("订阅刷新频率")
                            .dsFont(16, .medium)
                            .foregroundStyle(STVTheme.text)
                        Text("启动或返回前台时按选定频率静默检测")
                            .dsFont(12, relativeTo: .caption)
                            .foregroundStyle(STVTheme.secondary)
                    }
                }
                SegmentedTabs(
                    items: Self.subRefreshOptions,
                    selection: cadenceBinding,
                    label: { refreshOptionLabel($0) },
                    idPrefix: "subcenter.refreshCadence"
                )
            }
            .dsRow(vertical: 12)
            .opacity(pluginStore.autoRefreshSubscriptions ? 1 : 0.45)
            .disabled(!pluginStore.autoRefreshSubscriptions)

            DSToggleRow(
                "无权限扩张时自动静默升级插件",
                isOn: $pluginStore.autoApplySafePluginUpdates,
                icon: "checkmark.shield",
                subtitle: "若新版本未申请新域名或登录权限，自动热更并保留回滚快照"
            )

            DSToggleRow(
                "系统更新通知提醒",
                isOn: notificationBinding,
                icon: "bell.badge",
                subtitle: "发现追更新集上线时通过系统通知提醒"
            )
        }
    }

    private func subscriptionStatusSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DSSectionHeader(
                title: "订阅源状态",
                note: pluginStore.subscriptions.isEmpty ? nil : "\(pluginStore.subscriptions.count) 个"
            ) {
                HStack(spacing: 10) {
                    if !pluginStore.subscriptions.isEmpty {
                        Button {
                            DS.tick()
                            Task { await refreshSubscriptionsOnly() }
                        } label: {
                            Text(isRefreshingSubs ? "刷新中…" : "立即刷新")
                                .dsFont(12.5, .semibold, relativeTo: .footnote)
                                .foregroundStyle(STVTheme.accent)
                        }
                        .buttonStyle(PressScale())
                        .disabled(isRefreshingSubs)
                    }

                    NavigationLink(value: Route.plugins) {
                        MoreLabel(title: "插件中心")
                    }
                    .buttonStyle(.plain)
                }
            }

            if pluginStore.subscriptions.isEmpty {
                VStack(spacing: 12) {
                    DSEmptyState(
                        "尚未添加订阅源",
                        systemImage: "antenna.radiowaves.left.and.right",
                        message: "前往插件中心导入 subscription.json 后，可在这里查看 ETag 304 状态、变更日志与节点延迟。"
                    )
                    .padding(.vertical, -16)

                    NavigationLink(value: Route.plugins) {
                        PillButtonLabel(title: "前往插件中心管理", icon: "puzzlepiece.extension", small: true)
                    }
                    .buttonStyle(PressScale())
                    .padding(.bottom, 16)
                }
                .frame(maxWidth: .infinity)
                .dsCard(18)
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(pluginStore.subscriptions.enumerated()), id: \.element.url) { idx, sub in
                        subscriptionRow(sub, now: now)
                        if idx < pluginStore.subscriptions.count - 1 {
                            Hairline().padding(.leading, 34)
                        }
                    }
                    Hairline().padding(.leading, 14)
                    DSLinkRow(
                        "前往插件与订阅中心管理",
                        route: Route.plugins,
                        icon: "puzzlepiece.extension",
                        value: "\(pluginStore.visiblePlugins.count) 已装"
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .dsCard(18)
                .padding(.horizontal, 16)
            }
        }
    }

    private func subscriptionRow(_ sub: PluginSubscription, now: Date) -> some View {
        let host = URL(string: sub.url)?.host ?? sub.url
        let displayName = sub.name.isEmpty ? host : sub.name
        let hit304 = sub.lastDiffSummary?.contains("304") == true
        let hasETag = !(sub.etag ?? "").isEmpty

        return HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(sub.error != nil ? DSTone.danger : STVTheme.ok)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .dsFont(15, .semibold, relativeTo: .headline)
                        .foregroundStyle(STVTheme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if hit304 {
                        DSStatus(text: "ETag 304", tone: .ok)
                    } else if hasETag {
                        DSStatus(text: "ETag", tone: .muted)
                    }
                    if let ms = sub.lastLatencyMs, ms > 0 {
                        latencyPill(ms)
                    }
                }

                if let err = sub.error, !err.isEmpty {
                    Text(err)
                        .dsFont(12.5, relativeTo: .caption)
                        .foregroundStyle(DSTone.danger)
                        .lineLimit(2)
                } else {
                    Text(sub.lastDiffSummary ?? "已同步")
                        .dsFont(12.5, relativeTo: .caption)
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    Text("\(sub.plugins.count) 插件")
                    if !sub.cms.isEmpty {
                        Text("·")
                        Text("\(sub.cms.count) 采集站")
                    }
                    if let fetched = sub.fetchedAt {
                        Text("·")
                        Text(SubTimeFmt.ago(fetched, relativeTo: now))
                    }
                }
                .dsFont(11.5, relativeTo: .caption2)
                .foregroundStyle(STVTheme.tertiary)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func changeTimelineSection(now: Date) -> some View {
        let events = Array(pluginStore.lastSubscriptionEvents.prefix(12))
        return VStack(alignment: .leading, spacing: 10) {
            DSSectionHeader(
                title: "订阅变更时间线",
                note: events.isEmpty ? nil : "最近 \(events.count) 次"
            )

            if events.isEmpty {
                HStack(spacing: 10) {
                    IconWell(systemName: "clock.arrow.2.circlepath", size: 34, corner: 10, tint: STVTheme.secondary, ground: STVTheme.glass)
                    Text("刷新订阅源后，这里会记录每次插件新增、升级、下线或 304 命中日志。")
                        .dsFont(12.5, relativeTo: .caption)
                        .foregroundStyle(STVTheme.secondary)
                        .lineSpacing(2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard(18)
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(events.enumerated()), id: \.element.id) { idx, ev in
                        timelineEventRow(ev, isLast: idx == events.count - 1, now: now)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .dsCard(18)
                .padding(.horizontal, 16)
            }
        }
    }

    private func timelineEventRow(_ ev: SubscriptionChangeEvent, isLast: Bool, now: Date) -> some View {
        let dotColor: Color = {
            if ev.unchanged304 { return STVTheme.ok }
            if !ev.removedPlugins.isEmpty && ev.addedPlugins.isEmpty && ev.updatedPlugins.isEmpty {
                return STVTheme.accentWarm
            }
            return STVTheme.accent
        }()

        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)
                if !isLast {
                    Rectangle()
                        .fill(STVTheme.hairline)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 4)
                }
            }
            .frame(width: 10)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(ev.subscriptionName.isEmpty ? (URL(string: ev.url)?.host ?? ev.url) : ev.subscriptionName)
                        .dsFont(14, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(STVTheme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(SubTimeFmt.ago(ev.occurredAt, relativeTo: now))
                        .dsFont(11, relativeTo: .caption2)
                        .foregroundStyle(STVTheme.tertiary)
                }

                if !ev.summaryText.isEmpty {
                    Text(ev.summaryText)
                        .dsFont(12.5, relativeTo: .caption)
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    if ev.unchanged304 {
                        DSStatus(text: "304 未变化", tone: .muted)
                    }
                    if !ev.addedPlugins.isEmpty {
                        DSStatus(text: "新增 +\(ev.addedPlugins.count)", tone: .ok)
                    }
                    if !ev.updatedPlugins.isEmpty {
                        DSStatus(text: "升级 \(ev.updatedPlugins.count)", tone: .accent)
                    }
                    if !ev.removedPlugins.isEmpty {
                        DSStatus(text: "移除 -\(ev.removedPlugins.count)", tone: .warn)
                    }
                }
            }
            .padding(.bottom, isLast ? 4 : 14)
        }
    }

    private func rollbackSection(_ plugins: [InstalledPlugin]) -> some View {
        DSSection(
            "插件版本安全回滚",
            footer: "热更新或手动升级插件后若出现片源异常，可一键回退到上一个可用版本。",
            separatorInset: 58
        ) {
            ForEach(plugins) { plugin in
                HStack(spacing: 12) {
                    IconWell(
                        systemName: "arrow.uturn.backward.circle",
                        size: 34,
                        corner: 10,
                        tint: STVTheme.accentWarm,
                        ground: STVTheme.warmSoft
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.manifest.name)
                            .dsFont(15, .semibold, relativeTo: .subheadline)
                            .foregroundStyle(STVTheme.text)
                            .lineLimit(1)
                        Text("当前 v\(plugin.manifest.version) · \(plugin.manifest.type.label)")
                            .dsFont(12, relativeTo: .caption)
                            .foregroundStyle(STVTheme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        DS.tick()
                        do {
                            try pluginStore.rollbackPlugin(plugin.id)
                            message = "已将「\(plugin.manifest.name)」回滚至上一版本"
                        } catch {
                            message = "回滚失败：\(error.localizedDescription)"
                        }
                    } label: {
                        MiniButtonLabel(
                            title: "回滚上一版本",
                            tint: STVTheme.accentWarm,
                            ground: STVTheme.warmSoft
                        )
                    }
                    .buttonStyle(PressScale())
                }
                .dsRow(vertical: 10)
            }
        }
    }

    private func healthMatrixSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DSSectionHeader(
                title: "CDN / 节点实时健康矩阵",
                note: hostHealth.isEmpty ? nil : "\(hostHealth.count) 节点"
            ) {
                Button {
                    DS.tick()
                    Task { await runHealthProbe() }
                } label: {
                    HStack(spacing: 5) {
                        if isProbingHealth {
                            DSSpinner(size: 11, tint: STVTheme.accent)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text(isProbingHealth ? "探活中…" : "全源测速探活")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(STVTheme.accent)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(STVTheme.accentSoft, in: Capsule())
                    .overlay(Capsule().strokeBorder(STVTheme.accentLine, lineWidth: 0.7))
                }
                .buttonStyle(PressScale())
                .disabled(isProbingHealth)
                .accessibilityIdentifier("subcenter.probeHealth")
            }

            if hostHealth.isEmpty && lastProbeResults.isEmpty {
                HStack(spacing: 12) {
                    IconWell(systemName: "waveform.path.ecg", size: 36, corner: 11)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("尚无节点延迟样本")
                            .dsFont(14.5, .semibold, relativeTo: .subheadline)
                            .foregroundStyle(STVTheme.text)
                        Text("点击右上角「全源测速探活」即可评估所有插件与片源域名的实时延迟、健康评分和熔断状态。")
                            .dsFont(12, relativeTo: .caption)
                            .foregroundStyle(STVTheme.secondary)
                            .lineSpacing(2)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard(18)
                .padding(.horizontal, 16)
            } else if !hostHealth.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(Array(hostHealth.enumerated()), id: \.element.host) { idx, metric in
                        hostHealthRow(metric, now: now)
                        if idx < hostHealth.count - 1 {
                            Hairline().padding(.leading, 14)
                        }
                    }
                }
                .dsCard(18)
                .padding(.horizontal, 16)
            } else {
                let sortedProbe = lastProbeResults.sorted { lhs, rhs in
                    let lOk = lhs.value >= 0
                    let rOk = rhs.value >= 0
                    if lOk != rOk { return lOk }
                    return lhs.value < rhs.value
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(sortedProbe.enumerated()), id: \.element.key) { idx, pair in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(pair.value >= 0 ? latencyColor(pair.value) : DSTone.danger)
                                .frame(width: 8, height: 8)
                            Text(pair.key)
                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(STVTheme.text)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if pair.value >= 0 {
                                latencyPill(pair.value)
                            } else {
                                DSStatus(text: "超时/不可达", tone: .warn)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        if idx < sortedProbe.count - 1 {
                            Hairline().padding(.leading, 32)
                        }
                    }
                }
                .dsCard(18)
                .padding(.horizontal, 16)
            }
        }
    }

    private func hostHealthRow(_ metric: HostHealthMetric, now: Date) -> some View {
        let circuitOpen = (metric.circuitOpenUntil ?? .distantPast) > now
        let normScore = normalizedScore(metric.score)
        let pct = Int((normScore * 100.0).rounded())
        let latencyMs = max(0, Int(metric.ewmaLatencyMs.rounded()))
        let barTint = circuitOpen ? DSTone.danger : scoreColor(normScore)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(barTint)
                    .frame(width: 8, height: 8)
                Text(metric.host)
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(STVTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 6)

                if circuitOpen, let until = metric.circuitOpenUntil {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.slash.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("熔断 \(circuitCountdown(until, now: now))")
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(DSTone.danger)
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(DSTone.dangerSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    latencyPill(latencyMs)
                }
            }

            DSProgressBar(
                value: circuitOpen ? max(0.06, normScore * 0.4) : normScore,
                height: 5,
                track: STVTheme.glassBorder,
                tint: barTint
            )

            HStack(spacing: 8) {
                Text("评分 \(pct)/100")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(barTint)
                Text("成功 \(metric.successCount)")
                    .dsFont(11.5, relativeTo: .caption2)
                    .foregroundStyle(STVTheme.secondary)
                if metric.failureCount > 0 {
                    Text("失败 \(metric.failureCount)")
                        .dsFont(11.5, .medium, relativeTo: .caption2)
                        .foregroundStyle(DSTone.danger)
                }
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Image(systemName: circuitOpen ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                    Text(circuitOpen ? "断路器开启" : "通道健康")
                        .dsFont(11, .medium, relativeTo: .caption2)
                }
                .foregroundStyle(circuitOpen ? DSTone.danger : STVTheme.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Actions

    private func switchTab(_ target: Tab) {
        guard tab != target else { return }
        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
            tab = target
        }
    }

    private func importFavorites() {
        let favs = library.favorites
        guard !favs.isEmpty else {
            message = "当前没有可同步的收藏剧集"
            return
        }
        let before = engine.visibleTrackedDramas.count
        engine.syncWithFavorites(favs, includeExcluded: true)
        let added = max(0, engine.visibleTrackedDramas.count - before)
        if added > 0 {
            message = "已同步收藏夹，新增 \(added) 部剧集至追更列表"
        } else {
            message = "收藏夹中可追更剧集均已在追更列表中"
        }
    }

    private func runToolbarCheck() async {
        if tab == .sources {
            await refreshSubscriptionsOnly()
            await loadHealthSnapshot()
            _ = await engine.checkNow(force: true)
        } else {
            await triggerDramaCheck(force: true)
        }
    }

    private func triggerDramaCheck(force: Bool) async {
        let updated = await engine.checkNow(force: force)
        let trackedCount = engine.visibleTrackedDramas.count
        if updated > 0 {
            message = "检查完成，发现 \(updated) 部剧集有新集更新"
        } else if trackedCount == 0 {
            message = "暂无追更剧集，可先导入收藏夹"
        } else {
            message = "已检查全部 \(trackedCount) 部追更剧集，暂无新集"
        }
    }

    private func refreshSubscriptionsOnly() async {
        guard !isRefreshingSubs else { return }
        isRefreshingSubs = true
        defer { isRefreshingSubs = false }
        await pluginStore.refreshSubscriptions()
        let count = pluginStore.subscriptions.count
        let failed = pluginStore.subscriptions.filter { $0.error != nil }.count
        if count == 0 {
            message = "暂无已配置的订阅源"
        } else if failed > 0 {
            message = "已刷新 \(count) 个订阅源，\(failed) 个异常"
        } else {
            message = "已刷新全部 \(count) 个订阅源"
        }
    }

    private func runHealthProbe() async {
        guard !isProbingHealth else { return }
        isProbingHealth = true
        defer { isProbingHealth = false }
        let probed = await pluginStore.probeAllSourcesHealth()
        lastProbeResults = probed
        await loadHealthSnapshot()
        if probed.isEmpty {
            message = hostHealth.isEmpty ? "暂无可测速的片源节点" : "已刷新 \(hostHealth.count) 个节点健康状态"
        } else {
            let alive = probed.values.filter { $0 >= 0 }.count
            message = "全源探活完成：\(alive)/\(probed.count) 个源响应正常"
        }
    }

    private func loadHealthSnapshot() async {
        let snap = await SourceHealthRegistry.shared.snapshot()
        let now = Date()
        hostHealth = snap.values.sorted { lhs, rhs in
            let lOpen = (lhs.circuitOpenUntil ?? .distantPast) > now
            let rOpen = (rhs.circuitOpenUntil ?? .distantPast) > now
            if lOpen != rOpen { return lOpen }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.ewmaLatencyMs < rhs.ewmaLatencyMs
        }
    }

    // MARK: - Formatting & Styling Helpers

    private func latencyPill(_ ms: Int) -> some View {
        let color = latencyColor(ms)
        let ground = latencyGround(ms)
        return Text("\(ms) ms")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(ground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func latencyColor(_ ms: Int) -> Color {
        if ms < 450 { return STVTheme.ok }
        if ms < 1200 { return STVTheme.accentWarm }
        return DSTone.danger
    }

    private func latencyGround(_ ms: Int) -> Color {
        if ms < 450 { return STVTheme.okSoft }
        if ms < 1200 { return STVTheme.warmSoft }
        return DSTone.dangerSoft
    }

    private func normalizedScore(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 0 }
        return min(raw / 100.0, 1.0)
    }

    private func scoreColor(_ norm: Double) -> Color {
        if norm >= 0.72 { return STVTheme.ok }
        if norm >= 0.40 { return STVTheme.accentWarm }
        return DSTone.danger
    }

    private func circuitCountdown(_ until: Date, now: Date) -> String {
        let secs = max(1, Int(until.timeIntervalSince(now).rounded(.up)))
        if secs >= 60 { return "\(secs / 60)m\(secs % 60)s" }
        return "\(secs)s"
    }

    private func refreshOptionLabel(_ minutes: Int) -> String {
        switch minutes {
        case 15: "15分"
        case 60: "1小时"
        case 360: "6小时"
        default: formatMinutes(minutes)
        }
    }

    private func formatMinutes(_ minutes: Int) -> String {
        if minutes >= 60, minutes % 60 == 0 {
            return "\(minutes / 60) 小时"
        }
        return "\(minutes) 分钟"
    }

    private func cadenceIcon(_ cadence: TrackingCadence) -> String {
        switch cadence {
        case .realtime: "bolt.fill"
        case .standard: "clock"
        case .relaxed: "leaf"
        case .paused: "pause.circle"
        }
    }

    private func cadenceTint(_ cadence: TrackingCadence) -> Color {
        switch cadence {
        case .realtime: STVTheme.accent
        case .standard: STVTheme.text
        case .relaxed: STVTheme.ok
        case .paused: STVTheme.tertiary
        }
    }

    private func cadenceGround(_ cadence: TrackingCadence) -> Color {
        switch cadence {
        case .realtime: STVTheme.accentSoft
        case .standard: STVTheme.glass
        case .relaxed: STVTheme.okSoft
        case .paused: STVTheme.glass
        }
    }
}

@MainActor
private enum SubTimeFmt {
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .short
        return f
    }()

    static func ago(_ date: Date, relativeTo now: Date = Date()) -> String {
        let diff = now.timeIntervalSince(date)
        if diff < 45 { return "刚刚" }
        return relative.localizedString(for: date, relativeTo: now)
    }
}

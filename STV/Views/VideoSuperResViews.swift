import SwiftUI
import UIKit

// MARK: - Video Super-Resolution Popover

/// Real-time GPU Super-Resolution control panel for the cinema player.
/// Matches `MoreSettingsPopover` / `SpeedPopover` dark on-media visual language:
/// plain dark fills inside the outer `.playerPanel()` Liquid Glass surface (never glass-on-glass).
struct VideoSuperResPopover: View {
    let config: VideoSRConfig
    let stats: VideoSRRuntimeStats
    let engineKind: PlayerEngineKind
    let isLockedAVPlayer: Bool
    let onChange: (VideoSRConfig) -> Void
    let onToggleSplit: (Bool) -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trimmedStatusSummary: String {
        stats.statusSummary.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var headerStatusText: String {
        if stats.thermalThrottled {
            return "温控节能 · \(stats.activePreset.shortLabel)"
        }
        return trimmedStatusSummary.isEmpty ? config.preset.shortLabel : trimmedStatusSummary
    }

    private var isPresetEnabled: Bool {
        config.preset != .off
    }

    private var splitCompareAvailable: Bool {
        config.preset != .off && stats.supportsSplitCompare
    }

    private var engineDisplayName: String {
        switch engineKind {
        case .mpv:
            return "MPVKit Metal / libplacebo"
        case .avplayer:
            return "CoreImage"
        case .auto:
            return isLockedAVPlayer ? "CoreImage" : "MPVKit Metal / libplacebo"
        }
    }

    private var engineSymbolName: String {
        switch engineKind {
        case .mpv:
            return "cpu"
        case .avplayer:
            return "camera.filters"
        case .auto:
            return isLockedAVPlayer ? "camera.filters" : "cpu"
        }
    }

    private var clampedSharpen: Double {
        let raw = config.sharpenStrength.isFinite ? config.sharpenStrength : 0
        return min(1.0, max(0.0, raw))
    }

    private var sharpenPercent: Int {
        Int((clampedSharpen * 100).rounded())
    }

    private var sharpenBinding: Binding<Double> {
        Binding(
            get: { clampedSharpen },
            set: { newValue in
                let clamped = min(1.0, max(0.0, newValue.isFinite ? newValue : 0))
                let edgeSnap = (clamped == 0 && clampedSharpen != 0) || (clamped == 1 && clampedSharpen != 1)
                guard edgeSnap || abs(clamped - clampedSharpen) >= 0.005 else { return }
                var next = config
                next.sharpenStrength = clamped
                onChange(next)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow
            pipelineStatusCard

            if isLockedAVPlayer && config.preset.requiresMPV {
                lockedAVPlayerBanner
                    .transition(DS.transition(.opacity.combined(with: .move(edge: .top)), reduce: reduceMotion))
            }

            presetSection
            splitCompareCTA

            if isPresetEnabled {
                restorationAndTuningSection
                    .transition(DS.transition(.opacity.combined(with: .move(edge: .bottom)), reduce: reduceMotion))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .environment(\.colorScheme, .dark)
        .animation(DS.motion(DS.select, reduce: reduceMotion), value: config.preset)
        .animation(DS.motion(DS.select, reduce: reduceMotion), value: config.splitCompareEnabled)
        .animation(DS.motion(DS.select, reduce: reduceMotion), value: stats.supportsSplitCompare)
        .animation(DS.motion(DS.select, reduce: reduceMotion), value: stats.thermalThrottled)
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("实时 GPU 超分")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(PlayerPalette.ivory)
                .lineLimit(1)

            headerStatusPill

            Spacer(minLength: 4)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("关闭")
            .accessibilityIdentifier("player.sr.close")
        }
    }

    private var headerStatusPill: some View {
        let dotColor: Color = {
            if stats.thermalThrottled { return STVTheme.accentWarm }
            if stats.isActiveOnCurrentFrame || isPresetEnabled { return PlayerPalette.signal }
            return .white.opacity(0.36)
        }()
        let activeHighlight = stats.isActiveOnCurrentFrame || isPresetEnabled
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(headerStatusText)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(
                    stats.thermalThrottled
                        ? STVTheme.accentWarm
                        : (activeHighlight ? PlayerPalette.signal : .white.opacity(0.68))
                )
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            stats.thermalThrottled
                ? STVTheme.warmSoft
                : (activeHighlight ? PlayerPalette.signalSoft : Color.white.opacity(0.08)),
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(
                stats.thermalThrottled
                    ? STVTheme.accentWarm.opacity(0.42)
                    : (activeHighlight ? PlayerPalette.signal.opacity(0.45) : Color.white.opacity(0.10)),
                lineWidth: 0.6
            )
        )
        .accessibilityIdentifier("player.sr.statusPill")
    }

    // MARK: Live Pipeline Status Card

    private var pipelineStatusCard: some View {
        let hasSource = stats.sourceResolution.width > 0 && stats.sourceResolution.height > 0
        let hasOutput = stats.outputResolution.width > 0 && stats.outputResolution.height > 0
        let sourceText = Self.resolutionTier(stats.sourceResolution)
        let outputText = Self.resolutionTier(stats.outputResolution)
        let effectiveScale = stats.scaleFactor.isFinite ? max(1.0, stats.scaleFactor) : 1.0

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("实时渲染管线")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))

                    if hasSource && hasOutput && isPresetEnabled {
                        HStack(spacing: 5) {
                            Text(sourceText)
                                .foregroundStyle(.white.opacity(0.76))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white.opacity(0.45))
                            Text(outputText)
                                .foregroundStyle(stats.isActiveOnCurrentFrame ? PlayerPalette.signal : PlayerPalette.ivory)
                            if stats.isActiveOnCurrentFrame || effectiveScale > 1.04 {
                                Text(String(format: "(%.1f×)", effectiveScale))
                                    .foregroundStyle(stats.isActiveOnCurrentFrame ? PlayerPalette.signal.opacity(0.92) : .white.opacity(0.65))
                            }
                        }
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    } else if hasSource {
                        Text(isPresetEnabled ? "\(sourceText) · 待激活超分" : "原画直通 · \(sourceText)")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                    } else {
                        Text(isPresetEnabled ? "等待视频帧就绪" : "原画直通")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    Image(systemName: engineSymbolName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(engineKind == .avplayer || isLockedAVPlayer ? .white.opacity(0.72) : PlayerPalette.signal)
                    Text(engineDisplayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                )
            }

            if stats.thermalThrottled {
                let stepDownDetail: String? = (config.preset != .off && stats.activePreset != config.preset)
                    ? "已由 \(config.preset.shortLabel) 自动降档至 \(stats.activePreset.shortLabel)（低电量或设备发热时自动保护）"
                    : nil
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(STVTheme.accentWarm)
                        .padding(.top, 1.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("温控节能中 · 已自动降档保护发热")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(STVTheme.accentWarm)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if let stepDownDetail {
                            Text(stepDownDetail)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(STVTheme.accentWarm.opacity(0.86))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(STVTheme.warmSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(STVTheme.accentWarm.opacity(0.42), lineWidth: 0.85)
                )
                .accessibilityIdentifier("player.sr.thermalBadge")
            }

            if !stats.shaderNames.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("着色器链")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.50))

                        ForEach(stats.shaderNames.indices, id: \.self) { idx in
                            Text(stats.shaderNames[idx])
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                                )
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.sr.pipelineCard")
    }

    // MARK: Locked AVPlayer Hint Banner

    private var lockedAVPlayerBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(STVTheme.accentWarm)
                .padding(.top, 1)

            Text("当前已锁定系统播放器，仅启用轻量锐化；切回「自动」或「MPVKit」可开启完整 GLSL 神经超分")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(STVTheme.accentWarm)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(STVTheme.warmSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(STVTheme.accentWarm.opacity(0.38), lineWidth: 0.75)
        )
        .accessibilityIdentifier("player.sr.avplayerHint")
    }

    // MARK: Preset 2x2 Grid

    private var presetSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            Text("超分模式")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(VideoSRPreset.allCases) { preset in
                    presetCard(preset)
                }
            }
        }
    }

    private func presetCard(_ preset: VideoSRPreset) -> some View {
        let selected = config.preset == preset
        let badgeText = preset.badge.trimmingCharacters(in: .whitespacesAndNewlines)
        let showRecommendedTag = preset.recommendedForShortDrama && !badgeText.contains("推荐")

        return Button {
            guard config.preset != preset else { return }
            DS.tick()
            var next = config
            next.preset = preset
            if preset == .off {
                next.splitCompareEnabled = false
            }
            onChange(next)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    Image(systemName: Self.symbol(for: preset))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(selected ? PlayerPalette.signal : .white.opacity(0.68))

                    if !badgeText.isEmpty {
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(selected ? PlayerPalette.signal : .white.opacity(0.76))
                            .lineLimit(1)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(
                                selected ? PlayerPalette.signal.opacity(0.16) : Color.white.opacity(0.09),
                                in: Capsule()
                            )
                    }

                    if showRecommendedTag {
                        HStack(spacing: 2.5) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 7.5, weight: .bold))
                            Text("推荐")
                                .font(.system(size: 9.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(PlayerPalette.signal)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2.5)
                        .background(PlayerPalette.signal.opacity(0.16), in: Capsule())
                        .accessibilityLabel("短剧推荐")
                    }

                    Spacer(minLength: 2)

                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PlayerPalette.signal)
                    } else {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.1)
                            .frame(width: 15, height: 15)
                    }
                }

                Text(preset.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(selected ? PlayerPalette.signal : PlayerPalette.ivory)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(preset.subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.white.opacity(selected ? 0.80 : 0.56))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                selected ? PlayerPalette.signalSoft : Color.white.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        selected ? PlayerPalette.signal.opacity(0.68) : Color.white.opacity(0.11),
                        lineWidth: selected ? 1.25 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.97))
        .accessibilityIdentifier("player.sr.preset.\(preset.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Split-Screen Compare CTA

    private var splitCompareCTA: some View {
        let enabled = splitCompareAvailable
        let splitOn = enabled && config.splitCompareEnabled

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard enabled else { return }
                DS.tick()
                onToggleSplit(!config.splitCompareEnabled)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 14, weight: .semibold))
                    Text(splitOn ? "关闭分屏对比" : "开启原画 / 超分分屏对比")
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
                .foregroundStyle(
                    !enabled
                        ? Color.white.opacity(0.32)
                        : (splitOn ? STVTheme.onAccent : PlayerPalette.signal)
                )
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 14)
                .background(
                    !enabled
                        ? Color.white.opacity(0.05)
                        : (splitOn ? PlayerPalette.signal : PlayerPalette.signalSoft),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            !enabled
                                ? Color.white.opacity(0.08)
                                : (splitOn ? Color.clear : PlayerPalette.signal.opacity(0.45)),
                            lineWidth: 0.85
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PressScale())
            .disabled(!enabled)
            .accessibilityIdentifier("player.sr.splitCompare")
            .accessibilityAddTraits(splitOn ? .isSelected : [])

            if isPresetEnabled && !enabled {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("当前片源/模式暂不支持分屏对比")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(2)
                }
                .foregroundStyle(.white.opacity(0.52))
                .padding(.horizontal, 4)
                .accessibilityIdentifier("player.sr.splitCompareHint")
            }
        }
    }

    // MARK: Image Restoration & Tuning

    private var restorationAndTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("画质修复与微调")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    PlayerPanelChip(
                        title: "去色带 (Deband)",
                        selected: config.debandEnabled,
                        symbol: config.debandEnabled ? "checkmark" : "aqi.medium",
                        height: 34,
                        id: "player.sr.deband"
                    ) {
                        DS.tick()
                        var next = config
                        next.debandEnabled.toggle()
                        onChange(next)
                    }

                    PlayerPanelChip(
                        title: "去块降噪 (Deblock)",
                        selected: config.deblockEnabled,
                        symbol: config.deblockEnabled ? "checkmark" : "circle.grid.2x2",
                        height: 34,
                        id: "player.sr.deblock"
                    ) {
                        DS.tick()
                        var next = config
                        next.deblockEnabled.toggle()
                        onChange(next)
                    }

                    PlayerPanelChip(
                        title: "4K 智能免超分",
                        selected: config.smartAutoActivate,
                        symbol: config.smartAutoActivate ? "checkmark" : "4k.tv",
                        height: 34,
                        id: "player.sr.smartAuto"
                    ) {
                        DS.tick()
                        var next = config
                        next.smartAutoActivate.toggle()
                        onChange(next)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("细节锐化强度")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Spacer()
                    Text("\(sharpenPercent)%")
                        .font(.system(size: 13, weight: .bold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(sharpenPercent > 0 ? PlayerPalette.signal : .white.opacity(0.55))
                }

                Slider(value: sharpenBinding, in: 0.0...1.0)
                    .tint(PlayerPalette.signal)
                    .accessibilityLabel("细节锐化强度")
                    .accessibilityValue("\(sharpenPercent)%")
                    .accessibilityIdentifier("player.sr.sharpenSlider")

                HStack {
                    Text("0%")
                    Spacer()
                    Text("50%")
                    Spacer()
                    Text("100%")
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                .foregroundStyle(.white.opacity(0.36))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
            )
        }
    }

    // MARK: Formatting Helpers

    private static func symbol(for preset: VideoSRPreset) -> String {
        switch preset {
        case .off: return "eye"
        case .fsr: return "bolt.fill"
        case .fsrcnnx: return "sparkles"
        case .anime4k: return "wand.and.stars"
        }
    }

    private static func resolutionTier(_ size: CGSize) -> String {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return "—"
        }
        let shortEdge = Int(min(size.width, size.height).rounded())
        let longEdge = Int(max(size.width, size.height).rounded())
        if shortEdge >= 2000 || longEdge >= 3800 { return "4K" }
        if shortEdge >= 1380 && shortEdge <= 1500 { return "2K" }
        if shortEdge >= 1040 && shortEdge <= 1120 { return "1080P" }
        if shortEdge >= 700 && shortEdge <= 760 { return "720P" }
        if shortEdge >= 520 && shortEdge <= 580 { return "540P" }
        if shortEdge >= 460 && shortEdge <= 500 { return "480P" }
        if shortEdge >= 340 && shortEdge <= 380 { return "360P" }
        return "\(shortEdge)P"
    }
}

// MARK: - Split-Screen Compare Overlay

/// Full-viewport interactive split-screen divider overlay for live Original vs. Super-Resolution comparison.
/// Strictly passes through all touches outside the compact 56×88 center drag handle and top-center exit pill.
struct VideoSplitCompareOverlay: View {
    let splitPosition: Double
    let presetLabel: String
    let statsSummary: String
    let topInset: CGFloat
    let onDragPosition: (Double) -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragActive = false
    @State private var dragStartOffset: CGFloat?
    @State private var lastDraggedPosition: Double?

    private static let stageSpace = "VideoSplitCompareOverlay.stage"
    private static let handleHitWidth: CGFloat = 56
    private static let handleHitHeight: CGFloat = 88

    private static func clampSplit(_ value: Double) -> Double {
        let range = VideoSRConfig.splitRange
        guard value.isFinite else { return 0.5 }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    private var clampedPosition: Double {
        Self.clampSplit(splitPosition)
    }

    private var trimmedSummary: String {
        statsSummary.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let dividerX = width * CGFloat(clampedPosition)

            ZStack(alignment: .top) {
                // 1. High-contrast 1.5pt luminous vertical hairline framed by 1pt dark edge
                // (avoids dual offscreen CoreAnimation shadow passes over live 60fps Metal video)
                ZStack {
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 3.5, height: height)
                    Rectangle()
                        .fill(Color.white.opacity(0.94))
                        .frame(width: 1.5, height: height)
                }
                .offset(x: dividerX - width * 0.5)
                .allowsHitTesting(false)

                // 2. Top floating side badges (strictly non-hit-testing)
                HStack(alignment: .top, spacing: 10) {
                    originalSideBadge
                    Spacer(minLength: 12)
                    superResSideBadge
                }
                .padding(.horizontal, 16)
                .padding(.top, topInset + 56)
                .allowsHitTesting(false)

                // 3. Compact 56×88 interactive drag handle centered vertically on the divider
                // (never full-height, so taps, double-taps, and vertical episode swipes pass through)
                ZStack {
                    Color.clear
                    dragHandleCircle
                }
                .frame(width: Self.handleHitWidth, height: Self.handleHitHeight)
                .contentShape(RoundedRectangle(cornerRadius: Self.handleHitWidth * 0.5, style: .continuous))
                .gesture(splitDragGesture(width: width))
                .accessibilityElement()
                .accessibilityLabel("分屏对比分隔线")
                .accessibilityValue("\(Int((clampedPosition * 100).rounded()))%")
                .accessibilityIdentifier("player.sr.splitHandle")
                .accessibilityAdjustableAction { direction in
                    let delta = direction == .increment ? 0.05 : -0.05
                    let next = Self.clampSplit(clampedPosition + delta)
                    UISelectionFeedbackGenerator().selectionChanged()
                    onDragPosition(next)
                }
                .offset(x: dividerX - width * 0.5, y: max(0, (height - Self.handleHitHeight) * 0.5))

                // 4. Top-center compact floating glass exit pill (only the pill itself intercepts touches)
                exitPill
                    .padding(.top, topInset + 12)
            }
            .frame(width: width, height: height)
            .coordinateSpace(name: Self.stageSpace)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .compatOnChange(of: dragActive) { active in
            if !active {
                dragStartOffset = nil
                lastDraggedPosition = nil
            }
        }
        .onDisappear {
            dragStartOffset = nil
            lastDraggedPosition = nil
        }
    }

    private var originalSideBadge: some View {
        Text("原画")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(PlayerPalette.ivory.opacity(0.94))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .liquidGlassCapsule(tone: .clear, onMedia: true)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
            .accessibilityIdentifier("player.sr.splitOriginalBadge")
    }

    private var superResSideBadge: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10.5, weight: .bold))
                Text("超分 · \(presetLabel)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(PlayerPalette.signal)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(PlayerPalette.signalSoft.opacity(0.65), in: Capsule())
            .liquidGlassCapsule(tone: .clear, onMedia: true)
            .overlay(Capsule().strokeBorder(PlayerPalette.signal.opacity(0.65), lineWidth: 1))
            .accessibilityIdentifier("player.sr.splitEnhancedBadge")

            if !trimmedSummary.isEmpty {
                Text(trimmedSummary)
                    .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(PlayerPalette.hudSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            }
        }
    }

    private var dragHandleCircle: some View {
        HStack(spacing: 3) {
            Image(systemName: "chevron.left")
                .font(.system(size: 10, weight: .bold))
            Capsule()
                .fill(dragActive ? PlayerPalette.signal : Color.white.opacity(0.75))
                .frame(width: 1.5, height: 12)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(dragActive ? PlayerPalette.signal : PlayerPalette.ivory)
        .frame(width: 44, height: 44)
        .liquidGlass(Circle(), tone: .clear, interactive: true, onMedia: true)
        .overlay(
            Circle().strokeBorder(
                dragActive ? PlayerPalette.signal.opacity(0.85) : Color.white.opacity(0.65),
                lineWidth: dragActive ? 1.6 : 1.15
            )
        )
        .shadow(color: .black.opacity(0.35), radius: 4, y: 1.5)
        .scaleEffect((dragActive && !reduceMotion) ? 1.08 : 1.0)
        .animation(DS.motion(DS.press, reduce: reduceMotion), value: dragActive)
    }

    private var exitPill: some View {
        Button {
            DS.tick()
            onClose()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PlayerPalette.signal)
                Text("分屏对比中 · 点此退出")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(PlayerPalette.ivory)
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .liquidGlassCapsule(tone: .clear, interactive: true, onMedia: true)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("退出分屏对比")
        .accessibilityIdentifier("player.sr.splitExit")
    }

    private func splitDragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.stageSpace))
            .updating($dragActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                let currentDividerX = width * CGFloat(clampedPosition)
                if dragStartOffset == nil {
                    dragStartOffset = value.startLocation.x - currentDividerX
                    lastDraggedPosition = clampedPosition
                }
                let adjustedX = value.location.x - (dragStartOffset ?? 0)
                let next = Self.clampSplit(Double(adjustedX / max(1, width)))

                if let prev = lastDraggedPosition,
                   (prev < 0.50 && next >= 0.50) || (prev > 0.50 && next <= 0.50) {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                lastDraggedPosition = next
                onDragPosition(next)
            }
            .onEnded { _ in
                dragStartOffset = nil
                lastDraggedPosition = nil
            }
    }
}

// MARK: - Player HUD Badge Pill

/// Compact player HUD / tech bar pill for instant Super-Resolution status & quick popover entry.
struct VideoSRBadgePill: View {
    let stats: VideoSRRuntimeStats
    let preset: VideoSRPreset
    let onTap: () -> Void

    private var labelText: String {
        if stats.thermalThrottled {
            return stats.isActiveOnCurrentFrame
                ? "\(stats.activePreset.shortLabel) · 温控"
                : "原画 · 温控"
        }
        if stats.isActiveOnCurrentFrame {
            let factor = stats.scaleFactor.isFinite ? max(1.0, stats.scaleFactor) : 1.0
            return "\(stats.activePreset.shortLabel) \(String(format: "%.1f×", factor))"
        }
        return preset.shortLabel
    }

    var body: some View {
        let throttled = stats.thermalThrottled
        let active = stats.isActiveOnCurrentFrame
        let armed = !active && preset != .off

        Button {
            DS.tick()
            onTap()
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: throttled ? "flame.fill" : "sparkles")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(
                        throttled
                            ? STVTheme.accentWarm
                            : (active
                                ? PlayerPalette.signal
                                : (armed ? PlayerPalette.signal.opacity(0.85) : .white.opacity(0.76)))
                    )

                Text(labelText)
                    .font(.system(size: 11.5, weight: .semibold, design: (active && !throttled) ? .monospaced : .default).monospacedDigit())
                    .foregroundStyle(
                        throttled
                            ? STVTheme.accentWarm
                            : (active
                                ? PlayerPalette.signal
                                : (armed ? PlayerPalette.ivory.opacity(0.92) : .white.opacity(0.82)))
                    )
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                throttled
                    ? STVTheme.warmSoft.opacity(0.78)
                    : (active ? PlayerPalette.signalSoft.opacity(0.65) : .clear),
                in: Capsule()
            )
            .liquidGlassCapsule(tone: .clear, interactive: true, onMedia: true)
            .overlay(
                Capsule().strokeBorder(
                    throttled
                        ? STVTheme.accentWarm.opacity(0.62)
                        : (active
                            ? PlayerPalette.signal.opacity(0.58)
                            : (armed ? PlayerPalette.signal.opacity(0.28) : Color.white.opacity(0.14))),
                    lineWidth: (throttled || active) ? 0.9 : 0.6
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(throttled ? "实时超分 温控节能降档 \(labelText)" : "实时超分 \(labelText)")
        .accessibilityIdentifier("player.sr.badge")
    }
}

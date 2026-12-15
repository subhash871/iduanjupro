import SwiftUI
import UIKit

// MARK: - Seasons (多季)

/// Franchise seasons for a series: upstream 系列剧 landing first, then title-search discovery (cached).
@MainActor enum SeasonStore {
    private static var cache: [String: [HGSeries]] = [:]

    static func cached(_ seriesId: String) -> [HGSeries]? { cache[seriesId] }

    static func seasons(for d: HGSeriesDetail, series: HGSeries) async -> [HGSeries] {
        if d.relatedSeries.count > 1 { remember(d.relatedSeries); return d.relatedSeries }
        if let c = cache[d.seriesId] { return c }
        return []
    }

    private static func remember(_ list: [HGSeries]) { for s in list { cache[s.seriesId] = list } }

    /// "第N季" only when the franchise actually numbers its seasons (deduplicating implicit season 1).
    static func label(_ s: HGSeries, in list: [HGSeries]) -> String? {
        SeasonParser.label(s, in: list)
    }
}

struct SeasonPickerSheet: View {
    let seasons: [HGSeries]
    let currentId: String
    let onPick: (HGSeries) -> Void

    var body: some View {
        DSSheet("系列全季", subtitle: "共 \(seasons.count) 季") {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(seasons) { s in
                        let on = s.seriesId == currentId
                        Button { if !on { onPick(s) } } label: {
                            HStack(spacing: 12) {
                                CoverView(url: s.cover, corner: 10, maxPixelSize: CoverPixels.thumb).frame(width: 54, height: 72)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        if let l = SeasonStore.label(s, in: seasons) { DSStatus(text: l, tone: on ? .accent : .muted) }
                                        if on { DSStatus(text: "正在播放", tone: .accent) }
                                    }
                                    Text(s.title).dsFont(15, on ? .semibold : .regular, relativeTo: .subheadline).lineLimit(2)
                                        .multilineTextAlignment(.leading).foregroundStyle(STVTheme.text)
                                    if s.episodeCount > 0 {
                                        Text("\(s.episodeCount) 集").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: on ? "play.circle.fill" : "chevron.right")
                                    .foregroundStyle(on ? STVTheme.accent : STVTheme.tertiary)
                            }
                            .padding(.horizontal, 20).padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DSRowPress())
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.bottom, 20)
            }
        }
        .dsSheetChrome()
    }
}

// MARK: - Cast (演员)

struct ActorAvatar: View {
    let url: String
    var size: CGFloat = 64
    var body: some View {
        CoverView(url: url, corner: size / 2, maxPixelSize: size > 80 ? CoverPixels.poster : CoverPixels.thumb)
            .frame(width: size, height: size)
            .overlay { Circle().strokeBorder(STVTheme.hairline, lineWidth: 1) }
    }
}

/// Actor homepage + filmography (hongguo-open-player 演员主页 / 参演短剧).
struct ActorView: View {
    let actor: HGCelebrity
    @Environment(\.zoomNS) private var ns
    @State private var profile: HGActorProfile?
    @State private var works: [HGSeries] = []
    @State private var total = 0
    @State private var error: Error?
    @State private var loading = true

    private var displayName: String {
        profile?.actor.name.isEmpty == false ? profile!.actor.name : actor.name
    }

    private var preferredSearchSource: DramaSource? {
        actor.pluginID.map { .plugin($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 10) {
                    ActorAvatar(url: profile?.actor.avatar.isEmpty == false ? profile!.actor.avatar : actor.avatar, size: 104)
                    Text(displayName)
                        .font(.title.weight(.bold)).foregroundStyle(STVTheme.text)
                        .contextMenu { Button("复制名字", systemImage: "doc.on.doc") { UIPasteboard.general.string = displayName } }
                    if !actor.role.isEmpty { Text(actor.role).font(.subheadline).foregroundStyle(STVTheme.secondary) }
                    if !displayName.isEmpty {
                        NavigationLink(value: Route.searchFor(displayName, source: preferredSearchSource)) {
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                                Text("搜索全站作品").dsFont(13, .semibold, relativeTo: .footnote)
                            }
                            .foregroundStyle(STVTheme.accent)
                            .padding(.horizontal, 14).frame(height: 32)
                            .background(STVTheme.accentSoft, in: Capsule())
                            .overlay(Capsule().strokeBorder(STVTheme.accentLine.opacity(0.45), lineWidth: 0.8))
                        }
                        .buttonStyle(PressScale())
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity).padding(.top, 12)

                if let intro = profile?.actor.intro, !intro.isEmpty {
                    Text(intro).font(.subheadline).foregroundStyle(STVTheme.secondary)
                        .textSelection(.enabled).padding(.horizontal, 20)
                }

                if let rel = profile?.related, !rel.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "合作演员")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(rel) { c in
                                    NavigationLink(value: Route.actor(c)) {
                                        VStack(spacing: 6) {
                                            ActorAvatar(url: c.avatar, size: 56)
                                                .continuityZoomSource("actor.\(c.id)", in: ns)
                                            Text(c.name).font(.caption).foregroundStyle(STVTheme.text).lineLimit(1)
                                        }.frame(width: 68)
                                    }.buttonStyle(PressScale())
                                }
                            }.padding(.horizontal, 16)
                        }
                    }
                }

                SectionHeader(title: total > 0 ? "参演作品 · \(total)" : "参演作品")
                if loading && works.isEmpty {
                    VStack(spacing: 10) { ForEach(0..<3, id: \.self) { _ in ShimmerBlock().frame(height: 16) } }.padding(.horizontal, 20)
                } else if let error, works.isEmpty {
                    VStack(spacing: 12) {
                        ErrorStateView(error: error) { Task { await load() } }
                        if !displayName.isEmpty {
                            NavigationLink(value: Route.searchFor(displayName, source: preferredSearchSource)) {
                                PillButtonLabel(title: "改为搜索「\(displayName)」", small: true)
                            }.buttonStyle(PressScale())
                        }
                    }
                } else if works.isEmpty {
                    VStack(spacing: 12) {
                        Text("暂无作品").font(.subheadline).foregroundStyle(STVTheme.secondary)
                        if !displayName.isEmpty {
                            NavigationLink(value: Route.searchFor(displayName, source: preferredSearchSource)) {
                                PillButtonLabel(title: "去搜索「\(displayName)」", small: true)
                            }.buttonStyle(PressScale())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                } else {
                    NumberedGrid(items: works, numbered: false).padding(.bottom, 30)
                }
            }
        }
        .compatDefaultScrollAnchor(DebugScroll.anchor)
        .dsNavigation(displayName)
        .continuityZoomDestination("actor.\(actor.id)", in: ns)
        .task { if profile == nil && works.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        let candidatePID = actor.pluginID.flatMap { PluginRuntime.supportsCapability($0, "person") ? $0 : nil }
        let pid = candidatePID ?? PluginStore.videoPlugins(capability: "person").first?.id
        guard let pid else {
            error = ProviderError.unsupported("暂未安装支持演员详情的插件")
            loading = false
            return
        }
        do {
            let res = try await JSVideoProvider(source: .plugin(pid)).person(id: actor.id)
            profile = res.profile
            works = res.works.items
            total = res.works.total
            error = nil
        } catch {
            self.error = error
        }
        loading = false
    }
}


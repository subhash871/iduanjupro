import SwiftUI

// MARK: - 剧星榜 (hongguo-open-player 顶部「剧星榜」入口：演员排名、人气、升降、性别筛选 → 演员主页)

@MainActor
final class ActorRankStore: ObservableObject {
    static let shared = ActorRankStore()
    @Published private(set) var actors: [HGRankedActor] = []
    @Published private(set) var rankDate = ""
    @Published private(set) var hasMore = true
    @Published private(set) var loading = false
    @Published private(set) var error: Error?
    @Published var activePluginID: String?
    @Published private(set) var loadedPluginID: String?
    private var nextOffset = 0
    private var sessionId = ""
    private var loadedAt = Date.distantPast
    private var loadGen = 0

    var availablePlugins: [InstalledPlugin] {
        PluginStore.shared.visiblePlugins.filter { $0.enabled && PluginRuntime.supportsCapability($0.id, "peopleRank") }
    }

    var resolvedPluginID: String? {
        if let id = activePluginID, availablePlugins.contains(where: { $0.id == id }) { return id }
        return availablePlugins.first?.id
    }

    var stale: Bool { actors.isEmpty || loadedPluginID != resolvedPluginID || Date().timeIntervalSince(loadedAt) > 900 }

    func celebrity(for actor: HGRankedActor) -> HGCelebrity {
        var c = actor.celebrity
        c.pluginID = loadedPluginID ?? resolvedPluginID
        return c
    }

    func filtered(_ g: HGRankedActor.Gender) -> [HGRankedActor] { g == .all ? actors : actors.filter { $0.gender == g } }

    func invalidate() {
        loadGen += 1
        actors = []
        rankDate = ""
        nextOffset = 0
        sessionId = ""
        hasMore = true
        loading = false
        error = nil
        loadedPluginID = nil
        loadedAt = .distantPast
    }

    func selectPlugin(_ id: String) async {
        let changed = id != activePluginID
        activePluginID = id
        if changed || loadedPluginID != id || stale || error != nil {
            await reload()
        }
    }

    func reload() async {
        loadGen += 1
        actors = []; nextOffset = 0; sessionId = ""; hasMore = true; error = nil; loading = false; loadedPluginID = nil
        await loadMore()
    }

    func loadMore() async {
        guard let pid = resolvedPluginID else {
            hasMore = false; error = nil; return
        }
        guard !loading, hasMore else { return }
        let gen = loadGen
        activePluginID = pid
        loading = true
        defer { if gen == loadGen { loading = false } }
        do {
            let p = try await JSVideoProvider(source: .plugin(pid)).peopleRank(offset: nextOffset, sessionId: sessionId, startRank: actors.count)
            guard gen == loadGen else { return }
            let seen = Set(actors.map(\.id))
            actors += p.actors.filter { !seen.contains($0.id) }
            if !p.rankDate.isEmpty { rankDate = p.rankDate }
            hasMore = p.hasMore && !p.actors.isEmpty && actors.count < 300
            nextOffset = p.nextOffset; sessionId = p.sessionId
            loadedPluginID = pid
            loadedAt = Date(); error = nil
        } catch {
            if gen == loadGen { self.error = error }
        }
    }

    /// Gender filter is client-side; keep paging until a page's worth matches (max 15 upstream pages).
    func ensure(_ g: HGRankedActor.Gender, count: Int = 20) async {
        guard resolvedPluginID != nil else { return }
        var guardPages = 0
        while filtered(g).count < count, hasMore, error == nil, guardPages < 15 { guardPages += 1; await loadMore() }
    }
}

/// Embeddable list — no own ScrollView.
struct ActorRankList: View {
    /// The pushed page already carries the title in its bar.
    var showsTitle = true
    var preferredPluginID: String? = nil
    @State private var gender: HGRankedActor.Gender = .all
    @ObservedObject private var store = ActorRankStore.shared
    @ObservedObject private var pluginStore = PluginStore.shared

    var body: some View {
        let plugins = store.availablePlugins
        let list = store.filtered(gender)
        VStack(alignment: .leading, spacing: 14) {
            if plugins.isEmpty {
                VStack(spacing: 16) {
                    DSEmptyState("暂无演员榜插件", systemImage: "star.circle", message: "安装支持演员榜（peopleRank）的插件后即可查看剧星榜。")
                    NavigationLink(value: Route.plugins) { PillButtonLabel(title: "前往插件管理") }.buttonStyle(PressScale())
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 52)
            } else {
                header(plugins: plugins)
                if let e = store.error, store.actors.isEmpty {
                    ErrorStateView(error: e) { Task { await store.reload() } }
                } else if list.isEmpty && store.loading {
                    VStack(spacing: 12) { ForEach(0..<6, id: \.self) { _ in ShimmerBlock().frame(height: 64) } }.padding(.horizontal, 16)
                } else {
                    if list.count >= 3 { podium(Array(list.prefix(3))).padding(.horizontal, 16) }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.dropFirst(list.count >= 3 ? 3 : 0).enumerated()), id: \.element.id) { i, a in
                            NavigationLink(value: Route.actor(store.celebrity(for: a))) {
                                ActorRankRow(actor: a, shownRank: gender == .all ? a.rank : i + 4)
                                    .overlay(alignment: .top) { if i > 0 { Hairline().padding(.leading, 42) } }
                            }
                            .buttonStyle(PressScale(scale: 0.985))
                            .onAppear { if a.id == list.last?.id { Task { await store.loadMore() } } }
                        }
                        if store.loading { DSLoading() }
                        else if !store.hasMore { Text("已经到底了").font(.caption).foregroundStyle(STVTheme.tertiary).padding() }
                    }.padding(.horizontal, 16)
                }
            }
        }
        .task(id: "\(preferredPluginID ?? "")-\(gender.rawValue)-\(pluginStore.revision)") {
            if let pref = preferredPluginID, !pref.isEmpty, store.activePluginID != pref {
                store.activePluginID = pref
            }
            guard store.resolvedPluginID != nil else { return }
            if store.stale { await store.reload() }
            await store.ensure(gender)
        }
    }

    private func header(plugins: [InstalledPlugin]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if showsTitle { Text("剧星榜").dsFont(19, .bold, relativeTo: .title3).foregroundStyle(STVTheme.text) }
                Spacer()
                if !store.rankDate.isEmpty { Text("统计截至 \(store.rankDate)").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary) }
            }
            if plugins.count > 1 {
                ChipRow(
                    items: plugins.map(\.id),
                    selection: Binding(get: { store.resolvedPluginID ?? "" }, set: { id in Task { await store.selectPlugin(id) } }),
                    label: { id in plugins.first(where: { $0.id == id })?.manifest.name ?? id },
                    idPrefix: "actor.plugin"
                )
            }
            SegmentedTabs(items: Array(HGRankedActor.Gender.allCases), selection: $gender, label: \.label, idPrefix: "actor.gender")
        }.padding(.horizontal, 16)
    }

    private func podium(_ top: [HGRankedActor]) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach([1, 0, 2], id: \.self) { i in
                NavigationLink(value: Route.actor(store.celebrity(for: top[i]))) { PodiumCell(actor: top[i], place: i + 1) }.buttonStyle(PressScale(scale: 0.97))
            }
        }
    }
}

struct ActorRankView: View {
    var body: some View {
        ScrollView { ActorRankList(showsTitle: false).padding(.vertical, 8) }
            .dsNavigation("剧星榜")
            .refreshable { await ActorRankStore.shared.reload() }
    }
}

private struct PodiumCell: View {
    let actor: HGRankedActor
    let place: Int
    private var tint: Color {
        STVTheme.rankColor(place)
    }
    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .top) {
                ActorAvatar(url: actor.avatar, size: place == 1 ? 84 : 66)
                    .overlay { Circle().strokeBorder(tint, lineWidth: 2.5) }
                    .padding(.top, 14)
                Image(systemName: place == 1 ? "crown.fill" : "medal.fill")
                    .font(.system(size: place == 1 ? 20 : 15)).foregroundStyle(tint)
                    .shadow(color: .black.opacity(0.5), radius: 2)
            }
            Text(actor.name).font(.subheadline.weight(.bold)).foregroundStyle(STVTheme.text).lineLimit(1)
            Text(actor.score).font(.caption2.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            ChangeBadge(actor: actor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.top, place == 1 ? 0 : 18)
        .background(
            LinearGradient(colors: [tint.opacity(0.22), STVTheme.glass], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint.opacity(0.28)) }
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct ChangeBadge: View {
    let actor: HGRankedActor
    var body: some View {
        switch actor.change {
        case .up where actor.changeNum > 0:
            Label("\(actor.changeNum)", systemImage: "arrowtriangle.up.fill").font(.caption2.weight(.bold)).foregroundStyle(Color(red: 1, green: 0.35, blue: 0.35))
        case .down where actor.changeNum > 0:
            Label("\(actor.changeNum)", systemImage: "arrowtriangle.down.fill").font(.caption2.weight(.bold)).foregroundStyle(Color(red: 0.35, green: 0.8, blue: 0.5))
        default:
            Text("—").font(.caption2.weight(.bold)).foregroundStyle(STVTheme.secondary)
        }
    }
}

struct ActorRankRow: View {
    let actor: HGRankedActor
    let shownRank: Int
    var body: some View {
        HStack(spacing: 12) {
            RankNumeral(rank: shownRank, size: 18).frame(width: 30)
            ActorAvatar(url: actor.avatar, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(actor.name).font(.headline).foregroundStyle(STVTheme.text).lineLimit(1)
                    if actor.gender != .all {
                        Text(actor.gender == .female ? "女" : "男").font(.caption2.weight(.bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background((actor.gender == .female ? Color.pink : STVTheme.accent).opacity(0.2), in: Capsule())
                            .foregroundStyle(actor.gender == .female ? Color.pink : STVTheme.accent)
                    }
                    ChangeBadge(actor: actor)
                }
                if !actor.subTitles.isEmpty {
                    Text(actor.subTitles.joined(separator: " · ")).font(.caption).foregroundStyle(STVTheme.secondary).lineLimit(1)
                }
                if !actor.intro.isEmpty {
                    Text(actor.intro).font(.caption2).foregroundStyle(STVTheme.secondary.opacity(0.8)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(actor.score).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(STVTheme.accentWarm)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

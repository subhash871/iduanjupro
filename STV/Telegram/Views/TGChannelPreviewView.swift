import Combine
import SwiftUI

// MARK: - Shared Action Coordinator

/// Shared Telegram post interaction coordinator wired across ChannelFeedView, TGSearchView, TDChatView,
/// TGBotSheet, and TGChannelPreviewView so media taps and `t.me` / `tg://` links stay inside the app.
@MainActor
final class TGActionCoordinator: ObservableObject {
    struct ViewerPayload: Identifiable { let id = UUID(); let urls: [String]; let index: Int }
    struct BotBox: Identifiable { let link: TGBotLink; var id: String { link.bot + ":" + link.payload } }
    struct InviteBox: Identifiable { let link: String; var id: String { link } }

    let actions = TGActions()
    @Published var viewer: ViewerPayload?
    @Published var blockTarget: TGPost?
    @Published var botTarget: BotBox?
    @Published var inviteTarget: InviteBox?
    @Published var toast: String?

    var channelLookup: (String) -> TGChannel? = { TGStore.shared.channel($0) }
    var onPostUpgraded: ((TGPost) -> Void)?
    var onBeforeNavigate: (() -> Void)?
    var externalOpen: ((URL) -> Void)?
    private var resolvingKeys: Set<String> = []

    init() {
        wire()
    }

    func navigate(_ route: Route) {
        if let onBeforeNavigate {
            onBeforeNavigate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { Router.push(route) }
        } else {
            Router.push(route)
        }
    }

    private func wire() {
        actions.openImages = { [weak self] p, i in
            guard let self else { return }
            let photos = p.media.enumerated().filter { $0.element.kind == .photo }
            guard !photos.isEmpty else { return }
            let urls = photos.map(\.element.thumb)
            let start = photos.firstIndex { $0.offset == i } ?? 0
            self.viewer = ViewerPayload(urls: urls, index: start)
        }

        actions.playVideo = { [weak self] p, i in
            guard let self, p.media.indices.contains(i) else { return }
            let ch = self.channelLookup(p.channel)
            if let s = TGVideoProvider.series(p, media: i, channel: ch) {
                self.navigate(.play(s, 0))
                return
            }
            let key = "\(p.id)#play#\(i)"
            guard !self.resolvingKeys.contains(key) else { return }
            self.resolvingKeys.insert(key)
            Task { @MainActor in
                defer { self.resolvingKeys.remove(key) }
                let td = TDLibService.shared
                if await td.waitUntilSettled() {
                    self.toast = "正在通过 TDLib 获取视频…"
                    if let upgraded = await self.resolveMediaPost(p, mediaIndex: i),
                       let s = TGVideoProvider.series(upgraded, media: i, channel: self.channelLookup(upgraded.channel)) {
                        TGStore.shared.upgradePost(upgraded)
                        self.onPostUpgraded?(upgraded)
                        self.toast = nil
                        self.navigate(.play(s, 0))
                        return
                    }
                    self.toast = "TDLib 未能获取该视频，正在外部打开"
                } else {
                    self.toast = "视频超过 20MB，登录 TDLib 后可在应用内直接播放"
                }
                let fallback = p.media[i].link.isEmpty ? p.permalink : p.media[i].link
                if let u = URL(string: fallback) { self.externalOpen?(u) }
            }
        }

        actions.download = { [weak self] p, i in
            guard let self, p.media.indices.contains(i) else { return }
            let m = p.media[i]
            if m.kind != .photo, m.video == nil {
                let key = "\(p.id)#dl#\(i)"
                guard !self.resolvingKeys.contains(key) else { return }
                self.resolvingKeys.insert(key)
                Task { @MainActor in
                    defer { self.resolvingKeys.remove(key) }
                    if await TDLibService.shared.waitUntilSettled(),
                       let upgraded = await self.resolveMediaPost(p, mediaIndex: i),
                       TGDownloads.shared.enqueue(post: upgraded, media: i, channel: self.channelLookup(upgraded.channel)) != nil {
                        TGStore.shared.upgradePost(upgraded)
                        self.onPostUpgraded?(upgraded)
                        self.toast = "已通过 TDLib 解析并加入下载队列"
                    } else {
                        self.toast = "视频超过 20MB，登录 TDLib 后可下载"
                    }
                }
                return
            }
            if TGDownloads.shared.enqueue(post: p, media: i, channel: self.channelLookup(p.channel)) != nil {
                self.toast = "已加入下载队列"
            } else {
                self.toast = "这条媒体没有可下载的直链"
            }
        }

        actions.block = { [weak self] p in self?.blockTarget = p }
        actions.bot = { [weak self] b in self?.botTarget = BotBox(link: b) }
        actions.openURL = { [weak self] url in
            guard let self, let deep = TGDeepLink(url: url) else { return false }
            switch deep {
            case .bot(let b):
                self.botTarget = BotBox(link: b)
                return true
            case .channel(let username, let msgId):
                self.navigate(.tgChannel(username, msgId))
                return true
            case .privateChat(let chatId, _):
                let td = TDLibService.shared
                if td.state.isReady {
                    let title = td.chats.first(where: { $0.id == chatId })?.title ?? "频道"
                    self.navigate(.tdChat(chatId, title))
                } else if td.state.isStarting {
                    Task { @MainActor in
                        if await td.waitUntilSettled() {
                            let title = td.chats.first(where: { $0.id == chatId })?.title ?? "频道"
                            self.navigate(.tdChat(chatId, title))
                        } else {
                            self.toast = "私有频道链接需要先登录 TDLib"
                            self.navigate(.tdlib)
                        }
                    }
                } else {
                    self.toast = "私有频道链接需要先登录 TDLib"
                    self.navigate(.tdlib)
                }
                return true
            case .invite(let link):
                self.inviteTarget = InviteBox(link: link)
                return true
            }
        }
    }

    private func resolveMediaPost(_ p: TGPost, mediaIndex i: Int) async -> TGPost? {
        let td = TDLibService.shared
        var upgraded = try? await td.resolvePost(channel: p.channel, msgId: p.msgId)
        let hasVideo = upgraded.map { $0.media.indices.contains(i) && $0.media[i].video != nil } ?? false
        if !hasVideo,
           p.media.indices.contains(i),
           case .channel(let itemChan, let itemMid?) = TGDeepLink(string: p.media[i].link),
           let single = try? await td.resolvePost(channel: itemChan, msgId: itemMid),
           let media = single.media.first(where: { $0.video != nil }) {
            var copy = upgraded ?? p
            if copy.media.indices.contains(i) {
                copy.media[i].video = media.video
                if copy.media[i].thumb.isEmpty && !media.thumb.isEmpty { copy.media[i].thumb = media.thumb }
                if copy.media[i].duration == 0 && media.duration > 0 { copy.media[i].duration = media.duration }
            }
            upgraded = copy
        }
        return upgraded
    }
}

private struct TGActionHostModifier: ViewModifier {
    @ObservedObject var coordinator: TGActionCoordinator
    var toastBottom: CGFloat?
    var onPostUpgraded: ((TGPost) -> Void)?
    var onBeforeNavigate: (() -> Void)?
    var channelLookup: ((String) -> TGChannel?)?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let base = content
            .onAppear { syncCallbacks() }
            .fullScreenCover(item: $coordinator.viewer) { v in
                ImageViewer(items: v.urls.map { .init(url: $0) }, index: v.index, onSave: { try await TGDownloads.savePhoto($0.url) })
            }
            .sheet(item: $coordinator.blockTarget) { p in TGBlockSheet(post: p) }
            .sheet(item: $coordinator.botTarget) { b in TGBotSheet(link: b.link) }
            .sheet(item: $coordinator.inviteTarget) { inv in TGInviteSheet(link: inv.link) }
        if let toastBottom {
            base.dsToast($coordinator.toast, bottom: toastBottom)
        } else {
            base.dsToast($coordinator.toast)
        }
    }

    private func syncCallbacks() {
        coordinator.externalOpen = { u in openURL(u) }
        if let onPostUpgraded { coordinator.onPostUpgraded = onPostUpgraded }
        if let onBeforeNavigate { coordinator.onBeforeNavigate = onBeforeNavigate }
        if let channelLookup { coordinator.channelLookup = channelLookup }
    }
}

extension View {
    func tgActionHost(
        _ coordinator: TGActionCoordinator,
        toastBottom: CGFloat? = nil,
        channelLookup: ((String) -> TGChannel?)? = nil,
        onBeforeNavigate: (() -> Void)? = nil,
        onPostUpgraded: ((TGPost) -> Void)? = nil
    ) -> some View {
        modifier(TGActionHostModifier(
            coordinator: coordinator,
            toastBottom: toastBottom,
            onPostUpgraded: onPostUpgraded,
            onBeforeNavigate: onBeforeNavigate,
            channelLookup: channelLookup
        ))
    }
}

// MARK: - In-App Public Channel Preview / Browser

/// In-app browser for `@username` (opened from post links / mentions / buttons), supporting TDLib-first loading,
/// focused message jump, in-channel search, subscribe toggle, and in-app video/photo/download actions.
struct TGChannelPreviewView: View {
    let username: String
    var focusMsgId: Int? = nil

    @ObservedObject private var store = TGStore.shared
    @ObservedObject private var td = TDLibService.shared
    @StateObject private var coordinator = TGActionCoordinator()
    @Environment(\.openURL) private var openURL

    @State private var info: TGChannel
    @State private var posts: [TGPost] = []
    @State private var cursor: Int?
    @State private var usedTDLib = false
    @State private var loading = false
    @State private var error: String?
    @State private var needsTDLogin = false
    @State private var tdRestricted = false
    @State private var query = ""
    @State private var scrolledToFocus = false

    init(username: String, focusMsgId: Int? = nil) {
        self.username = username
        self.focusMsgId = focusMsgId
        let existing = TGStore.shared.channel(username) ?? TGChannel(username: username)
        _info = State(initialValue: existing)
    }

    private var isSubscribed: Bool { store.channel(username) != nil }
    private var activeQuery: String? {
        let t = query.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    headerCard
                    SearchField(text: $query, placeholder: "搜索 @\(username)", id: "tg.preview.search") {
                        Task { await loadInitial(proxy: proxy) }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 10)

                    if let error { errorBanner(error) }
                    if posts.isEmpty {
                        if loading {
                            DSLoading().padding(.top, 40)
                        } else if error == nil {
                            DSEmptyState("暂无消息", systemImage: "paperplane", message: "下拉刷新或更换搜索词").padding(.top, 20)
                        }
                    }

                    ForEach(posts) { p in
                        let isFocused = focusMsgId == p.msgId
                        TGPostCard(post: p, channel: store.channel(username) ?? info, actions: coordinator.actions)
                            .background(isFocused ? STVTheme.accent.opacity(0.10) : Color.clear)
                            .id("tg.preview.post.\(p.msgId)")
                        Hairline().padding(.leading, 66)
                    }

                    if !posts.isEmpty, cursor != nil {
                        if loading {
                            DSLoading()
                        } else {
                            Color.clear.frame(height: 24).onAppear { Task { await loadOlder() } }
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await loadInitial(proxy: proxy) }
            .dsNavigation(info.displayName) { subscribeButton }
            .tgActionHost(
                coordinator,
                channelLookup: { name in name.lowercased() == username.lowercased() ? (store.channel(name) ?? info) : store.channel(name) },
                onPostUpgraded: { upgraded in
                    if let idx = posts.firstIndex(where: { $0.msgId == upgraded.msgId }) { posts[idx] = upgraded }
                }
            )
            .task(id: username.lowercased()) { await loadInitial(proxy: proxy) }
            .compatOnChange(of: query) {
                if query.isEmpty { Task { await loadInitial(proxy: proxy) } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tg.preview.\(username.lowercased())")
        }
    }

    private var subscribeButton: some View {
        Button(action: toggleSubscribe) {
            if isSubscribed {
                MiniButtonLabel(title: "已订阅", tint: STVTheme.secondary, ground: STVTheme.glass)
            } else {
                MiniButtonLabel(title: "订阅")
            }
        }
        .buttonStyle(PressScale())
        .accessibilityIdentifier("tg.preview.subscribe")
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if !info.avatar.isEmpty {
                    CoverView(url: info.avatar, corner: 24, maxPixelSize: CoverPixels.thumb)
                } else {
                    Circle().fill(STVTheme.elevated)
                        .overlay(Text(String(info.displayName.prefix(1))).font(.headline).foregroundStyle(STVTheme.text))
                }
            }
            .frame(width: 48, height: 48).clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(info.displayName).dsFont(16, .semibold).foregroundStyle(STVTheme.text).lineLimit(1)
                HStack(spacing: 6) {
                    Text("@\(info.username)").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.accent)
                    if !info.subscribers.isEmpty {
                        Text("· " + info.subscribers).dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                    }
                }
                if !info.about.isEmpty {
                    Text(info.about).dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(STVTheme.accentWarm)
            VStack(alignment: .leading, spacing: 8) {
                Text(msg).dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                HStack(spacing: 8) {
                    if needsTDLogin && !td.state.isReady {
                        Button { Router.push(.tdlib) } label: { MiniButtonLabel(title: "去登录 TDLib") }
                    }
                    if tdRestricted, td.sensitive.canChange, !td.sensitive.enabled {
                        Button {
                            Task {
                                try? await td.setSensitive(true)
                                await loadInitial(proxy: nil)
                            }
                        } label: { MiniButtonLabel(title: "显示敏感内容") }
                    }
                    Button {
                        TGDeepLink.openExternally("https://t.me/\(username)", using: openURL)
                    } label: {
                        MiniButtonLabel(title: "在 Telegram 中打开", tint: STVTheme.secondary, ground: STVTheme.glass)
                    }
                }
                .buttonStyle(PressScale())
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(STVTheme.warmSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private func toggleSubscribe() {
        DS.tick()
        if let cur = store.channel(username) {
            store.remove(cur)
            coordinator.toast = "已取消订阅 @\(username)"
        } else if let added = store.add(username) {
            if var cur = store.channel(added) {
                if !info.title.isEmpty { cur.title = info.title }
                if !info.avatar.isEmpty { cur.avatar = info.avatar }
                if !info.subscribers.isEmpty { cur.subscribers = info.subscribers }
                if !info.about.isEmpty { cur.about = info.about }
                store.update(cur)
            }
            if !posts.isEmpty { store.merge(posts, into: added.lowercased()) }
            coordinator.toast = "已订阅 @\(username)"
        }
    }

    private func loadInitial(proxy: ScrollViewProxy?) async {
        guard !loading else { return }
        loading = true; error = nil; needsTDLogin = false; tdRestricted = false
        defer { loading = false }

        let q = activeQuery
        let tdReady = await td.waitUntilSettled()
        var loaded: [TGPost] = []
        var nextCursor: Int?
        var succeeded = false

        if tdReady {
            do {
                let r = try await td.channelPage(username, before: nil, query: q)
                if !r.info.title.isEmpty { info.title = r.info.title }
                if info.subscribers.isEmpty, r.info.memberCount > 0 { info.subscribers = "\(r.info.memberCount) subscribers" }
                loaded = r.posts
                nextCursor = r.before
                usedTDLib = true
                succeeded = true
            } catch let e as TDError {
                if case .restricted = e {
                    error = e.localizedDescription; tdRestricted = true; return
                }
                if case .privateChannel = e {
                    error = e.localizedDescription; return
                }
            } catch {
                // Non-restriction transient error: fall back to web preview below.
            }
        }

        if !succeeded {
            do {
                let p = try await TGClient.shared.page(username, before: nil, query: q)
                if let webInfo = p.info {
                    info.title = webInfo.title; info.avatar = webInfo.avatar
                    info.subscribers = webInfo.subscribers; info.about = webInfo.about
                }
                loaded = p.posts
                nextCursor = p.before
                usedTDLib = false
                succeeded = true
            } catch {
                if let l = try? await TGClient.shared.landing(username), !l.title.isEmpty {
                    info.title = l.title; info.avatar = l.avatar; info.subscribers = l.subscribers; info.about = l.about
                }
                if !tdReady { needsTDLogin = true }
                self.error = error.localizedDescription
            }
        }

        // Ensure `focusMsgId` is loaded when opening a deep post link like `t.me/<user>/<id>`.
        if succeeded, q == nil, let mid = focusMsgId, !loaded.contains(where: { $0.msgId == mid }) {
            if usedTDLib {
                if let around = try? await td.channelPage(username, before: mid + 1), !around.posts.isEmpty {
                    loaded = Self.mergeUnique(loaded, around.posts)
                } else if let single = try? await td.resolvePost(channel: username, msgId: mid) {
                    loaded = Self.mergeUnique(loaded, [single])
                }
            } else if let around = try? await TGClient.shared.page(username, before: mid + 1), !around.posts.isEmpty {
                loaded = Self.mergeUnique(loaded, around.posts)
            }
        }

        posts = loaded
        cursor = nextCursor
        if isSubscribed, q == nil, !loaded.isEmpty { store.merge(loaded, into: username.lowercased()) }

        if let mid = focusMsgId, !scrolledToFocus, posts.contains(where: { $0.msgId == mid }), let proxy {
            scrolledToFocus = true
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(DS.panel) { proxy.scrollTo("tg.preview.post.\(mid)", anchor: .top) }
        }
    }

    private func loadOlder() async {
        guard !loading, let before = cursor else { return }
        loading = true; defer { loading = false }
        let q = activeQuery
        do {
            if usedTDLib {
                let r = try await td.channelPage(username, before: before, query: q)
                posts = Self.mergeUnique(posts, r.posts)
                cursor = r.before
            } else {
                let p = try await TGClient.shared.page(username, before: before, query: q)
                posts = Self.mergeUnique(posts, p.posts)
                cursor = p.before
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func mergeUnique(_ a: [TGPost], _ b: [TGPost]) -> [TGPost] {
        var byId: [Int: TGPost] = [:]
        for p in a { byId[p.msgId] = p }
        for p in b { byId[p.msgId] = p }
        return byId.values.sorted { $0.msgId > $1.msgId }
    }
}

// MARK: - Invite Confirmation Sheet

/// In-app invite sheet for `t.me/+<hash>` / `t.me/joinchat/<hash>` / `tg://join?invite=<hash>`.
struct TGInviteSheet: View {
    let link: String
    @ObservedObject private var td = TDLibService.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var info: TDInviteInfo?
    @State private var checking = false
    @State private var joining = false
    @State private var error: String?

    var body: some View {
        DSSheet("邀请链接", subtitle: link) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !td.state.isReady && !td.state.isStarting {
                        Text("私密频道或群组邀请链接需要先登录 TDLib 才能在应用内查看与加入（当前：\(td.state.label)）。")
                            .dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary).lineSpacing(3)
                    } else if checking {
                        HStack(spacing: 10) {
                            DSSpinner(size: 18)
                            Text("正在检查邀请链接…").dsFont(14, relativeTo: .subheadline).foregroundStyle(STVTheme.secondary)
                        }
                        .padding(.top, 8)
                    } else if let info {
                        HStack(spacing: 12) {
                            Image(systemName: info.isChannel ? "megaphone.fill" : "person.2.fill")
                                .font(.system(size: 20)).foregroundStyle(STVTheme.accent)
                                .frame(width: 44, height: 44)
                                .background(STVTheme.glass, in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(info.title.isEmpty ? "Telegram 群组 / 频道" : info.title)
                                    .dsFont(16, .semibold).foregroundStyle(STVTheme.text)
                                HStack(spacing: 6) {
                                    Text(info.isChannel ? "频道" : "群组").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                                    if info.memberCount > 0 {
                                        Text("· \(info.memberCount) 位成员").dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary)
                                    }
                                    if info.chatId != 0 {
                                        DSStatus(text: "已加入", tone: .ok)
                                    } else if info.createsJoinRequest {
                                        DSStatus(text: "需审核", tone: .warn)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    if let error {
                        Text(error).dsFont(13, relativeTo: .footnote).foregroundStyle(DSTone.danger)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
        } footer: {
            DSSheetFooter {
                Button {
                    TGDeepLink.openExternally(link, using: openURL)
                } label: {
                    PillButtonPlain(title: "在 Telegram 中打开")
                }
                .accessibilityIdentifier("invite.openInTelegram")

                if !td.state.isReady && !td.state.isStarting {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { Router.push(.tdlib) }
                    } label: {
                        PillButtonLabel(title: "去登录 TDLib", expand: true)
                    }
                    .accessibilityIdentifier("invite.login")
                } else if let info {
                    if info.chatId != 0 {
                        Button {
                            let cid = info.chatId
                            let title = info.title.isEmpty ? "频道" : info.title
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { Router.push(.tdChat(cid, title)) }
                        } label: {
                            PillButtonLabel(title: "在应用内打开", expand: true)
                        }
                        .accessibilityIdentifier("invite.openInApp")
                    } else {
                        Button(action: join) {
                            ZStack {
                                PillButtonLabel(title: joining ? "" : "加入并在应用内打开", expand: true)
                                if joining { DSSpinner(size: 18, tint: STVTheme.onAccent) }
                            }
                        }
                        .disabled(joining)
                        .accessibilityIdentifier("invite.join")
                    }
                }
            }
            .buttonStyle(PressScale(scale: 0.98))
        }
        .dsSheetChrome([.medium])
        .task { await check() }
    }

    private func check() async {
        guard await td.waitUntilSettled() else { return }
        checking = true; error = nil
        defer { checking = false }
        do {
            info = try await td.checkInvite(link)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func join() {
        joining = true; error = nil
        Task {
            defer { joining = false }
            do {
                let chat = try await td.joinInvite(link)
                let fallbackTitle = info?.title.isEmpty == false ? (info?.title ?? "频道") : "频道"
                let title = chat.title.isEmpty ? fallbackTitle : chat.title
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { Router.push(.tdChat(chat.id, title)) }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

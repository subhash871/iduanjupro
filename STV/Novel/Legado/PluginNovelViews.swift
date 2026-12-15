import SwiftUI
import AVFoundation

/// idj1 `type: "novel"` discovery + detail (SPEC_ZH §6.6).
///
/// Parallel to the 书源 explorer: the same STVTheme layout primitives, but every row comes from
/// `JSNovelProvider` and books enter the shelf as `plugin:<pluginId>` so the reader, the App-private
/// chapter cache and the cloud-bookshelf merge keep working unchanged.
struct PluginNovelBrowseView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plugins: [InstalledPlugin] = []
    @State private var pluginID = ""
    @State private var categories: [PluginCategory] = []
    @State private var group = ""
    @State private var categoryID = ""
    @State private var items: [PluginNovelItem] = []
    @State private var page = 1
    @State private var nextOffset: String? = nil
    @State private var sessionID: String? = nil
    @State private var hasMore = true
    @State private var busy = false
    @State private var error: String?
    @State private var choosingSource = false
    @State private var keyword = ""
    @State private var searchActive = false
    @State private var generation = UUID()
    @State private var adoptingID: String?
    @ObservedObject private var novelStore = NovelStore.shared
    @ObservedObject private var accounts = PluginAccountManager.shared

    private var cloudRows: [PluginNovelShelfItem] { novelStore.cloudShelfRows(pluginID: pluginID) }
    private var syncNote: String? {
        guard let n = accounts.lastSyncNote[pluginID], !n.isEmpty else { return nil }
        return n
    }

    private var currentPlugin: InstalledPlugin? { plugins.first { $0.id == pluginID } }
    private var groups: [String] {
        var out: [String] = []
        for c in categories where !out.contains(c.group ?? "分类") { out.append(c.group ?? "分类") }
        return out
    }
    private var groupCategories: [PluginCategory] {
        categories.filter { ($0.group ?? "分类") == group }
    }
    private var provider: JSNovelProvider? { pluginID.isEmpty ? nil : JSNovelProvider(pluginID: pluginID) }

    var body: some View {
        NavigationStack {
            Group {
                if plugins.isEmpty {
                    ScrollView {
                        DSEmptyState("没有小说插件", systemImage: "book.closed",
                                     message: "在「插件」页安装一个 type 为 novel 的 .idjplugin 插件后，这里会出现它自己的分类与目录。")
                            .padding(.top, 80)
                    }
                } else {
                    results
                }
            }
            .liquidTopBar { header }
            .dsAmbient(cool: true)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $choosingSource) { sourceSheet }
            .task { reloadPlugins() }
            .task(id: pluginID) {
                await selectPlugin()
                // 登录态下顺带拉一次官方书架，云端有、本机没有的书会出现在「云端书架」条里。
                await PluginAccountManager.shared.syncNovelShelf(pluginID)
            }
        }
    }

    // MARK: header

    private var header: some View {
        VStack(spacing: 0) {
            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    DSBackButton { dismiss() }
                    Text("插件书源").dsFont(20, .heavy, relativeTo: .title3).foregroundStyle(STVTheme.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if !plugins.isEmpty {
                        Button { choosingSource = true } label: {
                            CapsuleLabel(title: currentPlugin?.manifest.name ?? "选择插件", trailingIcon: "chevron.down")
                        }
                        .buttonStyle(GlassPress())
                        .accessibilityIdentifier("novel.plugin.source")
                    }
                    RoundIconButton(systemName: searchActive ? "xmark" : "magnifyingglass", size: 44) {
                        searchActive.toggle()
                        if !searchActive {
                            keyword = ""
                            Task { await load(reset: true) }
                        }
                    }
                    .accessibilityLabel(searchActive ? "关闭搜索" : "搜索")
                    .accessibilityIdentifier("novel.plugin.search")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2).padding(.bottom, 6)
            if searchActive {
                searchField.padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 4)
            } else if !plugins.isEmpty {
                if groups.count > 1 {
                    groupBar.padding(.top, 4)
                    if !groupCategories.isEmpty { categoryBar.padding(.top, 6) }
                } else if !groupCategories.isEmpty {
                    categoryBar.padding(.top, 4)
                }
            }
        }
        .padding(.bottom, 6)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
            TextField("搜书名 / 作者", text: $keyword)
                .font(.system(size: 14))
                .submitLabel(.search)
                .onSubmit { Task { await runSearch() } }
                .accessibilityIdentifier("novel.plugin.searchField")
            if !keyword.isEmpty {
                Button { keyword = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(STVTheme.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.glass))
    }

    private var groupBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groups, id: \.self) { g in
                    Button {
                        guard g != group, !busy else { return }
                        DS.tick()
                        group = g
                        categoryID = categories.first { ($0.group ?? "分类") == g }?.id ?? ""
                        Task { await load(reset: true) }
                    } label: { Text(g) }
                        .buttonStyle(ToneChipStyle(on: g == group, small: true))
                        .accessibilityIdentifier("novel.plugin.group.\(g)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .compatScrollBounceBasedOnSize(axes: .horizontal)
        .mask(FadeMask())
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groupCategories, id: \.id) { cat in
                    Button {
                        guard cat.id != categoryID, !busy else { return }
                        DS.tick()
                        categoryID = cat.id
                        Task { await load(reset: true) }
                    } label: { Text(cat.name) }
                        .buttonStyle(ToneChipStyle(on: cat.id == categoryID, small: true))
                        .disabled(busy)
                        .accessibilityIdentifier("novel.plugin.category.\(cat.name)")
                        .accessibilityAddTraits(cat.id == categoryID ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .compatScrollBounceBasedOnSize(axes: .horizontal)
        .mask(FadeMask())
    }

    private var sourceSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(plugins) { p in
                        Button {
                            DS.tick()
                            choosingSource = false
                            pluginID = p.id
                        } label: {
                            HStack(spacing: 12) {
                                IconWell(systemName: "book.closed", size: 34, corner: 10,
                                         tint: p.id == pluginID ? STVTheme.accent : STVTheme.tertiary,
                                         ground: p.id == pluginID ? STVTheme.accentSoft : STVTheme.glass)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.manifest.name).dsFont(16, .medium).foregroundStyle(STVTheme.text)
                                    Text("v\(p.manifest.version) · \(p.manifest.author.name)")
                                        .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                                }
                                Spacer(minLength: 0)
                                if p.id == pluginID {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(STVTheme.accent)
                                }
                            }
                            .padding(.horizontal, 16).frame(height: 62)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale(scale: 0.99))
                        if p.id != plugins.last?.id { Hairline().padding(.leading, 62) }
                    }
                }
                .padding(.vertical, 8)
            }
            .dsAmbient(cool: true)
            .navigationTitle("选择小说插件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { choosingSource = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: results

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !searchActive, let syncNote {
                    HStack(spacing: 6) {
                        Image(systemName: syncNote.contains("未生效") || syncNote.contains("未同步") ? "exclamationmark.icloud" : "checkmark.icloud")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(syncNote.contains("未生效") || syncNote.contains("未同步") ? STVTheme.accentWarm : STVTheme.accent)
                        Text(syncNote).font(.system(size: 11.5)).foregroundStyle(STVTheme.secondary).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
                    .accessibilityIdentifier("novel.plugin.syncNote")
                }
                if !searchActive && !cloudRows.isEmpty { cloudShelfSection }
                if searchActive && !keyword.isEmpty {
                    Text("“\(keyword)” 的搜索结果").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                        .padding(.horizontal, 16).padding(.top, 8)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink {
                        PluginNovelDetailView(pluginID: pluginID, item: item)
                    } label: {
                        row(item)
                    }
                    .buttonStyle(PressScale(scale: 0.985))
                    .overlay(alignment: .top) { if index > 0 { Hairline().padding(.leading, 78).padding(.trailing, 16) } }
                    .accessibilityIdentifier("novel.plugin.book.\(index)")
                    .onAppear {
                        if index == items.count - 1, hasMore, !busy, error == nil { Task { await load(reset: false) } }
                    }
                }
                if busy {
                    DSLoading()
                } else if let error {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("这个插件暂时不可用", systemImage: "wifi.exclamationmark")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(STVTheme.text)
                        Text(error).font(.system(size: 12)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                        HStack(spacing: 8) {
                            Button { Task { await load(reset: true) } } label: { MiniButtonLabel(title: "重试") }
                            Button { choosingSource = true } label: { MiniButtonLabel(title: "换个插件") }
                        }
                        .buttonStyle(PressScale())
                    }
                    .padding(16)
                } else if items.isEmpty {
                    Text(searchActive ? "没有匹配的书" : "这个分类没有返回书籍，换个分类试试")
                        .font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
                        .frame(maxWidth: .infinity).padding(32)
                } else if !hasMore {
                    Text("已显示全部").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                        .frame(maxWidth: .infinity).padding(20)
                }
            }
            .padding(.bottom, 32)
        }
    }

    /// 官方书架里有、本机还没加入的书：点一下拉目录并入架（进度按 line 写入）。
    private var cloudShelfSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "icloud.and.arrow.down").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(STVTheme.accent)
                Text("云端书架").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(STVTheme.secondary)
                Text("\(cloudRows.count) 本待加入").font(.system(size: 11)).foregroundStyle(STVTheme.tertiary)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(cloudRows, id: \.id) { row in
                        Button { Task { await adopt(row) } } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                WebCover(url: row.cover, title: row.title, author: row.author, corner: 8)
                                    .frame(width: 74, height: 104)
                                Text(row.title).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(STVTheme.text).lineLimit(1).frame(width: 74, alignment: .leading)
                                Text(row.chapterIndex != nil ? "第 \((row.chapterIndex ?? 0) + 1) 章" : "未开始")
                                    .font(.system(size: 10.5)).foregroundStyle(STVTheme.tertiary)
                                    .frame(width: 74, alignment: .leading)
                            }
                            .opacity(adoptingID == row.id ? 0.5 : 1)
                        }
                        .buttonStyle(PressScale(scale: 0.97))
                        .disabled(adoptingID != nil)
                        .accessibilityIdentifier("novel.plugin.cloud.\(row.id)")
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 10).padding(.bottom, 14)
    }

    /// 云端行 → 本机书架：先补目录，再把云端章节位置写成阅读进度。
    private func adopt(_ row: PluginNovelShelfItem) async {
        guard let provider, adoptingID == nil else { return }
        adoptingID = row.id
        error = nil
        defer { adoptingID = nil }
        do {
            let chapters = try await provider.allChapters(bookID: row.id)
            guard !chapters.isEmpty else { throw PluginError.runtime(code: "E_PARSE", message: "云端书籍没有返回目录") }
            let item = PluginNovelItem(id: row.id, title: row.title, author: row.author, cover: row.cover)
            let book = novelStore.addPluginBook(
                pluginID: pluginID, item: item, chapters: chapters,
                group: row.groupName, pinned: row.pinned, sortOrder: row.sortOrder
            )
            let targetIdx: Int? = {
                if let idx = row.chapterIndex, chapters.indices.contains(idx) { return idx }
                if let cid = row.chapterID { return chapters.firstIndex { $0.id == cid } }
                return nil
            }()
            if let idx = targetIdx, idx > 0 {
                novelStore.record(book, chapter: idx, offset: 0)
            }
            PluginAccountManager.shared.syncNovelShelfItemAsync(pluginID: pluginID, bookID: row.id, inShelf: true, groupID: row.groupID)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func row(_ item: PluginNovelItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            WebCover(url: item.cover, title: item.title, author: item.author, corner: 8)
                .frame(width: 62, height: 88)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).dsFont(15.5, .semibold).foregroundStyle(STVTheme.text).lineLimit(2)
                if !item.author.isEmpty {
                    Text(item.author).font(.system(size: 12.5)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                }
                let sub = [item.latestChapter, item.score.isEmpty ? "" : "评分 \(item.score)"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 12)).foregroundStyle(STVTheme.tertiary).lineLimit(1)
                }
                if !item.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(item.tags.prefix(3), id: \.self) { DSTag(text: $0) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: loading

    private func reloadPlugins() {
        plugins = PluginStore.novelPlugins()
        if plugins.isEmpty { return }
        if !plugins.contains(where: { $0.id == pluginID }) { pluginID = plugins[0].id }
    }

    private func selectPlugin() async {
        guard let provider else { return }
        searchActive = false
        keyword = ""
        categories = []
        group = ""
        categoryID = ""
        await load(reset: true, loadCategories: true, provider: provider)
    }

    private func runSearch() async {
        guard let provider else { return }
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        let token = UUID()
        generation = token
        busy = true
        error = nil
        nextOffset = nil
        sessionID = nil
        do {
            let r = try await provider.search(kw, page: 1)
            guard generation == token else { return }
            items = r.items
            hasMore = r.hasMore
            page = 2
        } catch {
            if generation == token {
                self.error = error.localizedDescription
                items = []
                hasMore = false
            }
        }
        if generation == token { busy = false }
    }

    private func load(reset: Bool, loadCategories: Bool = false, provider passed: JSNovelProvider? = nil) async {
        guard let provider = passed ?? provider else { return }
        if !reset, keyword.isEmpty, categoryID.isEmpty, categories.isEmpty { return }
        let token = UUID()
        generation = token
        busy = true
        error = nil
        if reset {
            page = 1
            nextOffset = nil
            sessionID = nil
            items = []
            hasMore = true
        }
        do {
            if loadCategories {
                let home = try await provider.home()
                guard generation == token else { return }
                categories = home.categories
                let first = home.categories.first
                group = first?.group ?? "分类"
                categoryID = first?.id ?? ""
                if !home.items.isEmpty {
                    items = home.items
                    hasMore = false
                    busy = false
                    return
                }
                if categoryID.isEmpty {
                    items = []
                    hasMore = false
                    busy = false
                    return
                }
            }
            if searchActive, !keyword.isEmpty {
                let r = try await provider.search(keyword, page: page)
                guard generation == token else { return }
                items += reset ? r.items : r.items.filter { new in !items.contains { $0.id == new.id } }
                hasMore = r.hasMore
                page += 1
            } else {
                guard !categoryID.isEmpty else { busy = false; return }
                let r = try await provider.category(id: categoryID, page: page, offset: nextOffset, sessionID: sessionID)
                guard generation == token else { return }
                let added = r.items.filter { new in !items.contains { $0.id == new.id } }
                items += added
                nextOffset = r.nextOffset
                if let sid = r.sessionID { sessionID = sid }
                hasMore = r.hasMore && !added.isEmpty
                page += 1
            }
        } catch {
            if generation == token { self.error = error.localizedDescription }
        }
        if generation == token { busy = false }
    }
}

// MARK: - Detail（详情 + 目录 + 只读书评 + 加入书架）

struct PluginNovelDetailView: View {
    let pluginID: String
    let item: PluginNovelItem

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = NovelStore.shared
    @State private var detail: PluginNovelItem
    @State private var intro = ""
    @State private var supportsAudio = false
    @State private var chapters: [PluginNovelChapter] = []
    @State private var loading = true
    @State private var error: String?
    @State private var reading: NovelBook?
    @State private var showToc = false
    @State private var showReviews = false
    @State private var listeningBook: NovelBook?

    init(pluginID: String, item: PluginNovelItem) {
        self.pluginID = pluginID
        self.item = item
        _detail = State(initialValue: item)
    }

    private var provider: JSNovelProvider { JSNovelProvider(pluginID: pluginID) }
    private var supportsListen: Bool { supportsAudio && provider.supports("audioPlay") && !chapters.isEmpty }
    private var onShelf: NovelBook? { store.webBook(source: PluginNovelSource.key(pluginID), url: item.id) }
    private var pluginName: String { PluginStore.snapshot(pluginID)?.manifest.name ?? "插件" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                head
                if loading {
                    DSLoading()
                } else if let error {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("目录加载失败", systemImage: "exclamationmark.triangle").dsFont(14, .semibold)
                        Text(error).font(.system(size: 12)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                        Button { Task { await load() } } label: { MiniButtonLabel(title: "重试") }
                            .buttonStyle(PressScale())
                    }
                    .padding(.horizontal, 16)
                } else {
                    if !intro.isEmpty { introBlock }
                    actions
                    tocBlock
                    if provider.supports("reviews") { reviewsEntry }
                }
            }
            .padding(.bottom, 88)
        }
        .dsAmbient(cool: true)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) { DSBackButton { dismiss() }.padding(.leading, 12).padding(.top, 6) }
        .overlay(alignment: .bottom) { if !loading && error == nil { bottomBar } }
        .fullScreenCover(item: $reading) { b in NovelReaderView(book: store.book(b.id) ?? b) }
        .sheet(isPresented: $showToc) { tocSheet }
        .sheet(isPresented: $showReviews) { ReviewsSheet(pluginID: pluginID, bookID: item.id, bookTitle: detail.title) }
        .fullScreenCover(item: $listeningBook) { shelf in
            let saved = store.progress[shelf.id]
            let startIdx = saved?.chapter ?? 0
            let startPos = saved?.audioPositionSec ?? 0
            PluginNovelAudioView(
                pluginID: pluginID,
                book: detail,
                chapters: chapters,
                startIndex: startIdx,
                shelfBook: store.book(shelf.id) ?? shelf,
                startPositionSec: startPos
            )
        }
        .task { await load() }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 14) {
            WebCover(url: detail.cover, title: detail.title, author: detail.author, corner: 10)
                .frame(width: 104, height: 148)
            VStack(alignment: .leading, spacing: 7) {
                Text(detail.title).dsFont(20, .heavy, relativeTo: .title3).foregroundStyle(STVTheme.text).lineLimit(2)
                if !detail.author.isEmpty {
                    Text(detail.author).font(.system(size: 13)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                }
                let meta = [detail.status, detail.wordCount.isEmpty ? "" : "\(detail.wordCount) 字",
                            detail.chapterCount.map { "\($0) 章" } ?? "", detail.score.isEmpty ? "" : "评分 \(detail.score)"]
                    .filter { !$0.isEmpty }
                if !meta.isEmpty {
                    Text(meta.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                }
                if !detail.tags.isEmpty {
                    HStack(spacing: 6) { ForEach(detail.tags.prefix(3), id: \.self) { DSTag(text: $0) } }
                }
                HStack(spacing: 6) {
                    DSTag(text: pluginName)
                    if supportsAudio { DSTag(text: "听书") }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 56)
    }

    private var introBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简介").dsFont(15, .semibold)
            Text(intro).font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
                .lineLimit(showToc ? nil : 6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                DS.tick()
                Task { await addAndRead() }
            } label: {
                Text(onShelf == nil ? "加入书架" : "继续阅读")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Capsule().fill(STVTheme.accent))
            }
            .buttonStyle(PressScale(scale: 0.98))
            .disabled(loading || chapters.isEmpty)
            .accessibilityIdentifier("novel.plugin.add")

            if supportsListen {
                Button {
                    DS.tick()
                    addAndListen()
                } label: { MiniButtonLabel(title: "听书") }
                    .buttonStyle(PressScale())
                    .disabled(loading || chapters.isEmpty)
                    .accessibilityIdentifier("novel.plugin.listen")
            }
            if provider.supports("reviews") {
                Button { showReviews = true } label: { MiniButtonLabel(title: "书评") }
                    .buttonStyle(PressScale())
            }
            Button { showToc = true } label: { MiniButtonLabel(title: "目录 \(chapters.count)") }
                .buttonStyle(PressScale())
                .accessibilityIdentifier("novel.plugin.toc")
        }
        .padding(.horizontal, 16)
    }

    private var tocBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("目录").dsFont(16, .bold)
                Text("\(chapters.count) 章").font(.system(size: 12)).foregroundStyle(STVTheme.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 6)
            ForEach(Array(chapters.prefix(30).enumerated()), id: \.element.id) { index, c in
                Button { Task { await read(chapter: index) } } label: {
                    HStack(spacing: 8) {
                        Text(c.title).font(.system(size: 14)).foregroundStyle(STVTheme.text).lineLimit(1)
                        if c.isVip { DSTag(text: "VIP") }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(scale: 0.99))
                .overlay(alignment: .top) { if index > 0 { Hairline().padding(.leading, 16) } }
            }
            if chapters.count > 30 {
                Button { showToc = true } label: { Text("查看全部 \(chapters.count) 章").font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.accent) }
                    .buttonStyle(PressScale())
                    .padding(.horizontal, 16).padding(.top, 8)
            }
        }
    }

    private var reviewsEntry: some View {
        Button { showReviews = true } label: {
            HStack {
                Label("书评（只读）", systemImage: "text.bubble")
                    .font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
            }
            .padding(.horizontal, 16).frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.99))
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Text(onShelf == nil ? "尚未加入书架" : "已在书架 · \(chapters.count) 章")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
            Spacer()
            Button { Task { await addAndRead() } } label: { MiniButtonLabel(title: onShelf == nil ? "加入并阅读" : "继续阅读") }
                .buttonStyle(PressScale())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var tocSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { index, c in
                        Button {
                            showToc = false
                            Task { await read(chapter: index) }
                        } label: {
                            HStack(spacing: 8) {
                                Text(c.title).font(.system(size: 14)).foregroundStyle(STVTheme.text).lineLimit(1)
                                if c.isVip { DSTag(text: "VIP") }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(height: 46)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale(scale: 0.99))
                        if index < chapters.count - 1 { Hairline().padding(.leading, 16) }
                    }
                }
            }
            .dsAmbient(cool: true)
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { showToc = false } } }
        }
    }

    // MARK: actions

    private func load() async {
        loading = true
        error = nil
        do {
            let d = try await provider.detail(id: item.id)
            var merged = item
            merged.title = d.item.title.isEmpty ? item.title : d.item.title
            if !d.item.author.isEmpty { merged.author = d.item.author }
            if !d.item.cover.isEmpty { merged.cover = d.item.cover }
            if !d.item.status.isEmpty { merged.status = d.item.status }
            if !d.item.wordCount.isEmpty { merged.wordCount = d.item.wordCount }
            if let c = d.item.chapterCount { merged.chapterCount = c }
            merged.tags = d.item.tags
            detail = merged
            intro = d.desc
            supportsAudio = d.supportsAudio
            if d.inlineChapters.isEmpty {
                chapters = try await provider.allChapters(bookID: item.id)
            } else {
                chapters = d.inlineChapters
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func addAndRead() async {
        guard !chapters.isEmpty else { return }
        let book = store.addPluginBook(pluginID: pluginID, item: detail, chapters: chapters)
        // Local intent wins: mirror the add to the site bookshelf when the plugin supports it.
        PluginAccountManager.shared.syncNovelShelfItemAsync(pluginID: pluginID, bookID: detail.id, inShelf: true)
        reading = store.book(book.id) ?? book
    }

    private func addAndListen() {
        guard !chapters.isEmpty else { return }
        let book = store.addPluginBook(pluginID: pluginID, item: detail, chapters: chapters)
        PluginAccountManager.shared.syncNovelShelfItemAsync(pluginID: pluginID, bookID: detail.id, inShelf: true)
        listeningBook = store.book(book.id) ?? book
    }

    private func read(chapter index: Int) async {
        guard chapters.indices.contains(index) else { return }
        let book = store.addPluginBook(pluginID: pluginID, item: detail, chapters: chapters)
        store.record(book, chapter: index, offset: 0)
        PluginAccountManager.shared.syncNovelShelfItemAsync(pluginID: pluginID, bookID: detail.id, inShelf: true)
        reading = store.book(book.id) ?? book
    }
}

// MARK: - 只读书评 / 段评

struct ReviewsSheet: View {
    let pluginID: String
    let bookID: String
    let bookTitle: String
    var chapterID: String? = nil
    var paraIndex: Int? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var items: [PluginNovelReview] = []
    @State private var cursor: String?
    @State private var hasMore = false
    @State private var loading = false
    @State private var error: String?

    private var provider: JSNovelProvider { JSNovelProvider(pluginID: pluginID) }
    private var title: String { chapterID == nil ? "书评" : "段评" }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if loading && items.isEmpty { DSLoading() }
                    else if let error {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("读取失败").dsFont(14, .semibold)
                            Text(error).font(.system(size: 12)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
                            Button { Task { await load(reset: true) } } label: { MiniButtonLabel(title: "重试") }
                                .buttonStyle(PressScale())
                        }.padding(16)
                    } else if items.isEmpty {
                        Text("还没有\(title)").font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
                            .frame(maxWidth: .infinity).padding(32)
                    } else {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, r in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(r.author.isEmpty ? "匿名" : r.author)
                                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(STVTheme.text)
                                    if let rating = r.rating { Text(String(format: "%.1f", rating)).font(.system(size: 12)).foregroundStyle(STVTheme.tertiary) }
                                    Spacer(minLength: 0)
                                    if r.createdAtMs > 0 {
                                        Text(Self.dateText(r.createdAtMs)).font(.system(size: 11)).foregroundStyle(STVTheme.tertiary)
                                    }
                                }
                                Text(r.content).font(.system(size: 13.5)).foregroundStyle(STVTheme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if r.likes > 0 {
                                    Label("\(r.likes)", systemImage: "hand.thumbsup").font(.system(size: 11)).foregroundStyle(STVTheme.tertiary)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .onAppear { if index == items.count - 1, hasMore, !loading { Task { await load(reset: false) } } }
                            if index < items.count - 1 { Hairline().padding(.leading, 16) }
                        }
                    }
                }
            }
            .dsAmbient(cool: true)
            .navigationTitle("\(bookTitle) · \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
            .task { await load(reset: true) }
        }
    }

    private static func dateText(_ ms: Int64) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    private func load(reset: Bool) async {
        guard !loading else { return }
        loading = true
        error = nil
        do {
            let page: PluginNovelReviewPage
            if let chapterID {
                page = try await provider.paragraphComments(bookID: bookID, chapterID: chapterID, paraIndex: paraIndex ?? 0, cursor: reset ? nil : cursor)
            } else {
                page = try await provider.reviews(bookID: bookID, page: reset ? 1 : max(2, items.count / 20 + 1), cursor: reset ? nil : cursor)
            }
            items = reset ? page.items : items + page.items.filter { n in !items.contains { $0.id == n.id } }
            cursor = page.nextCursor
            hasMore = page.hasMore
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - 插图（`idjimg://` 引用走插件媒体白名单）

/// 插件章节里的插图：与书源插图分开取，因为 `PluginMedia.load` 需要校验该插件的 `permissions.media`。
struct PluginNovelImageView: View {
    let ref: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if failed {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                    Text("插图加载失败").font(.system(size: 12))
                    Spacer()
                    Button("重试") { failed = false; Task { await load() } }
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(STVTheme.secondary)
                .padding(14)
                .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(STVTheme.glass).frame(height: 180)
                    DSSpinner(size: 18, tint: STVTheme.accent)
                }
            }
        }
        .task(id: ref) { await load() }
    }

    private func load() async {
        guard image == nil else { return }
        do {
            let data = try await PluginMedia.load(ref)
            guard let img = UIImage(data: data) else { throw PluginError.runtime(code: "E_PARSE", message: "插图无法解码") }
            image = img
        } catch {
            failed = true
        }
    }
}

// MARK: - 听书（插件 `audioPlay`，有声书 / AI 音色）

/// 插件小说的听书播放器：按章向插件要音频地址（`audioPlay`），AVPlayer 串起"上一章/下一章"。
/// 与书源听书不同的只有取址路径；播放、进度条、后台播放仍由系统播放器负责。
struct PluginNovelAudioView: View {
    let pluginID: String
    let book: PluginNovelItem
    let chapters: [PluginNovelChapter]
    let startIndex: Int
    let shelfBook: NovelBook?
    let startPositionSec: Double

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var engine = NovelAudioEngine.shared
    @State private var dragProgress: Double?

    init(
        pluginID: String,
        book: PluginNovelItem,
        chapters: [PluginNovelChapter],
        startIndex: Int,
        shelfBook: NovelBook? = nil,
        startPositionSec: Double = 0
    ) {
        self.pluginID = pluginID
        self.book = book
        self.chapters = chapters
        self.startIndex = startIndex
        self.shelfBook = shelfBook
        self.startPositionSec = startPositionSec
    }

    private var activeIndex: Int {
        if case let .plugin(pid, b, _, _) = engine.session, pid == pluginID, b.id == book.id {
            return engine.chapterIndex
        }
        return max(0, min(startIndex, max(0, chapters.count - 1)))
    }

    private var chapter: PluginNovelChapter? { chapters.indices.contains(activeIndex) ? chapters[activeIndex] : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer(minLength: 12)
                WebCover(url: book.cover, title: book.title, author: book.author, corner: 14)
                    .frame(width: 168, height: 236)
                Text(book.title).dsFont(19, .bold, relativeTo: .title3).foregroundStyle(STVTheme.text).lineLimit(1)
                Text(chapter?.title ?? "—").font(.system(size: 13)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                if engine.isLoading {
                    ProgressView().tint(STVTheme.accent)
                } else if let error = engine.error {
                    VStack(spacing: 8) {
                        Text(error).font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm)
                            .multilineTextAlignment(.center).padding(.horizontal, 24)
                        Button("重试") { engine.retry() }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(STVTheme.accent)
                    }
                } else {
                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { min(max(0, dragProgress ?? engine.elapsed), max(1, engine.duration)) },
                                set: { dragProgress = $0 }
                            ),
                            in: 0...max(1, engine.duration),
                            onEditingChanged: { editing in
                                engine.isScrubbing = editing
                                if !editing, let target = dragProgress {
                                    engine.seek(to: target)
                                    dragProgress = nil
                                }
                            }
                        )
                        .tint(STVTheme.accent)
                        .disabled(engine.duration <= 0)
                        HStack {
                            Text(Self.formatTime(dragProgress ?? engine.elapsed)).font(.system(size: 11).monospacedDigit()).foregroundStyle(STVTheme.tertiary)
                            Spacer()
                            Text(Self.formatTime(engine.duration)).font(.system(size: 11).monospacedDigit()).foregroundStyle(STVTheme.tertiary)
                        }
                    }
                    .padding(.horizontal, 32)
                }
                HStack(spacing: 30) {
                    Button { engine.previousChapter() } label: { Image(systemName: "backward.end.fill").font(.system(size: 20)) }
                        .disabled(!engine.hasPrevious)
                    Button { engine.togglePlayPause() } label: {
                        Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 54))
                    }
                    .disabled(engine.isLoading)
                    Button { engine.nextChapter() } label: { Image(systemName: "forward.end.fill").font(.system(size: 20)) }
                        .disabled(!engine.hasNext)
                }
                .foregroundStyle(STVTheme.text)
                .padding(.top, 4)
                if engine.tones.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(engine.tones, id: \.id) { tone in
                                Button { engine.selectTone(tone.id) } label: { Text(tone.name) }
                                    .buttonStyle(ToneChipStyle(on: engine.toneID == tone.id, small: true))
                            }
                        }.padding(.horizontal, 16)
                    }
                }
                Text("音频由插件提供，仅当前账号有权访问的章节可播放")
                    .font(.system(size: 11)).foregroundStyle(STVTheme.tertiary)
                Spacer(minLength: 12)
            }
            .frame(maxWidth: .infinity)
            .dsAmbient(cool: true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("收起") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("停止") {
                        engine.stop()
                        dismiss()
                    }
                    .foregroundStyle(STVTheme.secondary)
                }
            }
            .navigationTitle("听书")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                engine.isFullViewVisible = true
                engine.miniBarDismissed = false
                engine.openPlugin(
                    pluginID: pluginID,
                    book: book,
                    chapters: chapters,
                    startIndex: startIndex,
                    shelfBook: shelfBook,
                    startPositionSec: startPositionSec
                )
            }
            .onDisappear {
                engine.isFullViewVisible = false
                engine.persistCurrentProgress(forceSync: true)
            }
        }
    }

    private static func formatTime(_ sec: Double) -> String {
        guard sec.isFinite && sec > 0 else { return "00:00" }
        let s = Int(sec.rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

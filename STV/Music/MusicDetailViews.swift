import SwiftUI

// MARK: - Coda Detail Views: Artist, Album, TrackList (Playlist/Chart), Daily Recommendations

struct MusicArtistDetailView: View {
    let ref: MusicArtistRef
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var player = MusicPlayerEngine.shared
    @ObservedObject private var store = MusicStore.shared

    @State private var detail: MusicArtistDetail?
    @State private var loading = true
    @State private var bioExpanded = false

    private var pad: CGFloat { layout.useRail ? 28 : 20 }
    private var isWide: Bool { layout.width >= 600 }

    var body: some View {
        let cover = detail?.coverURL.isEmpty == false ? detail!.coverURL : (ref.coverURL ?? "")
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Coda Artist Header: Circular portrait + right meta on iPad / centered hero on iPhone
                Group {
                    if isWide {
                        HStack(alignment: .bottom, spacing: 24) {
                            YMCoverImage(url: cover, isCircle: true)
                                .frame(width: 196, height: 196)
                                .overlay(Circle().strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.8))
                                .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 18, y: 8)

                            VStack(alignment: .leading, spacing: 10) {
                                Text(detail?.name ?? ref.name)
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                HStack(spacing: 8) {
                                    Text(ref.source.label)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(CodaTheme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(CodaTheme.accent.opacity(0.12)))
                                    if let d = detail {
                                        Text("\(d.hotSongs.count) 首热门 · \(d.albums.count) 张专辑")
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(CodaTheme.secondary(scheme))
                                    }
                                }
                                artistActions
                                    .padding(.top, 6)
                            }
                            Spacer(minLength: 0)
                        }
                    } else {
                        VStack(spacing: 16) {
                            YMCoverImage(url: cover, isCircle: true)
                                .frame(width: 188, height: 188)
                                .overlay(Circle().strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.8))
                                .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 18, y: 8)
                            VStack(spacing: 6) {
                                Text(detail?.name ?? ref.name)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                    .multilineTextAlignment(.center)
                                if let d = detail {
                                    Text("\(ref.source.label) · \(d.hotSongs.count) 首热门 · \(d.albums.count) 张专辑")
                                        .font(.system(size: 13))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                            }
                            artistActions
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, pad)
                .padding(.top, 12)

                // Collapsible Artist Bio
                if let bio = detail?.bio, !bio.isEmpty {
                    Button {
                        withAnimation(.snappy) { bioExpanded.toggle() }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(bio)
                                .font(.system(size: 13.5))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .lineLimit(bioExpanded ? nil : 3)
                                .multilineTextAlignment(.leading)
                                .lineSpacing(3)
                            Text(bioExpanded ? "收起简介" : "展开全部简介")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(CodaTheme.subtleFill(scheme)))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, pad)
                }

                if loading {
                    HStack { Spacer(); ProgressView().tint(CodaTheme.accent); Spacer() }
                        .padding(.vertical, 40)
                } else if let d = detail {
                    // Coda Signature 2-Column Compact Hot Songs Grid on Wide/iPad, 1-Col on Phone
                    if !d.hotSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            CodaSectionHeader("热门单曲")
                                .padding(.horizontal, pad)

                            if layout.width >= 700 {
                                LazyVGrid(
                                    columns: [
                                        GridItem(.flexible(), spacing: 32),
                                        GridItem(.flexible(), spacing: 32),
                                    ],
                                    spacing: 0
                                ) {
                                    ForEach(Array(d.hotSongs.prefix(24).enumerated()), id: \.element.id) { idx, t in
                                        MusicTrackRow(rank: idx + 1, track: t, list: d.hotSongs, dense: true)
                                    }
                                }
                                .padding(.horizontal, pad)
                            } else {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(d.hotSongs.prefix(20).enumerated()), id: \.element.id) { idx, t in
                                        MusicTrackRow(rank: idx + 1, track: t, list: d.hotSongs)
                                    }
                                }
                                .padding(.horizontal, pad)
                            }
                        }
                    }

                    // Albums Horizontal Shelf / Adaptive Grid
                    if !d.albums.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            CodaSectionHeader("专辑")
                                .padding(.horizontal, pad)
                            let cardSide: CGFloat = isWide ? 168 : 148
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 16) {
                                    ForEach(d.albums) { al in
                                        NavigationLink(value: Route.musicAlbum(MusicAlbumRef(
                                            name: al.name,
                                            albumId: al.id,
                                            artist: al.artist,
                                            artistId: al.artistId,
                                            source: al.source,
                                            coverURL: al.coverURL
                                        ))) {
                                            VStack(alignment: .leading, spacing: 7) {
                                                YMCoverImage(url: al.coverURL, corner: 16)
                                                    .frame(width: cardSide, height: cardSide)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                                                    )
                                                Text(al.name)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(CodaTheme.fg(scheme))
                                                    .lineLimit(2)
                                                Text([al.yearText, al.trackCount > 0 ? "\(al.trackCount) 首" : nil].compactMap { $0 }.joined(separator: " · "))
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                                    .lineLimit(1)
                                            }
                                            .frame(width: cardSide, alignment: .leading)
                                        }
                                        .buttonStyle(PressScale(scale: 0.97))
                                    }
                                }
                                .padding(.horizontal, pad)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, player.shouldShowGlobalMiniBar ? 112 : 40)
        }
        .scrollIndicators(.hidden)
        .background(CodaTheme.canvas(scheme).ignoresSafeArea())
        .dsNavigation(ref.name)
        .task(id: ref.id) {
            loading = true
            detail = await MusicProviderHub.shared.fetchArtistDetail(ref: ref)
            loading = false
        }
    }

    private var artistActions: some View {
        HStack(spacing: 12) {
            Button {
                if let list = detail?.hotSongs, let first = list.first {
                    player.play(track: first, in: list, openFull: false)
                }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                    .frame(maxWidth: isWide ? 156 : .infinity, minHeight: 50)
                    .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
            }
            .buttonStyle(PressScale(scale: 0.96))
            .disabled(detail?.hotSongs.isEmpty ?? true)

            Button {
                if let list = detail?.hotSongs, !list.isEmpty {
                    let shuf = list.shuffled()
                    player.playMode = .shuffle
                    player.play(track: shuf[0], in: shuf, openFull: false)
                }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .frame(maxWidth: isWide ? 156 : .infinity, minHeight: 50)
                    .background(Capsule().fill(CodaTheme.fill(scheme)))
            }
            .buttonStyle(PressScale(scale: 0.96))
            .disabled(detail?.hotSongs.isEmpty ?? true)
        }
    }
}

// MARK: - Album Detail View (Coda Inline Search + High-Contrast CTA + Responsive Split Header)

struct MusicAlbumDetailView: View {
    let ref: MusicAlbumRef
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var player = MusicPlayerEngine.shared
    @ObservedObject private var store = MusicStore.shared

    @State private var detail: MusicAlbumDetail?
    @State private var loading = true
    @State private var filterText = ""
    @State private var toast: String?

    private var pad: CGFloat { layout.useRail ? 28 : 20 }
    private var isWide: Bool { layout.width >= 600 }

    private var filteredTracks: [MusicTrack] {
        let list = detail?.tracks ?? []
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let cover = detail?.coverURL.isEmpty == false ? detail!.coverURL : (ref.coverURL ?? "")
        let meta = [detail?.releaseDate, detail?.company, detail.map { "\($0.tracks.count) 首歌曲" }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Coda Inline Search Bar at Top of Album
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                    TextField("在专辑中搜索", text: $filterText)
                        .font(.system(size: 14))
                        .foregroundStyle(CodaTheme.fg(scheme))
                    if !filterText.isEmpty {
                        Button { filterText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(CodaTheme.tertiary(scheme))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(Capsule().fill(CodaTheme.fill(scheme)))
                .padding(.horizontal, pad)
                .padding(.top, 8)

                // Hero Header
                Group {
                    if isWide {
                        HStack(alignment: .bottom, spacing: 24) {
                            YMCoverImage(url: cover, corner: 18)
                                .frame(width: 210, height: 210)
                                .shadow(color: .black.opacity(scheme == .dark ? 0.38 : 0.18), radius: 20, y: 10)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(detail?.name ?? ref.name)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                artistLink
                                if !meta.isEmpty {
                                    Text(meta)
                                        .font(.system(size: 13))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                                albumActions
                                    .padding(.top, 8)
                            }
                            Spacer(minLength: 0)
                        }
                    } else {
                        VStack(spacing: 16) {
                            YMCoverImage(url: cover, corner: 16)
                                .frame(width: 224, height: 224)
                                .shadow(color: .black.opacity(scheme == .dark ? 0.38 : 0.18), radius: 22, y: 10)
                            VStack(spacing: 6) {
                                Text(detail?.name ?? ref.name)
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                    .multilineTextAlignment(.center)
                                artistLink
                                if !meta.isEmpty {
                                    Text(meta)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                            }
                            albumActions
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, pad)

                if loading {
                    HStack { Spacer(); ProgressView().tint(CodaTheme.accent); Spacer() }
                        .padding(.vertical, 40)
                } else if !filteredTracks.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: filteredTracks)
                        }
                    }
                    .padding(.horizontal, pad)

                    if let desc = detail?.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("专辑介绍")
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                            Text(desc)
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .lineSpacing(4)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(CodaTheme.subtleFill(scheme)))
                        .padding(.horizontal, pad)
                    }
                } else {
                    Text(filterText.isEmpty ? "暂未获取到该专辑的曲目列表" : "未找到匹配「\(filterText)」的歌曲")
                        .font(.system(size: 14))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36)
                }
            }
            .padding(.bottom, player.shouldShowGlobalMiniBar ? 112 : 40)
        }
        .scrollIndicators(.hidden)
        .background(CodaTheme.canvas(scheme).ignoresSafeArea())
        .dsNavigation(ref.name)
        .dsToast($toast, icon: "checkmark.circle.fill", bottom: player.shouldShowGlobalMiniBar ? 78 : 18)
        .task(id: ref.id) {
            loading = true
            detail = await MusicProviderHub.shared.fetchAlbumDetail(ref: ref)
            loading = false
        }
    }

    private var artistLink: some View {
        NavigationLink(value: Route.musicArtist(MusicArtistRef(
            name: detail?.artist ?? ref.artist,
            artistId: detail?.artistId ?? ref.artistId,
            source: ref.source,
            coverURL: detail?.coverURL ?? ref.coverURL
        ))) {
            HStack(spacing: 4) {
                Text(detail?.artist ?? ref.artist)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CodaTheme.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(CodaTheme.accent)
            }
        }
        .buttonStyle(.plain)
    }

    private var albumActions: some View {
        HStack(spacing: 12) {
            Button {
                if let list = detail?.tracks, let first = list.first {
                    player.play(track: first, in: list, openFull: false)
                }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                    .frame(maxWidth: isWide ? 160 : .infinity, minHeight: 50)
                    .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
            }
            .buttonStyle(PressScale(scale: 0.96))
            .disabled(detail?.tracks.isEmpty ?? true)

            Button {
                if let list = detail?.tracks, !list.isEmpty {
                    let shuf = list.shuffled()
                    player.playMode = .shuffle
                    player.play(track: shuf[0], in: shuf, openFull: false)
                }
            } label: {
                Label("随机", systemImage: "shuffle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .frame(maxWidth: isWide ? 120 : .infinity, minHeight: 50)
                    .background(Capsule().fill(CodaTheme.fill(scheme)))
            }
            .buttonStyle(PressScale(scale: 0.96))
            .disabled(detail?.tracks.isEmpty ?? true)

            Button {
                if let d = detail, !d.tracks.isEmpty {
                    let res = store.cloneChartAsPlaylist(name: d.name, tracks: d.tracks)
                    toast = "已收藏专辑为歌单（\(res.added) 首）"
                }
            } label: {
                Image(systemName: "plus.rectangle.on.folder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(CodaTheme.fill(scheme)))
            }
            .buttonStyle(PressScale(scale: 0.94))
            .disabled(detail?.tracks.isEmpty ?? true)
            .accessibilityLabel("收进歌单")
        }
    }
}

// MARK: - Pushable Track List View (Playlist / Chart Detail with Inline Search & 2-Col iPad Layout)

struct MusicTrackListView: View {
    let title: String
    let subtitle: String
    let sourceLabel: String
    let tracks: [MusicTrack]
    let canClone: Bool
    var remoteSource: MusicSourceKind? = nil
    var remotePlaylistId: String? = nil
    var remotePluginId: String? = nil
    var playlistId: String? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var player = MusicPlayerEngine.shared
    @ObservedObject private var store = MusicStore.shared
    @State private var loadedTracks: [MusicTrack] = []
    @State private var loadingRemote = false
    @State private var filterText = ""
    @State private var toast: String?

    private var pad: CGFloat { layout.useRail ? 28 : 20 }
    private var displayTracks: [MusicTrack] { loadedTracks.isEmpty ? tracks : loadedTracks }
    private var filteredTracks: [MusicTrack] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return displayTracks }
        return displayTracks.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.artist.localizedCaseInsensitiveContains(q)
                || $0.album.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Coda Inline Search Bar
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                    TextField("在列表中搜索歌曲或歌手", text: $filterText)
                        .font(.system(size: 14))
                        .foregroundStyle(CodaTheme.fg(scheme))
                    if !filterText.isEmpty {
                        Button { filterText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(CodaTheme.tertiary(scheme))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(Capsule().fill(CodaTheme.fill(scheme)))
                .padding(.horizontal, pad)
                .padding(.top, 8)

                // Header + Primary Actions
                HStack(alignment: .center, spacing: 14) {
                    if let cover = displayTracks.first?.coverURL, !cover.isEmpty {
                        YMCoverImage(url: cover, corner: 16)
                            .frame(width: layout.useRail ? 116 : 84, height: layout.useRail ? 116 : 84)
                            .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.12), radius: 12, y: 6)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title)
                            .font(.system(size: layout.useRail ? 24 : 20, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .lineLimit(2)
                        Text("\(sourceLabel) · \(subtitle)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, pad)

                HStack(spacing: 12) {
                    Button {
                        if let first = filteredTracks.first {
                            player.play(track: first, in: filteredTracks, openFull: false)
                        }
                    } label: {
                        Label("播放（\(filteredTracks.count)）", systemImage: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: layout.useRail ? 180 : .infinity, minHeight: 48)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .disabled(filteredTracks.isEmpty)

                    Button {
                        if !filteredTracks.isEmpty {
                            let shuf = filteredTracks.shuffled()
                            player.playMode = .shuffle
                            player.play(track: shuf[0], in: shuf, openFull: false)
                        }
                    } label: {
                        Label("随机", systemImage: "shuffle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .frame(maxWidth: layout.useRail ? 130 : .infinity, minHeight: 48)
                            .background(Capsule().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .disabled(filteredTracks.isEmpty)

                    if canClone {
                        Button {
                            let res = store.cloneChartAsPlaylist(name: title, tracks: displayTracks)
                            toast = "已克隆到音乐库：导入 \(res.added) 首\(res.skipped > 0 ? "，跳过 \(res.skipped) 首重复" : "")"
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(CodaTheme.fill(scheme)))
                        }
                        .buttonStyle(PressScale(scale: 0.94))
                        .disabled(displayTracks.isEmpty)
                        .accessibilityLabel("克隆歌单")
                    }
                    if layout.useRail { Spacer(minLength: 0) }
                }
                .padding(.horizontal, pad)

                if loadingRemote && displayTracks.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(CodaTheme.accent)
                        Text("正在直连拉取歌单曲目…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else if filteredTracks.isEmpty {
                    Text(filterText.isEmpty ? "该歌单暂未拉取到可播放曲目，可下拉刷新重试" : "未找到匹配「\(filterText)」的歌曲")
                        .font(.system(size: 13.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                } else if layout.width >= 740 {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 30),
                            GridItem(.flexible(), spacing: 30),
                        ],
                        spacing: 0
                    ) {
                        ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: filteredTracks, dense: true)
                        }
                    }
                    .padding(.horizontal, pad)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredTracks.enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: filteredTracks)
                        }
                    }
                    .padding(.horizontal, pad)
                }
            }
            .padding(.bottom, player.shouldShowGlobalMiniBar ? 112 : 40)
        }
        .scrollIndicators(.hidden)
        .background(CodaTheme.canvas(scheme).ignoresSafeArea())
        .dsNavigation(title)
        .dsToast($toast, icon: "checkmark.circle.fill", bottom: player.shouldShowGlobalMiniBar ? 78 : 18)
        .task {
            await loadRemoteIfNeeded(force: false)
        }
        .refreshable {
            await loadRemoteIfNeeded(force: true)
        }
    }

    private func loadRemoteIfNeeded(force: Bool) async {
        guard let rid = remotePlaylistId, !rid.isEmpty, (remoteSource != nil || remotePluginId != nil) else { return }
        if !force && !displayTracks.isEmpty { return }
        loadingRemote = true
        defer { loadingRemote = false }
        let src = remoteSource ?? .plugin
        let fetched = await MusicProviderHub.shared.fetchRemotePlaylistTracks(
            source: src,
            remoteId: rid,
            cookie: nil,
            pluginId: remotePluginId
        )
        if !fetched.isEmpty {
            loadedTracks = fetched
            if let pid = playlistId, pid.hasPrefix("cloud:") {
                store.updateCloudPlaylistTracks(playlistId: pid, tracks: fetched)
            }
        }
    }
}

// MARK: - Dedicated Daily Recommendations Detail View (Coda Flowing Gradient Banner)

struct MusicDailyRecView: View {
    let initialTracks: [MusicTrack]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutMetrics) private var layout
    @ObservedObject private var player = MusicPlayerEngine.shared
    @ObservedObject private var store = MusicStore.shared
    @State private var tracks: [MusicTrack] = []
    @State private var subtitleText: String = "正在拉取今日专属推荐…"
    @State private var isPersonalized: Bool = false
    @State private var loading = false
    @State private var toast: String?

    private var pad: CGFloat { layout.useRail ? 28 : 20 }

    var body: some View {
        let now = Date()
        let cal = Calendar.current
        let dayNum = String(format: "%02d", cal.component(.day, from: now))
        let monthNum = cal.component(.month, from: now)
        let wkNames = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wk = wkNames[cal.component(.weekday, from: now)]

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Coda Flowing Gradient Daily Hero Banner (concentric: outer 28pt == calendar tile 14pt + 14pt inset)
                let heroInset: CGFloat = 14
                let calendarRadius: CGFloat = 14
                let heroRadius = CodaConcentric.outer(inner: calendarRadius, inset: heroInset) // 28pt
                HStack(spacing: 16) {
                    VStack(spacing: 2) {
                        Text("\(monthNum)月")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text(dayNum)
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text(wk)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.80))
                    }
                    .frame(width: 74, height: 86)
                    .background(Color.white.opacity(0.18))
                    .codaConcentricClip(fallback: calendarRadius)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("每日推荐")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                            if isPersonalized {
                                Text("私人日推")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.white.opacity(0.24)))
                            }
                        }
                        Text(subtitleText)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.white.opacity(0.90))
                        Text("根据你的听歌口味每日清晨更新")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    Spacer(minLength: 0)
                }
                .padding(heroInset)
                .background(
                    CodaFlowingGradient(palette: CodaTheme.limeMixPalette, variant: 0)
                        .clipShape(RoundedRectangle(cornerRadius: heroRadius, style: .continuous))
                )
                .codaConcentricContainer(radius: heroRadius)
                .shadow(color: CodaTheme.accentDeep.opacity(0.25), radius: 14, y: 6)
                .padding(.horizontal, pad)
                .padding(.top, 8)

                // Coda Action Pills
                HStack(spacing: 12) {
                    Button {
                        if let first = tracks.first {
                            player.play(track: first, in: tracks, openFull: false)
                        }
                    } label: {
                        Label("全部播放", systemImage: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: layout.useRail ? 180 : .infinity, minHeight: 48)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .disabled(tracks.isEmpty)

                    Button {
                        withAnimation(DS.select) { tracks.shuffle() }
                        toast = "已重排今日推荐顺序"
                    } label: {
                        Label("随机重排", systemImage: "shuffle")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(Capsule().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .disabled(tracks.isEmpty)

                    Button {
                        let name = "每日推荐 \(monthNum)/\(dayNum)"
                        let res = store.cloneChartAsPlaylist(name: name, tracks: tracks)
                        toast = "已存为歌单：导入 \(res.added) 首"
                    } label: {
                        Image(systemName: "plus.rectangle.on.folder")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.94))
                    .disabled(tracks.isEmpty)
                    .accessibilityLabel("存为本地歌单")
                    if layout.useRail { Spacer(minLength: 0) }
                }
                .padding(.horizontal, pad)

                if loading && tracks.isEmpty {
                    HStack { Spacer(); ProgressView().tint(CodaTheme.accent); Spacer() }
                        .padding(.vertical, 48)
                } else if tracks.isEmpty {
                    Text("暂未拉取到推荐曲目，请检查网络连接后重试")
                        .font(.system(size: 13.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                } else if layout.width >= 740 {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 30),
                            GridItem(.flexible(), spacing: 30),
                        ],
                        spacing: 0
                    ) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: tracks, dense: true)
                        }
                    }
                    .padding(.horizontal, pad)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: tracks)
                        }
                    }
                    .padding(.horizontal, pad)
                }
            }
            .padding(.bottom, player.shouldShowGlobalMiniBar ? 112 : 40)
        }
        .scrollIndicators(.hidden)
        .background(CodaTheme.canvas(scheme).ignoresSafeArea())
        .dsNavigation("每日推荐")
        .dsToast($toast, icon: "checkmark.circle.fill", bottom: player.shouldShowGlobalMiniBar ? 78 : 18)
        .task {
            if tracks.isEmpty && !initialTracks.isEmpty {
                tracks = initialTracks
            }
            loading = true
            var cookies: [MusicSourceKind: String] = [:]
            for p in store.sourcePrefs { if let c = p.customCookie { cookies[p.kind] = c } }
            let res = await MusicProviderHub.shared.fetchDailyRecommendations(
                cookies: cookies,
                enabledSources: store.enabledOnlineSources,
                forceRefresh: false
            )
            if !res.tracks.isEmpty {
                tracks = res.tracks
                isPersonalized = res.isPersonalized
                subtitleText = res.subtitle
            } else if !tracks.isEmpty {
                subtitleText = "多源今日混排精选 · 共 \(tracks.count) 首"
            }
            loading = false
        }
    }
}

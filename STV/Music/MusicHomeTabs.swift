import SwiftUI

extension MusicHomeView {
    // MARK: - 2. 探索 (Coda Explore: Search + Platform Filter + Charts + Recommended Shelves)

    var chartsScroll: some View {
        let plugins = catalogSources
        var platforms: [(id: String?, label: String)] = [(nil, "全部")]
        platforms.append(contentsOf: plugins.map { ($0.id, $0.name) })
        let shownCharts = visibleCharts.filter { chartPluginID == nil || $0.pluginId == chartPluginID }
        let shownPlaylists = visibleRecommendedPlaylists.filter { chartPluginID == nil || $0.pluginId == chartPluginID }

        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !isWideLayout {
                    codaSearchField(compact: false)
                        .padding(.top, 4)
                }

                if !searchResults.isEmpty || !searchPlaylists.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        if !searchPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                CodaSectionHeader("相关歌单", subtitle: "在线找到 \(searchPlaylists.count) 个歌单", trailing: {
                                    if searchResults.isEmpty {
                                        Button("清空") {
                                            searchResults = []
                                            searchPlaylists = []
                                            searchText = ""
                                        }
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(CodaTheme.accent)
                                    }
                                })
                                let cardSide: CGFloat = isWideLayout ? 154 : 136
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(searchPlaylists) { pl in
                                            codaPlaylistCoverCard(pl, side: cardSide)
                                        }
                                    }
                                }
                            }
                        }
                        if !searchResults.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CodaSectionHeader("搜索结果", subtitle: "共 \(searchResults.count) 首", trailing: {
                                    Button("清空") {
                                        searchResults = []
                                        searchPlaylists = []
                                        searchText = ""
                                    }
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(CodaTheme.accent)
                                })
                                LazyVStack(spacing: 0) {
                                    ForEach(searchResults.prefix(30)) { t in
                                        MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                                            player.play(track: t, in: searchResults, openFull: false)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    if platforms.count > 2 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(platforms, id: \.label) { item in
                                    let on = chartPluginID == item.id
                                    Button {
                                        chartPluginID = item.id
                                    } label: {
                                        Text(item.label)
                                            .font(.system(size: 13, weight: on ? .semibold : .medium))
                                            .foregroundStyle(on ? CodaTheme.accent : CodaTheme.fg(scheme))
                                            .padding(.horizontal, 14)
                                            .frame(height: 32)
                                            .background(
                                                Capsule()
                                                    .fill(on ? CodaTheme.accent.opacity(0.14) : CodaTheme.fill(scheme))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if plugins.isEmpty {
                        let activeLX = lxStore.sources.filter(\.enabled)
                        VStack(spacing: 12) {
                            Text(activeLX.isEmpty ? "暂未安装音乐插件" : "洛雪音源不含榜单，请搭配音乐插件")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                            Text(
                                activeLX.isEmpty
                                    ? "App 不内置第三方音乐榜单，请在「插件管理」导入外部音乐插件后查看"
                                    : "已启用「\(activeLX.map(\.name).joined(separator: "、"))」，但它仅负责音频直链解析。导入任意音乐目录插件即可查看排行榜并联动播放。"
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                            .multilineTextAlignment(.center)
                            Button("前往安装插件") { Router.push(.plugins) }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                .padding(.horizontal, 20)
                                .frame(height: 40)
                                .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else if loadingCharts && shownCharts.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(CodaTheme.accent)
                            Text("正在直连拉取实时榜单与推荐歌单…")
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        if !shownCharts.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                CodaSectionHeader("热门榜单", subtitle: "横向滑览各平台趋势榜")
                                let chartSide: CGFloat = isWideLayout ? 168 : 138
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(shownCharts) { chart in
                                            codaExploreChartSquareCard(chart, side: chartSide)
                                        }
                                    }
                                }
                            }
                        }

                        if !shownPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                CodaSectionHeader("精选歌单", subtitle: "发现高赞主题歌单")
                                let gridCols: [GridItem] = isWideLayout
                                    ? [GridItem(.adaptive(minimum: 156, maximum: 186), spacing: 16)]
                                    : (isMediumOrWide
                                        ? Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)
                                        : [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)])
                                LazyVGrid(columns: gridCols, spacing: 20) {
                                    ForEach(shownPlaylists) { pl in
                                        codaExplorePlaylistGridCard(pl)
                                    }
                                }
                            }
                        } else if !shownCharts.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                CodaSectionHeader("全部榜单速览")
                                let cols = mainContentWidth >= 1120 ? 3 : (isMediumOrWide ? 2 : 1)
                                LazyVGrid(
                                    columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: cols),
                                    spacing: 14
                                ) {
                                    ForEach(shownCharts) { chart in
                                        chartCard(chart)
                                    }
                                }
                            }
                        } else {
                            VStack(spacing: 12) {
                                Text("暂时未能拉取榜单")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                Button("重新加载") { Task { await reloadCharts(force: true) } }
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                    .padding(.horizontal, 18)
                                    .frame(height: 38)
                                    .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        }
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.bottom, scrollBottomClearance)
        }
        .scrollIndicators(.hidden)
        .refreshable { await reloadCharts(force: true) }
    }

    private func codaExploreChartSquareCard(_ chart: MusicChart, side: CGFloat) -> some View {
        let cover = chart.coverURLs.first ?? ""
        let p = CodaTheme.palette(forName: chart.displaySourceLabel)
        // Exact concentricity: 28pt circular play button (R=14) + 8pt inset == 22pt cover corner radius.
        let cardRadius = CodaConcentric.outerForCircle(diameter: 28, inset: 8) // 22pt
        return Button {
            Router.push(.musicChart(chart))
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    if !cover.isEmpty {
                        YMCoverImage(url: cover, corner: cardRadius)
                            .frame(width: side, height: side)
                    } else {
                        LinearGradient(colors: [p[0], p[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .frame(width: side, height: side)
                            .overlay {
                                Text(String(chart.name.prefix(4)))
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                    }

                    if let first = chart.tracks.first {
                        Button {
                            player.play(track: first, in: chart.tracks, openFull: false)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(CodaTheme.onAccent(scheme))
                                .offset(x: 1)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(CodaTheme.accent))
                                .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                        }
                        .buttonStyle(PressScale(scale: 0.90))
                        .padding(8)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Text(chart.displaySourceLabel)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.black.opacity(0.42)))
                        .padding(10)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                )
                .codaConcentricContainer(radius: cardRadius)

                Text(chart.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .lineLimit(1)
                    .frame(width: side, alignment: .leading)

                Text(chart.previewTracks.first.map { "\($0.title) · \($0.primaryArtistName)" } ?? chart.updatedLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(CodaTheme.secondary(scheme))
                    .lineLimit(1)
                    .frame(width: side, alignment: .leading)
            }
            .frame(width: side, alignment: .topLeading)
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    private func codaExplorePlaylistGridCard(_ pl: MusicPlaylist) -> some View {
        Button {
            Router.push(.musicPlaylist(pl))
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        YMCoverImage(url: pl.displayCoverURL, corner: 18)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let badge = pl.playCountText, !badge.isEmpty {
                            // 20pt capsule (R=10) + 8pt inset == 18pt outer radius.
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill").font(.system(size: 7.5, weight: .bold))
                                Text(badge).font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .padding(8)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                    )
                    .codaConcentricContainer(radius: 18)

                Text(pl.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    func chartCard(_ chart: MusicChart) -> some View {
        let cover = chart.coverURLs.first ?? ""
        // Double concentricity: outer 26pt -> inset 10pt -> cover 16pt -> inset 4pt -> 24pt play circle (R=12).
        let cardInset: CGFloat = 10
        let playInset: CGFloat = 4
        let coverRadius = CodaConcentric.outerForCircle(diameter: 24, inset: playInset) // 16pt
        let outerRadius = CodaConcentric.outer(inner: coverRadius, inset: cardInset) // 26pt
        return Button {
            Router.push(.musicChart(chart))
        } label: {
            HStack(alignment: .center, spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    if !cover.isEmpty {
                        YMCoverImage(url: cover, corner: coverRadius)
                            .frame(width: 96, height: 96)
                    } else {
                        let p = CodaTheme.palette(forName: chart.displaySourceLabel)
                        LinearGradient(colors: [p[0], p[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .frame(width: 96, height: 96)
                            .overlay {
                                Text(String(chart.name.prefix(2)))
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .codaConcentricClip(fallback: coverRadius)
                    }

                    if let first = chart.tracks.first {
                        Button {
                            player.play(track: first, in: chart.tracks, openFull: false)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(CodaTheme.onAccent(scheme))
                                .offset(x: 1)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(CodaTheme.accent))
                                .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                                .contentShape(Circle().inset(by: -6))
                        }
                        .buttonStyle(PressScale(scale: 0.90))
                        .padding(playInset)
                    }
                }
                .codaConcentricClip(fallback: coverRadius)
                .codaConcentricBorder(CodaTheme.divider(scheme), lineWidth: 0.5, fallback: coverRadius)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(chart.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(chart.displaySourceLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(CodaTheme.accent.opacity(0.11)))
                    }

                    ForEach(Array(chart.previewTracks.prefix(3).enumerated()), id: \.offset) { idx, t in
                        HStack(spacing: 6) {
                            Text("\(idx + 1)")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(idx == 0 ? CodaTheme.accent : CodaTheme.tertiary(scheme))
                                .frame(width: 14, alignment: .leading)
                            Text("\(t.title) - \(t.artist)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(cardInset)
            .background(
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
            .codaConcentricContainer(radius: outerRadius)
        }
        .buttonStyle(PressScale(scale: 0.985))
    }

    // MARK: - 3. 典藏 (Coda Horizontal 3D Cover Flow with Mirror Reflection)

    var archiveItems: [MusicTrack] {
        var combined = store.favorites + dailyTracks + visibleCharts.flatMap(\.tracks) + store.recents + store.nasTracks
        var seen = Set<String>()
        combined = combined.filter { seen.insert($0.album.isEmpty ? $0.id : $0.album).inserted }
        // Prioritize tracks with genuine cover artwork so Cover Flow never opens on blank placeholder cards.
        let withCovers = combined.filter { !$0.coverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let withoutCovers = combined.filter { $0.coverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Array((withCovers + withoutCovers).prefix(20))
    }

    var archiveStage: some View {
        let items = archiveItems
        let n = items.count
        let ci = n == 0 ? 0 : Int(archiveFocus.rounded()).clamped(to: 0...(n - 1))
        let current = n > 0 ? items[ci] : nil

        return VStack(spacing: 0) {
            if items.isEmpty {
                Spacer()
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(CodaTheme.fill(scheme))
                            .frame(width: 72, height: 72)
                        Image(systemName: "square.stack.3d.forward.dottedline")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                    }
                    Text("典藏唱片架空空如也")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                    Text("收藏歌曲或加载音乐插件榜单后，即可左右滑览 3D Cover Flow 唱片架")
                        .font(.system(size: 13.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .multilineTextAlignment(.center)
                    Button("前往推荐发现音乐") { subTab = .discover }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                        .padding(.horizontal, 22)
                        .frame(height: 42)
                        .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                        .padding(.top, 4)
                }
                .padding(.horizontal, pad + 8)
                Spacer()
                Spacer().frame(height: player.shouldShowGlobalMiniBar ? 130 : 80)
            } else if let current {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cover Flow")
                            .font(.system(size: isWideLayout ? 24 : 20, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                        Text("左右滑动翻阅 · \(ci + 1) / \(n)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    Spacer()
                    Button {
                        let next = ci + 1 < n ? Double(ci + 1) : 0
                        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.80)) {
                            archiveFocus = next
                            archiveLastIdx = Int(next)
                        }
                        DS.tick()
                    } label: {
                        Label("下一张", systemImage: "arrow.left.arrow.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .padding(.horizontal, 13)
                            .frame(height: 32)
                            .background(Capsule().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, pad)
                .padding(.top, isWideLayout ? 8 : 6)

                Spacer(minLength: 8)

                CodaCoverFlowStage(
                    tracks: items,
                    focusIndex: $archiveFocus,
                    onPlay: { track in
                        player.play(track: track, in: items, openFull: true)
                    },
                    onOpenDetail: { track in
                        if !track.album.isEmpty {
                            Router.push(.musicAlbum(MusicAlbumRef(
                                name: track.album,
                                albumId: track.albumId,
                                artist: track.primaryArtistName,
                                artistId: track.artistId,
                                source: track.source,
                                coverURL: track.coverURL,
                                pluginId: track.pluginId
                            )))
                        } else {
                            player.play(track: track, in: items, openFull: true)
                        }
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(
                    minHeight: isShortViewport ? 180 : (isWideLayout ? 380 : 330),
                    maxHeight: isShortViewport ? 250 : (isWideLayout ? 480 : 440)
                )

                VStack(spacing: 6) {
                    Text(current.title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .animation(DS.motion(.easeOut(duration: 0.18), reduce: reduceMotion), value: current.id)

                    HStack(spacing: 6) {
                        Button {
                            Router.push(.musicArtist(MusicArtistRef(
                                name: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        } label: {
                            Text(current.primaryArtistName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                        }
                        .buttonStyle(.plain)

                        if !current.album.isEmpty {
                            Text("·").foregroundStyle(CodaTheme.tertiary(scheme))
                            Button {
                                Router.push(.musicAlbum(MusicAlbumRef(
                                    name: current.album,
                                    albumId: current.albumId,
                                    artist: current.primaryArtistName,
                                    artistId: current.artistId,
                                    source: current.source,
                                    coverURL: current.coverURL,
                                    pluginId: current.pluginId
                                )))
                            } label: {
                                Text(current.album)
                                    .font(.system(size: 14))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, pad)
                .padding(.top, 4)

                // Coda high-contrast primary Play pill + circular secondary actions
                HStack(spacing: 12) {
                    Button {
                        store.toggleFavorite(current)
                    } label: {
                        let fav = store.isFavorite(current)
                        Image(systemName: fav ? "heart.fill" : "heart")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(fav ? CodaTheme.heart : CodaTheme.fg(scheme))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.94))

                    Button {
                        player.play(track: current, in: items, openFull: true)
                    } label: {
                        Label("播放", systemImage: "play.fill")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: isWideLayout ? 220 : .infinity, minHeight: 50)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))

                    Button {
                        if !current.album.isEmpty {
                            Router.push(.musicAlbum(MusicAlbumRef(
                                name: current.album,
                                albumId: current.albumId,
                                artist: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        } else {
                            Router.push(.musicArtist(MusicArtistRef(
                                name: current.primaryArtistName,
                                artistId: current.artistId,
                                source: current.source,
                                coverURL: current.coverURL,
                                pluginId: current.pluginId
                            )))
                        }
                    } label: {
                        Image(systemName: current.album.isEmpty ? "person.crop.circle" : "opticaldisc")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.94))
                }
                .padding(.horizontal, pad + 8)
                .padding(.top, isShortViewport ? 8 : 14)

                Spacer(minLength: isShortViewport ? 4 : 10)

                // Tactile Cover Thumbnail Strip synced with 3D Cover Flow (fills bottom cleanly & enables 1-tap jumps)
                ScrollViewReader { stripProxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                let selected = idx == ci
                                let activeThumb: CGFloat = isShortViewport ? 46 : 58
                                let restThumb: CGFloat = isShortViewport ? 38 : 48
                                Button {
                                    withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.80)) {
                                        archiveFocus = Double(idx)
                                        archiveLastIdx = idx
                                    }
                                    DS.tick()
                                } label: {
                                    YMCoverImage(url: item.coverURL, corner: isShortViewport ? 8 : 10)
                                        .frame(width: selected ? activeThumb : restThumb, height: selected ? activeThumb : restThumb)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: isShortViewport ? 8 : 10, style: .continuous)
                                                .strokeBorder(selected ? CodaTheme.accent : CodaTheme.divider(scheme), lineWidth: selected ? 2.0 : 0.6)
                                        )
                                        .opacity(selected ? 1.0 : 0.62)
                                        .animation(.easeOut(duration: 0.18), value: ci)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, pad)
                        .padding(.vertical, isShortViewport ? 2 : 6)
                    }
                    .onChange(of: ci) { nextIdx in
                        withAnimation(.easeOut(duration: 0.22)) {
                            stripProxy.scrollTo(nextIdx, anchor: .center)
                        }
                    }
                }

                Spacer()
                    .frame(height: isWideLayout ? (player.shouldShowGlobalMiniBar ? 92 : 24) : (player.shouldShowGlobalMiniBar ? 74 : 18))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Center initial Cover Flow so both left and right angled sleeves frame the hero card symmetrically.
            if archiveFocus == 0 && items.count >= 3 {
                let mid = min(2, items.count / 2)
                archiveFocus = Double(mid)
                archiveLastIdx = mid
            }
        }
    }

    // MARK: - 4. 音乐库 (Coda Library: 2x2 Category Hub + Favorites + Cloud/Local Playlists + NAS + Recents)

    var libraryScroll: some View {
        let totalPlaylists = store.cloudPlaylists.count + store.playlists.count
        let cloudLiked = store.cloudPlaylists.first(where: { $0.playCountText == "红心" || $0.name.contains("我喜欢") })
        let fallbackTracks = !store.recents.isEmpty ? store.recents : (dailyTracks.isEmpty ? visibleCharts.flatMap(\.tracks) : dailyTracks)

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 1) Coda 2×2 Visual Category Hub (compact, vibrant, zero empty wasteland)
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10),
                    ],
                    spacing: 10
                ) {
                    codaLibraryCategoryTile(
                        title: "我喜欢",
                        subtitle: store.favorites.isEmpty
                            ? (cloudLiked != nil ? "云端已同步" : "轻点红心收藏")
                            : "\(store.favorites.count) 首歌曲",
                        symbol: "heart.fill",
                        tint: CodaTheme.heart,
                        selected: librarySegment == 0
                    ) { librarySegment = 0 }

                    codaLibraryCategoryTile(
                        title: "我的歌单",
                        subtitle: totalPlaylists > 0 ? "\(totalPlaylists) 个歌单" : "云端与本机歌单",
                        symbol: "music.note.list",
                        tint: CodaTheme.accent,
                        selected: librarySegment == 1
                    ) { librarySegment = 1 }

                    codaLibraryCategoryTile(
                        title: "个人 NAS",
                        subtitle: store.nasTracks.isEmpty ? "Navidrome · Emby" : "\(store.nasTracks.count) 首直连",
                        symbol: "externaldrive.connected.to.line.below",
                        tint: CodaTheme.rgb(0x6D6EFF),
                        selected: librarySegment == 2
                    ) { librarySegment = 2 }

                    codaLibraryCategoryTile(
                        title: "最近播放",
                        subtitle: store.recents.isEmpty ? "听歌足迹" : "\(store.recents.count) 首记录",
                        symbol: "clock.fill",
                        tint: CodaTheme.rgb(0x00A8E8),
                        selected: librarySegment == 3
                    ) { librarySegment = 3 }
                }

                // Quick action strip for current segment
                if librarySegment == 1 {
                    HStack(spacing: 8) {
                        if store.hasAnyLoggedInSource {
                            Button {
                                Task {
                                    let count = await store.syncCloudPlaylists()
                                    showToast(count > 0 ? "已同步 \(count) 个云端歌单" : "未拉取到云端歌单，请检查登录状态")
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if store.syncingCloudPlaylists {
                                        ProgressView().scaleEffect(0.72)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 12.5, weight: .semibold))
                                    }
                                    Text(store.syncingCloudPlaylists ? "同步中…" : "同步云端歌单")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(CodaTheme.accent)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(Capsule().fill(CodaTheme.accent.opacity(0.13)))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { showNewPlaylistAlert = true } label: {
                            Label("新建歌单", systemImage: "plus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(Capsule().fill(CodaTheme.fill(scheme)))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }

                if librarySegment == 0 {
                    // Coda Signature "我喜欢的音乐" Cover Hero Row
                    if let liked = cloudLiked {
                        let likedInset: CGFloat = 10
                        let likedCoverRadius: CGFloat = 14
                        let likedOuterRadius = CodaConcentric.outer(inner: likedCoverRadius, inset: likedInset) // 24pt
                        Button { Router.push(.musicPlaylist(liked)) } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    if !liked.displayCoverURL.isEmpty {
                                        YMCoverImage(url: liked.displayCoverURL, corner: likedCoverRadius)
                                            .frame(width: 60, height: 60)
                                            .overlay(
                                                Color.black.opacity(0.28)
                                            )
                                    } else {
                                        CodaTheme.heartGradient
                                            .frame(width: 60, height: 60)
                                    }
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .codaConcentricClip(fallback: likedCoverRadius)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(liked.name)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(CodaTheme.fg(scheme))
                                            .lineLimit(1)
                                        Text("云端红心")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(CodaTheme.heart))
                                    }
                                    Text(liked.subtitle)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CodaTheme.tertiary(scheme))
                            }
                            .padding(likedInset)
                            .background(
                                RoundedRectangle(cornerRadius: likedOuterRadius, style: .continuous)
                                    .fill(CodaTheme.subtleFill(scheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: likedOuterRadius, style: .continuous)
                                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                                    )
                            )
                            .codaConcentricContainer(radius: likedOuterRadius)
                        }
                        .buttonStyle(PressScale(scale: 0.985))
                    }

                    if store.favorites.isEmpty {
                        codaLibraryEmptyCard(
                            symbol: "heart.fill",
                            tint: CodaTheme.heart,
                            title: cloudLiked == nil ? "还没有收藏的歌曲" : "本机收藏为空",
                            subtitle: cloudLiked == nil
                                ? "在播放页点小红心收藏喜欢的单曲，或登录音乐账号同步你的云端红心歌单"
                                : "已关联云端红心歌单，在播放页点红心可离线保存到本机收藏",
                            primaryLabel: "前往推荐发现好歌",
                            primaryAction: { subTab = .discover },
                            secondaryLabel: store.hasAnyLoggedInSource ? "同步云端歌单" : "账号与音源设置",
                            secondaryAction: {
                                if store.hasAnyLoggedInSource {
                                    Task {
                                        let count = await store.syncCloudPlaylists()
                                        showToast(count > 0 ? "已同步 \(count) 个云端歌单" : "暂未拉取到云端歌单")
                                    }
                                } else {
                                    Router.push(.musicSettings)
                                }
                            }
                        )

                        // Populate lower half with quick-pick recommendations / recents so Library is never an empty wasteland!
                        if !fallbackTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CodaSectionHeader(
                                    store.recents.isEmpty ? "热门推荐 · 轻点开听" : "最近听过",
                                    showChevron: true,
                                    onTapTitle: { subTab = .discover }
                                )
                                codaResponsiveTrackList(Array(fallbackTracks.prefix(8)))
                            }
                        }
                    } else {
                        codaResponsiveTrackList(store.favorites)
                    }
                } else if librarySegment == 1 {
                    let q = playlistQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filteredCloud = q.isEmpty
                        ? store.cloudPlaylists
                        : store.cloudPlaylists.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
                    let filteredLocal = q.isEmpty
                        ? store.playlists
                        : store.playlists.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.tracks.contains { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) } }

                    // Coda inline playlist search bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                        TextField("搜索歌单名称或包含歌曲…", text: $playlistQuery)
                            .font(.system(size: 14))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        if !playlistQuery.isEmpty {
                            Button { playlistQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CodaTheme.tertiary(scheme))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Capsule().fill(CodaTheme.fill(scheme)))

                    // 1) Synced Account Cloud Playlists
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("账号云端歌单（\(filteredCloud.count)）")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                            Spacer()
                            if !store.hasAnyLoggedInSource {
                                Button("登录同步 ›") { Router.push(.musicSettings) }
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CodaTheme.accent)
                                    .buttonStyle(.plain)
                            }
                        }

                        if filteredCloud.isEmpty {
                            Text(!q.isEmpty
                                ? "未找到匹配「\(q)」的云端歌单"
                                : (store.hasAnyLoggedInSource
                                    ? (store.syncingCloudPlaylists ? "正在直连同步你的云端歌单…" : "点上方「同步云端歌单」拉取已登录账号歌单")
                                    : "在音乐插件中登录账号后可自动同步云端歌单"))
                                .font(.system(size: 13))
                                .foregroundStyle(CodaTheme.secondary(scheme))
                                .padding(.vertical, 8)
                        } else {
                            let cols = isMediumOrWide ? 2 : 1
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 10) {
                                ForEach(filteredCloud) { pl in
                                    codaLibraryPlaylistRow(pl, isLocal: false)
                                }
                            }
                        }
                    }

                    // 2) Local Playlists
                    VStack(alignment: .leading, spacing: 12) {
                        Text("本机歌单（\(filteredLocal.count)）")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                        if filteredLocal.isEmpty {
                            if q.isEmpty && filteredCloud.isEmpty {
                                codaLibraryEmptyCard(
                                    symbol: "music.note.list",
                                    tint: CodaTheme.accent,
                                    title: "暂无本机歌单",
                                    subtitle: "可以新建专属本机歌单，或在「探索」中点开任意精选歌单/榜单并一键克隆",
                                    primaryLabel: "新建本地歌单",
                                    primaryAction: { showNewPlaylistAlert = true },
                                    secondaryLabel: "去探索找歌单",
                                    secondaryAction: { subTab = .charts }
                                )
                            } else {
                                Text(!q.isEmpty ? "未找到匹配「\(q)」的本机歌单" : "点上方「新建歌单」，或在榜单/歌单页一键克隆")
                                    .font(.system(size: 13))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                    .padding(.vertical, 8)
                            }
                        } else {
                            let cols = isMediumOrWide ? 2 : 1
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), spacing: 10) {
                                ForEach(filteredLocal) { pl in
                                    codaLibraryPlaylistRow(pl, isLocal: true)
                                }
                            }
                        }
                    }
                } else if librarySegment == 2 {
                    if store.nasTracks.isEmpty {
                        codaLibraryEmptyCard(
                            symbol: "externaldrive.connected.to.line.below",
                            tint: CodaTheme.rgb(0x6D6EFF),
                            title: "尚未直连个人 NAS 曲库",
                            subtitle: "纯客户端直连 Navidrome / Emby / 飞牛音乐，无损曲库随身畅听，密码仅保存在本机",
                            primaryLabel: "添加个人 NAS 直连",
                            primaryAction: { showAddNASSheet = true },
                            secondaryLabel: "管理音乐设置",
                            secondaryAction: { Router.push(.musicSettings) }
                        )
                    } else {
                        codaResponsiveTrackList(store.nasTracks)
                    }
                } else {
                    if store.recents.isEmpty {
                        codaLibraryEmptyCard(
                            symbol: "clock.fill",
                            tint: CodaTheme.rgb(0x00A8E8),
                            title: "还没有听歌记录",
                            subtitle: "播放任意歌曲后，这里会自动记录你的听歌历史，方便随时回听",
                            primaryLabel: "去推荐听一首",
                            primaryAction: { subTab = .discover },
                            secondaryLabel: nil,
                            secondaryAction: nil
                        )
                    } else {
                        codaResponsiveTrackList(store.recents)
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, scrollBottomClearance)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            if store.hasAnyLoggedInSource {
                _ = await store.syncCloudPlaylists()
            }
        }
    }

    private func codaLibraryCategoryTile(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let tileInset: CGFloat = 10
        let iconRadius: CGFloat = 12
        let outerRadius = CodaConcentric.outer(inner: iconRadius, inset: tileInset) // 22pt == 12 + 10
        return Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    Color.clear
                        .frame(width: 40, height: 40)
                        .background(tint.opacity(selected ? 0.22 : 0.14))
                        .codaConcentricClip(fallback: iconRadius)
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(tileInset)
            .background(
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .fill(selected ? CodaTheme.surface(scheme) : CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .strokeBorder(selected ? tint.opacity(0.55) : CodaTheme.divider(scheme), lineWidth: selected ? 1.2 : 0.6)
                    )
                    .shadow(color: selected ? .black.opacity(scheme == .dark ? 0.22 : 0.06) : .clear, radius: 8, y: 3)
            )
            .codaConcentricContainer(radius: outerRadius)
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    private func codaLibraryEmptyCard(
        symbol: String,
        tint: Color,
        title: String,
        subtitle: String,
        primaryLabel: String,
        primaryAction: @escaping () -> Void,
        secondaryLabel: String?,
        secondaryAction: (() -> Void)?
    ) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.15))
                    .frame(width: 58, height: 58)
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(CodaTheme.secondary(scheme))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            HStack(spacing: 10) {
                Button(action: primaryAction) {
                    Text(primaryLabel)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                }
                .buttonStyle(PressScale(scale: 0.96))

                if let secondaryLabel, let secondaryAction {
                    Button(action: secondaryAction) {
                        Text(secondaryLabel)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.fg(scheme))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Capsule().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .background(
            // Exact bottom concentricity: 40pt capsule CTA (R=20) + 12pt inset == 32pt outer radius.
            RoundedRectangle(cornerRadius: CodaConcentric.outerForCircle(diameter: 40, inset: 12), style: .continuous)
                .fill(CodaTheme.subtleFill(scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: CodaConcentric.outerForCircle(diameter: 40, inset: 12), style: .continuous)
                        .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                )
        )
        .codaConcentricContainer(radius: CodaConcentric.outerForCircle(diameter: 40, inset: 12))
    }

    @ViewBuilder
    private func codaResponsiveTrackList(_ tracks: [MusicTrack]) -> some View {
        if mainContentWidth >= 640 {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 28),
                    GridItem(.flexible(), spacing: 28),
                ],
                spacing: 0
            ) {
                ForEach(tracks) { t in
                    MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                        player.play(track: t, in: tracks)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(tracks) { t in
                    MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                        player.play(track: t, in: tracks)
                    }
                }
            }
        }
    }

    private func codaLibraryPlaylistRow(_ pl: MusicPlaylist, isLocal: Bool) -> some View {
        let rowInset: CGFloat = 10
        let coverRadius: CGFloat = 12
        let outerRadius = CodaConcentric.outer(inner: coverRadius, inset: rowInset) // 22pt == 12 + 10
        return Button { Router.push(.musicPlaylist(pl)) } label: {
            HStack(spacing: 12) {
                ZStack {
                    YMCoverImage(url: pl.displayCoverURL, corner: coverRadius)
                        .frame(width: 56, height: 56)
                    if pl.playCountText == "红心" {
                        Color.black.opacity(0.28)
                            .frame(width: 56, height: 56)
                        Image(systemName: "heart.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .codaConcentricClip(fallback: coverRadius)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pl.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                    Text(isLocal ? "\(pl.tracks.count) 首 · 本机存储" : pl.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if !isLocal, let src = pl.source {
                    Text(src.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CodaTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(CodaTheme.accent.opacity(0.11)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CodaTheme.tertiary(scheme))
            }
            .padding(rowInset)
            .background(
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
            .codaConcentricContainer(radius: outerRadius)
        }
        .buttonStyle(PressScale(scale: 0.985))
    }

    // MARK: - 5. 音源 (Preserved Compatibility View)

    var sourcesScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本机直连音源与容错顺位")
                            .font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Text("零服务端 · 点序号置顶")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    ForEach(Array(store.sourcePrefs.enumerated()), id: \.element.id) { idx, pref in
                        HStack(spacing: 10) {
                            Button { store.promoteSource(pref.id) } label: {
                                Text("\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(idx == 0 ? CodaTheme.onAccent(scheme) : CodaTheme.fg(scheme))
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(idx == 0 ? CodaTheme.accent : CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(pref.kind.fullName).font(.system(size: 14, weight: .semibold))
                                Text(pref.customCookie != nil ? "已配置本机 Cookie" : "客户端公开接口直解")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                            }
                            Spacer()
                            if pref.kind == .netease {
                                Button("Cookie") {
                                    cookieDraft = pref.customCookie ?? ""
                                    editingCookieSource = pref
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(Capsule().fill(CodaTheme.accent.opacity(0.12)))
                                .buttonStyle(.plain)
                            }
                            Toggle("", isOn: Binding(
                                get: { pref.enabled },
                                set: { _ in store.toggleSource(pref.id) }
                            ))
                            .labelsHidden()
                            .tint(CodaTheme.accent)
                        }
                        if idx < store.sourcePrefs.count - 1 {
                            Divider().overlay(CodaTheme.divider(scheme))
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 12) {
                    Text("歌词补全与容错").font(.system(size: 15.5, weight: .bold))
                    Toggle("版权受限自动跨源容错换源", isOn: $store.settings.autoFallback)
                        .font(.system(size: 14))
                        .tint(CodaTheme.accent)
                    Toggle("LRCLIB 公网同步歌词兜底", isOn: $store.settings.lrclibEnabled)
                        .font(.system(size: 14))
                        .tint(CodaTheme.accent)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    Text("看视频 / 听书中断后恢复音乐").font(.system(size: 15.5, weight: .bold))
                    HStack(spacing: 8) {
                        ForEach(MusicResumePolicy.allCases) { p in
                            let on = arbiter.resumePolicy == p
                            Button { arbiter.resumePolicy = p } label: {
                                Text(p.label)
                                    .font(.system(size: 12.5, weight: on ? .semibold : .medium))
                                    .foregroundStyle(on ? CodaTheme.onPrimaryCTA(scheme) : CodaTheme.secondary(scheme))
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(Capsule().fill(on ? CodaTheme.primaryCTA(scheme) : CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(arbiter.resumePolicy.detail + "（拔出耳机永远不自动恢复）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("个人 NAS 纯前端直连").font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Button("+ 添加") { showAddNASSheet = true }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                    }
                    if store.nasConfigs.isEmpty {
                        Text("支持 Navidrome (Subsonic)、Emby / Jellyfin、飞牛音乐 (fnOS)，直连家庭曲库无损原流。")
                            .font(.system(size: 12))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                    } else {
                        ForEach(store.nasConfigs) { cfg in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(cfg.name) · \(cfg.kind.label)").font(.system(size: 14, weight: .semibold))
                                    Text(cfg.serverURL).font(.system(size: 11.5)).foregroundStyle(CodaTheme.secondary(scheme)).lineLimit(1)
                                }
                                Spacer()
                                Button("同步") {
                                    Task {
                                        let tracks = await MusicProviderHub.shared.fetchNASTracks(config: cfg)
                                        store.setNASTracks(tracks, for: cfg.id)
                                        showToast(tracks.isEmpty ? "未能连接 \(cfg.name)，请检查地址与账号" : "已加载 \(tracks.count) 首 NAS 曲目")
                                    }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CodaTheme.accent)
                                Button(role: .destructive) { store.removeNAS(id: cfg.id) } label: {
                                    Image(systemName: "trash").font(.system(size: 13))
                                }
                                .padding(.leading, 8)
                            }
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本机离线缓存与备份").font(.system(size: 15.5, weight: .bold))
                        Spacer()
                        Button("清空缓存") {
                            store.clearCache()
                            showToast("已清空本机音频缓存")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                    }
                    let mb = Double(store.cacheBytes) / 1_048_576.0
                    Text(String(format: "已缓存 %.1f MB（%d 首）· 歌单/收藏/NAS 配置自动随 .idjbackup 与 WebDAV 同步", mb, store.cachedCount))
                        .font(.system(size: 12))
                        .foregroundStyle(CodaTheme.secondary(scheme))
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CodaTheme.subtleFill(scheme)))
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, scrollBottomClearance)
        }
    }

    func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13.5))
            .foregroundStyle(CodaTheme.secondary(scheme))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
    }

    func reloadCharts(force: Bool) async {
        syncChartPlatformWithEnabledSources()
        let plugins = catalogSources
        if plugins.isEmpty {
            charts = []
            dailyTracks = []
            dailyIsPersonalized = false
            recommendedPlaylists = []
            recPlaylistsPersonalized = false
            fmTracks = []
            fmIsPersonalized = false
            return
        }
        loadingCharts = true
        defer { loadingCharts = false }
        let targetPID = (chartPluginID != nil && plugins.contains { $0.id == chartPluginID }) ? chartPluginID : (plugins.count == 1 ? plugins.first?.id : nil)
        async let chartsTask = MusicProviderHub.shared.fetchCharts(for: nil, enabledSources: [.plugin], forceRefresh: force, pluginID: targetPID)
        async let dailyTask = MusicProviderHub.shared.fetchDailyRecommendations(cookies: [:], enabledSources: [.plugin], forceRefresh: force)
        async let recPlTask = MusicProviderHub.shared.fetchRecommendedPlaylists(cookies: [:], enabledSources: [.plugin], forceRefresh: force)
        async let fmTask = MusicProviderHub.shared.fetchPersonalFM(cookies: [:], enabledSources: [.plugin])
        let (fetched, dailyRes, recRes, fmRes) = await (chartsTask, dailyTask, recPlTask, fmTask)
        let allowSet = Set(plugins.map(\.id))
        charts = fetched.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        dailyTracks = dailyRes.tracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        dailyIsPersonalized = dailyRes.isPersonalized && !dailyTracks.isEmpty
        recommendedPlaylists = recRes.playlists.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        recPlaylistsPersonalized = recRes.isPersonalized && !recommendedPlaylists.isEmpty
        fmTracks = fmRes.tracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
        fmIsPersonalized = fmRes.isPersonalized && !fmTracks.isEmpty
        fmSourceLabel = fmRes.sourceLabel
        if store.hasAnyLoggedInSource && (force || store.cloudPlaylists.isEmpty) {
            _ = await store.syncCloudPlaylists()
        }
    }

    func runSearch() async {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            searchPlaylists = []
            return
        }
        searching = true
        defer { searching = false }
        async let tracksTask = MusicProviderHub.shared.search(
            query: q,
            enabledSources: store.enabledOnlineSources,
            nasConfigs: store.nasConfigs
        )
        async let playlistsTask = MusicProviderHub.shared.searchPlaylists(query: q, limit: 16)
        let (tracks, playlists) = await (tracksTask, playlistsTask)
        searchResults = tracks
        searchPlaylists = playlists
    }

    func showToast(_ msg: String) {
        withAnimation(DS.motion(.easeOut(duration: 0.2), reduce: reduceMotion)) { toastText = msg }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(DS.motion(.easeIn(duration: 0.2), reduce: reduceMotion)) {
                if toastText == msg { toastText = nil }
            }
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

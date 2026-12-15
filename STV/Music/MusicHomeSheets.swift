import SwiftUI

// MARK: - Coda-Styled Track Row, Track List Sheet, Yueqian Sheet, NAS Config Sheet

struct MusicTrackRow: View {
    let track: MusicTrack
    let isCurrent: Bool
    var rank: Int? = nil
    var dense: Bool = false
    var showDivider: Bool = true
    let onTap: () -> Void
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var accounts = PluginAccountManager.shared
    @ObservedObject private var player = MusicPlayerEngine.shared

    init(
        track: MusicTrack,
        isCurrent: Bool,
        rank: Int? = nil,
        dense: Bool = false,
        showDivider: Bool = true,
        onTap: @escaping () -> Void
    ) {
        self.track = track
        self.isCurrent = isCurrent
        self.rank = rank
        self.dense = dense
        self.showDivider = showDivider
        self.onTap = onTap
    }

    init(rank: Int?, track: MusicTrack, list: [MusicTrack], dense: Bool = false, showDivider: Bool = true) {
        self.track = track
        self.isCurrent = MusicPlayerEngine.shared.currentTrack?.id == track.id
        self.rank = rank
        self.dense = dense
        self.showDivider = showDivider
        self.onTap = {
            MusicPlayerEngine.shared.play(track: track, in: list)
        }
    }

    var body: some View {
        let artSide: CGFloat = dense ? 44 : 48
        let artRadius: CGFloat = dense ? 6 : 8

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onTap) {
                    HStack(spacing: 12) {
                        if let rank {
                            Text("\(rank)")
                                .font(.system(size: 13.5, weight: rank <= 3 ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(rank <= 3 ? CodaTheme.accent : CodaTheme.tertiary(scheme))
                                .frame(width: 24, alignment: .center)
                        }

                        YMCoverImage(url: track.coverURL, corner: artRadius)
                            .frame(width: artSide, height: artSide)
                            .overlay(
                                RoundedRectangle(cornerRadius: artRadius, style: .continuous)
                                    .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                            )

                        VStack(alignment: .leading, spacing: 2.5) {
                            HStack(spacing: 6) {
                                Text(track.title)
                                    .font(.system(size: dense ? 14.5 : 15.5, weight: isCurrent ? .semibold : .medium))
                                    .foregroundStyle(isCurrent ? CodaTheme.accent : CodaTheme.fg(scheme))
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                let _ = accounts.profiles
                                let showPreview = (track.source == .itunes)
                                    || (track.entitlement == .preview && !store.isTrackLoggedIn(track))
                                    || (isCurrent && player.activeEntitlement == .preview)
                                if showPreview {
                                    Text("试听")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(CodaTheme.fill(scheme)))
                                }
                            }

                            HStack(spacing: 5) {
                                Image(systemName: CodaTheme.sourceSymbol(for: track.source))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(CodaTheme.tertiary(scheme))
                                Text(track.album.isEmpty ? track.artist : "\(track.artist) - \(track.album)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        if isCurrent {
                            CodaPlayingEqualizer(active: player.isPlaying, color: CodaTheme.accent, height: 13)
                                .frame(width: 36, alignment: .trailing)
                        } else {
                            Text(track.formattedDuration)
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(CodaTheme.tertiary(scheme))
                                .frame(minWidth: 36, alignment: .trailing)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        Router.push(.musicArtist(MusicArtistRef(
                            name: track.primaryArtistName,
                            artistId: track.artistId,
                            source: track.source,
                            coverURL: track.coverURL,
                            pluginId: track.pluginId
                        )))
                    } label: {
                        Label("查看歌手：\(track.primaryArtistName)", systemImage: "person.wave.2")
                    }

                    if !track.album.isEmpty {
                        Button {
                            Router.push(.musicAlbum(MusicAlbumRef(
                                name: track.album,
                                albumId: track.albumId,
                                artist: track.primaryArtistName,
                                artistId: track.artistId,
                                source: track.source,
                                coverURL: track.coverURL,
                                pluginId: track.pluginId
                            )))
                        } label: {
                            Label("查看专辑：\(track.album)", systemImage: "opticaldisc")
                        }
                    }

                    Button {
                        store.toggleFavorite(track)
                    } label: {
                        Label(
                            store.isFavorite(track) ? "取消喜欢" : "喜欢这首歌",
                            systemImage: store.isFavorite(track) ? "heart.slash" : "heart"
                        )
                    }

                    Button {
                        onTap()
                        MusicPlayerEngine.shared.showFullPlayer = true
                    } label: {
                        Label("打开全屏播放", systemImage: "play.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CodaTheme.tertiary(scheme))
                        .frame(width: 28, height: 34)
                        .contentShape(Rectangle())
                }
            }
            .padding(.vertical, dense ? 5 : 7)

            if showDivider {
                Rectangle()
                    .fill(CodaTheme.divider(scheme))
                    .frame(height: 0.5)
                    .padding(.leading, artSide + 12 + (rank != nil ? 36 : 0))
            }
        }
    }
}

struct MusicTrackListSheet: View {
    let title: String
    let subtitle: String
    let sourceLabel: String
    let tracks: [MusicTrack]
    let canClone: Bool
    let onClone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var player = MusicPlayerEngine.shared

    var body: some View {
        DSSheet(title, subtitle: "\(sourceLabel) · \(subtitle)") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Button {
                            if let first = tracks.first {
                                player.play(track: first, in: tracks, openFull: true)
                                dismiss()
                            }
                        } label: {
                            Label("播放全部（\(tracks.count)）", systemImage: "play.fill")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                        }
                        .buttonStyle(.plain)

                        if canClone, let onClone {
                            Button {
                                onClone()
                            } label: {
                                Label("克隆歌单", systemImage: "doc.on.doc")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(CodaTheme.fg(scheme))
                                    .padding(.horizontal, 16)
                                    .frame(height: 46)
                                    .background(Capsule().fill(CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if tracks.isEmpty {
                        Text("暂无歌曲列表")
                            .font(.system(size: 14))
                            .foregroundStyle(CodaTheme.secondary(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                                MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id, rank: idx + 1) {
                                    player.play(track: t, in: tracks, openFull: false)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
    }
}

struct YueqianSheetView: View {
    let track: MusicTrack
    let coverURL: String
    let lyricHook: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = MusicPlayerEngine.shared

    var body: some View {
        let now = Date()
        let cal = Calendar.current
        let month = cal.component(.month, from: now)
        let day = String(format: "%02d", cal.component(.day, from: now))
        let palette = CodaTheme.palette(for: track.source)

        ZStack {
            CodaFluidNowPlayingBackdrop(coverURL: coverURL, seed: track.seed)
            VStack(spacing: 22) {
                Capsule()
                    .fill(Color.white.opacity(0.4))
                    .frame(width: 44, height: 5)
                    .padding(.top, 12)

                Spacer()

                VStack(spacing: 18) {
                    HStack {
                        Text("\(month)月\(day)日 · 今日乐签")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                        Spacer()
                        Text(track.sourceDisplayLabel)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    YMCoverImage(url: coverURL, corner: 16)
                        .frame(width: 210, height: 210)
                        .codaConcentricClip(fallback: 16)
                        .shadow(color: .black.opacity(0.36), radius: 22, y: 12)

                    Text("「\(lyricHook)」")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineSpacing(5)

                    Text("\(track.title) — \(track.artist)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .padding(18)
                .background(
                    // Exact concentricity: cover 16pt + 18pt padding == 34pt outer postcard radius.
                    ZStack {
                        CodaFlowingGradient(palette: palette, variant: Int(track.seed % 4))
                            .opacity(0.45)
                        RoundedRectangle(cornerRadius: CodaConcentric.outer(inner: 16, inset: 18), style: .continuous)
                            .fill(.ultraThinMaterial)
                            .environment(\.colorScheme, .dark)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: CodaConcentric.outer(inner: 16, inset: 18), style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CodaConcentric.outer(inner: 16, inset: 18), style: .continuous)
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                    )
                )
                .codaConcentricContainer(radius: CodaConcentric.outer(inner: 16, inset: 18))
                .padding(.horizontal, 26)

                HStack(spacing: 12) {
                    Button {
                        player.play(track: track, in: [track], openFull: true)
                        dismiss()
                    } label: {
                        Label("立即播放", systemImage: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(PressScale(scale: 0.96))

                    Button { dismiss() } label: {
                        Text("关闭")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 88, height: 50)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                }
                .padding(.horizontal, 26)

                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct MusicAddNASSheet: View {
    let onSave: (MusicNASConfig) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var kind: MusicSourceKind = .navidrome
    @State private var name = "家庭音乐库"
    @State private var serverURL = "http://192.168.1.10:4533"
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        DSSheet("添加个人 NAS 直连", subtitle: "纯客户端直连，密码仅保存在本机") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach([MusicSourceKind.navidrome, .fnos, .emby], id: \.self) { k in
                            let on = kind == k
                            Button {
                                kind = k
                                if k == .navidrome { serverURL = "http://192.168.1.10:4533" }
                                else if k == .emby { serverURL = "http://192.168.1.10:8096" }
                                else { serverURL = "http://192.168.1.10:5666" }
                            } label: {
                                Text(k.label)
                                    .font(.system(size: 13, weight: on ? .bold : .medium))
                                    .foregroundStyle(on ? CodaTheme.onPrimaryCTA(scheme) : CodaTheme.secondary(scheme))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(Capsule().fill(on ? CodaTheme.primaryCTA(scheme) : CodaTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    field("显示名称", text: $name, placeholder: "如：客厅 Navidrome")
                    field("服务器地址（含端口）", text: $serverURL, placeholder: "http://192.168.x.x:4533")
                    field("用户名", text: $username, placeholder: "登录用户名")
                    field("密码 / Token", text: $password, placeholder: "登录密码或 API Key", secure: true)

                    Button {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cfg = MusicNASConfig(
                            id: UUID().uuidString,
                            kind: kind,
                            name: cleanName.isEmpty ? kind.label : cleanName,
                            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                            password: password.trimmingCharacters(in: .whitespacesAndNewlines),
                            enabled: true
                        )
                        onSave(cfg)
                        dismiss()
                    } label: {
                        Text("保存并直连曲库")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .disabled(serverURL.trimmingCharacters(in: .whitespaces).isEmpty || username.isEmpty)
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
                .padding(20)
            }
        }
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, placeholder: String, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(CodaTheme.secondary(scheme))
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .font(.system(size: 14))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(12)
            .background(CodaTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Equatable subtle ambient cover tint for `MusicHomeView` (Coda's subtle top ambient tint).
struct MusicHomeAmbientBackdrop: View, Equatable {
    let coverURL: String
    let isDark: Bool

    var body: some View {
        CoverBackdrop(url: coverURL)
            .frame(height: 260)
            .opacity(isDark ? 0.16 : 0.06)
            .mask(
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            )
    }
}

import AVFoundation
import MediaPlayer
import UIKit

/// Lock screen / Control Center / Dynamic Island integration for novel audiobooks.
///
/// Both the Legado 有声书 player and plugin `audioPlay` novels attach here so the two surfaces share one
/// now-playing owner (issue #109), and remote commands only act while `AppAudioArbiter` owner is
/// `.novelAudio` (mirroring `MusicPlayerEngine`, so commands never double-fire across surfaces).
@MainActor
final class NovelNowPlaying {
    struct Meta {
        var title: String
        var artist: String
        var album: String
        var artworkURL: String?
        var artworkHeaders: [String: String] = [:]
    }

    struct Actions {
        var play: () -> Void
        var pause: () -> Void
        var next: (() -> Void)?
        var previous: (() -> Void)?
        var seek: ((TimeInterval) -> Void)?
    }

    static let shared = NovelNowPlaying()

    private var token: UUID?
    private var meta = Meta(title: "", artist: "", album: "", artworkURL: nil)
    private var actions = Actions(play: {}, pause: {})
    private var state: () -> (elapsed: Double, duration: Double, isPlaying: Bool) = { (0, 0, false) }
    private var timer: Timer?
    private var installedCommands = false
    private var artwork: MPMediaItemArtwork?
    private var loadedArtworkURL: String?

    private init() {}

    func attach(
        token: UUID,
        meta: Meta,
        state: @escaping () -> (elapsed: Double, duration: Double, isPlaying: Bool),
        actions: Actions
    ) {
        self.token = token
        self.meta = meta
        self.state = state
        self.actions = actions
        installCommandsIfNeeded()
        loadArtwork(url: meta.artworkURL, headers: meta.artworkHeaders)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in NovelNowPlaying.shared.refresh() }
        }
        refresh()
    }

    func updateMeta(token: UUID, meta: Meta) {
        guard self.token == token else { return }
        self.meta = meta
        loadArtwork(url: meta.artworkURL, headers: meta.artworkHeaders)
        refresh()
    }

    func detach(token: UUID) {
        guard self.token == token else { return }
        self.token = nil
        timer?.invalidate()
        timer = nil
        if AppAudioArbiter.shared.canClearNowPlaying(for: .novelAudio) {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    func refresh() {
        guard token != nil else { return }
        let s = state()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: meta.title,
            MPMediaItemPropertyArtist: meta.artist,
            MPMediaItemPropertyAlbumTitle: meta.album,
            MPMediaItemPropertyPlaybackDuration: max(1, s.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, s.elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: s.isPlaying ? 1.0 : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = s.isPlaying ? .playing : .paused
    }

    private func loadArtwork(url: String?, headers: [String: String]) {
        guard let url, !url.isEmpty else {
            artwork = nil
            loadedArtworkURL = nil
            return
        }
        guard url != loadedArtworkURL else { return }
        loadedArtworkURL = url
        artwork = nil
        guard let u = URL(string: url) else { return }
        var request = URLRequest(url: u)
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let image = UIImage(data: data) else { return }
            await MainActor.run {
                guard let self, self.loadedArtworkURL == url else { return }
                self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.refresh()
            }
        }
    }

    private func installCommandsIfNeeded() {
        guard !installedCommands else { return }
        installedCommands = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.isEnabled = true
        c.pauseCommand.isEnabled = true
        c.togglePlayPauseCommand.isEnabled = true
        c.nextTrackCommand.isEnabled = true
        c.previousTrackCommand.isEnabled = true
        c.changePlaybackPositionCommand.isEnabled = true

        c.playCommand.addTarget { _ in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio else { return .commandFailed }
            Task { @MainActor in NovelNowPlaying.shared.actions.play() }
            return .success
        }
        c.pauseCommand.addTarget { _ in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio else { return .commandFailed }
            Task { @MainActor in NovelNowPlaying.shared.actions.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { _ in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio else { return .commandFailed }
            Task { @MainActor in
                let s = NovelNowPlaying.shared.state()
                if s.isPlaying { NovelNowPlaying.shared.actions.pause() } else { NovelNowPlaying.shared.actions.play() }
            }
            return .success
        }
        c.nextTrackCommand.addTarget { _ in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio else { return .commandFailed }
            Task { @MainActor in
                guard let next = NovelNowPlaying.shared.actions.next else { return }
                next()
            }
            return .success
        }
        c.previousTrackCommand.addTarget { _ in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio else { return .commandFailed }
            Task { @MainActor in
                guard let previous = NovelNowPlaying.shared.actions.previous else { return }
                previous()
            }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { event in
            guard AppAudioArbiter.currentOwnerSnapshot == .novelAudio,
                  let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in NovelNowPlaying.shared.actions.seek?(position) }
            return .success
        }
    }
}

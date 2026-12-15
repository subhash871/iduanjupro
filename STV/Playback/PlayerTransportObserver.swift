import AVFoundation
import QuartzCore

/// AVKit's native PiP buttons set AVPlayer.rate directly. Internal load/pause/play commands
/// must not become a second user command when their notifications arrive later.
@MainActor final class PlayerTransportObserver {
    var onRequest: ((Bool) -> Void)?
    var acceptingRequests = false
    private var expectedPaused = true
    /// Monotonic deadline (`CACurrentMediaTime()`) while internal load/play/pause/seek/rate commands
    /// settle across the asynchronous `AVPlayer <-> mediaserverd` IPC boundary. Prevents a delayed
    /// `rateDidChangeNotification` echo from an earlier internal `pause()` / `replaceCurrentItem` from
    /// inverting `expectedPaused` after `play()` and igniting a `pause <-> play` feedback loop.
    private var suppressUntil: CFTimeInterval = 0
    private weak var player: AVPlayer?
    private var observation: NSObjectProtocol?

    func expectPaused(_ paused: Bool) { expectedPaused = paused }

    func suppress(for duration: CFTimeInterval = 0.30) {
        let until = CACurrentMediaTime() + duration
        if until > suppressUntil { suppressUntil = until }
    }

    func bind(_ player: AVPlayer?) {
        if self.player === player { return }
        if let observation { NotificationCenter.default.removeObserver(observation) }
        observation = nil
        self.player = player
        guard let player else { return }
        observation = NotificationCenter.default.addObserver(forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main) { [weak self, weak player] note in
            guard note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? String == AVPlayer.RateDidChangeReason.setRateCalled.rawValue else { return }
            MainActor.assumeIsolated {
                guard let self, let player, self.player === player, self.acceptingRequests else { return }
                guard CACurrentMediaTime() >= self.suppressUntil else { return }
                let paused = player.rate == 0
                // Natural EOF is not the PiP pause button. It must reach onEnded without
                // cancelling the intent that starts the next episode.
                if paused, let item = player.currentItem, item.duration.isNumeric,
                   item.duration.seconds > 0, CMTimeCompare(player.currentTime(), item.duration) >= 0 { return }
                guard paused != self.expectedPaused else { return }
                self.expectedPaused = paused
                self.suppress(for: 0.25)
                self.onRequest?(!paused)
            }
        }
    }

    deinit { if let observation { NotificationCenter.default.removeObserver(observation) } }
}

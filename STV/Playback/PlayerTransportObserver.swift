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
    private var generation = 0
    private var observation: NSObjectProtocol?

    func expectPaused(_ paused: Bool) { expectedPaused = paused }

    func suppress(for duration: CFTimeInterval = 0.30) {
        let until = CACurrentMediaTime() + duration
        if until > suppressUntil { suppressUntil = until }
    }

    func bind(_ player: AVPlayer?) {
        if let player, self.player === player { return }
        generation &+= 1
        if let observation { NotificationCenter.default.removeObserver(observation) }
        observation = nil
        self.player = player
        guard let player else { return }
        let binding = generation
        // AVFoundation can post while the main actor is waiting for teardown.
        observation = NotificationCenter.default.addObserver(
            forName: AVPlayer.rateDidChangeNotification, object: player, queue: nil
        ) { [weak self] note in
            guard let sender = note.object as? AVPlayer,
                  note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? String == AVPlayer.RateDidChangeReason.setRateCalled.rawValue else { return }
            let paused = sender.rate == 0
            let postedAt = CACurrentMediaTime()
            Task { @MainActor [weak self] in
                guard let self, self.generation == binding, let player = self.player,
                      self.acceptingRequests, postedAt >= self.suppressUntil else { return }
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

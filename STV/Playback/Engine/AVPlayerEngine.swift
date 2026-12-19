import AVFoundation
import AVKit
import MediaPlayer
import UIKit

/// The system player: every source shape (incl. the resource-loader AES path and CENC files), the
/// fallback when AetherEngine cannot open an episode.
@MainActor final class AVPlayerEngine: PlayerEngine {
    let kind = PlayerEngineKind.avplayer
    var onFailed: ((Error?) -> Void)?
    var onEnded: (() -> Void)?
    var onPlaybackRequested: ((Bool) -> Void)?
    private let transport = PlayerTransportObserver()

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        // The item can remain ready while a transition has left its actual video rectangle empty.
        var displaysVideo: Bool {
            let rect = playerLayer.videoRect
            return !isHidden && alpha > 0.01 && !bounds.isEmpty && playerLayer.isReadyForDisplay
                && !rect.isEmpty && rect.intersects(bounds)
        }
    }

    let player: AVPlayer = {
        let p = AVPlayer()
        p.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        return p
    }()
    /// Live channels keep AVPlayer's default low-latency buffering; VOD buffers ahead (#110).
    var prefersLowLatency = false
    private let view = Surface()
    var surface: UIView { view }
    private var statusObservation: NSKeyValueObservation?
    private var readyObservation: NSKeyValueObservation?
    private var readyContinuation: CheckedContinuation<Void, Never>?
    private var endObserver: NSObjectProtocol?
    private var powerObservers: [NSObjectProtocol] = []
    private var usesDefaultBuffer = false
    private var mediaResetObserver: NSObjectProtocol?
    private weak var pipController: AVPictureInPictureController?
    private var isPiPActive = false
    private var generation = 0
    private var activeSRConfig = VideoSRConfig()
    var onSRStatsChange: ((VideoSRRuntimeStats) -> Void)?
    private var cachedSRStats = VideoSRRuntimeStats() {
        didSet { if oldValue != cachedSRStats { onSRStatsChange?(cachedSRStats) } }
    }
    private var srTask: Task<Void, Never>?
    private var srParameters: VideoSRParameters?
    private var redrawTask: Task<Void, Never>?
    private var audioGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?
    private(set) var audioTracks: [MediaTrack] = []
    private(set) var subtitleTracks: [MediaTrack] = []
    private(set) var selectedAudio: Int?
    private(set) var selectedSubtitle: Int?

    init() {
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        attachPlayer()
        view.playerLayer.videoGravity = .resizeAspect
        transport.onRequest = { [weak self] playing in
            // Only forward native AVKit Picture-in-Picture overlay button commands; during inline playback
            // lock-screen / headset controls route through `MPRemoteCommandCenter`, so delayed `FigPlayer`
            // rate echoes from rapid seeks and episode transitions must never toggle coordinator state.
            guard let self, self.isPiPActive || self.pipController?.isPictureInPictureActive == true else { return }
            self.onPlaybackRequested?(playing)
        }
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.repairVideoSurface(forceRebind: true) }
        }
    }

    private func attachPlayer() {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        transport.bind(player)
    }

    private var powerConstrained: Bool {
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    private func updateBuffer(_ item: AVPlayerItem) {
        item.preferredForwardBufferDuration = usesDefaultBuffer ? 0 : (powerConstrained ? 6 : 12)
    }

    private func observePowerChanges() {
        guard powerObservers.isEmpty else { return }
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let item = self.player.currentItem else { return }
                    self.updateBuffer(item)
                    self.applySuperResolution(self.activeSRConfig)
                }
            }
            powerObservers.append(token)
        }
    }

    deinit {
        for token in powerObservers { NotificationCenter.default.removeObserver(token) }
        srTask?.cancel()
        redrawTask?.cancel()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let mediaResetObserver { NotificationCenter.default.removeObserver(mediaResetObserver) }
    }

    func supports(_ src: PlaybackCoordinator.Source) -> Bool { true }

    func load(_ src: PlaybackCoordinator.Source, stream: HGStream?, start: Double?, title: String) async throws {
        generation += 1
        let gen = generation
        transport.acceptingRequests = false
        attachPlayer()
        transport.expectPaused(true)
        transport.suppress(for: 0.5)
        statusObservation = nil
        cancelReadyWait()
        player.currentItem?.cancelPendingSeeks()
        guard let item = PlaybackCoordinator.makeItem(src, stream: stream) else { throw URLError(.badURL) }
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        let itemURL: URL? = {
            switch src {
            case .file(let u), .direct(let u), .remote(let u, _): return u
            case .stream(_, let s): return URL(string: s)
            }
        }()
        let detectedContainer = itemURL.map { MediaContainer.of($0, stream: stream) } ?? MediaContainer.from(mime: stream?.format)
        expectsVideo = detectedContainer != .audio
        isHLSItem = detectedContainer == .hls || stream?.kind == .hls || stream?.kind == .hlsAES || (itemURL?.path.lowercased().hasSuffix(".m3u8") == true)
        let resumeStart = start ?? 0
        let isLocalFile = itemURL?.isFileURL == true
        usesDefaultBuffer = isLocalFile || prefersLowLatency
        observePowerChanges()
        updateBuffer(item)
        // Only true local file URLs can safely disable automatic stall waiting; loopback HTTP streams still
        // depend on upstream network delivery and would stall into `.paused` on buffer exhaustion.
        let instantLocalStart = resumeStart <= 0 && isLocalFile
        player.automaticallyWaitsToMinimizeStalling = !instantLocalStart
        loadedStart = resumeStart
        awaitingFirstPlay = resumeStart <= 0
        player.volume = 1.0
        item.nowPlayingInfo = [MPMediaItemPropertyTitle: title]
        audioGroup = nil; legibleGroup = nil; audioTracks = []; subtitleTracks = []; selectedAudio = nil; selectedSubtitle = nil
        resetSuperResolution()
        player.replaceCurrentItem(with: item)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                if item.status == .readyToPlay, self.activeSRConfig.preset != .off {
                    self.applySuperResolution(self.activeSRConfig)
                    return
                }
                guard item.status == .failed else { return }
                #if DEBUG
                let ns = item.error as NSError?
                let under = (ns?.userInfo[NSUnderlyingErrorKey] as? NSError).map { "\($0.domain) \($0.code)" } ?? "-"
                NSLog("%@", "[STV] avplayer item failed \(ns?.domain ?? "-") \(ns?.code ?? 0) under=\(under)")
                #endif
                self.onFailed?(item.error)
            }
        }
        if item.status == .readyToPlay, activeSRConfig.preset != .off { applySuperResolution(activeSRConfig) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == gen else { return }
                self.onEnded?()
            }
        }
        if resumeStart > 0 {
            await waitForReady(item, gen: gen, timeout: 4.0)
            guard generation == gen else { throw CancellationError() }
            if item.status == .failed { throw item.error ?? URLError(.cannotOpenFile) }
            let tol = CMTime(seconds: 0.25, preferredTimescale: 600)
            _ = await item.seek(to: CMTime(seconds: resumeStart, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol)
        }
        guard generation == gen else { throw CancellationError() }
        if item.status == .failed { throw item.error ?? URLError(.cannotOpenFile) }
        transport.suppress(for: 0.35)
        transport.acceptingRequests = true
        Task { [weak self] in await self?.refreshTracks(item) }
    }

    private func waitForReady(_ item: AVPlayerItem, gen: Int, timeout: Double) async {
        guard item.status == .unknown, generation == gen else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            readyContinuation = cont
            readyObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor in
                    guard let self, self.generation == gen, item.status != .unknown else { return }
                    self.cancelReadyWait()
                }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                guard let self, self.generation == gen else { return }
                self.cancelReadyWait()
            }
        }
    }

    private func cancelReadyWait() {
        readyObservation = nil
        if let cont = readyContinuation {
            readyContinuation = nil
            cont.resume()
        }
    }

    /// Set by `load`: the first play of an item starts on the first decodable data instead of waiting until
    /// AVPlayer predicts it can play through (that prediction is what makes slow CDNs sit on a spinner).
    private var awaitingFirstPlay = false
    private var loadedStart = 0.0
    private var expectsVideo = true
    private var isHLSItem = false

    /// AVPlayer only supports normal A/V playback up to 2.0×; above 2.0× HLS either stalls (`canPlayFastForward == false`)
    /// or enters silent I-frame trick play (keyframe slideshow). Clamp when MPV handover is unavailable (e.g. PiP).
    private func safeAVRate(_ rate: Double) -> Float {
        guard rate > 2.0 else { return Float(rate) }
        if isHLSItem { return 2.0 }
        if let item = player.currentItem, item.status == .readyToPlay, !item.canPlayFastForward {
            return 2.0
        }
        return Float(rate)
    }

    func play(rate: Double) {
        let r = safeAVRate(rate)
        transport.expectPaused(false)
        transport.suppress()
        player.defaultRate = r
        if awaitingFirstPlay {
            awaitingFirstPlay = false
            player.playImmediately(atRate: r)
        } else {
            player.play()
        }
    }

    func pause() {
        transport.expectPaused(true)
        transport.suppress()
        player.pause()
    }

    func setRate(_ rate: Double) {
        let r = safeAVRate(rate)
        transport.suppress()
        player.defaultRate = r
        if player.rate != 0 { player.rate = r }
    }

    private var seekingCount = 0

    func seek(to seconds: Double) async {
        guard let item = player.currentItem, item.status != .failed else { return }
        let gen = generation
        seekingCount += 1
        defer { seekingCount = max(0, seekingCount - 1) }
        transport.suppress(for: 0.4)
        player.volume = 1.0
        let tol = CMTime(seconds: 0.15, preferredTimescale: 600)
        _ = await item.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol)
        if generation == gen { transport.suppress(for: 0.25) }
    }

    func stop() {
        transport.bind(nil)
        for token in powerObservers { NotificationCenter.default.removeObserver(token) }
        powerObservers.removeAll()
        seekingCount = 0
        resetSuperResolution()
        transport.acceptingRequests = false
        transport.suppress(for: 0.5)
        generation += 1
        statusObservation = nil
        cancelReadyWait()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        let item = player.currentItem
        if let item, item.videoComposition != nil { item.videoComposition = nil }
        view.playerLayer.player = nil
        guard let item else { return }
        item.cancelPendingSeeks()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    var currentTime: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }
    var duration: Double {
        guard let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 else { return 0 }
        return d
    }
    var bufferedUntil: Double {
        guard let ranges = player.currentItem?.loadedTimeRanges.map(\.timeRangeValue) else { return 0 }
        let t = currentTime
        let r = ranges.first { $0.start.seconds <= t + 1 && ($0.start + $0.duration).seconds >= t } ?? ranges.first
        return r.map { ($0.start + $0.duration).seconds } ?? 0
    }
    /// True when the inline AVPlayerLayer is mounted on screen and must actually display decoded video frames.
    private var requiresVisibleVideoFrame: Bool {
        expectsVideo
            && view.window != nil
            && !isPiPActive
            && pipController?.isPictureInPictureActive != true
            && view.playerLayer.player === player
    }
    var presentationSize: CGSize { player.currentItem?.presentationSize ?? .zero }
    var hasRenderedFrame: Bool {
        guard let item = player.currentItem, item.status == .readyToPlay else { return false }
        guard player.timeControlStatus == .playing else { return false }
        if expectsVideo, item.presentationSize.width <= 0 { return false }
        if requiresVisibleVideoFrame {
            return view.displaysVideo
        }
        if currentTime > loadedStart + 0.05 { return true }
        return view.playerLayer.isReadyForDisplay && (!expectsVideo || item.presentationSize.width > 0)
    }
    var droppedVideoTrack: Bool {
        guard expectsVideo, let item = player.currentItem, item.status == .readyToPlay else { return false }
        guard player.timeControlStatus == .playing else { return false }
        let elapsed = currentTime - loadedStart
        if item.presentationSize.width <= 0 {
            if elapsed > 0.65 { return true }
            if elapsed > 0.35, !item.tracks.isEmpty {
                let hasEnabledVideo = item.tracks.contains { $0.isEnabled && $0.assetTrack?.mediaType == .video }
                if !hasEnabledVideo { return true }
            }
            return false
        }
        // Container metadata declared dimensions (e.g. 4K 3840x2160), yet audio keeps advancing while
        // the visible AVPlayerLayer never became ready to display a single decoded frame.
        if requiresVisibleVideoFrame, !view.playerLayer.isReadyForDisplay, elapsed > 1.2 {
            return true
        }
        return false
    }
    var isVideoSurfaceHealthy: Bool {
        guard expectsVideo, !isPiPActive, pipController?.isPictureInPictureActive != true else { return true }
        guard let item = player.currentItem, item.status == .readyToPlay, player.timeControlStatus == .playing else { return true }
        if view.playerLayer.player !== player { return false }
        if item.presentationSize.width <= 0 { return false }
        if view.window != nil && !view.displaysVideo { return false }
        return true
    }
    func recoverVideoSurface() {
        repairVideoSurface(forceRebind: false)
    }
    private func repairVideoSurface(forceRebind: Bool) {
        guard player.currentItem != nil, !isPiPActive, pipController?.isPictureInPictureActive != true else { return }
        view.isHidden = false
        view.alpha = 1
        view.superview?.setNeedsLayout()
        view.superview?.layoutIfNeeded()
        view.playerLayer.setNeedsLayout()
        view.playerLayer.layoutIfNeeded()
        if !forceRebind, view.playerLayer.player === player, view.displaysVideo { return }
        // Re-binding AVPlayerLayer.player forces CoreMedia's FigVideoLayer compositor to re-attach after
        // Control Center / background / PiP / media-server hiccups without disrupting audio playback.
        view.playerLayer.player = nil
        attachPlayer()
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        view.setNeedsLayout()
        if let item = player.currentItem, item.status == .readyToPlay {
            let now = player.currentTime()
            if now.isNumeric && now.seconds.isFinite && now.seconds > 0 {
                transport.suppress(for: 0.35)
                item.seek(to: now, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
            }
        }
    }
    var isSeeking: Bool { seekingCount > 0 }
    var isWaiting: Bool { player.timeControlStatus == .waitingToPlayAtSpecifiedRate }
    var isPaused: Bool { player.timeControlStatus == .paused }
    var muted: Bool { get { player.isMuted } set { player.isMuted = newValue } }
    var maxRate: Double { 3.0 }
    var fill: Bool = false {
        didSet { view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect }
    }

    // MARK: Super resolution

    var superResolutionStats: VideoSRRuntimeStats { cachedSRStats }

    private func resetSuperResolution(stats: VideoSRRuntimeStats = VideoSRRuntimeStats()) {
        srTask?.cancel()
        srTask = nil
        redrawTask?.cancel()
        redrawTask = nil
        srParameters = nil
        cachedSRStats = stats
    }

    func applySuperResolution(_ config: VideoSRConfig) {
        activeSRConfig = config
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let source = srParameters == nil ? item.presentationSize : cachedSRStats.sourceResolution
        if powerConstrained {
            if srParameters != nil { item.videoComposition = nil }
            var stats = VideoSRRuntimeStats()
            if config.preset != .off, expectsVideo, !isHLSItem {
                stats.sourceResolution = source
                stats.thermalThrottled = true
                stats.isActiveOnCurrentFrame = false
                stats.supportsSplitCompare = false
            }
            resetSuperResolution(stats: stats)
            return
        }
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let drawable = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        let decision = VideoSRShaderManager.shouldActivateSR(
            config: config, sourceSize: source, drawableSize: drawable,
            isHDR: false, thermalState: ProcessInfo.processInfo.thermalState
        )
        guard decision.active, expectsVideo, !isHLSItem else {
            if srParameters != nil { item.videoComposition = nil }
            resetSuperResolution()
            return
        }
        if let parameters = srParameters, item.videoComposition != nil {
            let previous = parameters.snapshot
            if previous.preset == config.preset, previous.debandEnabled == config.debandEnabled,
               previous.deblockEnabled == config.deblockEnabled {
                parameters.snapshot = config
                if previous != config { redrawPausedFrame() }
            } else {
                installComposition(on: item, source: source)
            }
            return
        }
        if cachedSRStats.thermalThrottled { cachedSRStats = VideoSRRuntimeStats() }
        // The pending probe reads the latest config when it completes.
        guard srTask == nil else { return }
        srTask = Task { [weak self] in
            let composable = try? await item.asset.load(.isComposable)
            guard !Task.isCancelled, composable == true else {
                if !Task.isCancelled { self?.srTask = nil }
                return
            }
            let hdrTracks = try? await item.asset.loadTracks(withMediaCharacteristic: .containsHDRVideo)
            guard !Task.isCancelled, let self, self.player.currentItem === item else { return }
            self.srTask = nil
            guard hdrTracks?.isEmpty == true, item.status == .readyToPlay else { return }
            if self.powerConstrained {
                self.applySuperResolution(self.activeSRConfig)
                return
            }
            self.installComposition(on: item, source: source)
        }
    }

    private func installComposition(on item: AVPlayerItem, source: CGSize) {
        let parameters = VideoSRParameters(activeSRConfig)
        VideoSRShaderManager.applyCoreImageFallback(to: item, parameters: parameters)
        var stats = VideoSRRuntimeStats()
        stats.sourceResolution = source
        if let composition = item.videoComposition {
            srParameters = parameters
            stats.activePreset = activeSRConfig.preset
            stats.isActiveOnCurrentFrame = true
            stats.supportsSplitCompare = true
            stats.outputResolution = composition.renderSize
            if source.width > 0, source.height > 0 {
                stats.scaleFactor = Double(min(composition.renderSize.width / source.width, composition.renderSize.height / source.height))
            }
            stats.shaderNames = ["Core Image"]
        }
        cachedSRStats = stats
    }

    func updateSplitComparePosition(_ position: Double) {
        guard position.isFinite else { return }
        activeSRConfig.splitPosition = position
        guard activeSRConfig.splitCompareEnabled, let parameters = srParameters else { return }
        parameters.snapshot = activeSRConfig
        redrawPausedFrame()
    }

    private func redrawPausedFrame() {
        guard isPaused, redrawTask == nil, let item = player.currentItem else { return }
        redrawTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled, let self else { return }
            self.redrawTask = nil
            guard self.player.currentItem === item, self.isPaused, !self.isSeeking,
                  item.status == .readyToPlay, item.currentTime().isNumeric else { return }
            item.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        }
    }

    // MARK: Tracks (AVMediaSelection)

    /// `displayName` is "Unknown language" (in the system's language) for tracks without one.
    private static func title(_ o: AVMediaSelectionOption, _ fallback: String) -> String {
        let tag = o.extendedLanguageTag ?? o.locale?.identifier ?? ""
        let named = o.commonMetadata.contains { $0.commonKey == .commonKeyTitle }
        return (tag.isEmpty || tag == "und") && !named ? fallback : o.displayName(with: Locale(identifier: "zh-Hans"))
    }

    private func refreshTracks(_ item: AVPlayerItem) async {
        let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        guard player.currentItem === item else { return }
        if let g = audible {
            audioGroup = g
            audioTracks = g.options.enumerated().map { MediaTrack(id: $0.offset, title: Self.title($0.element, "音轨 \($0.offset + 1)"), language: $0.element.extendedLanguageTag) }
            selectedAudio = item.currentMediaSelection.selectedMediaOption(in: g).flatMap { g.options.firstIndex(of: $0) }
        }
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard player.currentItem === item else { return }
        if let g = legible {
            legibleGroup = g
            subtitleTracks = g.options.enumerated().map { MediaTrack(id: $0.offset, title: Self.title($0.element, "字幕 \($0.offset + 1)"), language: $0.element.extendedLanguageTag) }
            selectedSubtitle = item.currentMediaSelection.selectedMediaOption(in: g).flatMap { g.options.firstIndex(of: $0) }
        }
    }

    func selectAudio(_ id: Int) {
        guard let item = player.currentItem, let g = audioGroup, g.options.indices.contains(id) else { return }
        item.select(g.options[id], in: g); selectedAudio = id
    }

    func selectSubtitle(_ id: Int?) {
        guard let item = player.currentItem, let g = legibleGroup else { return }
        if let id, g.options.indices.contains(id) { item.select(g.options[id], in: g); selectedSubtitle = id }
        else { item.select(nil, in: g); selectedSubtitle = nil }
    }

    var subtitleText: String? { nil }   // AVPlayer renders legible output itself

    func tech(stream: HGStream?) async -> PlayerTech {
        guard let item = player.currentItem else { return PlayerTech() }
        var t = await PlayerTech.read(item, stream: stream)
        t.engine = kind.short
        t.srSummary = cachedSRStats.statusSummary
        if audioGroup == nil, legibleGroup == nil, let item = player.currentItem { await refreshTracks(item) }
        return t
    }

    var avPlayer: AVPlayer? { player }
    var pipIdentity: ObjectIdentifier? { ObjectIdentifier(view.playerLayer) }
    func makePiPController() -> AVPictureInPictureController? {
        let controller = AVPictureInPictureController(playerLayer: view.playerLayer)
        pipController = controller
        return controller
    }
    func setPiPActive(_ active: Bool) {
        isPiPActive = active
        if !active { transport.suppress() }
    }
    func setBackgroundAudioOnly(_ enabled: Bool) {
        if enabled {
            if !isPiPActive && view.playerLayer.player != nil {
                view.playerLayer.player = nil
            }
        } else {
            if view.playerLayer.player !== player {
                view.playerLayer.player = player
            }
        }
    }
    var routeLabel: String { "AVPlayer" }
}

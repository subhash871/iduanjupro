import AVFoundation
import AVKit
import MediaPlayer
import Combine
import UIKit
import os

/// Drives every player in the app (short drama, long video, TVBox 点播 / 直播, video books): one playback core at a time
/// (picked per media, the other one as fallback: see `PlayerEngineSettings.order`), per-episode prepared sources,
/// automatic failover across cores / streams / lines, neighbour preloading, resume and local progress persistence.
@MainActor
final class PlaybackCoordinator: NSObject, @preconcurrency AVPictureInPictureControllerDelegate, ObservableObject {
    /// `.remote`: upstream MP4 played by AVFoundation directly (proxy fallback).
    enum Source { case file(URL), stream(HLSPlayback, String), direct(URL), remote(URL, [String: String]) }

    static func mp4AssetOptions(headers: [String: String] = [:]) -> [String: Any]? {
        var o: [String: Any] = [:]
        if #available(iOS 17.0, *) { o[AVURLAssetOverrideMIMETypeKey] = "video/mp4" }
        if !headers.isEmpty { o["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        return o.isEmpty ? nil : o
    }

    /// AVPlayerItem for a source. Progressive MP4s get an explicit out-of-band MIME type so AVFoundation
    /// never has to guess the container from an extensionless / query-string URL.
    static func makeItem(_ src: Source, stream: HGStream? = nil) -> AVPlayerItem? {
        let item: AVPlayerItem?
        switch src {
        case .file(let u): item = AVPlayerItem(url: u)
        case .direct(let u):
            let mp4 = u.path.hasSuffix(".mp4") || u.path.hasPrefix("/tg/")
            item = AVPlayerItem(asset: AVURLAsset(url: u, options: mp4 ? mp4AssetOptions() : nil))
        case .remote(let u, let headers):
            var o: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
            // The MIME override must match the media: forcing "video/mp4" on a playlist made every HLS address fail here.
            let container = MediaContainer.of(u, stream: stream)
            if #available(iOS 17.0, *), let mime = container.mime, container != .hls || MediaContainer.from(url: u) != .hls {
                o[AVURLAssetOverrideMIMETypeKey] = mime
            }
            item = AVPlayerItem(asset: AVURLAsset(url: u, options: o.isEmpty ? nil : o))
        case .stream(let loader, let url):
            item = loader.makeAsset(url: url).map { AVPlayerItem(asset: $0) }
        }
        item?.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    /// A loopback-proxied item that failed gets one retry straight from the CDN (fresh resolve → fresh token).
    static func canBypassProxy(_ src: Source?, stream: HGStream?) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["STV_NO_FALLBACK"] == "1" { return false }
        #endif
        guard case .direct(let u)? = src, u.host == "127.0.0.1", let stream else { return false }
        return !stream.url.hasPrefix("tdfile://") && !stream.url.hasPrefix("file://") && LocalHLSProxy.token(of: stream.url) == nil
    }

    /// True when the source points to a local loopback server (`127.0.0.1` / `localhost`).
    static func isLoopback(_ src: Source) -> Bool {
        let host: String? = {
            switch src {
            case .direct(let u), .remote(let u, _): return u.host?.lowercased()
            case .stream(_, let s): return URL(string: s)?.host?.lowercased()
            case .file: return nil
            }
        }()
        return host == "127.0.0.1" || host == "localhost"
    }

    /// User-facing failure text with the AVFoundation code (so a device report pins the cause).
    static func failureText(_ e: Error?) -> String {
        guard let e else { return "播放失败，请重试" }
        if let mpvErr = e as? MPVPlayerEngine.Failure {
            return mpvErr.localizedDescription
        }
        let ns = e as NSError
        let under = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).map { " / \($0.code)" } ?? ""
        if let plain = plainText(ns) {
            return "\(plain)（\(ns.code)\(under)）"
        }
        if ns.code == 0 && under.isEmpty {
            return ns.localizedDescription
        }
        return "\(ns.localizedDescription)（\(ns.code)\(under)）"
    }

    /// The system's wording follows the device language and is often just "The operation couldn't be completed".
    static func plainText(_ ns: NSError) -> String? {
        let source = ns.domain == NSURLErrorDomain ? ns : (ns.userInfo[NSUnderlyingErrorKey] as? NSError) ?? ns
        switch (source.domain, source.code) {
        case (NSURLErrorDomain, NSURLErrorTimedOut): return "连接超时"
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet): return "没有网络连接"
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed): return "找不到片源服务器"
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost): return "片源服务器连接失败"
        case (NSURLErrorDomain, NSURLErrorFileDoesNotExist), ("CoreMediaErrorDomain", -12938): return "片源已失效"
        case (NSURLErrorDomain, NSURLErrorNoPermissionsToReadFile), ("CoreMediaErrorDomain", -12660): return "片源拒绝访问"
        case (NSURLErrorDomain, NSURLErrorCannotOpenFile), (AVFoundationErrorDomain, AVError.Code.fileFormatNotRecognized.rawValue): return "无法打开这个片源"
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed), (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted): return "片源证书无效"
        case (NSURLErrorDomain, _): return "网络请求失败"
        case (AVFoundationErrorDomain, AVError.Code.decodeFailed.rawValue), (AVFoundationErrorDomain, AVError.Code.decoderNotFound.rawValue): return "设备无法解码这个片源"
        case (AVFoundationErrorDomain, _): return "系统播放器无法播放这个片源"
        default: return nil
        }
    }

    static let rateSteps: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    let series: HGSeries
    var prefersPortraitVideo: Bool {
        series.orientation == "portrait" || (!series.source.isLongVideo && series.orientation != "landscape")
    }
    @Published var detail: HGSeriesDetail?
    @Published var current: Int?
    @Published var readyIndex: Int?
    @Published var errors: [Int: String] = [:]
    /// Set when an episode failed on a Cloudflare interstitial (player shows 去验证).
    @Published var verifyTargets: [Int: VerifyTarget] = [:]
    @Published var streams: [Int: [HGStream]] = [:]
    @Published var chosen: [Int: HGStream] = [:]
    /// 4 Hz state: observed only by the views that draw it (see `PlaybackClock`).
    let clock = PlaybackClock()
    let telemetry = PlaybackTelemetry()
    var time: Double { clock.sample.time }
    var duration: Double { clock.sample.duration }
    var bufferedUntil: Double { clock.sample.bufferedUntil }
    /// User intent survives buffering, episode replacement and system interruptions.
    @Published var wantsPlayback = true
    @Published var transportPaused = false
    var paused: Bool { !wantsPlayback || interrupted || transportPaused || current.flatMap { errors[$0] } != nil }
    /// Active playback rate (persisted across sessions; 1.0 default). Locked rate persists after speed-gesture ends.
    @Published var playbackRate: Double = {
        let saved = UserDefaults.standard.double(forKey: "stv.player.rate")
        return saved > 0 ? PlaybackCoordinator.nearestStep(saved) : 1.0
    }()
    /// Non-nil when user locked a non-1x rate via speed gesture or speed panel.
    @Published var lockedRate: Double? = {
        let saved = UserDefaults.standard.double(forKey: "stv.player.rate")
        let r = saved > 0 ? PlaybackCoordinator.nearestStep(saved) : 1.0
        return r == 1.0 ? nil : r
    }()
    /// 0 = off, -1 = pause after current episode, >0 = countdown minutes.
    @Published var sleepMode: Int = 0
    var sleepTimerTask: Task<Void, Never>?
    var mediaPrefetchTask: Task<Void, Never>?
    var onSleepTriggered: ((String) -> Void)?
    @Published var pipPossible = false
    /// Design v3 chrome: rendered video size, audio / subtitle options, auto-advance.
    @Published var videoSize: CGSize = .zero
    /// Full readout lives in `telemetry.tech`; these two change rarely and drive chrome.
    var tech: PlayerTech? { telemetry.tech }
    @Published var resolutionLabel = ""
    @Published var nativeHDR = false
    @Published var audioOptions: [MediaTrack] = []
    @Published var subtitleOptions: [MediaTrack] = []
    @Published var audioSelected: Int?
    @Published var subtitleSelected: Int?
    /// External subtitles of the current stream (drawn by the host, listed after the embedded tracks).
    var externalSubtitles = ExternalSubtitles()
    /// Core playing the current episode (the view mounts its surface).
    @Published var engineKind: PlayerEngineKind = .avplayer
    @Published var srConfig: VideoSRConfig = VideoSRSettings.shared.config
    var srSaveTask: Task<Void, Never>?
    var pendingSRNotice: UUID?
    @Published var srStats: VideoSRRuntimeStats = VideoSRRuntimeStats()
    @Published var muted = false
    @Published var autoNext: Bool = UserDefaults.standard.object(forKey: "stv.player.autoNext") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoNext, forKey: "stv.player.autoNext") }
    }
    /// 播完连刷推荐: auto-recommend and continue into the next drama after the finale ends.
    @Published var autoNextDrama: Bool = UserDefaults.standard.object(forKey: "stv.player.autoNextDrama") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoNextDrama, forKey: "stv.player.autoNextDrama") }
    }
    /// True once the final episode finished playing with `autoNextDrama` enabled (triggers countdown card).
    @Published var finaleEnded = false
    func clearFinale() { if finaleEnded { finaleEnded = false } }
    let thumbnails = PlayerThumbnailer()
    /// 播放线路 (multi-line titles). `episodes` is the chosen line's list.
    @Published var lineIndex = 0
    var lines: [HGPlayLine] { detail?.lines ?? [] }
    /// `episodes` are live channels.
    var channelList: Bool { detail?.isLive == true }
    /// 回看: the finished programme being played instead of the live signal.
    @Published var replay: LiveProgram?
    /// Live signal on screen: no timeline, no speed.
    var isLive: Bool { channelList && replay == nil }
    /// Effective playback rate sent to the core: live streams always run at 1.0× without clobbering VOD speed preference.
    var effectiveRate: Double { isLive ? 1.0 : min(playbackRate, engine.maxRate) }
    /// Short non-blocking message (automatic failover); the page shows it as an OSD.
    @Published var notice: String?
    /// 弹幕 address delivered by the source for an episode (TVBox).
    @Published var danmakuURL: [Int: String] = [:]
    /// LAN policy of the stream on screen, for what comes with it.
    var streamLan: Bool? { current.flatMap { chosen[$0]?.lan } }
    #if DEBUG
    /// Screenshot hook: frozen drag fraction (STV_SCRUB_DEMO), shared by whichever bar instance is on screen.
    @Published var scrubDemo: Double?
    #endif
    var lastTech = Date.distantPast
    var prefetchTokens: [Int: String] = [:]
    /// Episodes whose proxied playback failed once → played straight from the CDN.
    var bypassProxy: Set<Int> = []
    var lastPrefetchPoll = Date.distantPast

    let av: AVPlayerEngine
    var mpvInstance: MPVPlayerEngine?
    var mpvInitAttempted = false
    var mpv: MPVPlayerEngine? {
        if !mpvInitAttempted {
            mpvInitAttempted = true
            do { mpvInstance = try MPVPlayerEngine(prefersPortraitVideo: prefersPortraitVideo) } catch {
                #if DEBUG
                NSLog("%@", "[STV] MPVKit unavailable: \(error)")
                #endif
            }
        }
        return mpvInstance
    }
    var engine: PlayerEngine
    /// What has already been tried for an episode. Reset when the user picks something by hand.
    struct Attempts {
        var engines: Set<PlayerEngineKind> = []
        var streams: Set<String> = []
        var lines: Set<Int> = []
        var switches = 0
        /// Every failure counts, so a source that plays a frame and dies again cannot loop between cores forever.
        var failures = 0
    }
    static let maxFailures = 6
    var attempts: [Int: Attempts] = [:]
    static let maxAutoSwitches = 3
    /// Container found by reading the first bytes of an address that does not say what it is.
    var probed: [String: MediaContainer] = [:]
    var openedSource: Source?
    var openedContainer: MediaContainer = .unknown
    var watchdog: Task<Void, Never>?
    /// True once the current item has actually rendered a frame or begun advancing playback
    /// (not merely loaded playlist metadata / duration).
    @Published var hasFirstFrame = false
    var startPosition = 0.0
    /// Position to keep when the same episode is reopened from another 线路.
    var carryPosition: (index: Int, seconds: Double)?
    /// When the streams of an episode were resolved: addresses of dynamic sources expire.
    var resolvedAt: [Int: Date] = [:]
    static let addressLifetime: TimeInterval = 180
    /// When the current episode was opened (automatic retries not counted).
    var openedAt = Date.distantPast
    /// Per-attempt clock, independent of the address refresh window spanning retries.
    var cdnOpenStartedAt: CFTimeInterval?
    /// Stream to pick again after a fresh resolve.
    var wanted: [Int: String] = [:]
    /// Seconds played without a stall since the item opened.
    var steady = 0.0
    /// Consecutive seconds where audio/clock kept advancing while the inline video surface reported unhealthy (black screen).
    var blackScreenSeconds = 0.0
    var surfaceRecoveryAttempted = false
    /// Where a file stopped long before its end.
    var earlyEnd: (index: Int, at: Double)?
    var nextPrepared = false
    /// A seek in flight: ticks keep showing the target until the core settles there, so the knob never snaps back to 0.
    var seekHold: (target: Double, until: CFTimeInterval, hardUntil: CFTimeInterval)?
    /// Serialized seek loop so rapid scrubber taps coalesce cleanly instead of firing overlapping core seeks.
    var seekTask: Task<Void, Never>?
    var seekTaskID: UUID?
    var pendingSeekTarget: Double?
    var pipIdentity: ObjectIdentifier?
    var timer: Timer?
    var sharedCommandsRegistered = false
    /// Aspect fill (view toggle) applied to whichever core is mounted.
    var fill = false { didSet { engine.fill = fill } }
    /// Current playhead of the active core (danmaku clock).
    /// The core's clock only moves ~5×/s (Aether publishes at ~10 Hz), so drawing straight from it makes
    /// scrolling comments step. Between core ticks this extrapolates with wall time at the playback rate;
    /// a jump (seek, stall, new episode) re-anchors immediately, small drift is pulled in gently.
    var playhead: Double {
        let raw = engine.currentTime, now = CACurrentMediaTime()
        if let hold = seekHold {
            let inFlight = seekTask != nil || pendingSeekTarget != nil || engine.isSeeking || engine.isWaiting
            if now <= hold.hardUntil && (inFlight || (now <= hold.until && abs(raw - hold.target) >= 1.5)) {
                clockAnchor = (hold.target, now, raw)
                return hold.target
            }
        }
        let stalled = paused || waitingForMedia || !hasFirstFrame || readyIndex == nil || engine.isWaiting || engine.isPaused
        let rate = stalled ? 0 : effectiveRate
        guard let a = clockAnchor else { clockAnchor = (raw, now, raw); return raw }
        if raw != a.raw {
            var est = a.time + (now - a.at) * rate
            // New core sample: snap if far off, otherwise ease towards it so motion stays continuous.
            if abs(raw - est) > 0.35 { est = raw } else { est += (raw - est) * 0.25 }
            clockAnchor = (est, now, raw)
            return est
        }
        if rate == 0 {
            clockAnchor = (a.time, now, raw)
            return a.time
        }
        // Hold gentle lead <= +0.35s while awaiting the next core sample instead of snapping back on a 0.6s sawtooth.
        return min(raw + 0.35, a.time + (now - a.at) * rate)
    }
    var clockAnchor: (time: Double, at: CFTimeInterval, raw: Double)?
    var prepared: [Int: Source] = [:]
    var tasks: [Int: Task<Source, Error>] = [:]
    var observer: Any?
    var endObserver: NSObjectProtocol?
    private static let exitLog = Logger(subsystem: "com.iduanju.stv", category: "ExitTrace")
    private(set) var exiting = false
    var isExitingOrTornDown: Bool { exiting || teardownCompleted }
    var teardownCompleted = false
    var lastSave = Date.distantPast
    var activation = UUID()
    var pip: AVPictureInPictureController?
    var pipObservation: NSKeyValueObservation?
    var itemObservation: NSKeyValueObservation?
    var statusObservation: NSKeyValueObservation?
    @Published var waitingForMedia = false
    var audioObservers: [NSObjectProtocol] = []
    @Published var pipActive = false
    @Published var pipError: String?
    @Published var restoringPiP = false
    /// Short post-PiP-stop grace window so a late AVKit `rate = 0` notification right after restore cannot pause playback.
    var pipRestoreGraceUntil: Date = .distantPast
    /// True if `didEnterBackground()` auto-paused before an automatic PiP start callback arrived.
    var pausedByBackground = false
    var backgrounded = false
    @Published var interrupted = false
    var recoverInterruptedTransport = false
    var audioSessionActive = false
    /// Active coordinators currently owning the shared `AVAudioSession` so an exiting player's `onDisappear`
    /// teardown cannot deactivate the session out from under a newly mounted player.
    static var activeAudioOwners: Set<ObjectIdentifier> = []
    /// Serializes `AVAudioSession` activation/deactivation off MainActor so exiting the player never stalls on `mediaserverd` IPC.
    private static let audioSessionQueue = DispatchQueue(label: "stv.player.audioSession", qos: .userInitiated)
    private static let audioSessionLock = NSLock()
    private nonisolated(unsafe) static var _audioSessionGen: UInt64 = 0
    private nonisolated(unsafe) static var _audioSessionWantActive = false

    private nonisolated static func updateAudioSessionIntent(active: Bool) -> UInt64 {
        audioSessionLock.lock()
        _audioSessionWantActive = active
        _audioSessionGen &+= 1
        let gen = _audioSessionGen
        audioSessionLock.unlock()
        return gen
    }

    private nonisolated static func audioSessionSnapshot() -> (gen: UInt64, wantActive: Bool) {
        audioSessionLock.lock()
        let snap = (_audioSessionGen, _audioSessionWantActive)
        audioSessionLock.unlock()
        return snap
    }
    var continuePiP = false
    let suppliedEngine: PlayerEngine?
    let sourceResolver: ((Int) async throws -> Source)?
    var lastAdvanceWasAuto = false
    @Published var heldFrame: (image: UIImage, index: Int)?
    @Published var firstFrames: [Int: UIImage] = [:]

    init(series: HGSeries, engine: PlayerEngine? = nil, resolve: ((Int) async throws -> Source)? = nil) {
        self.series = series
        self.suppliedEngine = engine
        self.sourceResolver = resolve
        let a = AVPlayerEngine()
        self.av = a
        self.engine = engine ?? a
        super.init()
        let preferred = PlayerEngineSettings.preferred
        if suppliedEngine == nil,
           preferred == .mpv || (preferred == .auto && PlayerEngineSettings.shouldPreferMPVForSuperResolution(srConfig)),
           let m = try? MPVPlayerEngine(prefersPortraitVideo: prefersPortraitVideo) {
            mpvInitAttempted = true
            mpvInstance = m
            self.engine = m
        }
        if engineKind != self.engine.kind { engineKind = self.engine.kind }
        bindSRStats(self.engine)
        self.engine.applySuperResolution(srConfig)
        let stats = self.engine.superResolutionStats
        if srStats != stats { srStats = stats }
    }

    func start() {
        guard observer == nil else { return }
        teardownCompleted = false
        exiting = false
        bindSRStats(engine)
        // Do not create MPNowPlayingSession for AVPlayer: on iOS 16.1 its deallocation leaves
        // a stale KVO observance on the player, which can trap in AVPlayer's later rate callback.
        // Shared remote commands and MPNowPlayingInfoCenter.default() serve both engines.
        #if DEBUG
        // UI tests: an interruption that never ends (STV_FAKE_INTERRUPT=<seconds after start>).
        if let s = ProcessInfo.processInfo.environment["STV_FAKE_INTERRUPT"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
                self?.engine.pause()
                NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                    userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
            }
        }
        #endif
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                MainActor.assumeIsolated { self?.setPaused(true) }
            }
        })
        bindTransportRequests(engine)
        observer = NSObject()
        startTimer()
        registerSharedCommands()
    }

    func startTimer() {
        guard !isExitingOrTornDown else { return }
        let interval: TimeInterval
        if seekHold != nil || seekTask != nil {
            interval = 0.25
        } else if backgrounded || paused || readyIndex == nil {
            interval = 1
        } else {
            let info = ProcessInfo.processInfo
            let constrained = info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            interval = constrained ? 0.5 : 0.25
        }
        guard timer?.timeInterval != interval else { return }
        pauseTimer()
        let t = Timer(fire: Date().addingTimeInterval(interval), interval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.tick()
                // Re-evaluate power and transport changes only if tick did not stop polling.
                if self.timer === timer { self.startTimer() }
            }
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func pauseTimer() {
        timer?.invalidate()
        timer = nil
    }

    func setPrefetchPaused(_ paused: Bool) {
        for tok in prefetchTokens.values {
            LocalHLSProxy.shared.setPaused(tok, paused)
        }
    }

    /// Lock-screen / headset commands for either playback core.
    func registerSharedCommands() {
        guard !sharedCommandsRegistered else { return }
        sharedCommandsRegistered = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget(self, action: #selector(remotePlay))
        c.pauseCommand.addTarget(self, action: #selector(remotePause))
        c.togglePlayPauseCommand.addTarget(self, action: #selector(remoteToggle))
    }

    func publishNowPlaying() {
        guard AppAudioArbiter.shared.canClearNowPlaying(for: .video), let i = readyIndex, episodes.indices.contains(i) else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: detail?.title ?? series.title,
            MPMediaItemPropertyAlbumTitle: series.source.isLongVideo ? series.source.label : "第\(episodes[i].ep)集",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : effectiveRate,
        ]
    }

    func activateAudioSession() {
        Self.activeAudioOwners.insert(ObjectIdentifier(self))
        AppAudioArbiter.shared.videoHooks = AppAudioArbiter.VideoHooks(pauseForMusicTakeover: { [weak self] in
            self?.setPaused(true)
        })
        AppAudioArbiter.shared.claim(.video)
        requestVideoAudioSession()
    }

    func requestVideoAudioSession(force: Bool = false) {
        guard !isExitingOrTornDown, force || !audioSessionActive else { return }
        audioSessionActive = true
        let gen = Self.updateAudioSessionIntent(active: true)
        Self.audioSessionQueue.async {
            let snap = Self.audioSessionSnapshot()
            guard snap.gen == gen, snap.wantActive, AppAudioArbiter.currentOwnerSnapshot == .video else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
                guard Self.audioSessionSnapshot().gen == gen, AppAudioArbiter.currentOwnerSnapshot == .video else { return }
                try session.setActive(true)
            } catch {
                // Best-effort; playback still works without background continuity.
            }
        }
    }

    // Quiesce playback before dismissal. Leave engine and system cleanup for the next turn.
    func prepareForImmediateExit() {
        guard !exiting && !teardownCompleted else { return }
        exiting = true
        activation = UUID()
        seekTask?.cancel()
        seekTask = nil
        seekTaskID = nil
        pendingSeekTarget = nil
        watchdog?.cancel()
        watchdog = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        mediaPrefetchTask?.cancel()
        mediaPrefetchTask = nil
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        pauseTimer()
        onSleepTriggered = nil
        engine.onPlaybackRequested = nil
        disconnectSRStats()
        pendingSRNotice = nil
        save(force: true)
        LibraryStore.shared.publishAndSaveAsync()
        releasePrefetchTokens()
        Self.exitLog.notice("EXIT_PHASE1_DONE engine=\(self.engineKind.rawValue, privacy: .public) sr=\(self.srConfig.preset.rawValue, privacy: .public) container=\(String(describing: self.openedContainer), privacy: .public)")
    }

    private func disconnectSRStats() {
        engine.onSRStatsChange = nil
        av.onSRStatsChange = nil
        mpvInstance?.onSRStatsChange = nil
    }

    private func releasePrefetchTokens() {
        prefetchTokens.values.forEach { LocalHLSProxy.shared.release($0) }
        prefetchTokens.removeAll()
    }

    func teardown() {
        guard !teardownCompleted else { return }
        prepareForImmediateExit()
        teardownCompleted = true
        releasePrefetchTokens()
        disconnectSRStats()
        if sleepMode != 0 { sleepMode = 0 }
        pip?.delegate = nil
        pipObservation = nil
        statusObservation = nil
        itemObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        audioObservers.forEach(NotificationCenter.default.removeObserver)
        audioObservers.removeAll()
        observer = nil
        engine.onPlaybackRequested = nil
        suppliedEngine?.stop()
        Self.exitLog.debug("EXIT_BEGIN av.stop")
        av.stop()
        Self.exitLog.debug("EXIT_END av.stop")
        Self.exitLog.debug("EXIT_BEGIN mpv.shutdown")
        mpvInstance?.shutdown()
        mpvInstance = nil
        Self.exitLog.debug("EXIT_END mpv.shutdown")
        Self.exitLog.debug("EXIT_BEGIN remoteCommands")
        if sharedCommandsRegistered {
            let c = MPRemoteCommandCenter.shared()
            [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand].forEach { $0.removeTarget(self) }
            sharedCommandsRegistered = false
            if AppAudioArbiter.shared.canClearNowPlaying(for: .video) {
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            }
        }
        Self.exitLog.debug("EXIT_END remoteCommands")
        Self.exitLog.debug("EXIT_BEGIN pip")
        if pip?.isPictureInPictureActive == true {
            pip?.stopPictureInPicture()
        }
        pip = nil
        pipIdentity = nil
        if pipActive { pipActive = false }
        if pipPossible { pipPossible = false }
        Self.exitLog.debug("EXIT_END pip")
        if readyIndex != nil { readyIndex = nil }
        openedSource = nil
        openedContainer = .unknown
        if hasFirstFrame { hasFirstFrame = false }
        if waitingForMedia { waitingForMedia = false }
        if current != nil { current = nil }
        if finaleEnded { finaleEnded = false }
        backgrounded = false
        if interrupted { interrupted = false }
        recoverInterruptedTransport = false
        continuePiP = false
        prepared.removeAll()
        if !firstFrames.isEmpty { firstFrames.removeAll() }
        Self.exitLog.debug("EXIT_BEGIN thumbnails")
        thumbnails.attach(nil)
        Self.exitLog.debug("EXIT_END thumbnails")
        if telemetry.prebuffer != nil { telemetry.prebuffer = nil }
        externalSubtitles.clear()
        Self.exitLog.debug("EXIT_BEGIN audioRelease")
        let removedOwner = Self.activeAudioOwners.remove(ObjectIdentifier(self)) != nil
        if removedOwner && Self.activeAudioOwners.isEmpty {
            AppAudioArbiter.shared.release(.video)
        }
        if audioSessionActive {
            audioSessionActive = false
            if Self.activeAudioOwners.isEmpty && AppAudioArbiter.shared.activeOwner == .none {
                let gen = Self.updateAudioSessionIntent(active: false)
                Self.audioSessionQueue.async {
                    let snap = Self.audioSessionSnapshot()
                    guard snap.gen == gen,
                          !snap.wantActive,
                          AppAudioArbiter.currentOwnerSnapshot == .none else { return }
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
        }
        Self.exitLog.debug("EXIT_END audioRelease")
    }

    var episodes: [HGEpisode] {
        guard let d = detail else { return [] }
        return d.lines.indices.contains(lineIndex) ? d.lines[lineIndex].episodes : d.episodes
    }

    /// Index of the line to open first: the one picked on the detail page / last time, else the default.
    func adoptPreferredLine() {
        guard lines.count > 1 else { return }
        let want = PlayLinePrefs.preferred(series)
        if let want, let i = lines.firstIndex(where: { $0.id == want || $0.name == want }) {
            if lineIndex != i { lineIndex = i }
            return
        }
        // `detail.episodes` is the default line.
        if let i = lines.firstIndex(where: { $0.episodes == detail?.episodes }), lineIndex != i { lineIndex = i }
    }

    /// 回看: plays a finished programme of the current channel (with a normal timeline).
    func playReplay(_ p: LiveProgram, video: HGResolvedVideo) {
        guard channelList, let i = current, let first = video.streams.first else {
            if notice != "这个频道不支持回看" { notice = "这个频道不支持回看" }
            return
        }
        if replay != p { replay = p }
        attempts[i] = nil
        reopen(i, streams: video.streams, chosen: first)
        let message = "回看：\(p.title)"
        if notice != message { notice = message }
    }

    func backToLive() {
        guard replay != nil, let i = current else { return }
        replay = nil
        attempts[i] = nil
        reopen(i, streams: nil, chosen: nil)
    }

    func reopen(_ i: Int, streams list: [HGStream]?, chosen stream: HGStream?) {
        if let tok = prefetchTokens.removeValue(forKey: i) { LocalHLSProxy.shared.release(tok) }
        tasks.removeValue(forKey: i)?.cancel()
        prepared[i] = nil
        resolvedAt[i] = nil
        wanted[i] = nil
        if streams[i] != list { streams[i] = list }
        if chosen[i] != stream { chosen[i] = stream }
        if readyIndex != nil { readyIndex = nil }
        if hasFirstFrame { hasFirstFrame = false }
        if !wantsPlayback { wantsPlayback = true }
        activate(i)
    }

    /// Switches 线路, keeping the episode (by position, or by title when the lists differ) and the playhead.
    func selectLine(_ index: Int, automatic: Bool = false) {
        guard lines.indices.contains(index), index != lineIndex || automatic else { return }
        let old = episodes
        let i = current ?? 0
        save(force: true)
        let target = lines[index].episodes
        guard !target.isEmpty else { return }
        var next = min(i, target.count - 1)
        if old.indices.contains(i), target.count != old.count,
           let same = target.firstIndex(where: { $0.title == old[i].title }) { next = same }
        if !automatic {
            attempts.removeAll()
            PlayLinePrefs.set(lines[index].id, for: series)
        }
        if hasFirstFrame, !isLive { carryPosition = (next, seekHold?.target ?? engine.currentTime) }
        if readyIndex != nil { readyIndex = nil }
        if hasFirstFrame { hasFirstFrame = false }
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        prefetchTokens.values.forEach { LocalHLSProxy.shared.release($0) }
        prefetchTokens.removeAll()
        prepared.removeAll()
        if !streams.isEmpty { streams.removeAll() }
        if !chosen.isEmpty { chosen.removeAll() }
        if !errors.isEmpty { errors.removeAll() }
        if !verifyTargets.isEmpty { verifyTargets.removeAll() }
        if !firstFrames.isEmpty { firstFrames.removeAll() }
        if !danmakuURL.isEmpty { danmakuURL.removeAll() }
        resolvedAt.removeAll(); wanted.removeAll()
        bypassProxy.removeAll()
        if lineIndex != index { lineIndex = index }
        if next != i { attempts[next] = attempts.removeValue(forKey: i) }
        if current != next { current = next }
        if !wantsPlayback { wantsPlayback = true }
        activate(next)
    }

}

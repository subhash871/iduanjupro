import AVFoundation
import AVKit
import Libmpv
import Metal
import QuartzCore
import UIKit

/// Track a new frame on each resize. On device, wait for an actual Metal presentation.
final class MPVFrameMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var requested: UInt64 = 0
    private var confirmed: UInt64 = 0
    private var requestedAt: CFTimeInterval = 0

    func request(at time: CFTimeInterval = CACurrentMediaTime()) {
        lock.withLock {
            requested &+= 1
            requestedAt = time
        }
    }

    var pending: UInt64? { lock.withLock { requested == confirmed ? nil : requested } }
    var lastConfirmation: UInt64 { lock.withLock { confirmed } }

    func confirm(_ revision: UInt64) {
        lock.withLock { confirmed = max(confirmed, revision) }
    }

    func isStale(at time: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        // Only enforce the deadline on a display that has already reported a presentation.
        lock.withLock { confirmed > 0 && requested != confirmed && time - requestedAt > 1 }
    }
}

/// Metal-backed video host for libmpv (`vo=gpu-next` + `gpu-api=vulkan` via MoltenVK).
/// Enables EDR/HDR output so libplacebo + libdovi can drive Dolby Vision and HDR10 natively on iOS 16+.
final class MPVMetalLayer: CAMetalLayer {
    let frames = MPVFrameMonitor()

    override func nextDrawable() -> (any CAMetalDrawable)? {
        let revision = frames.pending
        let drawable = super.nextDrawable()
        if let drawable, let revision {
            #if targetEnvironment(simulator)
            // Simulator has no presentedTime/addPresentedHandler. This confirms a usable
            // render target only. The UI screenshot test checks the composited picture.
            if drawable.texture.width > 1, drawable.texture.height > 1 {
                frames.confirm(revision)
            }
            #else
            drawable.addPresentedHandler { [frames] presented in
                if presented.presentedTime > 0 { frames.confirm(revision) }
            }
            #endif
        }
        return drawable
    }

    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            guard newValue.width.isFinite, newValue.height.isFinite,
                  newValue.width > 0, newValue.height > 0 else { return }
            // MoltenVK 1.4.2 must actually set 1x1 to flush outstanding presentations at teardown.
            // Restore the real extent afterwards: MPVKit reads it when creating the next output.
            let flushing = newValue.width == 1 && newValue.height == 1
            let previous = flushing ? super.drawableSize : .zero
            super.drawableSize = newValue
            if flushing, previous.width > 1, previous.height > 1 { super.drawableSize = previous }
        }
    }

    // Disable implicit CoreAnimation bounds/position animations during rotation so the frame
    // never lags or jumps from the bottom-left corner.
    override func action(forKey event: String) -> CAAction? {
        if event == "bounds" || event == "position" || event == "frame" || event == "drawableSize" || event == "contents" {
            return NSNull()
        }
        return super.action(forKey: event)
    }
}

final class MPVMetalView: UIView {
    // MPVKit's MoltenVK backend reads drawableSize only in moltenvk_reconfig. Keep its
    // pixel grid stable for the file and transform the sublayer inside a clipped UIView.
    // UIKit can now resize the viewport even while decoding is paused.
    let metalLayer = MPVMetalLayer()
    private var videoSize = CGSize.zero
    private var fill = false
    private var lastViewport = CGSize.zero
    private(set) var currentDrawableSize = CGSize.zero
    var hasValidDrawableSize: Bool {
        let actual = metalLayer.drawableSize
        return actual.width > 1 && actual.height > 1 && actual == currentDrawableSize
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.addSublayer(metalLayer)
        metalLayer.wantsExtendedDynamicRangeContent = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func prepareCanvas(for hint: CGSize) {
        let screen = window?.screen ?? UIScreen.main
        let scale = min(screen.scale, 2)
        let short = min(screen.bounds.width, screen.bounds.height)
        let long = max(screen.bounds.width, screen.bounds.height)
        let portrait = hint.width < hint.height
        let size = CGSize(width: ((portrait ? short : long) * scale).rounded(),
                          height: ((portrait ? long : short) * scale).rounded())
        guard size.width > 1, size.height > 1 else { return }
        currentDrawableSize = size
        videoSize = hint
        lastViewport = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.contentsScale = scale
        metalLayer.bounds = CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale)
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        CATransaction.commit()
        setNeedsLayout()
        layoutIfNeeded()
    }

    func setFill(_ fill: Bool) {
        guard fill != self.fill else { return }
        self.fill = fill
        setNeedsLayout()
    }

    func setVideoSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != videoSize else { return }
        videoSize = size
        setNeedsLayout()
    }

    // mpv fits the whole picture inside its canvas, possibly adding black margins.
    // Scale that picture uniformly, not the already letterboxed canvas.
    static func displayScale(video: CGSize, canvas: CGSize, viewport: CGSize, fill: Bool) -> CGFloat? {
        guard video.width > 0, video.height > 0, canvas.width > 1, canvas.height > 1,
              viewport.width > 1, viewport.height > 1 else { return nil }
        let source = min(canvas.width / video.width, canvas.height / video.height)
        let x = viewport.width / video.width, y = viewport.height / video.height
        let scale = (fill ? max(x, y) : min(x, y)) / source
        return scale.isFinite && scale > 0 ? scale : nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            lastViewport = .zero
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let zoom = Self.displayScale(video: videoSize, canvas: metalLayer.bounds.size,
                                           viewport: bounds.size, fill: fill) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        metalLayer.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
        CATransaction.commit()
        if window != nil, bounds.size != lastViewport {
            lastViewport = bounds.size
            metalLayer.frames.request()
        }
    }
}

/// MPVKit (`libmpv` + `FFmpeg` + `libdovi` + `libplacebo` + `libass`, LGPL, iOS 15+) playback core.
/// Handles Dolby Vision (Profile 5/7/8 via libdovi + gpu-next), HDR10/HLG, DTS/DTS-HD/TrueHD/AC3/E-AC3
/// software decoding, ASS subtitles, custom HTTP headers/cookies, and local loopback proxies (including `/tg/`).
@MainActor final class MPVPlayerEngine: PlayerEngine {
    let kind = PlayerEngineKind.mpv
    var onFailed: ((Error?) -> Void)?
    var onEnded: (() -> Void)?
    var onPlaybackRequested: ((Bool) -> Void)?

    /// Opening budget. The coordinator shortens it when there is somewhere else to go (another line or quality).
    static var loadTimeout: TimeInterval = 25

    private let hostView = MPVMetalView()
    var surface: UIView { hostView }

    private var mpv: OpaquePointer?
    private let eventQueue = DispatchQueue(label: "stv.mpv.events", qos: .userInitiated)
    nonisolated private var shuttingDown: Bool { state.read { $0.shuttingDown } }
    private var mounted = false
    private var generation = 0
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var lastURL: URL?
    private let prefersPortraitVideo: Bool
    private let videoQueue = DispatchQueue(label: "stv.mpv.video", qos: .userInitiated)
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var suspendedForBackground = false
    private var savedVidForBackground = "auto"
    private var resumeAfterBackground = false
    private var detectedHDR = false
    private var activeSRConfig: VideoSRConfig = .init()
    var onSRStatsChange: ((VideoSRRuntimeStats) -> Void)?
    private var cachedSRStats = VideoSRRuntimeStats() {
        didSet { if oldValue != cachedSRStats { onSRStatsChange?(cachedSRStats) } }
    }
    private var splitTask: Task<Void, Never>?

    private func syncEDR() {
        if hostView.metalLayer.wantsExtendedDynamicRangeContent != detectedHDR {
            hostView.metalLayer.wantsExtendedDynamicRangeContent = detectedHDR
        }
    }

    /// Playback state written straight from the mpv event thread. `time-pos` and `demuxer-cache-time` change on every
    /// frame; hopping each change onto the main actor flooded the main queue while playing.
    private final class State: @unchecked Sendable {
        struct Values {
            var time = 0.0, duration = 0.0, buffered = 0.0, startTime = 0.0
            var size = CGSize.zero
            var outputSize = CGSize.zero
            var srRevision = 0
            var shaderList = ""
            var vidTrack: String = "auto"
            var appliedDeband: Bool? = nil
            var appliedScale: String? = nil
            var applyingSR = false
            var pausedForCache = false, coreIdle = true, playbackStarted = false, eofReached = false, paused = true
            var seeking = false, seekTarget = 0.0, seekStartedAt: CFTimeInterval = 0
            var shuttingDown = false
            var backgroundSuspended = false
            /// Bumped by `load`: late events of the previous file must not overwrite the new file's state.
            var accepting = true
            var awaitingStartFile = false
            var activeEntryID: Int64 = 0
            var minEntryID: Int64 = 0
            var seekCount = 0
            var pausedForCacheTransitions = 0
        }
        private let lock = NSLock()
        private var v = Values()
        func read<T>(_ f: (Values) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(v) }
        @discardableResult func write<T>(_ f: (inout Values) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(&v) }
    }
    private let state = State()
    private var cachedTime: Double { get { state.read { $0.time } } set { state.write { $0.time = newValue } } }
    private var cachedDuration: Double { get { state.read { $0.duration } } set { state.write { $0.duration = newValue } } }
    private var cachedBuffered: Double { get { state.read { $0.buffered } } set { state.write { $0.buffered = newValue } } }
    private var cachedSize: CGSize { get { state.read { $0.size } } set { state.write { $0.size = newValue } } }
    private var cachedPaused: Bool { get { state.read { $0.paused } } set { state.write { $0.paused = newValue } } }
    private var cachedAudioTracks: [MediaTrack] = []
    private var cachedSubtitleTracks: [MediaTrack] = []
    private var cachedAudioID: Int?
    private var cachedSubtitleID: Int?
    private var isMuted = false

    enum Failure: LocalizedError {
        case initFailed, unsupported, timeout, engine(String)
        var errorDescription: String? {
            switch self {
            case .initFailed: return "MPVKit 初始化失败"
            case .unsupported: return "MPVKit 不支持此片源"
            case .timeout: return "MPVKit 打开超时"
            case .engine(let m): return m
            }
        }
    }

    init(prefersPortraitVideo: Bool = false) throws {
        self.prefersPortraitVideo = prefersPortraitVideo
        guard let handle = mpv_create() else { throw Failure.initFailed }
        mpv = handle
        configureOptions(handle)
        let status = mpv_initialize(handle)
        guard status >= 0 else {
            mpv_terminate_destroy(handle)
            mpv = nil
            throw Failure.engine("mpv_initialize 失败 (\(status))")
        }
        observeCoreProperties(handle)
        observeAppLifecycle()
        startEventLoop()
    }

    deinit {
        state.write {
            $0.shuttingDown = true
            $0.srRevision &+= 1
        }
        splitTask?.cancel()
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        if let handle = mpv {
            mpv = nil
            // Keep MPVMetalView / CAMetalLayer (`wid` unretained pointer) alive until `mpv_terminate_destroy`
            // finishes tearing down MoltenVK's VkSurfaceKHR, then release UIView on the main thread.
            // Never synchronously drain `videoQueue` on MainActor: MoltenVK teardown can wait on Main Thread.
            let keepSurfaceAlive = hostView
            let vq = videoQueue
            let eq = eventQueue
            mpv_wakeup(handle)
            vq.async {
                mpv_wakeup(handle)
                eq.async {
                    mpv_terminate_destroy(handle)
                    DispatchQueue.main.async { _ = keepSurfaceAlive }
                }
            }
        }
    }

    func shutdown() {
        guard !shuttingDown else { return }
        state.write {
            $0.shuttingDown = true
            $0.srRevision &+= 1
        }
        resetSuperResolution()
        generation += 1
        suspendedForBackground = false
        resumeAfterBackground = false
        mounted = false
        if let cont = loadContinuation {
            loadContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers.removeAll()
        guard let handle = mpv else { return }
        mpv = nil
        let keepSurfaceAlive = hostView
        let vq = videoQueue
        let eq = eventQueue
        // Never block MainActor on `videoQueue` or synchronous libmpv VO teardown (`vid=no`/`vo=null`):
        // MoltenVK swapchain teardown may synchronously hop to the main thread, causing an ABBA freeze on Exit.
        mpv_wakeup(handle)
        vq.async {
            var pauseFlag: Int32 = 1
            _ = mpv_set_property(handle, "pause", MPV_FORMAT_FLAG, &pauseFlag)
            _ = mpv_set_property_string(handle, "vid", "no")
            _ = mpv_set_property_string(handle, "vo", "null")
            Self.runCommand(handle, ["stop"])
            mpv_wakeup(handle)
            eq.async {
                mpv_terminate_destroy(handle)
                DispatchQueue.main.async { _ = keepSurfaceAlive }
            }
        }
    }

    private func observeAppLifecycle() {
        let nc = NotificationCenter.default
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            lifecycleObservers.append(
                nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshSuperResolution() }
                }
            )
        }
        lifecycleObservers.append(
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidEnterBackground() }
            }
        )
        lifecycleObservers.append(
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restoreFromBackgroundIfNeeded() }
            }
        )
        lifecycleObservers.append(
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restoreFromBackgroundIfNeeded() }
            }
        )
    }

    @MainActor private final class BackgroundTeardown {
        private var id: UIBackgroundTaskIdentifier = .invalid

        init() {
            id = UIApplication.shared.beginBackgroundTask(withName: "MPV video teardown") { [weak self] in
                MainActor.assumeIsolated { self?.end() }
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    private func handleDidEnterBackground() {
        guard !shuttingDown, !suspendedForBackground, let handle = mpv else { return }
        suspendedForBackground = true
        state.write { $0.backgroundSuspended = true }
        resetSuperResolution()
        resumeAfterBackground = mounted && !cachedPaused
        let currentVid = state.read { $0.vidTrack }
        savedVidForBackground = (currentVid == "no" || currentVid.isEmpty) ? "auto" : currentVid
        let task = BackgroundTeardown()
        let state = self.state
        videoQueue.async {
            defer { DispatchQueue.main.async { task.end() } }
            guard state.read({ $0.backgroundSuspended && !$0.shuttingDown }) else { return }
            var pauseFlag: Int32 = 1
            _ = mpv_set_property(handle, "pause", MPV_FORMAT_FLAG, &pauseFlag)
            _ = mpv_set_property_string(handle, "vid", "no")
        }
    }

    private func restoreFromBackgroundIfNeeded() {
        guard !shuttingDown, let handle = mpv else { return }
        if !suspendedForBackground {
            // Defensive recovery: if `vid` ever got stuck on `"no"` while active in foreground, restore it.
            if mounted, state.read({ $0.vidTrack }) == "no" {
                recoverVideoSurface()
            }
            return
        }
        suspendedForBackground = false
        state.write { $0.backgroundSuspended = false }
        let restoreVid = savedVidForBackground == "no" ? "auto" : savedVidForBackground
        let isMounted = mounted
        let shouldResume = isMounted && (resumeAfterBackground || !cachedPaused)
        let seekPos: Double? = (isMounted && cachedDuration > 0) ? max(0, cachedTime) : nil
        if isMounted {
            hostView.setNeedsLayout()
            hostView.layoutIfNeeded()
        }
        videoQueue.async { [weak self] in
            guard let self, !self.shuttingDown, !self.state.read({ $0.backgroundSuspended }) else { return }
            _ = mpv_set_property_string(handle, "vid", restoreVid)
            if let seekPos {
                Self.runCommand(handle, ["seek", String(format: "%.3f", seekPos), "absolute+exact"])
            }
            if shouldResume {
                var flag: Int32 = 0
                _ = mpv_set_property(handle, "pause", MPV_FORMAT_FLAG, &flag)
            }
        }
        refreshSuperResolution()
    }

    private func configureOptions(_ handle: OpaquePointer) {
        let setOpt: (String, String) -> Void = { key, value in
            _ = mpv_set_option_string(handle, key, value)
        }
        // Pass CAMetalLayer pointer as `wid` for MoltenVK + libplacebo gpu-next rendering.
        var layerPtr = Unmanaged.passUnretained(hostView.metalLayer).toOpaque()
        _ = mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &layerPtr)

        setOpt("vo", "gpu-next")
        setOpt("gpu-api", "vulkan")
        setOpt("gpu-context", "moltenvk")
        // MPVMetalView applies fit/fill exactly once to the complete, uncropped image.
        setOpt("keepaspect", "yes")
        setOpt("panscan", "0")
        setOpt("hwdec", "videotoolbox")
        setOpt("hwdec-codecs", "all")
        // Enable native HDR / Dolby Vision colorspace hint (libdovi parses Profile 5/7/8 RPU).
        setOpt("target-colorspace-hint", "yes")
        setOpt("tone-mapping", "auto")
        setOpt("scale", "spline36")
        setOpt("dscale", "bilinear")
        setOpt("cscale", "bilinear")
        setOpt("correct-downscaling", "no")
        setOpt("sigmoid-upscaling", "no")
        setOpt("dither-depth", "no")
        setOpt("deband", "no")
        setOpt("vd-lavc-threads", "4")
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let directory = caches.appendingPathComponent("stv-mpv-shader-cache", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil {
                setOpt("gpu-shader-cache", "yes")
                setOpt("gpu-shader-cache-dir", directory.path)
            }
        }
        // Audio: AudioUnit output with FFmpeg decoding DTS / DTS-HD / TrueHD / AC3 / E-AC3.
        // Pin `video-sync=audio` + `autosync=30` + `audio-stream-silence=yes` to prevent cumulative A/V drift
        // across multi-hour playback, AudioUnit jitter, or HLS segment discontinuities.
        setOpt("ao", "audiounit")
        setOpt("audio-channels", "auto-safe")
        setOpt("audio-pitch-correction", "yes")
        setOpt("video-sync", "audio")
        setOpt("autosync", "30")
        setOpt("audio-stream-silence", "yes")
        setOpt("framedrop", "vo")
        setOpt("keep-open", "yes")
        setOpt("pause", "yes")
        setOpt("sub-auto", "fuzzy")
        setOpt("demuxer-max-bytes", "48MiB")
        setOpt("demuxer-max-back-bytes", "12MiB")
        setOpt("demuxer-seekable-cache", "yes")
        // Bound startup probing while leaving room for delayed keyframes.
        setOpt("demuxer-lavf-analyzeduration", "2.0")
        setOpt("demuxer-lavf-probesize", "2097152")
        setOpt("demuxer-lavf-o", "allowed_extensions=ALL")
        setOpt("cache-pause-initial", "no")
        setOpt("cache-pause-wait", "0.6")
        setOpt("demuxer-readahead-secs", "25")
        setOpt("hls-bitrate", "max")
        setOpt("network-timeout", "10")
        setOpt("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=3")
        #if DEBUG
        setOpt("terminal", "no")
        #endif
    }

    private func observeCoreProperties(_ handle: OpaquePointer) {
        mpv_observe_property(handle, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 3, "demuxer-cache-time", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 4, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 5, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 6, "eof-reached", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 7, "dwidth", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 8, "dheight", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 9, "aid", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 10, "sid", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 11, "core-idle", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 12, "osd-width", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 13, "osd-height", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 14, "vid", MPV_FORMAT_STRING)
    }

    private func startEventLoop() {
        guard let handle = mpv else { return }
        let state = self.state
        eventQueue.async { [weak self] in
            while true {
                guard let eventPtr = mpv_wait_event(handle, -1) else { continue }
                let event = eventPtr.pointee
                if event.event_id == MPV_EVENT_NONE {
                    guard self != nil, !state.read({ $0.shuttingDown }) else { break }
                    continue
                }
                if event.event_id == MPV_EVENT_SHUTDOWN { break }
                guard self != nil, !state.read({ $0.shuttingDown }) else { break }

                switch event.event_id {
                case MPV_EVENT_START_FILE:
                    let start = event.data.assumingMemoryBound(to: mpv_event_start_file.self).pointee
                    state.write {
                        guard start.playlist_entry_id > $0.minEntryID else { return }
                        $0.awaitingStartFile = false
                        $0.activeEntryID = start.playlist_entry_id
                    }

                case MPV_EVENT_FILE_LOADED:
                    // Enable event acceptance synchronously on `eventQueue` so `MPV_EVENT_PLAYBACK_RESTART` and
                    // initial `time-pos` arriving microseconds later (e.g. local CENC proxy / cached MP4) are not dropped
                    // before `@MainActor` runs `handleFileLoaded()`.
                    let entryID = state.write { v -> Int64? in
                        guard !v.awaitingStartFile, v.activeEntryID > 0 else { return nil }
                        v.accepting = true
                        return v.activeEntryID
                    }
                    guard let entryID else { continue }
                    Task { @MainActor [weak self] in self?.handleFileLoaded(entryID: entryID) }

                case MPV_EVENT_PLAYBACK_RESTART:
                    state.write {
                        if $0.accepting {
                            $0.playbackStarted = true
                            $0.seeking = false
                        }
                    }

                case MPV_EVENT_SEEK:
                    state.write { if $0.accepting { $0.seekCount += 1 } }

                case MPV_EVENT_END_FILE:
                    let end = event.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    let reason = end.reason
                    let errCode = end.error
                    let entryID = end.playlist_entry_id
                    let relevant = state.read { v -> Bool in
                        !v.awaitingStartFile && v.activeEntryID > 0 && entryID == v.activeEntryID
                    }
                    guard relevant else { continue }
                    Task { @MainActor [weak self] in self?.handleEndFile(reason: reason, error: errCode, entryID: entryID) }

                case MPV_EVENT_PROPERTY_CHANGE:
                    let prop = event.data.assumingMemoryBound(to: mpv_event_property.self).pointee
                    let tag = event.reply_userdata
                    if tag == 14 {
                        // libmpv owns both pointers until the next mpv_wait_event.
                        if prop.format == MPV_FORMAT_STRING, let data = prop.data,
                           let ptr = data.assumingMemoryBound(to: UnsafeMutablePointer<CChar>?.self).pointee {
                            let vid = String(cString: ptr)
                            state.write { $0.vidTrack = vid.isEmpty ? "no" : vid }
                        } else {
                            state.write { $0.vidTrack = "no" }
                        }
                    } else if prop.format == MPV_FORMAT_DOUBLE, let p = prop.data {
                        Self.storeDouble(tag, p.assumingMemoryBound(to: Double.self).pointee, in: state)
                    } else if prop.format == MPV_FORMAT_FLAG, let p = prop.data {
                        let val = p.assumingMemoryBound(to: Int32.self).pointee != 0
                        if let entryID = Self.storeFlag(tag, val, in: state) {
                            Task { @MainActor [weak self] in self?.handleEOF(entryID: entryID) }
                        }
                    } else if prop.format == MPV_FORMAT_INT64, let p = prop.data {
                        let val = p.assumingMemoryBound(to: Int64.self).pointee
                        if Self.storeVideoDimension(tag, val, in: state) {
                            Task { @MainActor [weak self] in
                                guard let self, !self.shuttingDown, self.state.read({ $0.accepting }) else { return }
                                self.hostView.setVideoSize(self.cachedSize)
                                self.refreshSuperResolution()
                            }
                        } else if tag == 9 || tag == 10 {
                            Task { @MainActor [weak self] in self?.handleTrackProp(tag, val) }
                        }
                    }

                default:
                    break
                }
            }
        }
    }

    private func isCurrentEntry(_ id: Int64) -> Bool {
        state.read { !$0.shuttingDown && !$0.awaitingStartFile && $0.activeEntryID == id }
    }

    private func handleFileLoaded(entryID: Int64) {
        guard isCurrentEntry(entryID) else { return }
        // Do not clear waiting here: FILE_LOADED fires as soon as playlist metadata / duration is parsed,
        // before the first video frame is actually decoded and output (core-idle -> false / PLAYBACK_RESTART).
        refreshTrackLists()
        refreshHDR()
        hostView.setVideoSize(cachedSize)
        refreshSuperResolution()
        if let cont = loadContinuation {
            loadContinuation = nil
            cont.resume()
        }
    }

    private func handleEndFile(reason: mpv_end_file_reason, error: Int32, entryID: Int64) {
        guard isCurrentEntry(entryID) else { return }
        if reason == MPV_END_FILE_REASON_ERROR {
            let msg = String(cString: mpv_error_string(error))
            if let cont = loadContinuation {
                loadContinuation = nil
                cont.resume(throwing: Failure.engine("MPV 播放错误：\(msg) (\(error))"))
            } else if mounted {
                mounted = false
                onFailed?(Failure.engine("MPV 播放中断：\(msg) (\(error))"))
            }
        } else if reason == MPV_END_FILE_REASON_EOF, mounted {
            onEnded?()
        }
    }

    nonisolated private static func storeDouble(_ tag: UInt64, _ val: Double, in state: State) {
        state.write { v in
            switch tag {
            case 1:
                if v.accepting {
                    let clamped = max(0, val)
                    if v.seeking {
                        let elapsed = CACurrentMediaTime() - v.seekStartedAt
                        if abs(clamped - v.seekTarget) <= 1.5 || elapsed > 8.0 {
                            v.time = clamped
                            v.seeking = false
                        }
                    } else {
                        v.time = clamped
                    }
                    if !v.paused && !v.coreIdle && clamped > v.startTime + 0.05 {
                        v.playbackStarted = true
                    }
                }
            case 2:
                if val > 0 { v.duration = val }
            case 3: v.buffered = max(0, val)
            default: break
            }
        }
    }

    /// Snapshot the EOF entry under the same lock as the flag update.
    nonisolated private static func storeFlag(_ tag: UInt64, _ val: Bool, in state: State) -> Int64? {
        if tag == 6 {
            return state.write { v in
                guard v.accepting, !v.awaitingStartFile, v.activeEntryID > 0 else { return nil }
                v.eofReached = val
                return val ? v.activeEntryID : nil
            }
        }
        state.write { v in
            switch tag {
            case 4:
                if v.pausedForCache != val && v.accepting { v.pausedForCacheTransitions += 1 }
                v.pausedForCache = val
            case 5: v.paused = val
            case 11:
                v.coreIdle = val
                if !val && !v.paused && v.accepting { v.playbackStarted = true }
            default: break
            }
        }
        return nil
    }

    nonisolated private static func storeVideoDimension(_ tag: UInt64, _ val: Int64, in state: State) -> Bool {
        let pixels = CGFloat(max(0, val))
        return state.write { v in
            switch tag {
            case 7: v.size.width = pixels
            case 8: v.size.height = pixels
            case 12: v.outputSize.width = pixels
            case 13: v.outputSize.height = pixels
            default: return false
            }
            return true
        }
    }

    private func handleEOF(entryID: Int64) {
        guard mounted, isCurrentEntry(entryID), state.read({ $0.eofReached }) else { return }
        onEnded?()
    }

    private func handleTrackProp(_ tag: UInt64, _ val: Int64) {
        switch tag {
        case 9: cachedAudioID = val > 0 ? Int(val) : nil
        case 10: cachedSubtitleID = val > 0 ? Int(val) : nil
        default: break
        }
    }

    // MARK: Source mapping

    enum Input { case url(URL, headers: [String: String], hls: Bool) }

    nonisolated static func input(for src: PlaybackCoordinator.Source) -> Input? {
        switch src {
        case .file(let u): return .url(u, headers: [:], hls: false)
        case .remote(let u, let h): return .url(u, headers: h, hls: isPlaylist(u))
        case .direct(let u): return .url(u, headers: [:], hls: isPlaylist(u))
        case .stream(let loader, let s):
            // A playlist behind the resource loader (out-of-band key / headers on every request) stays on AVPlayer.
            guard let u = URL(string: s), !isPlaylist(u), loader.keyHex.isEmpty else { return nil }
            return .url(u, headers: loader.headers, hls: false)
        }
    }

    nonisolated static func isPlaylist(_ u: URL) -> Bool {
        let p = u.path.lowercased()
        return p.hasSuffix(".m3u8") || p.hasSuffix("p.m3u8") || p.contains("/m3u8/")
    }

    func supports(_ src: PlaybackCoordinator.Source) -> Bool { Self.input(for: src) != nil }

    nonisolated static func headers(_ h: [String: String], for url: URL) -> [String: String] {
        var out: [String: String] = [:]
        var seenLower: Set<String> = []
        for (k, v) in h {
            let trimmedKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmedKey.lowercased()
            guard !trimmedKey.isEmpty,
                  lower != "host", lower != "content-length", lower != "accept-encoding", lower != "connection" else { continue }
            let canonical: String = switch lower {
            case "user-agent": "User-Agent"
            case "referer", "referrer": "Referer"
            case "cookie": "Cookie"
            default: trimmedKey
            }
            out[canonical] = v
            seenLower.insert(lower)
        }
        if url.scheme?.hasPrefix("http") == true, !seenLower.contains("cookie"), url.host != "127.0.0.1",
           let cookies = HTTPCookieStorage.shared.cookies(for: url), !cookies.isEmpty {
            out.merge(HTTPCookie.requestHeaderFields(with: cookies)) { a, _ in a }
        }
        if !seenLower.contains("user-agent"), url.host != "127.0.0.1", url.scheme?.hasPrefix("http") == true {
            out["User-Agent"] = SiteHTTP.userAgent
        }
        return out
    }

    /// `http-header-fields` is a comma-separated list: commas inside a value are escaped.
    nonisolated static func headerFields(_ h: [String: String]) -> String {
        h.filter {
            let l = $0.key.lowercased()
            return l != "user-agent" && l != "referer" && l != "referrer"
        }.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)".replacingOccurrences(of: ",", with: "\\,") }.joined(separator: ",")
    }

    func load(_ src: PlaybackCoordinator.Source, stream: HGStream?, start: Double?, title: String) async throws {
        guard let handle = mpv else { throw Failure.initFailed }
        guard case .url(let u, let rawHeaders, _) = Self.input(for: src) else { throw Failure.unsupported }
        #if DEBUG
        if ProcessInfo.processInfo.environment["STV_MPV_FAIL"] == "1" || ProcessInfo.processInfo.environment["STV_AETHER_FAIL"] == "1" {
            throw Failure.engine("forced (STV_MPV_FAIL)")
        }
        #endif

        generation += 1
        let gen = generation
        mounted = false
        resetSuperResolution()
        let hint: CGSize
        if let w = stream?.width, let h = stream?.height, w > 0, h > 0 {
            hint = CGSize(width: w, height: h)
        } else {
            hint = prefersPortraitVideo ? CGSize(width: 9, height: 16) : CGSize(width: 16, height: 9)
        }
        hostView.prepareCanvas(for: hint)
        state.write { v in
            v.pausedForCache = false
            v.coreIdle = true
            v.playbackStarted = false
            v.eofReached = false
            v.paused = true
            v.seeking = false
            v.seekTarget = 0
            v.seekStartedAt = 0
            v.startTime = start ?? 0
            v.time = start ?? 0
            v.duration = 0
            v.buffered = 0
            v.size = .zero
            v.outputSize = .zero
            v.accepting = false
        }
        cachedAudioTracks = []
        cachedSubtitleTracks = []
        detectedHDR = false
        syncEDR()
        lastURL = u

        let merged = Self.headers(rawHeaders, for: u)
        _ = mpv_set_property_string(handle, "user-agent", merged["User-Agent"] ?? SiteHTTP.userAgent)
        _ = mpv_set_property_string(handle, "referrer", merged["Referer"] ?? "")
        _ = mpv_set_property_string(handle, "http-header-fields", Self.headerFields(merged))
        _ = mpv_set_property_string(handle, "start", (start ?? 0) > 0 ? String(format: "%.3f", start ?? 0) : "none")
        _ = mpv_set_property_string(handle, "aid", "auto")
        var vol: Double = 100
        _ = mpv_set_property(handle, "volume", MPV_FORMAT_DOUBLE, &vol)
        var muteFlag: Int32 = isMuted ? 1 : 0
        _ = mpv_set_property(handle, "mute", MPV_FORMAT_FLAG, &muteFlag)
        _ = mpv_set_property_string(handle, "pause", "yes")
        // Always ensure video track is enabled on load (never inherit a stale `vid="no"` from background teardown/stop).
        let isBg = UIApplication.shared.applicationState == .background
        if !isBg {
            suspendedForBackground = false
            resumeAfterBackground = false
            state.write { $0.backgroundSuspended = false }
            _ = mpv_set_property_string(handle, "vid", "auto")
        }

        var timedOut = false
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.loadTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            timedOut = true
            if let cont = self.loadContinuation {
                self.loadContinuation = nil
                cont.resume(throwing: Failure.timeout)
            }
            self.command(["stop"])
        }
        defer { timer.cancel() }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            if let prev = self.loadContinuation {
                self.loadContinuation = nil
                prev.resume(throwing: CancellationError())
            }
            self.loadContinuation = cont
            let target = u.isFileURL ? u.path : u.absoluteString
            let prevPlaylistID = Int64(self.getIntProperty("playlist/0/id") ?? 0)
            self.state.write {
                $0.accepting = false
                $0.awaitingStartFile = true
                $0.minEntryID = max($0.minEntryID, max($0.activeEntryID, prevPlaylistID))
            }
            let rc = Self.runCommand(handle, ["loadfile", target, "replace"])
            if rc < 0, let pending = self.loadContinuation {
                self.loadContinuation = nil
                self.state.write {
                    $0.awaitingStartFile = false
                    $0.activeEntryID = -1
                }
                pending.resume(throwing: Failure.engine("MPV 加载命令失败 (\(rc))"))
            }
        }

        if timedOut { throw Failure.timeout }
        guard generation == gen else { throw CancellationError() }
        mounted = true
        refreshTrackLists()
    }

    @discardableResult private func command(_ args: [String]) -> Int32 {
        guard let handle = mpv else { return -1 }
        return Self.runCommand(handle, args, asynchronous: true)
    }

    @discardableResult nonisolated private static func runCommand(_ handle: OpaquePointer, _ args: [String], asynchronous: Bool = false) -> Int32 {
        var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        cArgs.append(nil)
        defer { cArgs.forEach { if let p = $0 { free(p) } } }
        var constArgs: [UnsafePointer<CChar>?] = cArgs.map { UnsafePointer($0) }
        return constArgs.withUnsafeMutableBufferPointer { buf in
            asynchronous ? mpv_command_async(handle, 0, buf.baseAddress) : mpv_command(handle, buf.baseAddress)
        }
    }

    func play(rate: Double) {
        guard let handle = mpv else { return }
        setRate(rate)
        if suspendedForBackground {
            resumeAfterBackground = true
            cachedPaused = false
            restoreFromBackgroundIfNeeded()
            return
        }
        // If at EOF, seek to 0 before resuming.
        if state.read({ $0.eofReached }) {
            command(["seek", "0", "absolute"])
        }
        var flag: Int32 = 0
        _ = mpv_set_property_async(handle, 0, "pause", MPV_FORMAT_FLAG, &flag)
        state.write { $0.paused = false; $0.eofReached = false }
    }

    func pause() {
        guard let handle = mpv else { return }
        resumeAfterBackground = false
        var flag: Int32 = 1
        _ = mpv_set_property_async(handle, 0, "pause", MPV_FORMAT_FLAG, &flag)
        cachedPaused = true
    }

    func setRate(_ rate: Double) {
        guard let handle = mpv else { return }
        var speed = max(0.25, min(rate, maxRate))
        _ = mpv_set_property_async(handle, 0, "speed", MPV_FORMAT_DOUBLE, &speed)
    }

    func seek(to seconds: Double) async {
        let clamped = max(0, seconds)
        let now = CACurrentMediaTime()
        state.write {
            $0.seeking = true
            $0.seekTarget = clamped
            $0.seekStartedAt = now
            $0.time = clamped
            $0.eofReached = false
        }
        command(["seek", String(format: "%.3f", clamped), "absolute"])
    }

    func stop() {
        generation += 1
        resetSuperResolution()
        let wasSuspended = suspendedForBackground
        suspendedForBackground = false
        resumeAfterBackground = false
        mounted = false
        state.write {
            $0.accepting = false
            $0.awaitingStartFile = false
            $0.seeking = false
            $0.seekTarget = 0
            $0.seekStartedAt = 0
            $0.backgroundSuspended = false
            $0.minEntryID = max($0.minEntryID, $0.activeEntryID)
            $0.activeEntryID = -1
        }
        if let cont = loadContinuation {
            loadContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        command(["stop"])
        if wasSuspended, UIApplication.shared.applicationState != .background {
            command(["set", "vid", "auto"])
        }
    }

    var isVideoSurfaceHealthy: Bool {
        guard !suspendedForBackground, mounted, hostView.window != nil else { return true }
        let v = state.read { $0 }
        guard v.accepting, v.playbackStarted, !v.paused, !v.pausedForCache, !v.coreIdle,
              !v.seeking, !v.eofReached else { return true }
        guard v.vidTrack != "no", v.size.width > 0, v.size.height > 0,
              !hostView.isHidden, hostView.alpha > 0.01, !hostView.bounds.isEmpty,
              hostView.metalLayer.superlayer === hostView.layer, hostView.hasValidDrawableSize else { return false }
        if v.outputSize.width == 1 || v.outputSize.height == 1 { return false }
        return !hostView.metalLayer.frames.isStale()
    }

    func recoverVideoSurface() {
        guard !shuttingDown, !suspendedForBackground, mounted, let handle = mpv else { return }
        hostView.isHidden = false
        hostView.alpha = 1
        if !hostView.hasValidDrawableSize { hostView.metalLayer.drawableSize = hostView.currentDrawableSize }
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
        let state = self.state
        let entryID = state.read { $0.activeEntryID }
        videoQueue.async {
            let v = state.read { $0 }
            guard !v.shuttingDown, !v.backgroundSuspended, v.accepting, v.activeEntryID == entryID else { return }
            if v.vidTrack == "no" {
                _ = mpv_set_property_string(handle, "vid", "auto")
            } else if v.duration > 0, !v.seeking {
                // Only the loss watchdog may request a fresh frame. Never disable a working track.
                Self.runCommand(handle, ["seek", "0", "relative+exact"])
            }
        }
    }

    var currentTime: Double { cachedTime }
    var duration: Double { cachedDuration }
    var bufferedUntil: Double { max(cachedTime, cachedBuffered) }
    var presentationSize: CGSize { cachedSize }
    #if DEBUG
    var debugSeekCount: Int { state.read { $0.seekCount } }
    var debugPausedForCacheTransitions: Int { state.read { $0.pausedForCacheTransitions } }
    var debugOutputSize: CGSize { state.read { $0.outputSize } }
    #endif
    var isSeeking: Bool {
        let now = CACurrentMediaTime()
        return state.read { $0.seeking && (now - $0.seekStartedAt < 8.0) }
    }
    var isWaiting: Bool {
        state.read { v in
            if v.paused || v.eofReached { return false }
            if v.pausedForCache { return true }
            return v.coreIdle || !v.playbackStarted
        }
    }
    var hasRenderedFrame: Bool {
        state.read { v in
            guard v.accepting, !v.pausedForCache else { return false }
            if v.playbackStarted && !v.coreIdle { return true }
            return v.time > v.startTime + 0.08 && !v.coreIdle
        }
    }
    var isPaused: Bool { cachedPaused }
    var maxRate: Double { 3.0 }

    var muted: Bool {
        get { isMuted }
        set {
            guard newValue != isMuted, !shuttingDown, let handle = mpv else { return }
            isMuted = newValue
            let state = self.state
            videoQueue.async {
                guard !state.read({ $0.shuttingDown }) else { return }
                var flag: Int32 = newValue ? 1 : 0
                _ = mpv_set_property(handle, "mute", MPV_FORMAT_FLAG, &flag)
            }
        }
    }

    var fill: Bool = false {
        didSet {
            guard fill != oldValue else { return }
            hostView.setFill(fill)
            refreshSuperResolution()
        }
    }

    // MARK: Super resolution

    var superResolutionStats: VideoSRRuntimeStats { cachedSRStats }

    func applySuperResolution(_ config: VideoSRConfig) {
        splitTask?.cancel()
        splitTask = nil
        activeSRConfig = config
        refreshSuperResolution()
    }

    func updateSplitComparePosition(_ position: Double) {
        guard position.isFinite else { return }
        activeSRConfig.splitPosition = min(1, max(0, position))
        guard activeSRConfig.splitCompareEnabled, activeSRConfig.preset != .off,
              mounted, !shuttingDown, !suspendedForBackground, splitTask == nil else { return }
        // Sample the latest position once per interval, even during a continuous drag.
        splitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(36))
            guard !Task.isCancelled, let self else { return }
            self.splitTask = nil
            self.refreshSuperResolution()
        }
    }

    private func resetSuperResolution() {
        splitTask?.cancel()
        splitTask = nil
        state.write { $0.srRevision &+= 1 }
        cachedSRStats = VideoSRRuntimeStats()
    }

    private func refreshSuperResolution() {
        let state = self.state
        guard !shuttingDown, !suspendedForBackground, let handle = mpv,
              state.read({ $0.accepting && $0.activeEntryID > 0 }) else { return }
        let (revision, source, osd) = state.write { v in
            v.srRevision &+= 1
            return (v.srRevision, v.size, v.outputSize)
        }
        // Invalidate queued enables even on the off fast path. A write already
        // in progress needs a reset behind it on the serial video queue.
        if activeSRConfig.preset == .off,
           state.read({ !$0.applyingSR && $0.shaderList.isEmpty && $0.appliedDeband == nil && $0.appliedScale == nil }) {
            cachedSRStats = VideoSRRuntimeStats()
            return
        }
        let output = hostView.hasValidDrawableSize ? hostView.currentDrawableSize : osd
        let config = activeSRConfig
        let hdr = detectedHDR
        let thermal = VideoSRShaderManager.effectiveThermalState(ProcessInfo.processInfo.thermalState)
        let fill = self.fill
        // Keep shader file I/O and libmpv writes serialized with VO recovery. A new request,
        // stop, or shutdown invalidates pending work before the handle can be destroyed.
        videoQueue.async { [weak self] in
            guard state.read({ !$0.backgroundSuspended && $0.srRevision == revision }) else { return }
            let decision = VideoSRShaderManager.shouldActivateSR(
                config: config, sourceSize: source, drawableSize: output, isHDR: hdr, thermalState: thermal
            )
            let urls = decision.active ? VideoSRShaderManager.shaderFileURLs(
                for: config, sourceSize: source, drawableSize: output, isHDR: hdr, thermalState: thermal
            ) : []
            let shaderList = VideoSRShaderManager.gpuNextShaderListValue(for: urls)
            guard state.write({ v in
                guard !v.shuttingDown, !v.backgroundSuspended, v.srRevision == revision else { return false }
                v.applyingSR = true
                return true
            }) else { return }
            defer { state.write { $0.applyingSR = false } }
            let previous = state.read { $0.shaderList }
            var active = !shaderList.isEmpty
            if shaderList != previous {
                if mpv_set_property_string(handle, "glsl-shaders", shaderList) >= 0 {
                    state.write { $0.shaderList = shaderList }
                } else {
                    active = false
                    if !previous.isEmpty, !shaderList.isEmpty,
                       mpv_set_property_string(handle, "glsl-shaders", "") >= 0 {
                        state.write { $0.shaderList = "" }
                    }
                }
                let rcas = urls.contains { $0.lastPathComponent.lowercased().contains("rcas") }
                let sharpen = active && !rcas ? min(1, max(0, config.sharpenStrength)) * 0.2 : 0
                _ = mpv_set_property_string(handle, "sharpen", String(sharpen))
            }
            // Power changes can affect scaling even when both shader lists are empty.
            let cleanup = urls.contains { $0.lastPathComponent.hasPrefix("Deband_Deblock") }
            let off = config.preset == .off
            let deband = !off && active && config.debandEnabled && !cleanup && thermal == .nominal
            // Restore the same defaults used when configuring the handle.
            let targetScale = !off && (active || thermal != .nominal) ? "bilinear" : "spline36"
            let (oldDeband, oldScale) = state.read { ($0.appliedDeband, $0.appliedScale) }
            if deband == oldDeband || (off && oldDeband == nil) ||
                mpv_set_property_string(handle, "deband", deband ? "yes" : "no") >= 0 {
                state.write { $0.appliedDeband = off ? nil : deband }
            }
            if targetScale == oldScale || (off && oldScale == nil) ||
                mpv_set_property_string(handle, "scale", targetScale) >= 0 {
                state.write { $0.appliedScale = off ? nil : targetScale }
            }
            var stats = VideoSRRuntimeStats()
            stats.activePreset = active ? decision.effectivePreset : .off
            stats.isActiveOnCurrentFrame = active
            stats.supportsSplitCompare = active && !hdr && (!config.splitCompareEnabled ||
                URL(fileURLWithPath: shaderList).lastPathComponent.hasPrefix("Compare_Combined_"))
            stats.sourceResolution = source
            stats.outputResolution = output
            if source.width > 0, source.height > 0, output.width > 0, output.height > 0 {
                let x = output.width / source.width, y = output.height / source.height
                stats.scaleFactor = Double(fill ? max(x, y) : min(x, y))
            }
            stats.shaderNames = active ? urls.map(\.lastPathComponent) : []
            stats.thermalThrottled = decision.throttled
            Task { @MainActor [weak self, stats] in
                guard let self, state.read({ !$0.shuttingDown && $0.srRevision == revision }) else { return }
                self.cachedSRStats = stats
            }
        }
    }

    // MARK: Tracks

    private func getStringProperty(_ name: String) -> String? {
        guard let handle = mpv, let ptr = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(ptr) }
        let s = String(cString: ptr)
        return s.isEmpty ? nil : s
    }

    private func getDoubleProperty(_ name: String) -> Double? {
        guard let handle = mpv else { return nil }
        var v: Double = 0
        return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : nil
    }

    private func getIntProperty(_ name: String) -> Int? {
        guard let handle = mpv else { return nil }
        var v: Int64 = 0
        return mpv_get_property(handle, name, MPV_FORMAT_INT64, &v) >= 0 ? Int(v) : nil
    }

    private func refreshTrackLists() {
        let count = getIntProperty("track-list/count") ?? 0
        var audios: [MediaTrack] = []
        var subs: [MediaTrack] = []
        for idx in 0..<count {
            let prefix = "track-list/\(idx)"
            guard let type = getStringProperty("\(prefix)/type"),
                  let trackID = getIntProperty("\(prefix)/id") else { continue }
            let title = getStringProperty("\(prefix)/title") ?? ""
            let lang = getStringProperty("\(prefix)/lang")
            let codec = getStringProperty("\(prefix)/codec")
            let channels = getIntProperty("\(prefix)/demux-channel-count") ?? 0
            let selected = getStringProperty("\(prefix)/selected") == "yes"
            if type == "audio" {
                let label = MediaTrack.title(name: title, language: lang, codec: codec, channels: channels, index: audios.count)
                audios.append(MediaTrack(id: trackID, title: label, language: lang))
                if selected { cachedAudioID = trackID }
            } else if type == "sub" {
                let label = MediaTrack.title(name: title, language: lang, codec: nil, channels: 0, index: subs.count)
                subs.append(MediaTrack(id: trackID, title: label, language: lang))
                if selected { cachedSubtitleID = trackID }
            }
        }
        cachedAudioTracks = audios
        cachedSubtitleTracks = subs
    }

    var audioTracks: [MediaTrack] { cachedAudioTracks }
    var selectedAudio: Int? { cachedAudioID }
    var subtitleTracks: [MediaTrack] { cachedSubtitleTracks }
    var selectedSubtitle: Int? { cachedSubtitleID }

    func selectAudio(_ id: Int) {
        guard let handle = mpv else { return }
        var val = Int64(id)
        _ = mpv_set_property_async(handle, 0, "aid", MPV_FORMAT_INT64, &val)
        cachedAudioID = id
    }

    func selectSubtitle(_ id: Int?) {
        guard let handle = mpv else { return }
        if let id {
            var val = Int64(id)
            _ = mpv_set_property_async(handle, 0, "sid", MPV_FORMAT_INT64, &val)
            cachedSubtitleID = id
        } else {
            command(["set", "sid", "no"])
            cachedSubtitleID = nil
        }
    }

    /// libmpv renders internal & ASS subtitles directly onto the Metal/libplacebo canvas.
    var subtitleText: String? { nil }

    // MARK: Tech

    nonisolated static func codecLabel(_ c: String?) -> String {
        switch c?.lowercased() {
        case "h264": return "H.264"
        case "hevc", "h265": return "HEVC"
        case "av1": return "AV1"
        case "vp9": return "VP9"
        case "vp8": return "VP8"
        case "mpeg4": return "MPEG-4"
        case "mpeg2video": return "MPEG-2"
        case nil, "": return ""
        case let x?: return x.uppercased()
        }
    }

    private func refreshHDR() {
        let primaries = getStringProperty("video-params/primaries")?.lowercased() ?? ""
        let gamma = getStringProperty("video-params/gamma")?.lowercased() ?? ""
        let sigPeak = getDoubleProperty("video-params/sig-peak") ?? 1.0
        let hdr = primaries.contains("bt.2020") || gamma.contains("pq") || gamma.contains("hlg") || sigPeak > 1.5
        if detectedHDR != hdr {
            detectedHDR = hdr
            syncEDR()
        }
    }

    func tech(stream: HGStream?) async -> PlayerTech {
        var t = PlayerTech()
        let size = presentationSize
        if size.width > 0 { t.resolution = PlayerTech.resolutionLabel(size) }
        let codec = Self.codecLabel(getStringProperty("video-codec"))
        if !codec.isEmpty { t.codec = codec }
        if let fps = getDoubleProperty("estimated-vf-fps") ?? getDoubleProperty("container-fps"), fps > 0 {
            t.fps = Int(fps.rounded())
        }
        let wasHDR = detectedHDR
        refreshHDR()
        if wasHDR != detectedHDR { refreshSuperResolution() }
        t.hdr = detectedHDR
        if t.hdr { t.bitDepth = 10 }
        t.srSummary = cachedSRStats.statusSummary
        if let br = getDoubleProperty("video-bitrate"), br > 0 {
            t.bitrate = br / 1_000_000
        } else if let b = stream?.bitrate, b > 0 {
            t.bitrate = Double(b) / 1_000_000
        } else if let s = stream?.size, s > 0, duration > 0 {
            t.bitrate = Double(s) * 8 / duration / 1_000_000
        }
        let audioCodec = getStringProperty("audio-codec-name") ?? ""
        let channels = getIntProperty("audio-params/channel-count") ?? 0
        if !audioCodec.isEmpty {
            t.audio = PlayerTech.audioName(codec: audioCodec, channels: channels)
        }
        t.engine = kind.short
        return t
    }

    var avPlayer: AVPlayer? { nil }
    var pipIdentity: ObjectIdentifier? { nil }
    func makePiPController() -> AVPictureInPictureController? { nil }
    func setPiPActive(_ active: Bool) {}
    func setBackgroundAudioOnly(_ enabled: Bool) {
        command(["set", "vid", enabled ? "no" : "auto"])
    }

    var routeLabel: String {
        let hw = getStringProperty("hwdec-current") ?? "sw"
        return "MPV · \(hw)"
    }
}

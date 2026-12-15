import AVFoundation
import AVKit
import Accelerate
import AudioToolbox
import MediaPlayer
import MediaToolbox
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Live Audio Output Route Monitor (Ported from Yimeng AudioRoute)

@MainActor
final class MusicAudioRoute: ObservableObject {
    static let shared = MusicAudioRoute()

    @Published private(set) var portName: String = "本机扬声器"
    @Published private(set) var portType: AVAudioSession.Port = .builtInSpeaker
    @Published private(set) var sampleRate: Double = 48_000
    @Published private(set) var channels: Int = 2

    private var routeObs: NSObjectProtocol?

    private init() {
        refresh()
        routeObs = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                MusicPlayerEngine.shared.refreshSignalPathOutput()
            }
        }
    }

    var isBluetooth: Bool {
        portType == .bluetoothA2DP || portType == .bluetoothHFP || portType == .bluetoothLE
    }

    var isAirPlay: Bool {
        portType == .airPlay
    }

    var isWiredOrDAC: Bool {
        portType == .headphones || portType == .usbAudio || portType == .HDMI || portType == .lineOut || portType == .displayPort
    }

    var symbolName: String {
        if isBluetooth { return "airpodspro" }
        if isAirPlay { return "airplayaudio" }
        if isWiredOrDAC { return "headphones" }
        return "hifispeaker"
    }

    /// Human-readable hardware output capability explanation tailored to the active device.
    var capabilityNote: String {
        let hz = sampleRate >= 1000
            ? (Int(sampleRate) % 1000 == 0 ? "\(Int(sampleRate) / 1000) kHz" : String(format: "%.1f kHz", sampleRate / 1000.0))
            : "\(Int(sampleRate)) Hz"
        if isBluetooth {
            return "蓝牙无线输出（\(hz) · 系统以 AAC 压缩传输，无损流将被重采样）"
        }
        if isAirPlay {
            return "AirPlay 隔空播放（\(hz) · 支持 ALAC 16-bit / 44.1 kHz 无损）"
        }
        if portType == .usbAudio {
            return "USB / 外置 DAC（\(hz) · \(channels) 声道 · 支持 Hi-Res / FLAC 无损直通）"
        }
        if isWiredOrDAC {
            return "有线耳机 / 音频输出（\(hz) · \(channels) 声道 · 支持无损直通）"
        }
        return "本机扬声器（\(hz) · \(channels) 声道）"
    }

    var shortDeviceBadge: String {
        if isBluetooth { return "\(portName) · 蓝牙 AAC" }
        if isAirPlay { return "\(portName) · AirPlay" }
        if portType == .usbAudio { return "\(portName) · USB DAC" }
        if isWiredOrDAC { return "\(portName) · 有线无损" }
        return "\(portName) · \(Int(sampleRate)) Hz"
    }

    var formattedOutputStage: String {
        "\(portName) · \(Int(sampleRate)) Hz · \(channels) 声道"
    }

    func refresh() {
        let s = AVAudioSession.sharedInstance()
        if let out = s.currentRoute.outputs.first {
            portName = out.portName.isEmpty ? "本机扬声器" : out.portName
            portType = out.portType
        } else {
            portName = "本机扬声器"
            portType = .builtInSpeaker
        }
        sampleRate = s.sampleRate > 0 ? s.sampleRate : 48_000
        channels = max(1, s.outputNumberOfChannels)
    }
}

struct MusicRoutePickerButton: UIViewRepresentable {
    var tint: UIColor = .white
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tint
        v.activeTintColor = UIColor(red: 0.776, green: 0.945, blue: 0.208, alpha: 1.0)
        v.prioritizesVideoDevices = false
        v.setContentHuggingPriority(.required, for: .horizontal)
        v.setContentHuggingPriority(.required, for: .vertical)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        v.tintColor = tint
    }
    @available(iOS 16.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: AVRoutePickerView, context: Context) -> CGSize? {
        CGSize(width: min(proposal.width ?? 36, 44), height: min(proposal.height ?? 36, 44))
    }
}

/// Coda / Apple Music thin capsule volume bar backed by `MPVolumeView` on device (with interactive visual fallback on Simulator).
struct CodaSystemVolumeBar: View {
    @StateObject private var observer = SystemVolumeObserver()
    @State private var simVolume: Double = 0.68
    @State private var dragging = false

    private final class SystemVolumeObserver: ObservableObject {
        @Published var level: Double = Double(AVAudioSession.sharedInstance().outputVolume)
        private var obs: NSKeyValueObservation?
        init() {
            obs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.level = Double(AVAudioSession.sharedInstance().outputVolume)
                }
            }
        }
    }

    private struct VolumeBridge: UIViewRepresentable {
        func makeUIView(context: Context) -> CompactVolumeView { CompactVolumeView() }
        func updateUIView(_ uiView: CompactVolumeView, context: Context) {}
        @available(iOS 16.0, *)
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: CompactVolumeView, context: Context) -> CGSize? {
            CGSize(width: proposal.width ?? 220, height: min(proposal.height ?? 30, 32))
        }
    }

    private final class CompactVolumeView: MPVolumeView {
        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 220, height: 30))
            backgroundColor = .clear
            showsRouteButton = false
            showsVolumeSlider = true
            let minImg = Self.capsule(height: 6, color: .white)
            let maxImg = Self.capsule(height: 6, color: UIColor.white.withAlphaComponent(0.24))
            let clearThumb = UIImage()
            let dotThumb = Self.dot(diameter: 14)
            for st: UIControl.State in [.normal, .highlighted, .disabled] {
                setMinimumVolumeSliderImage(minImg, for: st)
                setMaximumVolumeSliderImage(maxImg, for: st)
                setVolumeThumbImage(st == .highlighted ? dotThumb : clearThumb, for: st)
            }
            subviews.compactMap { $0 as? UISlider }.first?.accessibilityLabel = "系统音量"
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func volumeSliderRect(forBounds bounds: CGRect) -> CGRect { bounds }

        private static func capsule(height: CGFloat, color: UIColor) -> UIImage {
            let sz = CGSize(width: height * 2 + 1, height: height)
            return UIGraphicsImageRenderer(size: sz).image { _ in
                color.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: sz), cornerRadius: height * 0.5).fill()
            }.resizableImage(withCapInsets: UIEdgeInsets(top: 0, left: height, bottom: 0, right: height))
        }

        private static func dot(diameter: CGFloat) -> UIImage {
            let sz = CGSize(width: diameter + 6, height: diameter + 6)
            return UIGraphicsImageRenderer(size: sz).image { ctx in
                ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.35).cgColor)
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: diameter, height: diameter)).fill()
            }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 14)

            #if targetEnvironment(simulator)
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h: CGFloat = dragging ? 8 : 5.5
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.24))
                    Capsule().fill(Color.white.opacity(0.92))
                        .frame(width: w * min(max(simVolume, 0), 1))
                }
                .frame(height: h)
                .frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.14), value: dragging)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            dragging = true
                            simVolume = min(max(Double(v.location.x / w), 0), 1)
                        }
                        .onEnded { _ in dragging = false }
                )
            }
            .frame(height: 28)
            #else
            VolumeBridge()
                .frame(maxWidth: .infinity)
                .frame(height: 28)
            #endif

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 16)
        }
        .frame(height: 30)
        .onAppear {
            if observer.level > 0.01 { simVolume = observer.level }
        }
    }
}

// MARK: - Yimeng Equalizer & FX Settings (Ported from Yimeng Effects.swift)

/// 10-band Graphic EQ + Bass Shelf + Vocal Presence + Auto Headroom + Peak Limiter.
/// OFF -> AVPlayer passthrough (bit-perfect, no audioMix attached).
/// ON  -> MTAudioProcessingTap on live AVPlayerItem: preamp -> 12 biquads (vDSP_biquad) -> 64-frame peak limiter.
struct MusicFXSettings: Codable, Equatable {
    var on: Bool = false
    var preset: String = "平直"
    var bands: [Double] = Array(repeating: 0, count: 10)   // dB, -12...12
    var bass: Double = 0                                    // 0...12 dB low shelf @ 80 Hz
    var vocal: Double = 0                                   // 0...8 dB presence @ 2.8 kHz
    var preamp: Double = 0                                  // -12...+6 dB
    var autoHeadroom: Bool = true                           // auto-attenuate by max boost to avoid clipping
    var limiter: Bool = true

    static let freqs: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let freqLabels = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    struct Preset: Identifiable, Hashable {
        var id: String { name }
        let name: String
        let bands: [Double]
        let bass: Double
        let vocal: Double
    }

    static let presets: [Preset] = [
        .init(name: "平直", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], bass: 0, vocal: 0),
        .init(name: "超重低音", bands: [7, 6, 4.5, 2, 0, -1, 0, 0, 1, 1], bass: 6, vocal: 0),
        .init(name: "清澈人声", bands: [-3, -2, -1, 1, 3, 4, 4, 2, 1, 0], bass: 0, vocal: 4),
        .init(name: "现场", bands: [2, 1, 0, -1, 0, 1.5, 2.5, 3, 3, 2], bass: 1, vocal: 1.5),
        .init(name: "摇滚", bands: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5], bass: 2, vocal: 0),
        .init(name: "古典", bands: [4, 3, 2, 0, -1, -1, 0, 2, 3, 4], bass: 0, vocal: 0),
        .init(name: "流行", bands: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2], bass: 1, vocal: 2),
        .init(name: "电子", bands: [6, 5, 2, 0, -2, 1, 0, 2, 4, 5], bass: 3, vocal: 0),
        .init(name: "爵士", bands: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3], bass: 0, vocal: 1),
        .init(name: "耳机增强", bands: [3, 2.5, 1, 0, -0.5, 0, 1.5, 3, 2, 3.5], bass: 2, vocal: 1),
        .init(name: "夜间", bands: [-2, -1, 0, 0, 1, 1, 0, -2, -3, -4], bass: 0, vocal: 1),
    ]

    /// Effective pre-gain: user preamp, or automatic headroom = -(largest boost along the chain).
    var effectivePreamp: Double {
        guard autoHeadroom else { return preamp }
        let peak = max(0, (bands.max() ?? 0)) + bass * 0.7 + vocal * 0.5
        return min(preamp, -peak)
    }

    static let storageKey = "stv.music.fx.v1"

    static func load() -> MusicFXSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var decoded = try? JSONDecoder().decode(MusicFXSettings.self, from: data) else {
            return MusicFXSettings()
        }
        if decoded.bands.count != 10 {
            decoded.bands = Array(repeating: 0, count: 10)
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

@MainActor
final class MusicFXStore: ObservableObject {
    static let shared = MusicFXStore()

    @Published var settings: MusicFXSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            MusicFXParams.shared.set(settings)
            if settings.on != oldValue.on {
                MusicPlayerEngine.shared.applyEffectsState()
            } else {
                MusicPlayerEngine.shared.refreshSignalPathOutput()
            }
        }
    }

    @Published var statusNote: String?

    private init() {
        let initial = MusicFXSettings.load()
        self.settings = initial
        MusicFXParams.shared.set(initial)
    }

    func pick(_ preset: MusicFXSettings.Preset) {
        var next = settings
        next.preset = preset.name
        next.bands = preset.bands
        next.bass = preset.bass
        next.vocal = preset.vocal
        settings = next
    }

    func resetFlat() {
        if let flat = MusicFXSettings.presets.first {
            pick(flat)
            var next = settings
            next.preamp = 0
            next.autoHeadroom = true
            next.limiter = true
            settings = next
        }
    }
}

// MARK: - Real-Time Tap DSP (vDSP_biquad + Peak Limiter)

final class MusicFXParams: @unchecked Sendable {
    static let shared = MusicFXParams()
    private let lock = NSLock()
    private var _settings = MusicFXSettings.load()
    private(set) var version: Int = 0

    func set(_ s: MusicFXSettings) {
        lock.lock()
        _settings = s
        version &+= 1
        lock.unlock()
    }

    func get() -> (MusicFXSettings, Int) {
        lock.lock()
        defer { lock.unlock() }
        return (_settings, version)
    }

    /// RBJ cookbook biquads normalized for Apple vDSP_biquad: [b0, b1, b2, a1, a2] per section.
    static func coefficients(_ s: MusicFXSettings, sampleRate fs: Double) -> [Double] {
        guard fs > 8000 else { return [] }
        var out: [Double] = []
        func peak(_ f: Double, _ g: Double, _ bw: Double) {
            guard g != 0, f < fs * 0.45 else { return }
            let A = pow(10, g / 40.0)
            let w = 2.0 * .pi * f / fs
            let sn = sin(w)
            let cs = cos(w)
            let al = sn * sinh(log(2.0) / 2.0 * bw * w / sn)
            let a0 = 1.0 + al / A
            out += [
                (1.0 + al * A) / a0,
                (-2.0 * cs) / a0,
                (1.0 - al * A) / a0,
                (-2.0 * cs) / a0,
                (1.0 - al / A) / a0,
            ]
        }
        func lowShelf(_ f: Double, _ g: Double) {
            guard g != 0, f < fs * 0.45 else { return }
            let A = pow(10, g / 40.0)
            let w = 2.0 * .pi * f / fs
            let sn = sin(w)
            let cs = cos(w)
            let al = sn / 2.0 * sqrt(2.0)
            let sA = 2.0 * sqrt(A) * al
            let a0 = (A + 1.0) + (A - 1.0) * cs + sA
            out += [
                A * ((A + 1.0) - (A - 1.0) * cs + sA) / a0,
                2.0 * A * ((A - 1.0) - (A + 1.0) * cs) / a0,
                A * ((A + 1.0) - (A - 1.0) * cs - sA) / a0,
                -2.0 * ((A - 1.0) + (A + 1.0) * cs) / a0,
                ((A + 1.0) + (A - 1.0) * cs - sA) / a0,
            ]
        }
        for (i, f) in MusicFXSettings.freqs.enumerated() where i < s.bands.count {
            peak(Double(f), s.bands[i], 1.0)
        }
        lowShelf(80.0, s.bass)
        peak(2800.0, s.vocal, 1.4)
        return out
    }
}

private final class MusicFXTapState {
    var channels = 0
    var sampleRate = 44_100.0
    var supported = false
    var version = -1
    var setup: vDSP_biquad_Setup?
    var sections = 0
    var delays: [[Float]] = []
    var preamp: Float = 1.0
    var limiterOn = true
    var gain: Float = 1.0

    func refresh() {
        let (s, v) = MusicFXParams.shared.get()
        guard v != version else { return }
        version = v
        if let setup { vDSP_biquad_DestroySetup(setup) }
        let coeffs = MusicFXParams.coefficients(s, sampleRate: sampleRate)
        sections = coeffs.count / 5
        setup = sections > 0
            ? coeffs.withUnsafeBufferPointer { vDSP_biquad_CreateSetup($0.baseAddress!, vDSP_Length(sections)) }
            : nil
        delays = Array(repeating: Array(repeating: 0, count: 2 * sections + 2), count: max(channels, 1))
        preamp = Float(pow(10.0, s.effectivePreamp / 20.0))
        limiterOn = s.limiter
    }

    func process(_ abl: UnsafeMutableAudioBufferListPointer, frames n: Int) {
        guard supported, n > 0 else { return }
        refresh()
        var ch: [(UnsafeMutablePointer<Float>, Int)] = []
        for b in abl {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let k = Int(b.mNumberChannels)
            if k <= 1 {
                ch.append((d, 1))
            } else {
                for c in 0..<k { ch.append((d + c, k)) }
            }
        }
        guard !ch.isEmpty else { return }
        if ch.count != delays.count {
            delays = Array(repeating: Array(repeating: 0, count: 2 * sections + 2), count: ch.count)
        }
        var pre = preamp
        for (i, (p, st)) in ch.enumerated() {
            vDSP_vsmul(p, st, &pre, p, st, vDSP_Length(n))
            if let setup {
                delays[i].withUnsafeMutableBufferPointer {
                    vDSP_biquad(setup, $0.baseAddress!, p, st, p, st, vDSP_Length(n))
                }
            }
        }
        guard limiterOn else { return }
        // 64-frame block peak limiter (instant attack, ~80 ms release, ceiling -0.3 dBFS, stereo-linked).
        let ceil: Float = 0.966
        let rel = Float(exp(-64.0 / (0.08 * max(sampleRate, 8000.0))))
        var f = 0
        while f < n {
            let m = min(64, n - f)
            var peak: Float = 0
            for (p, st) in ch {
                var mx: Float = 0
                vDSP_maxmgv(p + f * st, st, &mx, vDSP_Length(m))
                peak = max(peak, mx)
            }
            let target: Float = peak * gain > ceil ? ceil / max(peak, 1e-9) : 1.0
            let g0 = gain
            gain = target < gain ? target : min(1.0, target - (target - gain) * rel)
            var start = g0
            var step = (gain - g0) / Float(m)
            if target < g0 { start = gain; step = 0 }
            if start != 1.0 || step != 0 {
                for (p, st) in ch {
                    var s = start
                    vDSP_vrampmul(p + f * st, st, &s, &step, p + f * st, st, vDSP_Length(m))
                }
            }
            f += m
        }
    }

    deinit {
        if let setup { vDSP_biquad_DestroySetup(setup) }
    }
}

enum MusicFXTap {
    static func isBitstreamUnsupported(_ qualityLabel: String) -> Bool {
        let lower = qualityLabel.lowercased()
        return ["atmos", "dolby", "eac3", "ec3", "ac3", "dts", "truehd"].contains { lower.contains($0) }
    }

    static func makeMix(for item: AVPlayerItem) async -> AVAudioMix? {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return nil }
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: nil,
            init: { _, _, storageOut in
                let state = MusicFXTapState()
                storageOut.pointee = Unmanaged.passRetained(state).toOpaque()
            },
            finalize: { tap in
                Unmanaged<MusicFXTapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, fmt in
                let st = Unmanaged<MusicFXTapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let f = fmt.pointee
                st.channels = Int(f.mChannelsPerFrame)
                st.sampleRate = f.mSampleRate > 0 ? f.mSampleRate : 44_100.0
                st.supported = f.mFormatID == kAudioFormatLinearPCM
                    && (f.mFormatFlags & kAudioFormatFlagIsFloat != 0)
                    && f.mBitsPerChannel == 32
                st.version = -1
            },
            unprepare: nil,
            process: { tap, frames, _, abl, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, abl, flagsOut, nil, framesOut) == noErr else { return }
                let st = Unmanaged<MusicFXTapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                st.process(UnsafeMutableAudioBufferListPointer(abl), frames: Int(framesOut.pointee))
            }
        )
        var tapOut: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut) == noErr,
              let tap = tapOut else { return nil }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    @MainActor
    static func apply(on: Bool, item: AVPlayerItem?, qualityLabel: String) async -> Bool {
        guard let item else { return false }
        if !on || isBitstreamUnsupported(qualityLabel) {
            item.audioMix = nil
            MusicFXStore.shared.statusNote = isBitstreamUnsupported(qualityLabel) && on
                ? "当前曲目为空间音频 / 杜比直通格式，已自动跳过均衡器"
                : nil
            return !on
        }
        guard let mix = await makeMix(for: item) else {
            item.audioMix = nil
            return false
        }
        item.audioMix = mix
        MusicFXStore.shared.statusNote = nil
        return true
    }
}

// MARK: - Yimeng Equalizer UI (10-Band Interactive Curve + 11 Presets + DSP Controls)

struct MusicEffectsSheet: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var fx = MusicFXStore.shared
    @ObservedObject private var route = MusicAudioRoute.shared

    var body: some View {
        DSSheet(
            "译梦音效与均衡器",
            subtitle: fx.settings.on ? "已开启 · \(fx.settings.preset) · 12 段实时 DSP" : "关闭 · 原始无损直通"
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Master switch card
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("实时图形均衡器")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(YMTheme.fg(scheme))
                            Text(fx.settings.on ? "当前预设：\(fx.settings.preset)（实时生效无需重启）" : "关闭时完全直通，不改动音频 PCM 数据")
                                .font(.system(size: 12))
                                .foregroundStyle(YMTheme.secondary(scheme))
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { fx.settings.on },
                            set: { v in withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) { fx.settings.on = v } }
                        ))
                        .labelsHidden()
                        .tint(YMTheme.accent(scheme))
                    }
                    .padding(14)
                    .ymCard(radius: 18)

                    if fx.settings.on {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(YMTheme.accent(scheme))
                            Text(fx.statusNote ?? "基于 10 段参量均衡 + 低频搁架 + 人声增强 + 峰值限制器实时处理，边下边播无需重新缓冲。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(YMTheme.secondary(scheme))
                        }
                        .padding(.horizontal, 4)
                    }

                    // 11 Presets Carousel (ported directly from Yimeng)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("预设曲线")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(YMTheme.secondary(scheme))
                            Spacer()
                            Button("重置平直") {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                    fx.resetFlat()
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(YMTheme.accent(scheme))
                            .buttonStyle(.plain)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(MusicFXSettings.presets) { p in
                                    let selected = fx.settings.preset == p.name
                                    Button {
                                        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                                            fx.pick(p)
                                            if !fx.settings.on && p.name != "平直" {
                                                fx.settings.on = true
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            if selected {
                                                Circle()
                                                    .fill(YMTheme.lime)
                                                    .frame(width: 5, height: 5)
                                            }
                                            Text(p.name)
                                                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                        }
                                        .padding(.horizontal, 13)
                                        .frame(height: 32)
                                        .foregroundStyle(selected ? (scheme == .dark ? Color.black : Color.white) : YMTheme.fg(scheme))
                                        .background(Capsule().fill(selected ? YMTheme.fg(scheme) : YMTheme.fill(scheme)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // 10-Band Interactive Smooth Bézier EQ Curve
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("10 段图形均衡（±12 dB）")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(YMTheme.secondary(scheme))
                            Spacer()
                            Text("上下拖动频点微调")
                                .font(.system(size: 11))
                                .foregroundStyle(YMTheme.secondary(scheme).opacity(0.75))
                        }
                        MusicEQCurveView(bands: Binding(
                            get: { fx.settings.bands },
                            set: { v in
                                var next = fx.settings
                                next.bands = v
                                next.preset = "自定义"
                                if !next.on { next.on = true }
                                fx.settings = next
                            }
                        ))
                        .frame(height: 180)
                        .opacity(fx.settings.on ? 1.0 : 0.52)
                    }
                    .padding(14)
                    .ymCard(radius: 18)

                    // Tone & Dynamics Sliders (Bass, Vocal, Auto Headroom, Preamp, Peak Limiter)
                    VStack(alignment: .leading, spacing: 14) {
                        fxSlider(
                            "低音增强 (80 Hz)",
                            value: Binding(get: { fx.settings.bass }, set: { fx.settings.bass = $0 }),
                            range: 0...12,
                            fmt: "+%.1f dB"
                        )
                        fxSlider(
                            "人声清晰 (2.8 kHz)",
                            value: Binding(get: { fx.settings.vocal }, set: { fx.settings.vocal = $0 }),
                            range: 0...8,
                            fmt: "+%.1f dB"
                        )
                        Divider().opacity(0.25)
                        Toggle(isOn: Binding(get: { fx.settings.autoHeadroom }, set: { fx.settings.autoHeadroom = $0 })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("自动预留余量（防削波）")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("自动按最大增益回退前级电平，避免爆音失真")
                                    .font(.system(size: 11))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                        }
                        .tint(YMTheme.accent(scheme))

                        fxSlider(
                            "前级增益",
                            value: Binding(get: { fx.settings.preamp }, set: { fx.settings.preamp = $0 }),
                            range: -12...6,
                            fmt: "%+.1f dB",
                            note: fx.settings.autoHeadroom ? String(format: "实际 %+.1f dB", fx.settings.effectivePreamp) : nil
                        )

                        Toggle(isOn: Binding(get: { fx.settings.limiter }, set: { fx.settings.limiter = $0 })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("峰值限制器 (-0.3 dBFS)")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(YMTheme.fg(scheme))
                                Text("平滑压制瞬态峰值，防止数字削波")
                                    .font(.system(size: 11))
                                    .foregroundStyle(YMTheme.secondary(scheme))
                            }
                        }
                        .tint(YMTheme.accent(scheme))
                    }
                    .padding(14)
                    .ymCard(radius: 18)

                    // Live Output Device Footer
                    HStack(spacing: 10) {
                        Image(systemName: route.symbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(route.isWiredOrDAC ? YMTheme.accent(scheme) : YMTheme.secondary(scheme))
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前输出设备：\(route.portName)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(YMTheme.fg(scheme))
                            Text(route.capabilityNote)
                                .font(.system(size: 11))
                                .foregroundStyle(YMTheme.secondary(scheme))
                        }
                        Spacer()
                        MusicRoutePickerButton(tint: scheme == .dark ? .white : .black)
                            .frame(width: 28, height: 28)
                    }
                    .padding(12)
                    .ymCard(radius: 16)
                }
                .padding(18)
            }
        }
        .onAppear { route.refresh() }
    }

    private func fxSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, fmt: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(YMTheme.fg(scheme))
                Spacer()
                if let note {
                    Text(note)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(YMTheme.accent(scheme))
                }
                Text(String(format: fmt, value.wrappedValue))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(YMTheme.secondary(scheme))
            }
            Slider(value: value, in: range, step: 0.5)
                .tint(YMTheme.accent(scheme))
        }
    }
}

/// Smooth Catmull-Rom Bézier EQ curve with 10 draggable band knobs (±12 dB).
/// Lime highlights only the knob currently under the user's finger.
struct MusicEQCurveView: View {
    @Binding var bands: [Double]
    @Environment(\.colorScheme) private var scheme
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let h = max(1, g.size.height - 20)
            let safeBands = bands.count == 10 ? bands : Array(repeating: 0.0, count: 10)
            let pts: [CGPoint] = safeBands.enumerated().map { i, v in
                CGPoint(
                    x: w * (CGFloat(i) + 0.5) / 10.0,
                    y: h / 2.0 - CGFloat(v / 12.0) * (h / 2.0 - 10.0)
                )
            }
            ZStack(alignment: .topLeading) {
                // Grid: -6 / 0 / +6 dB
                ForEach([-6.0, 0.0, 6.0], id: \.self) { db in
                    Path { p in
                        let y = h / 2.0 - CGFloat(db / 12.0) * (h / 2.0 - 10.0)
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
                    }
                    .stroke(
                        YMTheme.divider(scheme),
                        style: StrokeStyle(lineWidth: db == 0 ? 1.0 : 0.6, dash: db == 0 ? [] : [3, 4])
                    )
                }

                Self.smoothPath(pts, width: w, closeTo: h)
                    .fill(YMTheme.accent(scheme).opacity(0.11))

                Self.smoothPath(pts, width: w)
                    .stroke(YMTheme.fg(scheme).opacity(0.88), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

                ForEach(0..<10, id: \.self) { i in
                    let active = dragging == i
                    Circle()
                        .fill(active ? YMTheme.lime : YMTheme.base(scheme))
                        .overlay(Circle().stroke(active ? YMTheme.lime : YMTheme.fg(scheme).opacity(0.82), lineWidth: 1.6))
                        .frame(width: active ? 16 : 11, height: active ? 16 : 11)
                        .position(pts[i])

                    Text(MusicFXSettings.freqLabels[i])
                        .font(.system(size: 9.5, weight: active ? .bold : .regular))
                        .foregroundStyle(active ? YMTheme.accent(scheme) : YMTheme.secondary(scheme))
                        .position(x: pts[i].x, y: h + 11)

                    if active {
                        Text(String(format: "%+.1f", safeBands[i]))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(YMTheme.accent(scheme))
                            .position(x: pts[i].x, y: max(10, pts[i].y - 18))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let idx = dragging ?? max(0, min(9, Int(v.startLocation.x / (w / 10.0))))
                        if dragging == nil {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) { dragging = idx }
                            #if canImport(UIKit)
                            UISelectionFeedbackGenerator().selectionChanged()
                            #endif
                        }
                        let rawDB = ((h / 2.0 - v.location.y) / max(1, h / 2.0 - 10.0)) * 12.0
                        let clamped = (max(-12.0, min(12.0, Double(rawDB))) * 2.0).rounded() / 2.0
                        var next = safeBands
                        if next[idx] != clamped {
                            next[idx] = clamped
                            bands = next
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragging = nil }
                    }
            )
        }
    }

    static func smoothPath(_ points: [CGPoint], width: CGFloat, closeTo bottom: CGFloat? = nil) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        let all = [CGPoint(x: 0, y: first.y)] + points + [CGPoint(x: width, y: last.y)]
        if let bottom {
            path.move(to: CGPoint(x: 0, y: bottom))
            path.addLine(to: all[0])
        } else {
            path.move(to: all[0])
        }
        for i in 0..<(all.count - 1) {
            let p0 = all[max(0, i - 1)]
            let p1 = all[i]
            let p2 = all[i + 1]
            let p3 = all[min(all.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6.0, y: p1.y + (p2.y - p0.y) / 6.0)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6.0, y: p2.y - (p3.y - p1.y) / 6.0)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        if let bottom {
            path.addLine(to: CGPoint(x: width, y: bottom))
            path.closeSubpath()
        }
        return path
    }
}

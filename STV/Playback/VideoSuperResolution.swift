import AVFoundation
import CoreImage
import Foundation
import SwiftUI
import UIKit

enum VideoSRPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case fsr
    case fsrcnnx
    case anime4k

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "原画"
        case .fsr: return "AMD FSR 轻快超分"
        case .fsrcnnx: return "FSRCNNX 真人超分"
        case .anime4k: return "Anime4K 漫剧超分"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "原画"
        case .fsr: return "FSR"
        case .fsrcnnx: return "FSRCNNX"
        case .anime4k: return "Anime4K"
        }
    }

    var subtitle: String {
        switch self {
        case .off: return "保留片源画质，关闭超分处理"
        case .fsr: return "沿边缘放大并自适应锐化，适合流畅追剧"
        case .fsrcnnx: return "神经网络重建两倍亮度细节，适合真人短剧"
        case .anime4k: return "修复轮廓并细化线条，适合动画和漫剧"
        }
    }

    var badge: String {
        switch self {
        case .off: return ""
        case .fsr: return "低功耗"
        case .fsrcnnx: return "神经超分"
        case .anime4k: return "线条修复"
        }
    }

    var recommendedForShortDrama: Bool { self == .fsrcnnx || self == .fsr }
    var requiresMPV: Bool { self != .off }
}

struct VideoSRConfig: Equatable, Codable, Sendable {
    var preset: VideoSRPreset
    var debandEnabled: Bool
    var deblockEnabled: Bool
    var sharpenStrength: Double {
        didSet { sharpenStrength = Self.clampStrength(sharpenStrength) }
    }
    var smartAutoActivate: Bool
    static let splitRange: ClosedRange<Double> = 0.10...0.90
    var splitCompareEnabled: Bool
    var splitPosition: Double {
        didSet { splitPosition = Self.clampPosition(splitPosition) }
    }

    init(
        preset: VideoSRPreset = .off, debandEnabled: Bool = false, deblockEnabled: Bool = false,
        sharpenStrength: Double = 0.45, smartAutoActivate: Bool = true,
        splitCompareEnabled: Bool = false, splitPosition: Double = 0.5
    ) {
        self.preset = preset
        self.debandEnabled = debandEnabled
        self.deblockEnabled = deblockEnabled
        self.sharpenStrength = Self.clampStrength(sharpenStrength)
        self.smartAutoActivate = smartAutoActivate
        self.splitCompareEnabled = splitCompareEnabled
        self.splitPosition = Self.clampPosition(splitPosition)
    }

    // Property observers do not run during initialization, including synthesized decoding.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        try self.init(
            preset: values.decodeIfPresent(VideoSRPreset.self, forKey: .preset) ?? defaults.preset,
            debandEnabled: values.decodeIfPresent(Bool.self, forKey: .debandEnabled) ?? defaults.debandEnabled,
            deblockEnabled: values.decodeIfPresent(Bool.self, forKey: .deblockEnabled) ?? defaults.deblockEnabled,
            sharpenStrength: values.decodeIfPresent(Double.self, forKey: .sharpenStrength) ?? defaults.sharpenStrength,
            smartAutoActivate: values.decodeIfPresent(Bool.self, forKey: .smartAutoActivate) ?? defaults.smartAutoActivate,
            splitCompareEnabled: values.decodeIfPresent(Bool.self, forKey: .splitCompareEnabled) ?? defaults.splitCompareEnabled,
            splitPosition: values.decodeIfPresent(Double.self, forKey: .splitPosition) ?? defaults.splitPosition
        )
    }

    private static func clampStrength(_ value: Double) -> Double {
        value.isNaN ? 0.45 : min(1, max(0, value))
    }

    fileprivate static func clampPosition(_ value: Double) -> Double {
        value.isNaN ? 0.5 : min(splitRange.upperBound, max(splitRange.lowerBound, value))
    }
}

struct VideoSRRuntimeStats: Equatable, Sendable {
    var activePreset: VideoSRPreset = .off
    var isActiveOnCurrentFrame: Bool = false
    var sourceResolution: CGSize = .zero
    var outputResolution: CGSize = .zero
    var scaleFactor: Double = 1.0
    var shaderNames: [String] = []
    var thermalThrottled: Bool = false
    var supportsSplitCompare: Bool = false

    var statusSummary: String {
        let source = Self.label(sourceResolution)
        guard isActiveOnCurrentFrame else {
            if source == "4K" || source == "2K" { return "\(source) 原画直出" }
            return activePreset == .off || source.isEmpty ? "" : "\(source) 原画直出"
        }
        guard activePreset != .off else { return "" }
        if thermalThrottled { return "已温控降档 · \(activePreset.shortLabel)" }
        let output = Self.label(outputResolution)
        guard !source.isEmpty, !output.isEmpty else { return activePreset.shortLabel }
        let resolution = source == output ? source : "\(source) → \(output)"
        return "\(resolution) · \(activePreset.shortLabel)"
    }

    private static func label(_ size: CGSize) -> String {
        let side = min(size.width, size.height)
        guard side.isFinite, side > 0 else { return "" }
        if side >= 2160 { return "4K" }
        if side >= 1440 { return "2K" }
        return "\(Int(side.rounded()))P"
    }
}

@MainActor final class VideoSRSettings: ObservableObject {
    static let shared = VideoSRSettings()
    static let storageKey = "stv.video.sr.config.v1"

    @Published var config: VideoSRConfig {
        didSet {
            guard config != oldValue, let data = try? JSONEncoder().encode(config) else { return }
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    init() {
        let data = UserDefaults.standard.data(forKey: Self.storageKey)
        config = data.flatMap { try? JSONDecoder().decode(VideoSRConfig.self, from: $0) } ?? VideoSRConfig()
    }

    func setPreset(_ preset: VideoSRPreset) { config.preset = preset }
    func setSplitCompare(_ on: Bool) { config.splitCompareEnabled = on }
    func setSplitPosition(_ pos: Double) { config.splitPosition = pos }
    func resetDefaults() { config = VideoSRConfig() }
}

final class VideoSRParameters: @unchecked Sendable {
    private let lock = NSLock()
    private var config: VideoSRConfig

    init(_ config: VideoSRConfig) { self.config = config }

    var snapshot: VideoSRConfig {
        get { lock.withLock { config } }
        set { lock.withLock { config = newValue } }
    }
}

enum VideoSRShaderManager {
    static var cacheDirectory: URL {
        let files = FileManager.default
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask).first ?? files.temporaryDirectory
        let directory = caches.appendingPathComponent("stv-shaders", isDirectory: true)
        try? files.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    // Low Power Mode imposes at least the fair-state budget without masking higher temperatures.
    static func effectiveThermalState(_ state: ProcessInfo.ThermalState) -> ProcessInfo.ThermalState {
        state == .nominal && ProcessInfo.processInfo.isLowPowerModeEnabled ? .fair : state
    }

    static func shouldActivateSR(
        config: VideoSRConfig, sourceSize: CGSize, drawableSize: CGSize,
        isHDR: Bool, thermalState: ProcessInfo.ThermalState
    ) -> (active: Bool, effectivePreset: VideoSRPreset, throttled: Bool) {
        guard config.preset != .off else { return (false, .off, false) }
        if config.smartAutoActivate, sourceSize != .zero {
            let native = drawableSize.width > 1 && sourceSize.width >= drawableSize.width * 0.96
                && sourceSize.height >= drawableSize.height * 0.96
            if min(sourceSize.width, sourceSize.height) >= 1440 || native { return (false, .off, false) }
        }
        switch effectiveThermalState(thermalState) {
        case .nominal: break
        case .fair:
            if config.preset == .fsrcnnx || config.preset == .anime4k { return (true, .fsr, true) }
        case .serious, .critical: return (false, .off, true)
        @unknown default: return (false, .off, true)
        }
        return (true, config.preset, false)
    }

    static func shaderFileURLs(
        for config: VideoSRConfig, sourceSize: CGSize, drawableSize: CGSize,
        isHDR: Bool, thermalState: ProcessInfo.ThermalState
    ) -> [URL] {
        let decision = shouldActivateSR(
            config: config, sourceSize: sourceSize, drawableSize: drawableSize,
            isHDR: isHDR, thermalState: thermalState
        )
        guard decision.active else { return [] }
        let preset: Shader
        switch decision.effectivePreset {
        case .off: return []
        case .fsr: preset = .fsr
        case .fsrcnnx: preset = .fsrcnnx
        case .anime4k: preset = .anime4k
        }

        var urls: [URL] = []
        if config.splitCompareEnabled && !isHDR {
            guard let capture = Shader.capture.url() else { return [] }
            urls.append(capture)
        }
        if effectiveThermalState(thermalState) == .nominal, config.deblockEnabled || config.debandEnabled {
            var flags: [String: String] = [:]
            if !config.debandEnabled { flags["SR_DEBAND"] = "0" }
            if !config.deblockEnabled { flags["SR_DEBLOCK"] = "0" }
            guard let cleanup = Shader.cleanup.url(defines: flags) else { return [] }
            urls.append(cleanup)
        }
        let strength = config.sharpenStrength
        let defines = strength == 0.45 ? [:] : ["SR_SHARPEN": decimal(strength)]
        guard let upscale = preset.url(defines: defines) else { return [] }
        urls.append(upscale)
        if config.splitCompareEnabled && !isHDR {
            guard let split = generateDynamicSplitShader(splitPosition: config.splitPosition) else { return [] }
            urls.append(split)
        }
        return urls
    }

    static func mpvShaderListValue(for urls: [URL]) -> String {
        urls.map(\.path).joined(separator: ":")
    }

    /// gpu-next parses each file as a separate libplacebo hook. Saved textures are private to
    /// that hook, so the capture, processing and comparison must share one compilation unit.
    /// mpv also caches hooks by path for the lifetime of the VO, including old divider positions.
    static func gpuNextShaderListValue(for urls: [URL]) -> String {
        guard urls.first?.lastPathComponent == "Compare_Capture.glsl",
              urls.last?.lastPathComponent.hasPrefix("Compare_Split_") == true else {
            return mpvShaderListValue(for: urls)
        }
        let processing = urls.dropFirst().dropLast()
        guard let content = try? urls.map({ try String(contentsOf: $0, encoding: .utf8) }) else {
            return mpvShaderListValue(for: Array(processing))
        }
        let combined = content.joined(separator: "\n\n")
        // Stable FNV-1a cache key. Reuse identical comparisons across sessions.
        let key = combined.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        guard let url = cachedComparison(combined, name: "Compare_Combined_\(String(key, radix: 16))") else {
            return mpvShaderListValue(for: Array(processing))
        }
        return url.path
    }

    static func generateDynamicSplitShader(splitPosition: Double) -> URL? {
        let position = decimal((VideoSRConfig.clampPosition(splitPosition) * 50).rounded() / 50)
        let source = Shader.split.source.replacingOccurrences(
            of: "#define SPLIT_POS 0.500000", with: "#define SPLIT_POS \(position)"
        )
        return cachedComparison(source, name: "Compare_Split_\(position)")
    }

    private static let comparisonLock = NSLock()

    private static func cachedComparison(_ source: String, name: String) -> URL? {
        comparisonLock.lock()
        defer { comparisonLock.unlock() }
        guard let url = cached(source, name: name) else { return nil }
        let files = FileManager.default
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        let entries = try? files.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: Array(keys)
        )
        let older = (entries ?? []).compactMap { file -> (URL, Date)? in
            let filename = file.lastPathComponent
            guard filename != url.lastPathComponent, file.pathExtension == "glsl",
                  filename.hasPrefix("Compare_Combined_") || filename.hasPrefix("Compare_Split_") else { return nil }
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return (file, values.contentModificationDate ?? .distantPast)
        }
        for (file, _) in older.sorted(by: { $0.1 > $1.1 }).dropFirst(7) {
            try? files.removeItem(at: file)
        }
        return url
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func cached(_ source: String, name: String) -> URL? {
        let url = cacheDirectory.appendingPathComponent(name).appendingPathExtension("glsl")
        let bytes = Data(source.utf8)
        if (try? Data(contentsOf: url)) == bytes { return url }
        do {
            try bytes.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    fileprivate enum Shader: String {
        case fsr = "FSR_EASU_RCAS"
        case fsrcnnx = "FSRCNNX_x2_8_0_4_1"
        case anime4k = "Anime4K_Restore_Upscale"
        case cleanup = "Deband_Deblock"
        case capture = "Compare_Capture"
        case split = "Compare_Split"

        var bundledURL: URL? {
            Bundle.main.url(forResource: rawValue, withExtension: "glsl", subdirectory: "Shaders")
                ?? Bundle.main.url(forResource: rawValue, withExtension: "glsl")
        }

        var source: String {
            if let url = bundledURL, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                return text
            }
            return embedded
        }

        func url(defines: [String: String] = [:]) -> URL? {
            if defines.isEmpty, let url = bundledURL { return url }
            var text = source
            var name = rawValue
            for (key, value) in defines.sorted(by: { $0.key < $1.key }) {
                let original = key == "SR_SHARPEN" ? "0.450000" : "1"
                text = text.replacingOccurrences(of: "#define \(key) \(original)", with: "#define \(key) \(value)")
                name += "_\(key)_\(value)"
            }
            return cached(text, name: name)
        }
    }

    // AVPlayerEngine preloads isComposable asynchronously. Never force synchronous network I/O for an HLS item.
    @MainActor static func applyCoreImageFallback(to item: AVPlayerItem, parameters: VideoSRParameters) {
        let asset = item.asset
        let path = (asset as? AVURLAsset)?.url.path.lowercased() ?? ""
        guard parameters.snapshot.preset != .off, !path.hasSuffix(".m3u8"), !path.contains("/m3u8/"),
              case .loaded(true) = asset.status(of: .isComposable) else {
            item.videoComposition = nil
            return
        }
        item.videoComposition = AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { @Sendable request in
            let config = parameters.snapshot
            let input = request.sourceImage
            let extent = input.extent
            let strength = config.sharpenStrength
            var output = input.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: 1.4, kCIInputIntensityKey: 0.85 * strength,
                ])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.0 + 0.035 * strength])
                .cropped(to: extent)
            if config.splitCompareEnabled {
                let x = (extent.minX + extent.width * CGFloat(config.splitPosition)).rounded()
                let left = CGRect(x: extent.minX, y: extent.minY, width: x - extent.minX, height: extent.height)
                let line = CGRect(x: x - 1, y: extent.minY, width: 2, height: extent.height)
                let divider = CIImage(color: CIColor(red: 0.87, green: 1, blue: 0.98)).cropped(to: line)
                output = divider.composited(over: input.cropped(to: left).composited(over: output))
            }
            request.finish(with: output.cropped(to: extent), context: nil)
        })
    }
}

// MARK: - Embedded shader resources

// Mirror the six Shaders/*.glsl resources here so test hosts and bundles that omit GLSL still work.
private extension VideoSRShaderManager.Shader {
    var embedded: String {
        switch self {
        case .capture:
            return #"""
//!HOOK MAIN
//!BIND HOOKED
//!SAVE ORIG_FRAME
//!DESC STV | Capture unprocessed RGB

vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

"""#
        case .cleanup:
            return #"""
//!HOOK MAIN
//!BIND HOOKED
//!DESC STV | DCT block edges and gradient debanding

#define SR_DEBLOCK 1
#define SR_DEBAND 1

float magnitude(vec3 v) {
    v = abs(v);
    return max(v.r, max(v.g, v.b));
}

// Reject true edges and texture. A compression step is larger than either
// adjacent slope and confined to the two pixels straddling an 8x8 boundary.
vec3 blockCorrection(vec3 center, vec2 axis) {
    vec3 across = HOOKED_texOff(axis).rgb;
    vec3 before = HOOKED_texOff(-axis).rgb;
    vec3 after = HOOKED_texOff(2.0 * axis).rgb;
    vec3 delta = across - center;
    float peak = magnitude(delta);
    float slope = max(magnitude(before - center), magnitude(after - across));
    float confidence = smoothstep(0.001, 0.012, peak - 1.5 * slope);
    return delta * (0.31 * confidence * (1.0 - smoothstep(0.035, 0.085, peak)));
}

vec3 random3(vec2 pixel) {
    vec3 h = fract(pixel.xyx * vec3(0.1031, 0.1030, 0.0973));
    h += dot(h, h.yzx + 33.33);
    return fract((h.xxy + h.yzz) * h.zyx);
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec2 pixel = floor(HOOKED_pos * HOOKED_size);
    vec3 result = c.rgb;
#if SR_DEBLOCK
    vec2 block = mod(pixel, 8.0);
    if (block.x == 0.0 || block.x == 7.0)
        result += blockCorrection(c.rgb, vec2(block.x == 0.0 ? -1.0 : 1.0, 0.0));
    if (block.y == 0.0 || block.y == 7.0)
        result += blockCorrection(c.rgb, vec2(0.0, block.y == 0.0 ? -1.0 : 1.0));
#endif
#if SR_DEBAND
    vec3 seed = random3(pixel);
    vec2 offset = vec2(1.5 + 3.5 * seed.x, 4.0 * seed.y - 2.0);
    vec2 perpendicular = vec2(-offset.y, offset.x);
    vec3 a = HOOKED_texOff(offset).rgb;
    vec3 b = HOOKED_texOff(-offset).rgb;
    vec3 d = HOOKED_texOff(perpendicular).rgb;
    vec3 e = HOOKED_texOff(-perpendicular).rgb;
    vec3 average = 0.25 * (a + b + d + e);
    float variation = max(max(magnitude(a - c.rgb), magnitude(b - c.rgb)),
                          max(magnitude(d - c.rgb), magnitude(e - c.rgb)));
    float flatness = (1.0 - smoothstep(0.010, 0.028, variation))
                   * (1.0 - smoothstep(0.003, 0.009, magnitude(average - c.rgb)));
    float triangular = seed.z - random3(pixel + vec2(71.0, 107.0)).z;
    result += flatness * (0.67 * (average - result) + triangular / 255.0);
#endif
    return vec4(result, c.a);
}
"""#
        case .fsr:
            return #"""
// GLSL adaptation of FidelityFX Super Resolution 1.0, ffx_fsr1.h
// https://github.com/GPUOpen-Effects/FidelityFX-FSR
// Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSR 1.0 | EASU

// Layout around the output sample, in source texels:
//    b c
//  e f g h
//  i j k l
//    n o
const vec2 taps[12] = vec2[12](
    vec2(0,-1), vec2(1,-1),
    vec2(-1,0), vec2(0,0), vec2(1,0), vec2(2,0),
    vec2(-1,1), vec2(0,1), vec2(1,1), vec2(2,1),
    vec2(0,2), vec2(1,2)
);

vec3 easuEdge(float up, float left, float center, float right, float down) {
    vec2 a = vec2(left, up), b = vec2(right, down);
    vec2 slope = b - a;
    vec2 peak = max(abs(b - center), abs(center - a));
    vec2 coherence = min(abs(slope) / max(peak, vec2(1e-6)), vec2(1.0));
    return vec3(slope, dot(coherence, coherence));
}

vec4 hook() {
    vec2 pixel = HOOKED_pos * HOOKED_size - 0.5;
    vec2 f = fract(pixel);
    vec2 origin = floor(pixel) + 0.5;
    vec4 c[12];
    float y[12];
    for (int i = 0; i < 12; ++i) {
        c[i] = HOOKED_tex((origin + taps[i]) * HOOKED_pt);
        y[i] = dot(c[i].rgb, vec3(0.5, 1.0, 0.5));
    }
    vec3 top = mix(easuEdge(y[0], y[2], y[3], y[4], y[7]),
                   easuEdge(y[1], y[3], y[4], y[5], y[8]), f.x);
    vec3 bottom = mix(easuEdge(y[3], y[6], y[7], y[8], y[10]),
                      easuEdge(y[4], y[7], y[8], y[9], y[11]), f.x);
    vec3 edge = mix(top, bottom, f.y);
    vec2 dir = dot(edge.xy, edge.xy) < 1.0 / 32768.0 ? vec2(1, 0) : normalize(edge.xy);
    float strength = edge.z * edge.z * 0.25;
    float stretch = 1.0 / max(abs(dir.x), abs(dir.y));
    vec2 axis = mix(vec2(1.0), vec2(stretch, 0.5), strength);
    float lobe = mix(0.5, 0.21, strength);
    vec4 total = vec4(0.0);
    float weights = 0.0;
    for (int i = 0; i < 12; ++i) {
        vec2 delta = taps[i] - f;
        vec2 v = axis * vec2(dot(delta, dir), dot(delta, vec2(-dir.y, dir.x)));
        float r2 = min(dot(v, v), 1.0 / lobe);
        // Polynomial approximation to windowed Lanczos-2, with a movable first zero.
        float window = 1.0 - lobe * r2;
        float sinc = 1.0 - 0.4 * r2;
        float w = window * window * (1.5625 * sinc * sinc - 0.5625);
        total += c[i] * w;
        weights += w;
    }
    vec4 lo = min(min(c[3], c[4]), min(c[7], c[8]));
    vec4 hi = max(max(c[3], c[4]), max(c[7], c[8]));
    return clamp(total / max(weights, 1e-6), lo, hi);
}

//!HOOK MAIN
//!BIND HOOKED
//!DESC FSR 1.0 | RCAS with noise attenuation

#define SR_SHARPEN 0.450000

float rcasY(vec3 color) {
    return dot(color, vec3(0.5, 1.0, 0.5));
}

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 a = HOOKED_texOff(vec2(0,-1)).rgb;
    vec3 b = HOOKED_texOff(vec2(-1,0)).rgb;
    vec3 c = HOOKED_texOff(vec2(1,0)).rgb;
    vec3 d = HOOKED_texOff(vec2(0,1)).rgb;
    vec3 sum = a + b + c + d;
    vec3 lo = min(min(a, b), min(c, d));
    vec3 hi = max(max(a, b), max(c, d));
    vec3 dark = min(lo, center.rgb) / max(4.0 * hi, vec3(1e-6));
    vec3 light = (1.0 - max(hi, center.rgb)) / max(4.0 * (1.0 - lo), vec3(1e-6));
    vec3 limit = min(dark, light);
    float gain = clamp(min(limit.r, min(limit.g, limit.b)), 0.0, 0.1875);
    float y = rcasY(center.rgb);
    float high = max(y, max(max(rcasY(a), rcasY(b)), max(rcasY(c), rcasY(d))));
    float low = min(y, min(min(rcasY(a), rcasY(b)), min(rcasY(c), rcasY(d))));
    float noise = abs(rcasY(sum) * 0.25 - y) / max(high - low, 1e-6);
    gain *= SR_SHARPEN * (1.0 - 0.5 * min(noise, 1.0));
    return vec4((center.rgb - gain * sum) / (1.0 - 4.0 * gain), center.a);
}
"""#
        case .fsrcnnx:
            return #"""
// Copyright (C) 2017-2021 igv
//
// This program is free software; you can redistribute it and/or
// modify it under the terms of the GNU Lesser General Public
// License as published by the Free Software Foundation; either
// version 3.0 of the License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Lesser General Public License for more details.
//
// You should have received a copy of the GNU Lesser General Public
// License along with this program.  If not, see <https://www.gnu.org/licenses/>.
// Adapted from igv's FSRCNNX_x2_8-0-4-1.glsl release 1.1 (LGPL-3.0-or-later).
// https://github.com/igv/FSRCNN-TensorFlow/releases/download/1.1/FSRCNNX_x2_8-0-4-1.glsl
// STV changes: RGB input support, FP32 literals, deferred RGB reconstruction,
// bounded edge refinement, and conditional execution at enlargement only.

//!HOOK LUMA
//!HOOK RGB
//!BIND HOOKED
//!SAVE SR_Y
//!COMPONENTS 1
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | Source luminance

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
#ifdef RGB_raw
    c.r = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
#endif
    return vec4(c.r, 0.0, 0.0, 1.0);
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | feature map 1
//!BIND SR_Y
//!SAVE FEATURE1
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.157249227,-0.0120896837,0.00614876393,-0.285284877);
    res += vec4(-0.00479003927,0.053744711,-2.47144635e-05,0.00666539418) * SR_Y_texOff(vec2(-2,-2)).r;
    res += vec4(0.00731446873,-0.0309004039,-0.0109181385,-0.00928403251) * SR_Y_texOff(vec2(-2,-1)).r;
    res += vec4(0.0591700897,0.197490707,-0.0197357517,-0.0546554849) * SR_Y_texOff(vec2(-2,0)).r;
    res += vec4(-0.00117643829,-0.0299451072,0.0229587313,0.00219088863) * SR_Y_texOff(vec2(-2,1)).r;
    res += vec4(0.00981013104,0.00809954107,-0.003045202,-0.013203552) * SR_Y_texOff(vec2(-2,2)).r;
    res += vec4(-0.0168330334,-0.0743711442,-0.0259261634,0.0234480482) * SR_Y_texOff(vec2(-1,-2)).r;
    res += vec4(0.0239933785,0.189654171,0.0207756329,-0.0370332375) * SR_Y_texOff(vec2(-1,-1)).r;
    res += vec4(0.00947995018,-0.0652511194,-0.000429279316,-0.0726212189) * SR_Y_texOff(vec2(-1,0)).r;
    res += vec4(0.0297284797,-0.121018663,-0.0202929322,-0.0574462898) * SR_Y_texOff(vec2(-1,1)).r;
    res += vec4(-0.0318185277,0.0840775371,0.0110451309,0.0415569432) * SR_Y_texOff(vec2(-1,2)).r;
    res += vec4(-0.0253141783,0.116825618,0.115972959,0.096316427) * SR_Y_texOff(vec2(0,-2)).r;
    res += vec4(-0.110361584,-0.0276833959,-0.499959409,0.105386719) * SR_Y_texOff(vec2(0,-1)).r;
    res += vec4(1.11004353,0.0646764487,0.0154005717,0.889158666) * SR_Y_texOff(vec2(0,0)).r;
    res += vec4(0.122933067,0.171946883,0.57303381,-0.164554417) * SR_Y_texOff(vec2(0,1)).r;
    res += vec4(-0.00904427283,-0.302396178,-0.158949316,0.0418574028) * SR_Y_texOff(vec2(0,2)).r;
    res += vec4(0.0031942036,-0.131092608,0.00755434064,-0.00164493464) * SR_Y_texOff(vec2(1,-2)).r;
    res += vec4(-0.0995150283,-0.070192121,-0.0130895879,0.134417012) * SR_Y_texOff(vec2(1,-1)).r;
    res += vec4(0.00605190033,-0.153346568,0.0114194006,0.0264683906) * SR_Y_texOff(vec2(1,0)).r;
    res += vec4(0.0244008023,0.1881769,-0.020635115,-0.0628309548) * SR_Y_texOff(vec2(1,1)).r;
    res += vec4(0.0075713126,0.0508594364,0.043042317,-0.0124188792) * SR_Y_texOff(vec2(1,2)).r;
    res += vec4(-0.0166875869,-0.00478655193,0.000671912334,0.0316803232) * SR_Y_texOff(vec2(2,-2)).r;
    res += vec4(-0.00584612694,0.0990798473,-0.0177743826,-0.00661222916) * SR_Y_texOff(vec2(2,-1)).r;
    res += vec4(-0.0972401947,-0.0225446373,-0.00376935746,0.195306271) * SR_Y_texOff(vec2(2,0)).r;
    res += vec4(-0.021683719,-0.18242684,0.00698162615,0.0283037685) * SR_Y_texOff(vec2(2,1)).r;
    res += vec4(-0.00257679913,0.045982711,-0.00802160893,0.00841347873) * SR_Y_texOff(vec2(2,2)).r;
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | feature map 2
//!BIND SR_Y
//!SAVE FEATURE2
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(0.054144755,0.00883067492,-0.0112389578,-0.012786095);
    res += vec4(0.0142660011,0.0137931071,0.00611881074,-0.0104134222) * SR_Y_texOff(vec2(-2,-2)).r;
    res += vec4(0.014729281,-0.0289912857,0.0266769435,0.0933856964) * SR_Y_texOff(vec2(-2,-1)).r;
    res += vec4(-0.173433825,0.111631669,-0.197315738,-0.0581855811) * SR_Y_texOff(vec2(-2,0)).r;
    res += vec4(0.0347507223,-0.0341566652,0.00616676221,0.00752588827) * SR_Y_texOff(vec2(-2,1)).r;
    res += vec4(0.00698843691,-0.0194250215,0.00808301289,-0.00368740922) * SR_Y_texOff(vec2(-2,2)).r;
    res += vec4(0.0233764201,0.0344744995,0.0162145942,0.0979529992) * SR_Y_texOff(vec2(-1,-2)).r;
    res += vec4(0.128079697,-0.101833917,-0.0132977199,-0.00194746221) * SR_Y_texOff(vec2(-1,-1)).r;
    res += vec4(0.428688258,0.122267775,0.704669416,0.0945475698) * SR_Y_texOff(vec2(-1,0)).r;
    res += vec4(0.110744178,-0.013443307,-0.0174900908,-0.168644547) * SR_Y_texOff(vec2(-1,1)).r;
    res += vec4(0.032147862,0.00653578434,0.0300805997,0.042011328) * SR_Y_texOff(vec2(-1,2)).r;
    res += vec4(-0.124034159,0.0950303301,-0.0129648456,-0.268185645) * SR_Y_texOff(vec2(0,-2)).r;
    res += vec4(0.48469609,0.0351924635,0.0223043337,-0.127363071) * SR_Y_texOff(vec2(0,-1)).r;
    res += vec4(-1.93795073,-0.244444206,0.0291962661,-0.383557856) * SR_Y_texOff(vec2(0,0)).r;
    res += vec4(0.639627814,-0.0765938312,-0.0552659817,0.439354599) * SR_Y_texOff(vec2(0,1)).r;
    res += vec4(-0.196972802,-0.0607173257,0.0131113548,0.0542017817) * SR_Y_texOff(vec2(0,2)).r;
    res += vec4(0.0091696009,-0.00315334322,-0.0368777588,-0.0459998287) * SR_Y_texOff(vec2(1,-2)).r;
    res += vec4(0.109699249,0.259790272,0.0304869693,-0.0195200723) * SR_Y_texOff(vec2(1,-1)).r;
    res += vec4(0.288964838,-0.427559197,-0.741415679,0.269544244) * SR_Y_texOff(vec2(1,0)).r;
    res += vec4(0.0892018378,-0.0229137558,0.0244414471,-0.192689896) * SR_Y_texOff(vec2(1,1)).r;
    res += vec4(0.0576358587,0.00278469734,-0.00368615054,-0.0253547113) * SR_Y_texOff(vec2(1,2)).r;
    res += vec4(0.015962407,0.0319602825,0.00194700854,0.00897804927) * SR_Y_texOff(vec2(2,-2)).r;
    res += vec4(0.0552792512,0.0543054342,0.0134062823,0.0545728244) * SR_Y_texOff(vec2(2,-1)).r;
    res += vec4(-0.117009223,0.196332783,0.150389016,0.189182833) * SR_Y_texOff(vec2(2,0)).r;
    res += vec4(-0.00844217837,0.129701793,-0.0330600888,-0.0942063704) * SR_Y_texOff(vec2(2,1)).r;
    res += vec4(0.0118440408,-0.0337875858,0.00550634693,0.0254479162) * SR_Y_texOff(vec2(2,2)).r;
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 1_1
//!BIND FEATURE1
//!BIND FEATURE2
//!SAVE MODEL21
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.0445119962,-0.763235748,0.015632851,-0.242454857);
    res += mat4(0.127900422,-0.0275541823,0.227563351,0.224170938,0.0197204202,-0.0456816256,-0.129667252,0.0564568229,-0.0241488647,-0.0237508193,-0.189963266,0.417766958,-0.181456059,-0.0526473336,0.115438297,-0.0715614855) * FEATURE1_texOff(vec2(-1,-1));
    res += mat4(-0.0660311505,0.0416736752,0.314611256,0.147204146,-0.345667273,-0.00559838163,0.00223504333,0.0819796622,0.00574850477,0.153252423,0.020455746,-0.250054717,-0.0524359569,-0.191162527,-0.107836671,-0.129625484) * FEATURE2_texOff(vec2(-1,-1));
    res += mat4(0.0904538557,-0.0150672039,0.332231075,0.0638923198,0.597579718,-0.245204434,-0.494747847,-0.078319177,0.577187717,-0.0870653912,-0.89665705,-0.214096516,-0.0493861362,-0.0380848758,-0.13453196,-0.0186063014) * FEATURE1_texOff(vec2(-1,0));
    res += mat4(-0.252384126,0.138707474,0.787847877,-0.225162745,0.227743953,0.541766882,0.0866540968,-0.170777753,-0.0598246828,-0.471715868,-1.22428346,0.0454643071,-0.35034427,0.0573085807,0.25301984,-0.0207283068) * FEATURE2_texOff(vec2(-1,0));
    res += mat4(0.0168380383,-0.214243859,-0.0207892973,0.362853378,0.243122518,0.309832215,0.407320589,-0.276210278,-0.0197229013,0.130559623,-0.569788277,-0.297625154,-0.0551432967,0.26140365,-0.141034141,-0.290640622) * FEATURE1_texOff(vec2(-1,1));
    res += mat4(-0.0498303361,0.0224859957,0.19521749,-0.0311204437,0.250171512,-0.589335263,-1.0793941,0.0160885509,0.508162081,0.0482814386,0.0546359122,-0.0501569249,0.140052333,-0.0106841633,-0.094059132,-0.179185614) * FEATURE2_texOff(vec2(-1,1));
    res += mat4(0.0393299945,0.223269135,-0.105506688,-0.160791919,-0.156782597,-0.00422210107,-0.0548228212,0.235205263,0.148338929,0.750352681,0.0797731876,-0.00490013696,-0.0242983382,-0.0308702979,0.0828925222,0.0561857633) * FEATURE1_texOff(vec2(0,-1));
    res += mat4(0.0926392749,-0.0418718457,-0.306040913,-0.188358739,0.0284292586,-0.35848543,-0.79099828,-0.0187337957,-0.249699324,-0.75209868,0.377152383,-0.0259053875,0.0337998159,0.220915303,0.0708771497,-0.281443089) * FEATURE2_texOff(vec2(0,-1));
    res += mat4(-0.528780937,0.57775259,0.0880500451,-0.845247209,-0.339340895,-0.227354333,-0.129852742,0.499030858,1.26132512,-0.763671994,1.56941867,-0.408736378,0.087453194,0.706715882,-0.34195888,-0.326553196) * FEATURE1_texOff(vec2(0,0));
    res += mat4(0.822995722,-0.12362159,-0.185925305,1.66848409,0.200077772,-0.123909399,1.56234384,0.177998349,0.101788484,-0.370740443,1.06266785,-0.312402934,0.0659058541,-0.358546466,-0.186640278,0.673344553) * FEATURE2_texOff(vec2(0,0));
    res += mat4(-0.55441159,-0.189293191,0.246073976,-0.105619393,-0.431808263,0.125793099,-0.267274767,-0.169023544,0.00182219979,-0.439754814,-0.300780177,0.106847234,0.350665599,0.114383444,0.136384934,-0.141738221) * FEATURE1_texOff(vec2(0,1));
    res += mat4(-0.0505668744,0.183146492,0.39573437,-0.229541391,-0.389280349,0.543695152,0.12177708,0.02232958,-0.446286619,-0.405598223,-0.377127945,0.0807068348,0.211672962,0.0281026475,-0.0229265504,0.286860526) * FEATURE2_texOff(vec2(0,1));
    res += mat4(0.196271211,-0.237333491,-2.52084374,-0.198854029,0.22245644,-0.17831929,-0.396232128,-0.168598041,0.191039026,0.255439132,0.458641648,0.277913004,-0.200245395,-0.00610918552,1.38081312,0.0434907526) * FEATURE1_texOff(vec2(1,-1));
    res += mat4(-0.030761119,-0.0524470545,-0.589751244,-0.0816674903,0.405290693,0.254221082,-1.9041003,0.0835462362,-0.248446062,-0.0184739269,0.45100984,0.258761942,0.153708428,0.150313139,-0.0742949545,0.0613216013) * FEATURE2_texOff(vec2(1,-1));
    res += mat4(0.177263826,0.0948876664,0.00838485453,-0.291973233,0.256695032,0.0288751144,-0.462486386,-0.0608786941,0.331099659,-0.0104284398,0.633481801,-0.0027201653,-0.0342350602,0.193880603,-0.246430159,0.0125883585) * FEATURE1_texOff(vec2(1,0));
    res += mat4(0.483943343,-0.0502159745,-1.11141634,-0.396575958,0.211728618,0.0414481424,-0.133239701,-0.0549883768,-0.127500728,0.784430265,-0.00951634534,0.0961041301,-0.475913495,-0.428402513,-0.207239941,-0.395357966) * FEATURE2_texOff(vec2(1,0));
    res += mat4(0.160586953,-0.171589211,0.0865620598,-0.0464400537,-0.268854886,0.172251448,0.0167612322,-0.00329940347,-0.345104456,-0.228030011,-0.00297965552,-0.159765244,0.0500137843,0.102307126,-0.0407028235,0.222862497) * FEATURE1_texOff(vec2(1,1));
    res += mat4(0.699992001,0.083944194,0.0815469548,-0.150917605,-0.0690853074,-0.320087135,0.0780162737,-0.14496398,0.286881506,0.396245003,-0.34391135,0.265742391,0.0988137871,0.347129911,-0.218640268,-0.0648017079) * FEATURE2_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(1.03110576,0.10512089,0.115876094,0.0466635078) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 1_2
//!BIND FEATURE1
//!BIND FEATURE2
//!SAVE MODEL22
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(0.0713458732,-0.140396178,-0.0019562745,0.0153338574);
    res += mat4(-0.0950641856,-0.149664104,-0.0653550029,0.0655386001,-0.0118882004,0.201249152,-0.284459978,-0.479472011,0.11280258,-0.017303098,-0.0558849946,-0.295755208,0.0128202112,0.0199047476,-0.00910275057,-0.0789640173) * FEATURE1_texOff(vec2(-1,-1));
    res += mat4(0.159745798,-0.0476507246,0.146652907,0.0859163031,0.0797316283,-0.338098168,0.237024501,-0.114593126,-0.0352988094,-0.0444888733,-0.210071623,0.130552024,-0.135902971,0.109744281,0.044993829,-0.115566477) * FEATURE2_texOff(vec2(-1,-1));
    res += mat4(-0.0333916284,0.241559416,0.0520512909,0.122810751,-0.0491011217,0.440880656,0.463195682,0.20145601,-0.368859559,0.0367180295,0.248458132,-0.111344285,0.128335506,0.0418004282,-0.0171243027,-0.123194322) * FEATURE1_texOff(vec2(-1,0));
    res += mat4(0.349344641,0.455002248,0.0368724689,0.0748724937,0.500140607,0.0145555437,0.123662986,0.314312071,-0.195198849,-0.0157914646,0.0937998965,-0.223384038,0.503341138,-0.31831941,-0.225919515,0.36395368) * FEATURE2_texOff(vec2(-1,0));
    res += mat4(-0.0742707476,-0.128780112,-0.25331375,0.0666435659,-0.0185621567,0.142744929,-0.0724751204,-0.0781485066,-0.227064833,-0.231477886,0.381492943,-0.165540025,0.0408568829,-0.113964528,0.179739714,-0.0245632306) * FEATURE1_texOff(vec2(-1,1));
    res += mat4(0.118413597,0.0439366139,0.0225226898,-0.00385268731,0.129268542,0.0629177839,0.345511496,-0.185720488,-0.492150217,-0.117100351,0.018862417,-0.110168226,0.0676844567,0.515408576,-0.0898379907,0.341328025) * FEATURE2_texOff(vec2(-1,1));
    res += mat4(-0.263183832,0.02155146,0.309268892,-0.0200904366,0.0678770468,0.176993147,-0.365368128,-0.327451319,0.460801989,-0.154478446,0.118943967,0.701587617,0.273281693,-0.0545057803,-0.347454548,-0.0253226496) * FEATURE1_texOff(vec2(0,-1));
    res += mat4(0.0994316861,0.064256601,0.203150332,0.227695957,-0.10940773,0.446352184,0.0921792611,-0.303309649,-0.0953373984,-0.13313958,0.261541307,-0.287441462,-0.0389687754,0.0338272154,0.280433118,-0.344381303) * FEATURE2_texOff(vec2(0,-1));
    res += mat4(-0.180604294,-0.484079868,0.422254622,0.123870149,0.011748164,-0.598686576,0.305761993,0.193489626,-0.708634257,-0.856737614,0.69449985,-1.45992041,0.0886754394,-0.42934981,-0.152419597,0.241807967) * FEATURE1_texOff(vec2(0,0));
    res += mat4(2.17061138,0.352565229,-0.700835943,-0.482596517,-0.320342928,0.850094318,-0.799350977,0.432984233,0.210677177,1.11032808,1.20923853,1.48145032,-0.414739013,-0.704683661,-0.144317001,-0.681113303) * FEATURE2_texOff(vec2(0,0));
    res += mat4(-0.148935661,0.140001982,0.242560431,-0.209847346,-0.158056438,0.146322474,-0.218785465,0.517459691,-0.0143817225,-0.0362622961,-0.00682379445,0.474947274,0.291473299,-0.330632895,-0.244477779,-0.117194667) * FEATURE1_texOff(vec2(0,1));
    res += mat4(0.0455239676,0.349604607,0.129749194,-0.254109591,0.360550106,0.233957365,-0.0188565087,-0.052618131,0.147142455,0.821282208,0.0819099844,-0.0851665437,0.373956829,0.130469576,0.148116738,-0.213469833) * FEATURE2_texOff(vec2(0,1));
    res += mat4(-0.207672045,-0.0932599306,0.0648527294,-0.237477064,-0.0927826911,0.184820026,0.413118809,0.328006923,-0.209918573,0.2130927,-0.0362745784,0.0191331822,0.159036845,0.0303016249,0.120732531,0.245142505) * FEATURE1_texOff(vec2(1,-1));
    res += mat4(-0.0135009605,-0.0101303058,0.0752487555,0.053337384,-0.025353726,0.131861493,-0.126318112,0.0249524713,-0.147726148,0.323655903,0.077329129,-0.14396733,-0.200589091,0.0892757252,0.0398719944,0.367519289) * FEATURE2_texOff(vec2(1,-1));
    res += mat4(-0.0193535499,-0.22569181,0.0341436081,0.0795947611,0.14968574,-0.278472573,-0.0582313314,-0.278606534,-0.166612804,-0.653412104,0.269585431,-0.0179719906,0.00159763545,0.0139929885,-0.170648605,-0.327476561) * FEATURE1_texOff(vec2(1,0));
    res += mat4(-0.717083633,0.0868831277,0.18290785,-0.0076045366,0.152591243,-0.255889684,0.08932098,-0.342603952,-0.287110776,-0.244506299,0.167630464,0.211641505,0.0883995518,-0.388033152,0.263683528,-0.251450598) * FEATURE2_texOff(vec2(1,0));
    res += mat4(-0.186127082,0.200068638,-0.150118679,0.152520388,0.196922883,0.11740683,-0.128106043,-0.0854888409,0.0290613435,-0.0538076498,-0.0251582786,0.0692845508,0.0384319015,0.288813859,0.11518044,0.099042125) * FEATURE1_texOff(vec2(1,1));
    res += mat4(-0.0344385803,0.127037138,0.0922426954,-0.0426749103,-0.16564922,-0.327332854,-0.0282224026,0.109939612,-0.111323044,0.294329017,-0.218111292,-0.317765772,-0.109653674,-0.05082931,-0.0256164856,-0.0388228968) * FEATURE2_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(0.714240789,0.0686190054,0.39999333,-1.02472126) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 2_1
//!BIND MODEL21
//!BIND MODEL22
//!SAVE MODEL1
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(0.0203563515,0.190243691,-0.0757935122,0.0393617526);
    res += mat4(-0.108055867,-0.0400269516,0.104288168,-0.199434668,0.0172465779,-0.0829331055,-0.127867728,-0.0762506872,-0.0593080409,-0.0305212252,0.132619262,-0.338093311,-0.0722763315,-0.197551891,-0.0223602932,0.225102916) * MODEL21_texOff(vec2(-1,-1));
    res += mat4(0.174767822,0.0297168866,0.105485573,0.0803295821,-0.0338115767,-0.388537794,-0.354024678,-0.0719623491,-0.065602228,-0.0469004512,0.137941957,0.0319863893,0.0799935684,-0.00991275534,0.169845596,-0.0108015276) * MODEL22_texOff(vec2(-1,-1));
    res += mat4(0.158789814,0.399544388,-0.0333226584,0.237326726,-0.161693096,0.0659186244,0.0141129801,-0.0541022196,-0.574374259,0.112148777,0.42598176,0.0280795228,-0.372171432,-0.349637419,0.0997273251,-0.00799204502) * MODEL21_texOff(vec2(-1,0));
    res += mat4(0.0928084031,0.310765862,0.137529999,0.155061752,-0.0780353919,-0.0102957757,-0.205675215,-0.392797947,-1.21121526,0.0213295855,0.139654502,0.049201604,-0.0569122136,-0.169188634,-0.153532565,0.280090481) * MODEL22_texOff(vec2(-1,0));
    res += mat4(0.249474406,-0.0363066755,0.095917955,-0.00481017493,-0.0195793901,0.0451166369,0.147077307,-0.0050059855,0.288695812,-0.322114795,-0.706210434,0.164665997,-0.00925205275,-0.125446126,0.0217506737,-0.0678806379) * MODEL21_texOff(vec2(-1,1));
    res += mat4(-0.0686557442,-0.0414490625,-0.185595408,0.0264346339,-0.0296857115,-0.0431593284,0.0669397041,-0.0946076661,-0.203691438,-0.133610174,-0.209990397,-0.132793695,-0.100215517,-0.0368575826,-0.1660963,0.0728288889) * MODEL22_texOff(vec2(-1,1));
    res += mat4(0.550432086,0.293923259,0.470474303,0.212951422,0.0843106732,-0.197862446,-0.329822481,0.191909418,0.198074237,-0.0644423813,0.00911701098,-0.212485686,0.0804558471,-0.113018893,-0.627665281,0.186116353) * MODEL21_texOff(vec2(0,-1));
    res += mat4(-0.335766852,0.209341332,0.43554166,0.155050278,-0.651096404,-0.17518574,-0.206016853,-0.171020508,-0.120236032,-0.25003168,0.107474543,-0.241843432,0.0133954072,-0.0555886105,0.151467398,0.273911566) * MODEL22_texOff(vec2(0,-1));
    res += mat4(-0.300627351,-0.269947201,-0.198201358,-0.00329525489,0.0307833012,0.367158622,-0.0966020003,-0.283655643,0.429726422,0.617190361,0.67234838,0.270511746,-0.143814132,-0.0873940736,-0.700103104,-0.205225036) * MODEL21_texOff(vec2(0,0));
    res += mat4(-0.287502468,-1.62305582,-0.673339844,-0.964244843,-0.196496069,0.248581246,0.123690039,-1.14239419,-0.0412602946,0.341200262,0.396279424,-0.249076188,-0.00580655783,-0.457870871,-0.241826013,0.535779595) * MODEL22_texOff(vec2(0,0));
    res += mat4(0.00623617135,0.192523003,0.082497716,0.0561275147,0.0929671526,0.0698546022,0.381693959,0.0395248421,-0.071951203,0.05649174,-0.1297784,0.12455117,0.0012355838,-0.0990515724,0.421351969,-0.164581671) * MODEL21_texOff(vec2(0,1));
    res += mat4(-0.0611936338,-0.0220258161,-0.00409352779,-0.106032841,-0.0583154149,-0.0171997752,0.105854608,0.279317081,-0.233931705,-0.197200954,-0.0600687191,-0.0684379041,0.0243016034,-0.211107939,-0.204297185,0.0724857897) * MODEL22_texOff(vec2(0,1));
    res += mat4(-0.0833447948,-0.0533220991,0.0767802373,0.11823485,-0.0223299079,-0.04793448,-0.0119727496,0.0524821877,-0.0334780365,0.0719002187,0.0439689308,0.0475181229,0.0764308497,0.00867137965,-0.170070782,0.0657354295) * MODEL21_texOff(vec2(1,-1));
    res += mat4(0.139169648,0.0739523396,0.0565792546,-0.0430364646,0.0943084583,0.0102064209,0.0120795257,-0.0841303989,0.157324612,0.0164279472,0.0988841355,-0.14306134,-0.0572808869,-0.0844292492,0.0621565618,0.0923799053) * MODEL22_texOff(vec2(1,-1));
    res += mat4(-0.122310787,-0.244193032,-0.241065085,-0.0162935723,0.0695567727,-0.00285837101,-0.0059417244,0.071516417,-0.0668491796,-0.14995724,0.0869924054,0.0553652905,0.27295661,0.137003958,-0.128218353,-0.145186007) * MODEL21_texOff(vec2(1,0));
    res += mat4(0.133195221,0.00210796623,-0.111673445,-0.416860193,0.0534659475,0.00378607865,-0.0366065912,0.104770184,0.149126083,0.0782341659,0.0949895009,-0.116090864,-0.10571333,-0.269971877,-0.119330563,0.214230433) * MODEL22_texOff(vec2(1,0));
    res += mat4(0.00415652059,-0.106549986,-0.0629659668,-0.114476889,0.0318886638,-0.0562519319,0.00434224727,0.0226082988,-0.145619899,-0.239865616,-0.262504667,-0.0710547045,0.00679042051,0.00185440888,0.101934887,-0.0186133962) * MODEL21_texOff(vec2(1,1));
    res += mat4(0.0732532218,0.151685983,0.0580205545,0.1968977,-0.00666195247,-0.159784213,-0.0990600511,-0.105918892,0.0718481168,-0.222273871,-0.167569667,-0.15000172,-0.0568779111,-0.0582777932,-0.0844587535,-0.0263266414) * MODEL22_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(-0.245952919,0.756346464,-0.0705636814,-0.0094820559) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 2_2
//!BIND MODEL21
//!BIND MODEL22
//!SAVE MODEL2
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.0448397286,-0.164926797,-0.119254358,-0.00610735593);
    res += mat4(0.072484076,-0.0480341166,-0.108239152,-0.144702196,0.0723197237,0.0481830575,0.000944812666,0.0353565887,-0.0653375909,0.00296476227,-0.0016588599,-0.207565188,0.0403469168,0.392997116,0.0342363268,0.142723009) * MODEL21_texOff(vec2(-1,-1));
    res += mat4(-0.0743464828,0.184442073,0.025629634,-0.280858278,0.0351609662,0.327700824,-0.0205841139,-0.535580933,0.0681906566,0.205805227,-0.047984764,-0.373526275,-0.0261550359,-0.114888407,-0.232901797,0.0728458986) * MODEL22_texOff(vec2(-1,-1));
    res += mat4(-0.123609774,0.12513344,-0.133943126,0.0198749267,-0.132592022,-2.2431972,-0.0680834427,-0.567176461,-0.343192518,-0.0983135104,-0.220713809,-0.237487912,0.0127309207,1.30760443,0.0848151743,-0.19285959) * MODEL21_texOff(vec2(-1,0));
    res += mat4(-0.0471093133,-0.151362851,-0.0134263765,-0.151925236,-0.526024222,0.229162171,0.408897579,-0.431534052,0.0933236033,-1.03866947,0.00159581937,-0.27378875,-0.0246253964,-0.27229616,-0.177063346,-0.229127973) * MODEL22_texOff(vec2(-1,0));
    res += mat4(-0.00175523479,0.190393552,-0.0740704238,-0.0917679518,0.0323882811,-0.302910805,0.0532565415,-0.0651542619,0.48686862,0.853927255,0.415196031,0.261966258,-0.0413270295,0.140422776,0.102732047,0.327422857) * MODEL21_texOff(vec2(-1,1));
    res += mat4(0.182834625,0.0274682324,-0.116988286,0.0327291004,0.178624421,-0.656954646,-0.0609031208,-0.167660102,-0.148109272,0.288906753,0.124608912,0.220359743,-0.0366856977,0.153947085,0.0069492301,-0.154400244) * MODEL22_texOff(vec2(-1,1));
    res += mat4(0.207399294,-0.0717074573,-0.0196173377,-0.09569107,0.0728898123,0.0484567955,0.306306928,-0.320054054,0.0291527547,-0.0265460256,0.116847605,-0.247997075,0.122422017,0.0745823011,0.186889768,-0.195804924) * MODEL21_texOff(vec2(0,-1));
    res += mat4(0.00199544476,-0.0225235987,0.0812198967,0.0295672398,-0.201693118,-0.2239151,-0.248126239,-0.238194644,-0.0520484373,-0.120049588,0.212195456,-0.157353133,-0.0198472068,0.100108705,-0.108488403,-0.312696904) * MODEL22_texOff(vec2(0,-1));
    res += mat4(0.383833021,0.167877957,0.649624407,0.378360629,-0.219858274,-0.235134318,-0.285224885,0.631002188,0.808302045,0.00393236242,-0.090183191,0.0797894076,-0.227146745,0.708297849,0.151375666,0.218897596) * MODEL21_texOff(vec2(0,0));
    res += mat4(-0.287103176,0.231644824,0.494794816,0.330862045,-0.0623455122,-0.131418571,-0.266466171,0.87250787,0.454108328,0.143358916,-1.12694538,0.642797112,-0.101656139,0.341831714,-0.0991155729,-1.05088377) * MODEL22_texOff(vec2(0,0));
    res += mat4(-0.217960417,0.125894904,-0.115570098,-0.0536149405,-0.0140614463,-0.00914387219,-0.0501774959,-0.357072473,-0.583238602,0.200412318,0.298623919,-0.813916802,0.0142666567,0.0681498945,0.129346803,-0.100193836) * MODEL21_texOff(vec2(0,1));
    res += mat4(0.195283681,-0.309249401,0.306377977,0.193484992,0.074669674,-0.353390247,-0.12695761,-0.223787516,0.247071713,-0.264036357,-0.286277682,0.174010828,-0.0963631943,0.263185054,0.0400718413,-0.359060705) * MODEL22_texOff(vec2(0,1));
    res += mat4(-0.529992759,0.0979989693,0.16667375,-0.154752433,-0.00434431853,0.154020324,0.0594348423,-0.0167275425,-0.10436108,0.0504250899,0.0456700921,0.252503455,0.224135354,-0.16785033,0.153266728,0.290174246) * MODEL21_texOff(vec2(1,-1));
    res += mat4(0.0998796448,0.0385462642,-0.076240018,-0.125589222,0.0281430185,-0.0304958485,-0.144048005,-0.100160517,-0.225768983,0.205609292,0.024853535,-0.138394952,-0.095170863,0.0997417271,0.0275330395,-0.572843254) * MODEL22_texOff(vec2(1,-1));
    res += mat4(0.425616384,0.174511552,-0.240939543,0.313985646,-0.00367953302,0.181928396,-0.0864531323,0.0102691334,-0.339727998,0.110707544,-0.00352288154,-0.220770523,-0.177913934,-0.210611776,0.0352664292,0.361558944) * MODEL21_texOff(vec2(1,0));
    res += mat4(-0.0345224254,-0.0669926703,0.0907212943,-0.375873268,-0.045255471,-0.113446467,-0.035887111,-0.185822725,-0.0233245138,-0.0495684743,0.197623461,-0.11657618,-0.0340447538,0.109562434,0.0110175256,-0.826923966) * MODEL22_texOff(vec2(1,0));
    res += mat4(-0.137928069,0.100426778,0.0723998174,-0.151095822,0.061064858,0.0451720171,-0.0231927261,-0.0251553766,0.230608538,0.103320718,-0.131620511,0.113066487,-0.0458516106,-0.115251407,-0.00886503235,-0.0214479379) * MODEL21_texOff(vec2(1,1));
    res += mat4(-0.0545783304,-0.0620098189,0.0347074457,0.109679922,0.00366644259,-0.0413107499,0.144325018,-0.116103671,-0.00616249861,-0.0252977479,0.323001921,-0.253662616,-0.0565439649,0.082758382,-0.00717263762,-0.198332995) * MODEL22_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(-0.631218851,-0.121536888,0.248744354,0.405170351) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 3_1
//!BIND MODEL1
//!BIND MODEL2
//!SAVE MODEL21
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.0410279632,-0.111172363,-0.0406232849,-0.093949616);
    res += mat4(0.12216758,0.0083215842,-0.0162804015,0.0316714197,-0.220581338,0.150043577,0.21095553,0.27418679,0.0956874341,-0.0896854699,-0.16570656,-0.13497594,0.0601499565,-0.152384594,-0.182808757,-0.272765368) * MODEL1_texOff(vec2(-1,-1));
    res += mat4(-0.0918163508,0.156448558,0.113317445,0.221595317,-0.0623677,-0.0497728772,-0.0372809023,-0.0258478187,-0.136492297,0.105388463,0.329287499,0.269325614,-0.0347631797,-0.147052318,0.00967924017,-0.0542853326) * MODEL2_texOff(vec2(-1,-1));
    res += mat4(0.133117795,-0.0964357853,-0.0706946701,0.1593225,-0.481594324,0.122409217,-0.0870430991,0.00050102768,-0.0242684502,-0.225643605,0.136723831,0.0474774018,0.688665032,-0.00653261272,0.184157476,-0.135499388) * MODEL1_texOff(vec2(-1,0));
    res += mat4(-0.104959168,0.0515934229,0.112863146,0.168804005,-0.00840411708,-0.0006375144,-0.0598374009,0.142441645,-0.0048398925,0.183216766,0.0231959503,0.0816788375,-0.13217108,0.0397678018,-0.00583453942,0.578457355) * MODEL2_texOff(vec2(-1,0));
    res += mat4(0.143869385,-0.0694608167,-0.0428275354,0.159999654,-0.165125445,0.138888389,-0.0895452574,0.256983191,0.315043211,-0.0910519883,0.0367441215,0.190366969,0.280584127,-0.0444608182,0.00593852764,-0.258586943) * MODEL1_texOff(vec2(-1,1));
    res += mat4(-0.121749423,0.0191769022,-0.00654534623,0.139121786,0.0998920649,-0.016279893,0.0502282195,0.0370145924,0.0290782172,-0.00995549094,0.0142515479,0.124866158,-0.00769125717,0.0251651499,0.219057292,0.00200691307) * MODEL2_texOff(vec2(-1,1));
    res += mat4(0.266668558,-0.16255115,-0.393880069,-0.0253848694,0.0987015441,0.203361645,0.312809914,0.460889399,0.062000338,-0.138997257,-0.309586346,-0.402351111,-0.110577755,0.11154066,0.363995075,0.0645622835) * MODEL1_texOff(vec2(0,-1));
    res += mat4(-0.213588566,-0.103534371,0.179502636,0.18282102,0.0780984908,0.065672867,0.00336786918,0.136134565,0.171265423,-0.0172833093,-0.05021834,0.291041166,0.0691247657,0.193572074,0.065221414,0.160824075) * MODEL2_texOff(vec2(0,-1));
    res += mat4(0.824346066,-0.0979344249,-0.0366373993,0.16922611,0.551786959,0.328249454,-0.790551186,-0.446292371,-0.080315657,0.117250934,0.186432764,0.147101685,0.129600555,-0.100410372,0.317417204,-0.118176632) * MODEL1_texOff(vec2(0,0));
    res += mat4(0.0259374529,-0.093480885,0.300887465,0.395792782,-0.404882193,0.1461934,-0.181909636,-0.190881029,0.319318652,-0.743809998,0.191950947,-0.206518874,0.175223619,-0.684003711,0.158851907,-0.395606488) * MODEL2_texOff(vec2(0,0));
    res += mat4(0.157444239,-0.0114925103,-0.120827794,0.20582664,0.287920922,-0.0419875607,-0.190205961,-0.272386372,-0.108622335,-0.0870924965,0.860593796,0.265662223,-0.165376306,0.0816384852,-0.0137870563,0.143385485) * MODEL1_texOff(vec2(0,1));
    res += mat4(-0.156590924,-0.0307490081,-0.105560467,0.257359266,-0.118682116,0.114147179,-0.0272745658,-0.104911484,0.244531602,-0.00278645474,-0.175956935,-0.155697957,0.0550616309,0.170438364,0.0853662938,0.328085691) * MODEL2_texOff(vec2(0,1));
    res += mat4(0.146066934,0.420205265,-0.363831282,-0.0958623067,-0.0492525361,-0.366423428,0.0794373304,0.0399017669,0.062919803,0.166295916,-0.100149393,-0.0587460734,-0.0396478698,0.00173207547,0.0314909481,-0.0202700831) * MODEL1_texOff(vec2(1,-1));
    res += mat4(-0.0964399129,0.0380319655,0.0396055467,0.0265473183,-0.0161637403,-0.187292457,0.16700004,0.00294664805,-0.109384127,-0.362920195,-0.0562992506,0.17926842,-0.0203859098,0.098399125,0.00586117199,0.162745565) * MODEL2_texOff(vec2(1,-1));
    res += mat4(-0.111797422,0.756232917,-0.204624891,0.167784229,-0.206348613,-0.602354527,-0.573920965,0.511049688,-0.0715268925,-0.137379348,0.125142038,-0.0477442294,0.496137798,0.268888712,0.314631671,-0.519715369) * MODEL1_texOff(vec2(1,0));
    res += mat4(-0.131480545,0.0746279135,0.345769942,0.256485641,0.0839370117,-0.613651156,-0.464629501,0.0612256154,-0.191056356,-0.093513675,-0.242603004,0.210295901,0.157535002,0.614506125,0.336815417,-0.0974092856) * MODEL2_texOff(vec2(1,0));
    res += mat4(0.0565315336,0.239335909,-0.0932938233,0.155528381,0.0123879109,-0.124771923,-0.0564610139,-0.112579904,-0.0104600471,0.04826295,0.231647223,0.108371757,-0.0525921434,0.0643989593,-0.0525734611,-0.0503251366) * MODEL1_texOff(vec2(1,1));
    res += mat4(-0.183536634,0.0978360474,-0.11118196,0.210929915,0.050937295,-0.199268684,0.0677929744,-0.0870024711,-0.0412262082,-0.0697719157,-0.0967373848,0.0137308547,0.0195730422,0.0410240144,0.115721017,0.228347957) * MODEL2_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(0.199151933,-0.127575666,-0.062286403,0.158636957) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 3_2
//!BIND MODEL1
//!BIND MODEL2
//!SAVE MODEL22
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.00890843291,-0.0336172059,0.0177190825,0.0529975407);
    res += mat4(-0.0275970958,0.0141968234,0.118154451,-0.057224527,0.116134793,-0.115644477,-0.254964024,0.0882879272,-0.0715355501,0.0151285669,0.107938439,0.0650847703,-0.15971522,0.0669793561,0.20844017,-0.0951152444) * MODEL1_texOff(vec2(-1,-1));
    res += mat4(0.0404323228,-0.0206144322,-0.108042061,-0.203847736,0.0248847269,-0.00646811211,0.0389525443,0.00110268628,0.0885242075,0.0295896344,-0.332379013,0.193513855,-0.0466548875,0.102388605,0.125787064,-0.154175624) * MODEL2_texOff(vec2(-1,-1));
    res += mat4(-0.00765205408,0.0361139886,0.174980491,-0.205198914,0.00226921332,-0.0282937754,-0.203901932,-0.234346882,-0.0357327871,-0.0570764989,0.29258588,-0.198834971,-0.0584560707,-0.0341510922,0.130096182,0.518449247) * MODEL1_texOff(vec2(-1,0));
    res += mat4(0.0884973928,0.033352714,0.0180535931,-0.265512288,0.0433661044,0.0104369186,0.00109090738,-0.0705273598,-0.0602585524,0.242026985,-0.473184109,-0.804029047,0.306682855,-0.246692568,0.0938910693,-0.200260326) * MODEL2_texOff(vec2(-1,0));
    res += mat4(0.0549152903,0.0291299298,0.0946277007,-0.0581608228,0.06691809,-0.0635575056,-0.242797017,-0.267755032,0.222677618,0.130157024,-0.151970997,0.0671724305,-0.0526433289,0.189835176,0.238374531,0.219171181) * MODEL1_texOff(vec2(-1,1));
    res += mat4(-0.0234222636,0.0238620285,0.042763032,-0.108056337,0.0332126953,-0.00390515756,0.0293126032,0.0161924213,0.0453971028,0.0131999953,-0.0689036697,0.234900996,0.101334415,0.270657003,0.119142689,-0.283082187) * MODEL2_texOff(vec2(-1,1));
    res += mat4(0.0181465242,-0.0571886636,0.4875229,-0.424402028,0.433110416,0.106671251,-0.527703404,0.111056708,-0.117944732,-0.0273578558,0.179847658,-0.282960236,0.101238512,-0.252848804,0.169760868,0.112171002) * MODEL1_texOff(vec2(0,-1));
    res += mat4(-0.140413091,-0.0984055623,-0.0279541295,-0.13212125,-0.0841855705,0.133617103,-0.14587906,-0.00440954557,0.220375404,0.145571455,-0.236204296,-0.0329121426,-0.168354779,0.028959753,0.342454761,0.0143845873) * MODEL2_texOff(vec2(0,-1));
    res += mat4(0.0287246015,0.194828078,0.599895537,0.119211413,-0.626910925,0.87243247,-0.639963865,-0.420149773,-0.335506618,-0.156690404,-0.439641207,0.152582884,0.557339907,0.232432485,0.27628848,0.0406046212) * MODEL1_texOff(vec2(0,0));
    res += mat4(0.389009655,-0.0574061163,-0.14682433,-0.59533602,-0.136321515,-0.22246705,-0.223772332,0.273809701,-0.486811429,-0.502935171,-0.357025623,-0.177626327,-0.0176672954,-0.43186608,1.03958881,0.172839507) * MODEL2_texOff(vec2(0,0));
    res += mat4(0.133730412,-0.0809440389,0.160049886,-0.11088115,-0.23761788,-0.153276861,-0.0447455831,0.25153321,0.484827846,-0.0915748402,-0.0336527303,-0.214188471,0.21251297,0.3237876,0.00222723302,-0.0167857185) * MODEL1_texOff(vec2(0,1));
    res += mat4(0.0457934998,0.0510537699,-0.0519523509,-0.450632662,-0.102920495,0.0116113182,-0.175074816,-0.00487582013,0.150697738,0.0633068457,-0.162854999,-0.0144928666,0.140875682,0.289618015,0.0803691521,-0.493009657) * MODEL2_texOff(vec2(0,1));
    res += mat4(-0.0484248884,0.137129799,-0.123547539,-0.261859477,-0.0280395895,0.024879599,0.120410517,0.324657619,0.0426272377,-0.0520061068,0.0575957447,-0.261364609,0.116529554,-0.0390013494,-0.0470846109,-0.00146630232) * MODEL1_texOff(vec2(1,-1));
    res += mat4(-0.106676288,-0.0869804695,-0.00993322488,-0.135589272,-0.0760413781,0.13777703,-0.0263407957,0.0880135521,0.149626985,-0.0487459265,0.128685191,0.221849158,0.172334954,-0.0165541302,-0.0690477639,-0.23884581) * MODEL2_texOff(vec2(1,-1));
    res += mat4(-0.423643112,0.0465179123,-0.152645662,0.142644048,0.591393292,-0.10823492,0.273127586,-0.268764049,-0.462868303,-0.0537119322,-0.159761563,0.0528527685,-0.348508507,0.139511093,0.0642972291,0.0323829316) * MODEL1_texOff(vec2(1,0));
    res += mat4(0.00667133974,-0.0482029878,-0.17072764,-0.1001397,0.053982202,-0.162445322,0.491355002,0.368786126,0.0491421781,0.131137654,0.0992425829,-0.463609844,-0.341587365,-0.0153833786,-0.0270162132,-0.0935514942) * MODEL2_texOff(vec2(1,0));
    res += mat4(-0.173825815,0.045854155,-0.0653749183,-0.0156540927,-0.0357586294,-0.148617834,0.179803506,-0.131030798,0.0783249065,-0.0261360016,-0.104706697,0.338553756,-0.0339452811,0.229962885,-0.14083223,-0.0352708548) * MODEL1_texOff(vec2(1,1));
    res += mat4(0.0463018082,0.056567464,-0.0538956597,-0.235486299,0.0297824126,0.0307939313,0.127179101,-0.102569886,0.106048211,-0.0703211054,-0.00830623507,0.0474255048,0.0442508422,0.156955943,-0.0442709513,-0.118870467) * MODEL2_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(0.736652493,1.00138509,-0.0276311748,0.0734841898) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 4_1
//!BIND MODEL21
//!BIND MODEL22
//!SAVE MODEL1
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.130616099,-0.0808217376,-0.288012356,0.0099629527);
    res += mat4(-0.103353985,0.054130014,-0.0804840475,-0.0334571414,-0.0264753755,0.11188402,0.118601322,-0.0127575425,0.223659337,0.00252861623,0.0985530615,0.0685181618,-0.18848756,0.0530862808,-0.048206307,0.0375233069) * MODEL21_texOff(vec2(-1,-1));
    res += mat4(0.18370688,-0.0632847175,0.00166139193,0.0392861217,0.29238832,-0.171390221,0.190758795,0.0550456829,0.0644215345,-0.104645699,0.0187383033,0.0770180151,0.193384662,-0.0455715768,0.0375007354,-0.105310991) * MODEL22_texOff(vec2(-1,-1));
    res += mat4(-0.0972480997,0.282045186,0.0114549007,-0.0954328626,0.0706252009,0.482906461,-0.637151718,0.000518098939,0.328014344,0.0665246025,-0.0503116399,-0.12611106,0.11141777,-0.205310851,0.142877132,0.392610013) * MODEL21_texOff(vec2(-1,0));
    res += mat4(-0.257172316,0.162726462,-0.494033515,-0.136154622,0.0804422945,-0.423188537,0.0650202706,0.0518481098,-0.0502478555,-0.130579993,0.181448013,0.00908669271,-0.0510044657,-0.16914615,0.0922467113,-0.0314207412) * MODEL22_texOff(vec2(-1,0));
    res += mat4(0.127049834,0.0563284494,-0.0435525142,0.156984791,0.0576847903,0.346169293,-0.0325655155,-0.268897682,-0.134197786,-0.138225377,0.229378417,-0.111181729,-0.140244752,-0.325753123,0.0598510467,0.100803912) * MODEL21_texOff(vec2(-1,1));
    res += mat4(0.169881672,0.349100351,-0.136768103,-0.116587341,-0.209171891,-0.148703426,-0.0569749698,-0.210071728,0.0404917002,-0.137203589,0.0689046755,-0.0367818065,-0.0325474888,-0.0114965448,-0.0137249026,-0.0279692262) * MODEL22_texOff(vec2(-1,1));
    res += mat4(-0.056343399,0.0132494345,-0.243454039,0.0796563774,-0.210915506,0.0387088694,-0.0591037571,0.0955820382,0.466053575,-0.120420247,0.13323696,-0.0285425652,-0.38869527,-0.0434980579,-0.08491344,0.0802380964) * MODEL21_texOff(vec2(0,-1));
    res += mat4(0.0412235633,0.157195926,0.205006927,-0.113866411,0.196271569,0.0594439842,0.0351715498,-0.0129811103,0.205521762,-0.0647534057,0.0373471938,0.0877277255,-0.573464572,0.118867524,-0.114594333,-0.118273303) * MODEL22_texOff(vec2(0,-1));
    res += mat4(-0.200490922,-0.481707305,0.559680283,-0.0327854753,0.0989314392,0.412781894,0.72658366,-0.269204259,0.519584179,-0.235753983,-0.381939322,0.175553024,0.657818377,0.107553996,-0.268814474,0.324272394) * MODEL21_texOff(vec2(0,0));
    res += mat4(-0.322131068,0.297851026,0.226998553,-0.318411648,0.484558016,0.440723687,0.00997563079,-0.312185824,-0.381006718,-0.0553649962,0.0202834141,0.0409953594,0.253275096,0.273161858,0.123752944,0.013424308) * MODEL22_texOff(vec2(0,0));
    res += mat4(0.183554173,0.0549701862,-0.17493166,-0.203002885,0.0263462309,0.278144032,0.0372458845,0.364302188,-0.404788375,0.0660117194,0.486311555,-0.20241636,-0.640348256,0.276550561,0.14170751,0.506444573) * MODEL21_texOff(vec2(0,1));
    res += mat4(0.610697508,-0.157086223,-0.322338313,-0.24979268,-0.48543033,0.0132978223,-0.0609334111,0.12855567,-0.141286403,-0.137904242,-0.025882626,0.135770589,-0.128590286,-0.0577826798,0.0550044551,0.171751082) * MODEL22_texOff(vec2(0,1));
    res += mat4(0.138960943,0.0835867226,0.0309768319,-0.0278116949,-0.0390677825,-0.0111810686,-0.00253181881,0.00695696333,0.0347319357,0.0191543344,0.0314339139,-0.02284275,0.0416300334,0.0249234103,0.121003151,0.114247359) * MODEL21_texOff(vec2(1,-1));
    res += mat4(0.0607251488,0.0386395827,-0.0219341218,-0.110229842,0.148718894,0.0602982007,-0.0280748904,-0.0211924221,0.00428944221,-0.0269144997,0.0814756453,-0.0314031281,-0.0213186052,-0.13629654,0.0382767543,-0.0669511557) * MODEL22_texOff(vec2(1,-1));
    res += mat4(-0.239756197,0.302317202,-0.2398054,0.00419199979,-0.10166052,-0.152103484,-0.152656853,0.0272433311,0.0741761848,0.111637011,0.114972711,-0.0809784532,-0.144814759,-0.094392769,-0.00862800423,0.124322295) * MODEL21_texOff(vec2(1,0));
    res += mat4(-0.0469366573,-0.165598899,-0.102958418,-0.13478741,0.206460178,0.0521226712,-0.136673376,-0.00418729987,0.107718654,0.0184442867,-0.230907306,-0.16370751,-0.0417953692,-0.319086045,-0.15935345,0.0136412177) * MODEL22_texOff(vec2(1,0));
    res += mat4(0.169879898,0.0232755411,-0.0876034424,-0.300834864,0.0789884999,0.00347482157,-0.00647047628,0.0057828431,-0.0190630127,-0.0334153175,-0.0195646342,0.0105131157,0.0995147303,-0.313028902,-0.0724022985,0.0113303456) * MODEL21_texOff(vec2(1,1));
    res += mat4(-0.00277912524,-0.0193455871,-0.0415000133,0.0568981171,-0.274524748,0.122284628,0.189916253,0.1067755,-0.0561975166,-0.150033653,0.052613996,-0.349179894,-0.0692384616,-0.0307095069,0.0498757847,0.00190036453) * MODEL22_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(0.15529272,0.0782765746,0.796694219,-1.16196275) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | mapping 4_2
//!BIND MODEL21
//!BIND MODEL22
//!SAVE MODEL2
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.144309863,-0.134389937,-0.0624338128,-0.109427713);
    res += mat4(-0.0689977407,-0.169378668,0.010928127,0.0609922931,0.0296908002,0.119570099,-0.0694077462,0.0971287414,0.0253518298,0.121304296,0.0703809783,0.00557398703,-0.159594238,-0.133668944,-0.0622441769,-0.0428023115) * MODEL21_texOff(vec2(-1,-1));
    res += mat4(0.0860001668,-0.0226618759,0.160224125,0.0431661494,0.152646109,0.275298238,0.0960300788,-0.0536719263,-0.017177349,0.0457364917,-0.0360932648,-0.0397153609,-0.0277090408,0.0729821548,-0.0145150293,0.0252893269) * MODEL22_texOff(vec2(-1,-1));
    res += mat4(-0.140709192,-0.400749952,-0.0302001201,-0.0606933944,-0.296060055,-0.226311743,0.0721478462,-0.457871199,0.0960150734,-0.160650283,0.244422674,8.82153909e-05,0.147249699,0.325677991,-0.213286161,0.0339313485) * MODEL21_texOff(vec2(-1,0));
    res += mat4(-0.147764876,-0.148788586,-0.197386369,0.0717295334,0.0843430236,0.625999629,-0.121493101,-0.127498761,0.235954911,0.300217122,-0.0825233608,-0.0157950688,0.0706149638,0.176291764,-0.0611497574,-0.0859689489) * MODEL22_texOff(vec2(-1,0));
    res += mat4(0.0174895935,-0.0567042418,0.040914692,0.0258173533,0.142157704,0.123454332,-0.172166243,0.149221614,0.110075146,0.0501539446,0.11004477,-0.108607925,-0.0608497933,0.00878174696,0.0714464113,-0.128519744) * MODEL21_texOff(vec2(-1,1));
    res += mat4(-0.0017177806,-0.146339506,-0.108545378,0.165019587,0.0813829154,0.110206179,-0.0578421876,-0.0232036896,-0.123988882,0.0155465165,0.107911453,-0.0420837887,-0.0775837749,0.0148941157,-0.0502299368,-0.0654754192) * MODEL22_texOff(vec2(-1,1));
    res += mat4(0.091816254,0.0440697595,-0.0515748933,0.041741129,0.0353216231,0.153595418,0.0439723693,-0.128884524,0.107657768,-0.130674019,0.0715952814,-0.0681907684,-0.379876792,0.10239286,-0.0970670804,0.00771686668) * MODEL21_texOff(vec2(0,-1));
    res += mat4(0.0634560958,-0.0550306067,0.207398623,0.0520241298,0.116228759,-0.221866548,0.319968283,0.0606246069,-0.00585118588,-0.066704534,-0.044991795,0.0707788691,-0.332336634,-0.0763893202,-0.0997853428,-0.118100159) * MODEL22_texOff(vec2(0,-1));
    res += mat4(-0.310125887,0.261600971,0.0584651046,0.165649131,-0.00692362338,0.257337153,-0.179329172,-0.27187562,0.0953581259,0.0524105132,0.118308552,0.0583294369,0.503684819,-0.576316714,-0.211962804,-0.314056277) * MODEL21_texOff(vec2(0,0));
    res += mat4(-0.249775544,-0.0146329319,-0.274157554,0.245997503,0.356270671,-0.652862906,-0.428745627,0.205591336,0.173901945,-0.385596871,-0.0958273336,-0.706669152,0.236574829,-0.304672897,-0.259037375,-0.0496727414) * MODEL22_texOff(vec2(0,0));
    res += mat4(-0.0844531357,-0.0321611948,-0.0951840654,0.0577518046,-0.160600349,0.277608663,-0.135500312,-0.0880064145,-0.127764374,-0.0514567234,0.152268291,-0.104091063,-0.276794404,-0.14521946,0.00891183037,0.0231996179) * MODEL21_texOff(vec2(0,1));
    res += mat4(0.260326713,0.0167464651,-0.206407323,0.178206429,0.489021242,0.0559245311,0.122116059,-0.0202587731,-0.405658573,-0.183951184,0.277599841,0.00242751441,-0.262450099,-0.0619418807,0.0153478365,0.0123427548) * MODEL22_texOff(vec2(0,1));
    res += mat4(0.0816635638,-0.0134946266,0.0594766475,-0.055125393,0.0134431897,-0.0652195811,-0.0563635528,-0.00665323716,-0.000411455199,0.0105680684,0.132446736,0.0467248969,0.0301312972,-0.107339703,-0.0363437235,-0.0474153012) * MODEL21_texOff(vec2(1,-1));
    res += mat4(0.019909719,0.0901319087,0.0448978283,0.0505443066,0.0438878424,-0.0494784042,0.0724927336,-0.00706755044,-0.0012125012,0.0295279901,0.0705125034,0.0555334389,-0.0403393507,-0.127117202,0.00179142156,0.146221608) * MODEL22_texOff(vec2(1,-1));
    res += mat4(-0.282729983,0.205239967,0.00427321205,-0.396902472,-0.0782120973,0.196017697,-0.0675340742,0.00279623177,0.0516129024,-0.0352642722,0.0546326488,0.00653406559,-0.106237695,0.136443064,-0.0536947809,0.209811717) * MODEL21_texOff(vec2(1,0));
    res += mat4(0.0045875865,0.216292724,-0.21585764,-0.00473278156,0.12515907,0.12796779,-0.118896492,0.0328494385,0.00760380737,-0.0561547242,0.0335608274,0.433232129,0.00217867992,0.0844521672,-0.210230932,-0.0189208016) * MODEL22_texOff(vec2(1,0));
    res += mat4(0.0933093801,0.154824406,-0.0598701611,0.0357220247,-0.114172667,0.0536412485,-0.0159156844,-0.0445508137,0.1883232,-0.154703841,0.0530619808,0.00593718141,0.0602529086,-0.0435577929,0.00833903905,0.0191930737) * MODEL21_texOff(vec2(1,1));
    res += mat4(-0.035104163,0.211950347,-0.0841927305,0.00794635154,0.0683520362,-0.165700987,0.0611055233,-0.00636675628,0.0330024958,-0.181081846,0.0872574151,0.148566961,-0.130580693,0.00414029974,0.0223289318,-0.0141495746) * MODEL22_texOff(vec2(1,1));
    res = max(res, vec4(0.0)) + vec4(0.57697612,0.171606481,-0.0821026713,0.209214404) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | sub-band residuals 1
//!BIND MODEL1
//!BIND MODEL2
//!BIND FEATURE1
//!SAVE RES1
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(0.0245648548,-0.446778476,0.0197526943,-0.0110000418);
    res += mat4(0.0302665308,-0.926222146,-0.116113476,-0.0506900474,0.271604538,-0.0485871583,0.00447133556,-0.427462339,0.074953109,-0.370078534,0.0350039415,-0.0540786535,-0.0607390031,-0.801990032,0.0923245251,0.125882775) * MODEL1_texOff(0);
    res += mat4(-0.0649135262,0.0815236792,0.00673342962,0.127742589,-0.0051357816,-0.148590833,0.00742265722,0.00506235007,0.0588018335,-0.0692552924,0.128872529,-0.098938629,0.0427936837,0.0967708528,-0.0455632135,-0.0711275041) * MODEL2_texOff(0);
    res += FEATURE1_texOff(0);
    res = max(res, vec4(0.0)) + vec4(0.992718697,0.0570580028,1.32267523,1.00694668) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | sub-band residuals 2
//!BIND MODEL1
//!BIND MODEL2
//!BIND FEATURE2
//!SAVE RES2
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(-0.0425243787,-0.371501535,-0.0256227851,-0.277451605);
    res += mat4(0.0238118842,0.0295480657,-0.0066418983,0.102122396,-0.0568209179,-0.435510039,-0.270052254,-0.206018656,-0.0689613372,-0.168969199,-0.0306748506,-0.246125221,-0.00573758362,-0.189230323,-0.0285871495,-0.503261328) * MODEL1_texOff(0);
    res += mat4(0.546321332,0.0972800329,0.0307560768,0.0678058937,-0.0356063023,-0.701386511,0.189044356,-0.103665747,-0.174582615,-0.294221878,-0.0485423319,-0.298312455,-0.052443184,-0.326103479,0.321724653,0.195801854) * MODEL2_texOff(0);
    res += FEATURE2_texOff(0);
    res = max(res, vec4(0.0)) + vec4(0.13913399,0.0960328355,0.623534143,0.11772728) * min(res, vec4(0.0));
    return res;
}

//!HOOK LUMA
//!HOOK RGB
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | sub-pixel convolution 1
//!BIND RES1
//!BIND RES2
//!SAVE SUBCONV1
//!COMPONENTS 4

vec4 hook() {
    vec4 res = vec4(0.201038539,0.205813274,0.191880912,0.19613637);
    res += mat4x4(-0.000598033133,-0.00958773959,-0.014944884,-0.00263804826,0.0320665836,-0.0706205592,-0.00546772545,0.0215112232,-0.00257109106,-4.33265341e-05,0.00444949511,-0.00348235015,-0.00508585153,0.0109513989,0.0208286066,-0.00321688293) * RES1_texOff(vec2(-1,-1));
    res += mat4x4(-0.0145305209,0.0246876609,-0.00382860843,-0.00330894906,-0.0920709223,-0.0767898634,0.00120830955,-0.0751532614,0.000130275497,-0.0107085109,-0.00103839033,-0.00595710054,0.080968529,0.0414833538,0.0227938481,-0.0211347509) * RES2_texOff(vec2(-1,-1));
    res += mat4x4(0.0160999298,0.0364215747,-0.0377063788,-0.044911176,-0.0476365164,0.152284503,-0.0131391753,-0.0476671793,-0.0378389135,0.0235454943,0.0224007443,-0.00103720766,-0.00894356892,-0.0293026417,0.0274190884,0.0469092652) * RES1_texOff(vec2(-1,0));
    res += mat4x4(0.0297575183,-0.0132508194,-0.00446823239,-0.0096222749,0.252591878,0.187382936,-0.55995357,-0.237204462,0.00332072214,0.025617348,0.0294605866,0.0323960893,-0.167990446,-0.127896771,0.316816837,0.197850764) * RES2_texOff(vec2(-1,0));
    res += mat4x4(-0.00475905603,-0.01493356,0.00334538193,-0.00122472679,0.111246675,0.0147760483,0.00311896019,0.0391573049,-0.00281544914,-0.00368817197,-0.0116015254,-0.00375733338,0.00475813914,0.00710715633,-0.00332216732,0.000488214253) * RES1_texOff(vec2(-1,1));
    res += mat4x4(-0.00251971604,-0.00186778151,0.00382542331,0.00419812743,-0.132113174,-0.0494364202,0.0760654658,-0.138669014,-0.00162226928,-0.00601055287,0.00102019892,0.0092753591,-0.0194614846,0.00873822439,-0.0606758073,0.0156162241) * RES2_texOff(vec2(-1,1));
    res += mat4x4(-0.00737226289,0.00128442422,0.0241398402,-0.00755279697,-0.0865194947,-0.0610522404,0.0289319512,-0.0994452015,0.0281447005,-0.02505829,0.0044891634,-0.0246205237,0.0112307454,-0.00108446169,-0.0223584957,0.0177635718) * RES1_texOff(vec2(0,-1));
    res += mat4x4(-0.0585863516,0.0953190476,-0.0555586629,0.103350729,0.156087726,-0.0690897778,-0.0341389515,-0.0661668032,0.053107325,-0.0266165957,-0.0203275383,0.00177604752,-0.130074739,0.181065202,0.0381597877,0.139741927) * RES2_texOff(vec2(0,-1));
    res += mat4x4(0.625980437,0.606251895,0.545040905,0.596619546,-0.0423948728,0.076053746,-0.0113651464,0.300781757,-0.321832269,0.271302193,-0.314347327,0.230384052,0.349305004,0.359072685,0.413802743,0.339166641) * RES1_texOff(vec2(0,0));
    res += mat4x4(0.0790478289,-0.0978994593,0.077984497,-0.0823706612,0.00944701117,0.167176068,0.120152831,-0.201628894,0.366759837,0.365143001,-0.361234397,-0.297823697,-0.42316556,0.00914234109,-0.191841245,0.422455877) * RES2_texOff(vec2(0,0));
    res += mat4x4(-0.0186564289,0.0274957418,-0.006440531,0.00569518097,0.486494243,-0.256346196,0.435728461,-0.297611803,0.0374982469,0.0167757049,0.0305800959,0.0232830215,0.0138373552,-0.0191283021,0.00323550543,0.00550575415) * RES1_texOff(vec2(0,1));
    res += mat4x4(-0.0276355986,0.00481499871,-0.0251619723,-0.00572469691,0.0271473955,-0.00426686089,-0.0594691746,0.225592628,-0.0203660242,0.0721646771,0.0137230782,-0.0650938377,-0.304955751,0.203562811,-0.250968367,0.196285382) * RES2_texOff(vec2(0,1));
    res += mat4x4(0.0109980758,-0.00537526514,-0.0112550277,0.00240172306,0.0362104885,0.00843482185,-0.0106990105,-0.0207723994,-0.00149611605,0.00667906785,0.0028113178,0.00250220113,-0.00939370226,0.00164213695,0.00353623345,-0.00580642931) * RES1_texOff(vec2(1,-1));
    res += mat4x4(0.0138889989,-0.00783437025,0.0061464929,0.0202130675,-0.0257590842,-0.0366640128,0.0250097588,-0.0498071313,-0.0103149358,-0.000178673727,-0.00999098178,0.00627332088,0.0131437369,-0.000546986586,-0.0388854071,0.0612070747) * RES2_texOff(vec2(1,-1));
    res += mat4x4(0.00528136548,0.0215748809,0.0107395221,-0.00794392172,0.0382786766,0.0697424263,-0.0415962152,0.0657853559,0.0209470037,-0.0218399093,-0.0447359495,0.0407319553,-0.00409026816,-0.0196106657,-0.0018554026,0.0203906056) * RES1_texOff(vec2(1,0));
    res += mat4x4(-0.0106181987,0.0084018819,0.0131329754,-0.0198754761,0.111717708,0.0990846083,-0.0732304081,0.0163581725,-0.064883031,-0.0451613292,0.0206844565,0.00314413873,-0.0106161693,-0.0567689687,0.0782861114,-0.0306094047) * RES2_texOff(vec2(1,0));
    res += mat4x4(0.0012452082,-0.00260568503,-0.00962269772,-0.00378509355,-0.0190967042,0.0534373671,0.159936085,0.0834670961,-0.00702551752,0.00128730095,0.00308767729,-0.00939168967,-0.0033529615,0.00434851227,0.00890346896,-0.00674892915) * RES1_texOff(vec2(1,1));
    res += mat4x4(0.000471365463,-0.00341613777,-0.00269139628,0.00535225822,-0.00409749057,0.0273330621,-0.033313822,-0.0701237097,0.00829975028,-0.0183656588,-0.0122841578,-0.00528556155,-0.00237950077,-0.0438593104,-0.110151306,-0.0182559807) * RES2_texOff(vec2(1,1));
    return vec4(res);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND SR_Y
//!BIND SUBCONV1
//!WIDTH HOOKED.w 2 *
//!HEIGHT HOOKED.h 2 *
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSRCNNX | 2x pixel shuffle and bounded luma detail

#define SR_SHARPEN 0.450000

vec4 hook() {
    vec2 src = SUBCONV1_pos * SUBCONV1_size;
    ivec2 phase = ivec2(fract(src) * 2.0);
    vec4 channels = SUBCONV1_tex((floor(src) + 0.5) * SUBCONV1_pt);
    float prediction = channels[phase.x * 2 + phase.y];

    // Preserve chroma, alpha and any MAIN cleanup. Only transfer learned detail.
    vec4 rgb = HOOKED_tex(HOOKED_pos);
    vec2 origin = (floor(src - 0.5) + 0.5) * SR_Y_pt;
    float a = SR_Y_tex(origin).r;
    float b = SR_Y_tex(origin + vec2(SR_Y_pt.x, 0.0)).r;
    float c = SR_Y_tex(origin + vec2(0.0, SR_Y_pt.y)).r;
    float d = SR_Y_tex(origin + SR_Y_pt).r;
    float lo = min(min(a, b), min(c, d));
    float hi = max(max(a, b), max(c, d));
    vec2 f = fract(src - 0.5);
    float base = mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    float margin = min(0.012, (hi - lo) * 0.08);
    float detail = (prediction - base) * (1.0 + 0.22 * SR_SHARPEN);
    rgb.rgb += clamp(base + detail, lo - margin, hi + margin) - base;
    return rgb;
}
"""#
        case .anime4k:
            return #"""
//!HOOK MAIN
//!BIND HOOKED
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC Anime4K | Sobel ink restoration and thinning

#define SR_SHARPEN 0.450000

float inkY(vec2 delta) {
    return dot(HOOKED_texOff(delta).rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float y = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    float nw = inkY(vec2(-1,-1)), n = inkY(vec2(0,-1)), ne = inkY(vec2(1,-1));
    float w  = inkY(vec2(-1, 0)),                        e = inkY(vec2(1, 0));
    float sw = inkY(vec2(-1, 1)), s = inkY(vec2(0, 1)), se = inkY(vec2(1, 1));
    vec2 g = vec2(ne + 2.0*e + se - nw - 2.0*w - sw,
                  sw + 2.0*s + se - nw - 2.0*n - ne) * 0.25;
    float edge = length(g);
    vec2 normal = g / max(edge, 1e-5);
    float light = inkY(normal);
    float dark = inkY(-normal);
    // Lift the shoulders of a broad stroke while retaining its dark center.
    float phase = clamp((y - dark) / max(light - dark, 1e-4), 0.0, 1.0);
    float thin = (light - y) * smoothstep(0.12, 0.55, phase) * smoothstep(0.04, 0.32, edge);
    float ridge = max(0.0, max(min(n, s), min(w, e)) - y);
    float restore = min(ridge * 0.18, max(y, 0.0));
    c.rgb += (thin * 0.30 - restore) * (0.45 + 0.75 * SR_SHARPEN);
    return c;
}

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH HOOKED.w 2 *
//!HEIGHT HOOKED.h 2 *
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC Anime4K | Directional 2x interpolation

float lineY(vec4 c) {
    return dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec4 hook() {
    vec2 pixel = HOOKED_pos * HOOKED_size - 0.5;
    vec2 base = (floor(pixel) + 0.5) * HOOKED_pt;
    vec2 f = fract(pixel);
    vec4 a = HOOKED_tex(base);
    vec4 b = HOOKED_tex(base + vec2(HOOKED_pt.x, 0.0));
    vec4 c = HOOKED_tex(base + vec2(0.0, HOOKED_pt.y));
    vec4 d = HOOKED_tex(base + HOOKED_pt);
    float ad = abs(lineY(a) - lineY(d));
    float bc = abs(lineY(b) - lineY(c));
    vec4 linearColor = mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    // Use triangles sharing the less discontinuous diagonal.
    vec4 twist = a - b - c + d;
    float diagonal = ad < bc ? min(f.x, f.y) : max(f.x + f.y - 1.0, 0.0);
    vec4 directed = linearColor + (diagonal - f.x * f.y) * twist;
    float certainty = abs(ad - bc) / (ad + bc + 0.02);
    vec4 value = mix(linearColor, directed, certainty);
    vec4 lo = min(min(a, b), min(c, d));
    vec4 hi = max(max(a, b), max(c, d));
    return clamp(value, lo, hi);
}
"""#
        case .split:
            return #"""
//!HOOK MAIN
//!BIND MAIN
//!BIND ORIG_FRAME
//!DESC STV | Original left, enhanced right

#define SPLIT_POS 0.500000

vec4 hook() {
    float x = floor(MAIN_pos.x * MAIN_size.x);
    float divider = floor(SPLIT_POS * MAIN_size.x + 0.5);
    if (x == divider || x == divider - 1.0)
        return vec4(0.87, 1.0, 0.98, 1.0);
    return x < divider ? ORIG_FRAME_tex(MAIN_pos) : MAIN_tex(MAIN_pos);
}

"""#
        }
    }
}

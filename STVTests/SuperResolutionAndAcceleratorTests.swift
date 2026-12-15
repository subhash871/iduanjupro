import XCTest
@testable import STV

final class SuperResolutionAndAcceleratorTests: XCTestCase {
    func testSuperResolutionPresetAndConfigRoundTrip() throws {
        XCTAssertFalse(VideoSRConfig().debandEnabled)
        XCTAssertFalse(VideoSRConfig().deblockEnabled)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        for preset in [VideoSRPreset.off, .fsr, .fsrcnnx, .anime4k] {
            XCTAssertEqual(try decoder.decode(VideoSRPreset.self, from: encoder.encode(preset)), preset)
            XCTAssertEqual(preset.requiresMPV, preset != .off)
            XCTAssertFalse(preset.title.isEmpty)
            XCTAssertFalse(preset.shortLabel.isEmpty)

            let config = VideoSRConfig(
                preset: preset, debandEnabled: false, deblockEnabled: false, sharpenStrength: 0.625,
                smartAutoActivate: false, splitCompareEnabled: true, splitPosition: 0.375
            )
            XCTAssertEqual(try decoder.decode(VideoSRConfig.self, from: encoder.encode(config)), config)
        }
    }

    @MainActor
    func testSettingsPersistAndResetAcrossReloads() throws {
        let settings = VideoSRSettings.shared
        let defaults = UserDefaults.standard, key = VideoSRSettings.storageKey
        let original = settings.config, stored = defaults.object(forKey: key)
        defer {
            settings.config = original
            defaults.set(stored, forKey: key)
        }

        settings.resetDefaults()
        settings.setPreset(.anime4k)
        settings.setSplitCompare(true)
        settings.setSplitPosition(0.375)
        let expected = VideoSRConfig(preset: .anime4k, splitCompareEnabled: true, splitPosition: 0.375)
        XCTAssertEqual(settings.config, expected)
        let data = try XCTUnwrap(defaults.data(forKey: key))
        XCTAssertEqual(try JSONDecoder().decode(VideoSRConfig.self, from: data), expected)
        XCTAssertEqual(VideoSRSettings().config, expected)

        settings.resetDefaults()
        XCTAssertEqual(settings.config, VideoSRConfig())
        XCTAssertEqual(VideoSRSettings().config, VideoSRConfig())
    }

    func testOffAndSmart4KBypassUpscaling() {
        let off = VideoSRShaderManager.shouldActivateSR(
            config: VideoSRConfig(preset: .off, smartAutoActivate: false), sourceSize: CGSize(width: 960, height: 540),
            drawableSize: CGSize(width: 1920, height: 1080), isHDR: false, thermalState: .nominal
        )
        XCTAssertFalse(off.active)
        XCTAssertFalse(off.throttled)

        // An even larger drawable rules out a bypass caused only by lack of upscaling.
        for preset in [VideoSRPreset.fsr, .fsrcnnx, .anime4k] {
            let decision = VideoSRShaderManager.shouldActivateSR(
                config: VideoSRConfig(preset: preset, smartAutoActivate: true), sourceSize: CGSize(width: 3840, height: 2160),
                drawableSize: CGSize(width: 7680, height: 4320), isHDR: false, thermalState: .nominal
            )
            XCTAssertFalse(decision.active, preset.title)
        }
    }

    func testSmartActivationFor540pAnd720pOnFullHD() {
        for preset in [VideoSRPreset.fsr, .fsrcnnx, .anime4k] {
            let config = VideoSRConfig(preset: preset, smartAutoActivate: true)
            for size in [CGSize(width: 960, height: 540), CGSize(width: 1280, height: 720)] {
                let decision = VideoSRShaderManager.shouldActivateSR(
                    config: config, sourceSize: size, drawableSize: CGSize(width: 1920, height: 1080),
                    isHDR: false, thermalState: .nominal
                )
                XCTAssertTrue(decision.active, "\(preset.title) at \(size)")
                let reduced = ProcessInfo.processInfo.isLowPowerModeEnabled && preset != .fsr
                XCTAssertEqual(decision.effectivePreset, reduced ? .fsr : preset)
                XCTAssertEqual(decision.throttled, reduced)
            }
        }
    }

    func testFairThermalStateReducesHeavyPresetsAndSkipsRestoration() {
        for preset in [VideoSRPreset.fsrcnnx, .anime4k] {
            let config = VideoSRConfig(preset: preset, debandEnabled: true, deblockEnabled: true)
            let source = CGSize(width: 960, height: 540)
            let output = CGSize(width: 1920, height: 1080)
            let decision = VideoSRShaderManager.shouldActivateSR(
                config: config, sourceSize: source, drawableSize: output, isHDR: false, thermalState: .fair
            )
            XCTAssertTrue(decision.active)
            XCTAssertTrue(decision.throttled)
            XCTAssertEqual(decision.effectivePreset, .fsr)
            let urls = VideoSRShaderManager.shaderFileURLs(
                for: config, sourceSize: source, drawableSize: output, isHDR: false, thermalState: .fair
            )
            XCTAssertEqual(urls.map(\.lastPathComponent), ["FSR_EASU_RCAS.glsl"])
        }
    }

    func testSeriousAndCriticalThermalStatesBypassSR() {
        for state in [ProcessInfo.ThermalState.serious, .critical] {
            for preset in [VideoSRPreset.fsr, .fsrcnnx, .anime4k] {
                let decision = VideoSRShaderManager.shouldActivateSR(
                    config: VideoSRConfig(preset: preset), sourceSize: CGSize(width: 960, height: 540),
                    drawableSize: CGSize(width: 1920, height: 1080), isHDR: false, thermalState: state
                )
                XCTAssertFalse(decision.active)
                XCTAssertTrue(decision.throttled)
                XCTAssertEqual(decision.effectivePreset, .off)
            }
        }
    }

    private func shaderText(_ url: URL) throws -> String {
        guard url.isFileURL else {
            XCTFail("Expected a local shader file")
            return ""
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.split(whereSeparator: \.isNewline).contains { line in
            line.hasPrefix("//!HOOK ") && line.split(separator: " ").count == 2
        }, "Missing hook in \(url.lastPathComponent)")
        return text
    }

    func testPresetShaderFilesContainMPVHooks() throws {
        let shaders: [(VideoSRPreset, String)] = [
            (.fsr, "FSR_EASU_RCAS.glsl"),
            (.fsrcnnx, "FSRCNNX_x2_8_0_4_1.glsl"),
            (.anime4k, "Anime4K_Restore_Upscale.glsl")
        ]
        for (preset, filename) in shaders {
            let config = VideoSRConfig(preset: preset, debandEnabled: false, deblockEnabled: false)
            let urls = VideoSRShaderManager.shaderFileURLs(
                for: config, sourceSize: CGSize(width: 960, height: 540),
                drawableSize: CGSize(width: 1920, height: 1080), isHDR: false, thermalState: .nominal
            )
            let expected = ProcessInfo.processInfo.isLowPowerModeEnabled ? "FSR_EASU_RCAS.glsl" : filename
            XCTAssertEqual(urls.map(\.lastPathComponent), [expected], preset.title)
            for url in urls { _ = try shaderText(url) }
            XCTAssertEqual(VideoSRShaderManager.mpvShaderListValue(for: urls), urls.map(\.path).joined(separator: ":"))
        }
    }

    func testSplitCapturePrecedesUpscalingAndDividerIsClamped() throws {
        for (position, expected) in [(-1.0, "0.100000"), (0.375, "0.380000"), (2.0, "0.900000")] {
            let config = VideoSRConfig(preset: .fsr, splitCompareEnabled: true, splitPosition: position)
            let urls = VideoSRShaderManager.shaderFileURLs(
                for: config, sourceSize: CGSize(width: 960, height: 540),
                drawableSize: CGSize(width: 1920, height: 1080), isHDR: false, thermalState: .nominal
            )
            XCTAssertEqual(urls.dropFirst().dropLast().map(\.lastPathComponent), ["FSR_EASU_RCAS.glsl"])
            let texts = try urls.map(shaderText)
            let capture = try XCTUnwrap(texts.first)
            XCTAssertTrue(capture.contains("//!SAVE ORIG_FRAME"))
            let split = try XCTUnwrap(texts.last)
            XCTAssertTrue(split.contains("//!BIND ORIG_FRAME"))
            let definitions = split.components(separatedBy: .newlines).filter { $0.hasPrefix("#define SPLIT_POS ") }
            XCTAssertEqual(definitions, ["#define SPLIT_POS \(expected)"])
            XCTAssertEqual(VideoSRShaderManager.mpvShaderListValue(for: urls), urls.map(\.path).joined(separator: ":"))

            let generated = try XCTUnwrap(VideoSRShaderManager.generateDynamicSplitShader(splitPosition: position))
            XCTAssertEqual(try shaderText(generated), split)
        }
    }

    private func shaderChain(position: Double, split: Bool = true, hdr: Bool = false) -> [URL] {
        VideoSRShaderManager.shaderFileURLs(
            for: VideoSRConfig(preset: .fsr, debandEnabled: true, deblockEnabled: true, splitCompareEnabled: split, splitPosition: position),
            sourceSize: CGSize(width: 960, height: 540), drawableSize: CGSize(width: 1920, height: 1080),
            isHDR: hdr, thermalState: .nominal
        )
    }

    func testGPUNextCombinesSplitPassesInOrderAndReusesQuantizedPaths() throws {
        let chain = shaderChain(position: 0.375)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        XCTAssertEqual(chain.count, lowPower ? 3 : 4)
        let path = VideoSRShaderManager.gpuNextShaderListValue(for: chain)
        let url = URL(fileURLWithPath: path)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Compare_Combined_"))
        let source = try shaderText(url)
        XCTAssertEqual(source, try chain.map(shaderText).joined(separator: "\n\n"))
        let capture = try XCTUnwrap(source.range(of: "//!SAVE ORIG_FRAME"))
        let upscale = try XCTUnwrap(source.range(of: "//!DESC FSR 1.0 | EASU"))
        let compare = try XCTUnwrap(source.range(of: "//!BIND ORIG_FRAME"))
        XCTAssertLessThan(capture.lowerBound, upscale.lowerBound)
        if lowPower {
            XCTAssertFalse(source.contains("//!DESC STV | DCT"))
        } else {
            let cleanup = try XCTUnwrap(source.range(of: "//!DESC STV | DCT"))
            XCTAssertLessThan(capture.lowerBound, cleanup.lowerBound)
            XCTAssertLessThan(cleanup.lowerBound, upscale.lowerBound)
        }
        XCTAssertLessThan(upscale.lowerBound, compare.lowerBound)
        XCTAssertFalse(source.contains("//!HOOK OUTPUT"))
        XCTAssertTrue(source.contains("#define SPLIT_POS 0.380000"))
        for position in [0.375, 0.38, 0.389] {
            let repeated = shaderChain(position: position)
            XCTAssertEqual(repeated, chain)
            XCTAssertEqual(VideoSRShaderManager.gpuNextShaderListValue(for: repeated), path)
        }
        let other = VideoSRShaderManager.gpuNextShaderListValue(for: shaderChain(position: 0.40))
        XCTAssertNotEqual(other, path)
        XCTAssertTrue(try shaderText(URL(fileURLWithPath: other)).contains("#define SPLIT_POS 0.400000"))
    }

    func testGPUNextPassesOrdinaryAndHDRChainsThrough() {
        let ordinary = shaderChain(position: 0.5, split: false)
        XCTAssertEqual(ordinary.count, ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 2)
        XCTAssertEqual(shaderChain(position: 0.5, hdr: true), ordinary)
        XCTAssertEqual(VideoSRShaderManager.gpuNextShaderListValue(for: ordinary), ordinary.map(\.path).joined(separator: ":"))
        XCTAssertEqual(VideoSRShaderManager.gpuNextShaderListValue(for: []), "")
    }

    func testComparisonShaderCacheStaysBoundedDuringDrag() throws {
        for step in 5...15 {
            let chain = shaderChain(position: Double(step) / 50)
            let path = VideoSRShaderManager.gpuNextShaderListValue(for: chain)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: VideoSRShaderManager.cacheDirectory.path)
        let comparisons = files.filter {
            $0.hasSuffix(".glsl") && ($0.hasPrefix("Compare_Combined_") || $0.hasPrefix("Compare_Split_"))
        }
        XCTAssertLessThanOrEqual(comparisons.count, 8)
    }

    func testHostLatencyUsesEWMAAcrossCaseInsensitiveSamples() async throws {
        let registry = SourceHealthRegistry()
        await registry.recordSuccess(host: "CDN.example", latencyMs: 100)
        let initial = await registry.snapshot()
        XCTAssertEqual(initial["cdn.example"]?.ewmaLatencyMs, 100)
        await registry.recordSuccess(host: "cdn.example", latencyMs: 300)
        await registry.recordSuccess(host: "cdn.example", latencyMs: 60)
        let snapshot = await registry.snapshot()
        let metric = try XCTUnwrap(snapshot["cdn.example"])
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(metric.successCount, 3)
        // 70% previous average + 30% new sample gives 100 → 160 → 130.
        XCTAssertEqual(metric.ewmaLatencyMs, 130, accuracy: 0.001)
    }

    func testCircuitOpensOnThirdConsecutiveFailureAndRecovers() async throws {
        let registry = SourceHealthRegistry(), host = "cdn.example"
        await registry.recordFailure(host: host)
        await registry.recordSuccess(host: host, latencyMs: 50)
        let healthy = await registry.score(for: host)
        await registry.recordFailure(host: host)
        await registry.recordFailure(host: host)
        let openAfterTwo = await registry.isCircuitOpen(host: host)
        XCTAssertFalse(openAfterTwo)

        await registry.recordFailure(host: host)
        let snapshot = await registry.snapshot()
        let failure = try XCTUnwrap(snapshot[host]?.lastFailureAt)
        let openAfterThree = await registry.isCircuitOpen(host: host, now: failure)
        let score = await registry.score(for: host, now: failure)
        XCTAssertTrue(openAfterThree)
        XCTAssertLessThan(score, healthy)
        XCTAssertEqual(score, 0)
        let beforeExpiry = await registry.isCircuitOpen(host: host, now: failure.addingTimeInterval(29))
        let atExpiry = await registry.isCircuitOpen(host: host, now: failure.addingTimeInterval(30))
        XCTAssertTrue(beforeExpiry)
        XCTAssertFalse(atExpiry)

        await registry.recordSuccess(host: host, latencyMs: 40)
        let recovered = await registry.snapshot()
        XCTAssertEqual(recovered[host]?.consecutiveFailures, 0)
        XCTAssertNil(recovered[host]?.circuitOpenUntil)
        let recoveredScore = await registry.score(for: host)
        XCTAssertGreaterThan(recoveredScore, score)
    }

    func testStreamRankingPrioritizesResolutionThenHealthAndDemotesOpenHosts() async {
        func stream(_ host: String, height: Int = 1080) -> HGStream {
            HGStream(quality: "\(height)P", url: "https://\(host)/video.mp4", key: "",
                     width: height * 16 / 9, height: height, kind: .mp4Clear)
        }
        let registry = SourceHealthRegistry()
        let low = stream("fast.example", height: 720)
        let fast = stream("fast.example"), slow = stream("slow.example"), blocked = stream("blocked.example")
        await registry.recordSuccess(host: "fast.example", latencyMs: 35)
        await registry.recordSuccess(host: "slow.example", latencyMs: 900)
        await registry.recordSuccess(host: "blocked.example", latencyMs: 5)
        for _ in 0..<3 { await registry.recordFailure(host: "blocked.example") }
        let ranked = await registry.rankStreams([low, blocked, slow, fast])
        XCTAssertEqual(ranked, [fast, slow, low, blocked])
    }

    @MainActor
    func testBufferBudgetsAreIndependentForShortDramaAndLongVideo() {
        let defaults = UserDefaults.standard
        let oldShort = defaults.object(forKey: BufferSettings.shortDramaKey)
        let oldLong = defaults.object(forKey: BufferSettings.key)
        defer {
            defaults.set(oldShort, forKey: BufferSettings.shortDramaKey)
            defaults.set(oldLong, forKey: BufferSettings.key)
        }
        defaults.removeObject(forKey: BufferSettings.shortDramaKey)
        defaults.removeObject(forKey: BufferSettings.key)
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .hongguo), 32 * 1_048_576)
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .telegram), 128 * 1_048_576)

        BufferSettings.shortDramaMegabytes = 64
        BufferSettings.megabytes = 0
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .huangguo), 64 * 1_048_576)
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .telegram), 0)
        BufferSettings.shortDramaMegabytes = 0
        BufferSettings.megabytes = 256
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .hongguo), 0)
        XCTAssertEqual(BufferSettings.effectiveBudget(for: .telegram), 256 * 1_048_576)
    }

    func testPrefetchStoreServesHotBytesAndInvalidatesRemovedStreams() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pf-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let store = PrefetchStore(root: root)
        let first = Data([1, 2, 3]), second = Data([4, 5, 6])
        store.put("a", "segment", first)
        store.put("b", "segment", second)
        XCTAssertEqual(store.get("a", "segment"), first)

        // Removing only the backing file distinguishes a RAM hit from a disk read.
        try fm.removeItem(at: root.appendingPathComponent("a/segment"))
        XCTAssertEqual(store.get("a", "segment"), first)
        store.remove("a")
        XCTAssertNil(store.get("a", "segment"))
        XCTAssertEqual(store.get("b", "segment"), second)
        store.clearAll()
        XCTAssertNil(store.get("b", "segment"))
        XCTAssertEqual(store.totalBytes(), 0)
    }

    func testPrefetchStoreReadsColdBytesAndTrimEvictsBothCopies() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pf-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let bytes = Data([7, 8, 9])
        PrefetchStore(root: root).put("stream", "segment", bytes)
        let store = PrefetchStore(root: root)
        XCTAssertEqual(store.get("stream", "segment"), bytes)
        XCTAssertEqual(store.trim(to: 0), Int64(bytes.count))
        XCTAssertNil(store.get("stream", "segment"))
        XCTAssertEqual(store.totalBytes(), 0)
    }
}

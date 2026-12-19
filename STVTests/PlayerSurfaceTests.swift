import AVFoundation
import Metal
import UIKit
import XCTest
@testable import STV

// Keep the rendering regressions in the offline playback suite run by the iOS Pro workflow.
extension SuperResolutionAndAcceleratorTests {
    @MainActor
    private func playerWindow() throws -> UIWindow {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return try XCTUnwrap(windows.first { $0.isKeyWindow } ?? windows.first { !$0.isHidden && !$0.bounds.isEmpty })
    }

    @MainActor
    private func owner(for engine: PlayerEngine) -> PlaybackCoordinator {
        let series = HGSeries(source: .telegram, seriesId: "local-resize", title: "Color bars", cover: "", orientation: "landscape")
        return PlaybackCoordinator(series: series, engine: engine)
    }

    @MainActor
    func testRenderHostWaitsForUsableBoundsAndIgnoresLateLayout() throws {
        let window = try playerWindow()
        let av = AVPlayerEngine()
        let co = owner(for: av)
        let surface = av.surface
        let first = PlayerRenderHost(frame: CGRect(x: 0, y: 0, width: 180, height: 320))
        let next = PlayerRenderHost(frame: .zero)
        defer { first.removeFromSuperview(); next.removeFromSuperview(); av.stop() }
        window.addSubview(first)
        first.mount(surface, owner: co)
        first.layoutIfNeeded()
        XCTAssertTrue(surface.superview === first)
        XCTAssertEqual(surface.frame, first.bounds)
        next.mount(surface, owner: co)
        next.layoutIfNeeded()
        window.addSubview(next)
        next.layoutIfNeeded()
        XCTAssertTrue(surface.superview === first)
        XCTAssertEqual(surface.frame, first.bounds)

        next.frame.size = CGSize(width: 320, height: 180)
        next.setNeedsLayout()
        next.layoutIfNeeded()
        XCTAssertTrue(surface.superview === next)
        first.mount(surface, owner: co)
        first.layoutIfNeeded()
        XCTAssertTrue(surface.superview === next)
        first.frame.size = .zero
        first.setNeedsLayout()
        first.layoutIfNeeded()
        first.unmount()
        XCTAssertEqual(surface.frame, next.bounds)
        XCTAssertTrue(surface.superview === next)
        let visibleSize = surface.bounds.size
        next.frame.size = .zero
        next.layoutIfNeeded()
        XCTAssertEqual(surface.bounds.size, visibleSize)
        next.unmount()
        XCTAssertNil(surface.superview)
        co.prepareForImmediateExit()
        first.mount(surface, owner: co)
        XCTAssertNil(first.renderSurface)
    }

    @MainActor
    func testMetalCanvasFitsAndFillsWithoutLosingTheDrawable() throws {
        let view = MPVMetalView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let landscape = CGSize(width: 1920, height: 1080)
        let portrait = CGSize(width: 720, height: 1280)
        view.prepareCanvas(for: landscape)
        let drawable = view.metalLayer.drawableSize
        XCTAssertGreaterThan(drawable.width, 1)
        XCTAssertGreaterThan(drawable.height, 1)
        for video in [landscape, portrait, CGSize(width: 1024, height: 768)] {
            view.setVideoSize(video)
            let native = view.metalLayer.bounds.size
            let fit = min(native.width / video.width, native.height / video.height)
            for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393),
                         CGSize(width: 854, height: 834), CGSize(width: 1194, height: 834)] {
                for fill in [false, true] {
                    view.frame.size = size
                    view.setFill(fill)
                    view.setNeedsLayout()
                    view.layoutIfNeeded()
                    let transform = view.metalLayer.affineTransform()
                    let x = size.width / video.width, y = size.height / video.height
                    XCTAssertEqual(transform.a, transform.d, accuracy: 0.0001)
                    XCTAssertEqual(transform.a * fit, fill ? max(x, y) : min(x, y), accuracy: 0.0001)
                    XCTAssertEqual(view.metalLayer.position, CGPoint(x: size.width / 2, y: size.height / 2))
                    XCTAssertEqual(view.metalLayer.drawableSize, drawable)
                }
            }
        }
        view.frame.size = .zero
        view.layoutIfNeeded()
        XCTAssertEqual(view.metalLayer.drawableSize, drawable)
        view.metalLayer.drawableSize = CGSize(width: 1, height: 1)
        XCTAssertEqual(view.metalLayer.drawableSize, drawable, "A teardown flush must not seed a 1x1 output")
        XCTAssertNil(MPVMetalView.displayScale(video: .zero, canvas: drawable, viewport: landscape, fill: true))
        XCTAssertNil(MPVMetalView.displayScale(video: landscape, canvas: drawable, viewport: .zero, fill: false))
    }

    func testLateMetalFrameCannotConfirmNewerViewport() throws {
        let monitor = MPVFrameMonitor()
        monitor.request(at: 1)
        let first = try XCTUnwrap(monitor.pending)
        monitor.confirm(first)
        monitor.request(at: 2)
        let old = try XCTUnwrap(monitor.pending)
        monitor.request(at: 2.1)
        let current = try XCTUnwrap(monitor.pending)
        monitor.confirm(old)
        XCTAssertFalse(monitor.isStale(at: 2.5))
        XCTAssertTrue(monitor.isStale(at: 3.5))
        monitor.confirm(current)
        monitor.confirm(old)
        XCTAssertNil(monitor.pending)
        XCTAssertFalse(monitor.isStale(at: 5))
    }

    @MainActor
    func testAVPlayerKeepsVisibleColorBarsThroughViewportChanges() async throws {
        let engine = AVPlayerEngine()
        defer { engine.stop() }
        try await exerciseViewportChanges(engine)
    }

    @MainActor
    func testMPVKeepsProducingDrawablesThroughViewportChanges() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Simulator has no Metal device") }
        let engine = try MPVPlayerEngine()
        defer { engine.shutdown() }
        try await exerciseViewportChanges(engine)
    }

    @MainActor
    private func exerciseViewportChanges(_ engine: PlayerEngine) async throws {
        let window = try playerWindow()
        let co = owner(for: engine)
        let surface = engine.surface
        let host = PlayerRenderHost(frame: CGRect(x: 0, y: 0, width: 180, height: 320))
        host.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        window.addSubview(host)
        defer { host.unmount(); host.removeFromSuperview() }
        host.mount(surface, owner: co)
        host.layoutIfNeeded()
        let url = try XCTUnwrap(Bundle.main.url(forResource: "ui_color_bars", withExtension: "mp4")
            ?? Bundle(for: Self.self).url(forResource: "player_landscape", withExtension: "mp4", subdirectory: "Fixtures"))
        try await engine.load(.file(url), stream: nil, start: nil, title: "Viewport regression")
        let item = engine.avPlayer?.currentItem
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        item?.add(output)
        defer { item?.remove(output) }
        engine.muted = true
        engine.play(rate: 1)
        #if DEBUG
        var baseline: (seeks: Int, cacheChanges: Int)?
        #endif
        let metal = (surface as? MPVMetalView)?.metalLayer
        let drawable = metal?.drawableSize
        var lastConfirmation: UInt64 = 0
        // Portrait, fullscreen, narrower drawer layout, drawer dismissal, back to portrait.
        for size in [CGSize(width: 180, height: 320), CGSize(width: 320, height: 180),
                     CGSize(width: 216, height: 180), CGSize(width: 320, height: 180), CGSize(width: 180, height: 320)] {
            let before = engine.currentTime
            host.bounds.size = size
            host.mount(surface, owner: co)
            host.setNeedsLayout()
            host.layoutIfNeeded()
            let deadline = Date().addingTimeInterval(8)
            var visible = false
            repeat {
                try await Task.sleep(for: .milliseconds(50))
                guard engine.currentTime > before + 0.3, engine.hasRenderedFrame, engine.isVideoSurfaceHealthy else { continue }
                if let metal {
                    visible = metal.frames.pending == nil && metal.frames.lastConfirmation > lastConfirmation
                        && metal.drawableSize == drawable
                } else if let item, let layer = surface.layer as? AVPlayerLayer,
                          layer.player?.currentItem === item, layer.isReadyForDisplay, layer.videoRect.intersects(surface.bounds),
                          let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) {
                    visible = Self.containsColorBars(buffer)
                }
            } while !visible && Date() < deadline
            XCTAssertTrue(surface.superview === host)
            XCTAssertTrue(surface.window === window)
            XCTAssertTrue(surface.convert(surface.bounds, to: window).intersects(window.bounds))
            XCTAssertEqual(surface.frame, host.bounds)
            XCTAssertTrue(visible, "\(engine.kind): no new video at \(size), time=\(engine.currentTime), size=\(engine.presentationSize)")
            guard visible else { return }
            if let metal { lastConfirmation = metal.frames.lastConfirmation }
            #if DEBUG
            if let mpv = engine as? MPVPlayerEngine {
                if let baseline {
                    XCTAssertEqual(mpv.debugSeekCount, baseline.seeks)
                    XCTAssertEqual(mpv.debugPausedForCacheTransitions, baseline.cacheChanges)
                } else {
                    baseline = (mpv.debugSeekCount, mpv.debugPausedForCacheTransitions)
                }
            }
            #endif
        }
    }

    private static func containsColorBars(_ buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let row = address.advanced(by: CVPixelBufferGetHeight(buffer) / 2 * CVPixelBufferGetBytesPerRow(buffer))
            .assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(buffer)
        var vivid = 0
        for i in 1...8 {
            let x = (i * width / 9) * 4
            let b = row[x], g = row[x + 1], r = row[x + 2]
            if max(r, g, b) - min(r, g, b) > 80 { vivid += 1 }
        }
        return vivid >= 4
    }
}

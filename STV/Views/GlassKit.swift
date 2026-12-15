import Combine
import SwiftUI

/// Shared event-driven monitor for Low Power Mode and elevated device thermal state (`.serious` / `.critical`).
/// Used across Liquid Glass, Home surfaces, and RootTabView to shed expensive multi-pass backdrop blurs,
/// offscreen shadows, and non-essential motion when the device is hot or conserving battery.
@MainActor
final class GlassThermalMonitor: ObservableObject {
    static let shared = GlassThermalMonitor()

    @Published private(set) var isLowPowerMode: Bool
    @Published private(set) var isThermalElevated: Bool

    /// True when Low Power Mode is enabled or thermal state is `.serious` / `.critical`.
    var prefersLightweightSurface: Bool { isLowPowerMode || isThermalElevated }

    nonisolated static var currentPrefersLightweightSurface: Bool {
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled
            || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        let process = ProcessInfo.processInfo
        isLowPowerMode = process.isLowPowerModeEnabled
        isThermalElevated = process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue

        let nc = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            })
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func refresh() {
        let process = ProcessInfo.processInfo
        let nextLowPower = process.isLowPowerModeEnabled
        let nextElevated = process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if isLowPowerMode != nextLowPower { isLowPowerMode = nextLowPower }
        if isThermalElevated != nextElevated { isThermalElevated = nextElevated }
    }
}

// Liquid Glass, in one place.
//
// iOS 26+: the system material (`glassEffect` / `GlassEffectContainer` / `.buttonStyle(.glass)`): real lensing,
// specular highlights, touch response and morphing. Nothing is painted underneath it.
// iOS 16–25: one material fallback with the same shapes and paddings, so layouts are identical on every system.
//
// Rules (Apple HIG, "Liquid Glass"):
//  · glass is for the control layer floating over content (bars, buttons, panels), never for list rows or cards;
//  · never stack glass on glass: put neighbours in one `LiquidGlassGroup` instead, and mark sheets / panels with
//    `onGlassSurface()` so the controls inside draw plain fills;
//  · tint only for the primary action / the selected state.

enum LiquidGlassTone: Equatable {
    case regular
    /// More transparent: controls floating over video or artwork.
    case clear
    /// Panels with text over moving video: a touch denser so content stays readable.
    case panel
    case tinted(Color)
}

extension View {
    /// Liquid Glass behind this view, clipped to `shape`.
    /// `interactive`: the material reacts to touch (buttons, chips, sliders).
    /// `onMedia`: this floats over video / artwork, so the fallback stays dark in both colour schemes.
    /// Automatically degrades to a lightweight smoked translucent surface under Low Power Mode or
    /// `.serious`/`.critical` thermal pressure to avoid multi-pass backdrop blurs on a hot GPU.
    @ViewBuilder
    func liquidGlass<S: Shape>(_ shape: S, tone: LiquidGlassTone = .regular, interactive: Bool = false, onMedia: Bool = false) -> some View {
        self.modifier(LiquidGlassSurfaceModifier(shape: shape, tone: tone, interactive: interactive, onMedia: onMedia))
    }

    func liquidGlass(corner: CGFloat, tone: LiquidGlassTone = .regular, interactive: Bool = false, onMedia: Bool = false) -> some View {
        liquidGlass(RoundedRectangle(cornerRadius: corner, style: .continuous), tone: tone, interactive: interactive, onMedia: onMedia)
    }

    func liquidGlassCapsule(tone: LiquidGlassTone = .regular, interactive: Bool = false, onMedia: Bool = false) -> some View {
        liquidGlass(Capsule(style: .continuous), tone: tone, interactive: interactive, onMedia: onMedia)
    }

    /// Identity for glass that morphs between states inside a `LiquidGlassGroup`.
    @ViewBuilder
    func liquidGlassID<ID: Hashable & Sendable>(_ id: ID, in ns: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.glassEffectID(id, in: ns) } else { self.matchedGeometryEffect(id: id, in: ns) }
        #else
        self.matchedGeometryEffect(id: id, in: ns)
        #endif
    }

    /// Merge this glass shape with its siblings carrying the same id into a single surface.
    @ViewBuilder
    func liquidGlassUnion<ID: Hashable & Sendable>(_ id: ID, in ns: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.glassEffectUnion(id: id, namespace: ns) } else { self }
        #else
        self
        #endif
    }

    /// Sheet chrome: on iOS 26 in Liquid Glass theme, partial-height sheets use native Liquid Glass;
    /// in Doodle theme or earlier systems, sheets get the app's sheet colour.
    @ViewBuilder
    func liquidSheetBackground() -> some View {
        self.modifier(LiquidSheetBackgroundModifier())
    }

    /// Soft system edge effect where scrolling content passes under floating glass.
    @ViewBuilder
    func liquidScrollEdge() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.scrollEdgeEffectStyle(.soft, for: .all) } else { self }
        #else
        self
        #endif
    }

    /// Artwork behind floating bars: iOS 26 mirrors and blurs it into the safe areas around it.
    @ViewBuilder
    func liquidBackgroundExtension() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.backgroundExtensionEffect() } else { self }
        #else
        self
        #endif
    }

    /// How glass inside a `LiquidGlassGroup` appears / disappears when it has no partner to morph into.
    @ViewBuilder
    func liquidGlassMaterialize() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.glassEffectTransition(.materialize) } else { self.transition(.opacity.combined(with: .scale(scale: 0.92))) }
        #else
        self.transition(.opacity.combined(with: .scale(scale: 0.92)))
        #endif
    }

    /// Marks this subtree as sitting on a glass surface (sheet, dialog, floating panel): controls inside draw plain
    /// fills instead of their own glass, so glass never stacks on glass.
    func onGlassSurface(_ on: Bool = true) -> some View { environment(\.onGlass, on) }

    /// Top header bar for scrolling pages: crisp solid background (no foggy blur gradient edge)
    /// that smoothly slides upward on scroll-down and slides back on scroll-up when `collapsible` is true.
    @ViewBuilder
    func liquidTopBar<Bar: View>(collapsible: Bool = true, @ViewBuilder _ bar: () -> Bar) -> some View {
        if collapsible {
            modifier(CollapsibleTopBarModifier(collapsible: true, bar: bar()))
        } else {
            self.safeAreaInset(edge: .top, spacing: 0) {
                bar().background { LiquidEdgeFade(edge: .top, visible: true, alwaysSolid: true) }
            }
        }
    }

    /// Floating footer (action bar) of a scrolling page.
    @ViewBuilder
    func liquidBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        self.safeAreaInset(edge: .bottom, spacing: 0) { bar().background { LiquidEdgeFade(edge: .bottom) } }
    }
}

private struct OnGlassKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside a glass surface: see `onGlassSurface()`.
    var onGlass: Bool {
        get { self[OnGlassKey.self] }
        set { self[OnGlassKey.self] = newValue }
    }
}

#if compiler(>=6.2)
extension LiquidGlassTone {
    @available(iOS 26.0, *)
    static func system(_ tone: LiquidGlassTone, interactive: Bool, onMedia: Bool) -> Glass {
        let base: Glass
        switch tone {
        case .regular: base = .regular
        // Clear glass does not adapt: over a bright picture its white icons need the dimming the HIG asks for.
        case .clear: base = onMedia ? .clear.tint(Color.black.opacity(0.34)) : .clear
        case .panel: base = .regular.tint(Color.black.opacity(0.28))
        case .tinted(let c): base = .regular.tint(c)
        }
        return interactive ? base.interactive() : base
    }
}
#endif

/// Routes `liquidGlass` between native iOS 26 glass, pre-iOS 26 material fallback, and a zero-blur
/// smoked translucent surface whenever Low Power Mode, thermal pressure (`.serious`+), or Reduce Transparency is active.
private struct LiquidGlassSurfaceModifier<S: Shape>: ViewModifier {
    let shape: S
    let tone: LiquidGlassTone
    let interactive: Bool
    let onMedia: Bool
    @ObservedObject private var thermal = GlassThermalMonitor.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency || thermal.prefersLightweightSurface {
            content.modifier(LiquidGlassLightweightFallback(
                shape: shape,
                tone: tone,
                onMedia: onMedia,
                opaque: reduceTransparency
            ))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content.glassEffect(LiquidGlassTone.system(tone, interactive: interactive, onMedia: onMedia), in: shape)
            } else {
                content.modifier(LiquidGlassFallback(shape: shape, tone: tone, onMedia: onMedia))
            }
            #else
            content.modifier(LiquidGlassFallback(shape: shape, tone: tone, onMedia: onMedia))
            #endif
        }
    }
}

/// Single-pass translucent smoked (or opaque under Reduce Transparency) surface with a crisp hairline rim.
/// Avoids live backdrop sampling / multi-pass Metal blur when the GPU is hot or Low Power Mode is enabled.
private struct LiquidGlassLightweightFallback<S: Shape>: ViewModifier {
    let shape: S
    let tone: LiquidGlassTone
    let onMedia: Bool
    let opaque: Bool
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { onMedia || scheme == .dark }

    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(surfaceFill)
            }
            .overlay {
                shape.stroke(
                    dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
            .clipShape(shape)
    }

    private var surfaceFill: Color {
        if opaque {
            switch tone {
            case .tinted(let c): return c
            default: return dark ? Color(white: 0.13) : Color(white: 0.97)
            }
        }
        switch tone {
        case .regular:
            return dark ? Color(white: 0.11).opacity(0.84) : Color(white: 0.97).opacity(0.88)
        case .panel:
            return dark ? Color(white: 0.08).opacity(0.90) : Color(white: 0.96).opacity(0.92)
        case .clear:
            return onMedia
                ? Color.black.opacity(0.56)
                : (dark ? Color(white: 0.12).opacity(0.76) : Color(white: 0.97).opacity(0.82))
        case .tinted(let c):
            return c.opacity(0.88)
        }
    }
}

/// Pre-iOS 26 look. One material, one tint, one rim: shared by every surface so nothing is hand-rolled per screen.
private struct LiquidGlassFallback<S: Shape>: ViewModifier {
    let shape: S
    let tone: LiquidGlassTone
    let onMedia: Bool
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { onMedia || scheme == .dark }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(tone == .panel ? Material.regularMaterial : Material.ultraThinMaterial).environment(\.colorScheme, dark ? .dark : .light)
                    shape.fill(wash)
                    // Subtle top specular sheen so pre-iOS 26 glass reads luminous instead of flat frosted.
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(dark ? 0.14 : 0.42), Color.white.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                }
            }
            .overlay {
                shape.stroke(
                    LinearGradient(colors: [.white.opacity(dark ? 0.34 : 0.85), .white.opacity(dark ? 0.08 : 0.22), .white.opacity(dark ? 0.18 : 0.50)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.75)
                .allowsHitTesting(false)
            }
            .clipShape(shape)
    }

    private var wash: Color {
        switch tone {
        // Light: translucent enough to show depth while keeping labels readable over covers.
        case .regular: return dark ? Color.white.opacity(0.06) : Color.white.opacity(0.36)
        case .panel: return dark ? Color.black.opacity(0.34) : Color.white.opacity(0.40)
        case .clear: return onMedia ? Color.black.opacity(0.24) : (dark ? Color.black.opacity(0.10) : Color.white.opacity(0.10))
        case .tinted(let c): return c.opacity(0.85)
        }
    }
}

/// Clean solid bar backing with a crisp hairline edge (no foggy blur overhang).
/// Set `alwaysSolid: true` for fixed top bars so fast scrolling never flashes transparent behind the bar;
/// keep `alwaysSolid: false` for immersive hero headers (e.g. detail pages) where the cover bleeds to the top edge.
struct LiquidEdgeFade: View {
    var edge: VerticalEdge = .top
    var visible = true
    var alwaysSolid = false
    var overhang: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(edge: VerticalEdge = .top, visible: Bool = true, alwaysSolid: Bool = false, overhang: CGFloat = 0) {
        self.edge = edge
        self.visible = visible
        self.alwaysSolid = alwaysSolid
        self.overhang = overhang
    }

    var body: some View {
        let anim: Animation? = reduceMotion ? nil : .easeOut(duration: 0.18)
        STVTheme.bg
            .overlay(alignment: edge == .top ? .bottom : .top) {
                Hairline()
                    .opacity(visible ? 1 : 0)
                    .animation(anim, value: visible)
            }
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .opacity((alwaysSolid || visible) ? 1 : 0)
            .animation(anim, value: visible)
            .allowsHitTesting(false)
    }
}

/// Pure scroll-delta accumulator for smooth, jitter-free top bar collapsing (`0` = expanded, `1` = collapsed).
final class TopBarCollapseTracker {
    private var lastY: CGFloat?
    private var lastTopInset: CGFloat?
    private(set) var progress: CGFloat = 0

    func reset() {
        lastY = nil
        lastTopInset = nil
        progress = 0
    }

    /// Updates collapse progress from a `UIScrollView`'s current offset; returns the new progress when it changes meaningfully.
    func handleScroll(_ sv: UIScrollView, travel: CGFloat) -> CGFloat? {
        let topInset = sv.adjustedContentInset.top
        let y = sv.contentOffset.y + topInset
        let maxY = max(0, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height + topInset)
        let prev = progress

        // Ignore programmatic inset changes (e.g. layout/safeArea updates) so they never feed back as scroll deltas.
        if let prevInset = lastTopInset, abs(topInset - prevInset) > 1 {
            lastTopInset = topInset
            lastY = y
            return nil
        }
        lastTopInset = topInset

        // Always expand cleanly near the top (including pull-to-refresh).
        if y <= 8 {
            lastY = y
            progress = 0
            return abs(progress - prev) > 0.008 ? progress : nil
        }

        // Only react to genuine user scrolling / deceleration (never layout adjustments).
        guard sv.isTracking || sv.isDragging || sv.isDecelerating else {
            lastY = y
            return nil
        }

        // Ignore bottom rubber-band bounce so bouncing back doesn't flicker the header.
        if maxY > 40 && y >= maxY - 2 {
            lastY = y
            return nil
        }

        guard let prevY = lastY else {
            lastY = y
            return nil
        }
        let delta = y - prevY
        lastY = y
        guard abs(delta) > 0.5 else { return nil }

        let distance = max(travel, 72)
        if delta > 0 {
            if y > 16 {
                progress = min(1, progress + delta / distance)
            }
        } else {
            progress = max(0, progress + delta / (distance * 0.75))
        }
        return abs(progress - prev) > 0.008 ? progress : nil
    }
}

/// Lightweight UIKit observer that tracks the primary vertical `UIScrollView` inside a view subtree
/// and drives smooth top-bar collapse without modifying `safeAreaInset` height during scrolling.
private struct TopBarScrollCollapseObserver: UIViewRepresentable {
    let enabled: Bool
    let travel: CGFloat
    let onProgress: (CGFloat) -> Void

    func makeUIView(context: Context) -> ObserverView {
        let v = ObserverView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.configure(enabled: enabled, travel: travel, onProgress: onProgress)
    }

    final class ObserverView: UIView {
        private var enabled = true
        private var travel: CGFloat = 88
        private var onProgress: ((CGFloat) -> Void)?
        private let tracker = TopBarCollapseTracker()
        private weak var observedScrollView: UIScrollView?
        private var offsetObs: NSKeyValueObservation?
        private var pendingItems: [DispatchWorkItem] = []

        func configure(enabled: Bool, travel: CGFloat, onProgress: @escaping (CGFloat) -> Void) {
            let wasEnabled = self.enabled
            self.enabled = enabled
            self.travel = max(travel, 56)
            self.onProgress = onProgress
            if !enabled {
                detach()
                if wasEnabled || tracker.progress > 0.001 {
                    tracker.reset()
                    DispatchQueue.main.async { onProgress(0) }
                }
                return
            }
            if observedScrollView == nil || observedScrollView?.window == nil {
                scheduleAttach()
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil && enabled {
                scheduleAttach()
            } else {
                detach()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if enabled && (observedScrollView == nil || observedScrollView?.window == nil) {
                scheduleAttach()
            }
        }

        deinit { detach() }

        private func cancelPending() {
            pendingItems.forEach { $0.cancel() }
            pendingItems.removeAll()
        }

        private func detach() {
            cancelPending()
            offsetObs?.invalidate()
            offsetObs = nil
            observedScrollView = nil
        }

        private func scheduleAttach() {
            cancelPending()
            for delay in [0.0, 0.08, 0.25, 0.6] {
                let item = DispatchWorkItem { [weak self] in
                    guard let self, self.enabled else { return }
                    if self.attachToBestScrollView() {
                        self.cancelPending()
                    }
                }
                pendingItems.append(item)
                if delay == 0 {
                    DispatchQueue.main.async(execute: item)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                }
            }
        }

        private func attachToBestScrollView() -> Bool {
            guard let window, bounds.width >= 120, bounds.height >= 200 else { return false }
            let myFrame = convert(bounds, to: window)
            let visibleMe = myFrame.intersection(window.bounds)
            guard !visibleMe.isNull, visibleMe.width >= 120, visibleMe.height >= 200 else { return false }

            // Walk the responder chain to the nearest hosting UIViewController's root view so sibling
            // SwiftUI UIScrollViews are reliably discovered, while `visibleMe` constrains spatial matching.
            var searchRoot: UIView = self
            var responder: UIResponder? = self.next
            while let r = responder {
                if let vc = r as? UIViewController, let v = vc.view {
                    searchRoot = v
                    break
                }
                responder = r.next
            }
            if searchRoot === self {
                for _ in 0..<6 {
                    guard let sup = searchRoot.superview, !(sup is UIWindow) else { break }
                    searchRoot = sup
                }
            }

            var best: (sv: UIScrollView, score: Int, area: CGFloat)?
            func scan(_ v: UIView) {
                guard !v.isHidden, v.alpha > 0.01 else { return }
                if let sv = v as? UIScrollView, sv.isScrollEnabled, !self.isDescendant(of: sv) {
                    let isHorizontal = (sv.alwaysBounceHorizontal && !sv.alwaysBounceVertical)
                        || (sv.contentSize.width > sv.bounds.width + 20 && sv.contentSize.height <= sv.bounds.height + 2)
                        || (sv.isPagingEnabled && sv.contentSize.width > sv.bounds.width + 10)
                    if !isHorizontal {
                        let f = sv.convert(sv.bounds, to: window)
                        let ov = f.intersection(visibleMe)
                        if !ov.isNull, ov.width >= max(160, visibleMe.width * 0.6), ov.height >= max(200, visibleMe.height * 0.45) {
                            var sc = 0
                            if sv.alwaysBounceVertical && !sv.alwaysBounceHorizontal { sc += 4 }
                            if sv.contentSize.height > sv.bounds.height + 1 { sc += 2 }
                            let area = ov.width * ov.height
                            if best == nil || sc > best!.score || (sc == best!.score && area > best!.area) {
                                best = (sv, sc, area)
                            }
                        }
                    }
                }
                for sub in v.subviews { scan(sub) }
            }
            scan(searchRoot)
            guard let target = best?.sv else { return false }
            if observedScrollView === target, offsetObs != nil { return true }

            offsetObs?.invalidate()
            observedScrollView = target
            tracker.reset()
            offsetObs = target.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                guard let self, self.enabled else { return }
                if let next = self.tracker.handleScroll(sv, travel: self.travel) {
                    DispatchQueue.main.async { [weak self] in
                        self?.onProgress?(next)
                    }
                }
            }
            return true
        }
    }
}

private struct TopBarMetrics: Equatable {
    var height: CGFloat = 0
    var globalBottom: CGFloat = 0
}

private struct TopBarMetricsKey: PreferenceKey {
    static var defaultValue = TopBarMetrics()
    static func reduce(value: inout TopBarMetrics, nextValue: () -> TopBarMetrics) {
        let next = nextValue()
        if next.height > 0 { value = next }
    }
}

private struct CollapsibleTopBarModifier<Bar: View>: ViewModifier {
    let collapsible: Bool
    let bar: Bar
    @State private var metrics = TopBarMetrics()
    @State private var collapseProgress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let clamped = collapsible ? min(max(collapseProgress, 0), 1) : 0
        // Slide all the way past the physical top screen edge (including status bar / Dynamic Island)
        // so scrolled cards bleed edge-to-edge to the very top once collapsed.
        let travel = max(metrics.globalBottom, metrics.height + 56, 96)
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                // Keep a stable layout reservation so the ScrollView never jumps while the header visually collapses.
                Color.clear.frame(height: metrics.height > 0 ? metrics.height : nil)
            }
            .background {
                if collapsible {
                    TopBarScrollCollapseObserver(enabled: collapsible, travel: travel) { next in
                        if abs(next - collapseProgress) > 0.008 {
                            collapseProgress = next
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                bar
                    .background {
                        GeometryReader { g in
                            Color.clear.preference(
                                key: TopBarMetricsKey.self,
                                value: TopBarMetrics(
                                    height: g.size.height,
                                    globalBottom: max(g.frame(in: .global).maxY, g.size.height)
                                )
                            )
                        }
                    }
                    .background { LiquidEdgeFade(edge: .top, visible: clamped < 0.98, alwaysSolid: true) }
                    .offset(y: -travel * clamped)
                    .opacity(clamped >= 0.99 ? 0 : 1)
                    .allowsHitTesting(clamped < 0.85)
                    .onPreferenceChange(TopBarMetricsKey.self) { m in
                        // Only update resting metrics while uncollapsed so `.offset` never feeds back into `travel`.
                        if clamped < 0.01 && (abs(m.height - metrics.height) > 0.5 || abs(m.globalBottom - metrics.globalBottom) > 1) {
                            metrics = m
                        } else if metrics.height == 0 && m.height > 0 {
                            metrics = m
                        }
                    }
            }
            .compatOnChange(of: collapsible) { on in
                if !on && collapseProgress > 0 {
                    withAnimation(DS.motion(.easeOut(duration: 0.2), reduce: reduceMotion)) { collapseProgress = 0 }
                }
            }
    }
}

/// Groups neighbouring glass so the system renders (and morphs) it as one layer. Also the cheap way to draw
/// several glass controls: one container samples the backdrop once.
/// Bypasses `GlassEffectContainer` when Low Power Mode, elevated thermal state, or Reduce Transparency is active.
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        LiquidGlassGroupHost(spacing: spacing, content: content)
    }
}

private struct LiquidGlassGroupHost<Content: View>: View {
    let spacing: CGFloat?
    let content: Content
    @ObservedObject private var thermal = GlassThermalMonitor.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !thermal.prefersLightweightSurface && !reduceTransparency {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Text / icon button on Liquid Glass. `prominent` = the one primary action of a screen.
struct LiquidGlassButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Color = STVTheme.accent
    var onMedia = false
    var corner: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        Body_(configuration: configuration, prominent: prominent, tint: tint, onMedia: onMedia, corner: corner)
    }

    private struct Body_: View {
        let configuration: Configuration
        let prominent: Bool
        let tint: Color
        let onMedia: Bool
        let corner: CGFloat?
        @Environment(\.isEnabled) private var enabled
        @Environment(\.onGlass) private var onGlass
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ObservedObject private var thermal = GlassThermalMonitor.shared
        var body: some View {
            let tone: LiquidGlassTone = prominent ? .tinted(tint) : .regular
            let label = configuration.label
                .foregroundStyle(prominent ? STVTheme.onAccent : (onMedia ? Color.white : STVTheme.text))
                .contentShape(Rectangle())
            Group {
                if onGlass {
                    // Already on a glass surface: a plain fill, never a second layer of glass.
                    label.background(prominent ? tint : STVTheme.glass, in: RoundedRectangle(cornerRadius: corner ?? 100, style: .continuous))
                } else if let corner {
                    label.liquidGlass(corner: corner, tone: tone, interactive: true, onMedia: onMedia)
                } else {
                    label.liquidGlassCapsule(tone: tone, interactive: true, onMedia: onMedia)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(DS.motion(DS.press, reduce: reduceMotion || thermal.prefersLightweightSurface), value: configuration.isPressed)
        }
    }
}

private struct LiquidSheetBackgroundModifier: ViewModifier {
    @Environment(\.appVisualTheme) private var visualTheme
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), visualTheme == .liquidGlass {
            content
        } else {
            content.compatPresentationBackground(STVTheme.sheet)
        }
        #else
        content.compatPresentationBackground(STVTheme.sheet)
        #endif
    }
}

/// Ground of round icon buttons: native Liquid Glass in `.liquidGlass` theme,
/// refined smooth-rim translucent surface in `.doodle` theme (avoiding jagged dashes on small circles).
struct LiquidCircleGround: ViewModifier {
    var onGlass: Bool
    var onMedia = false
    var tone: LiquidGlassTone? = nil
    @Environment(\.appVisualTheme) private var visualTheme

    func body(content: Content) -> some View {
        if onGlass {
            content
                .background(Circle().fill(STVTheme.glass))
                .overlay(
                    Circle().strokeBorder(
                        STVTheme.hairline,
                        lineWidth: 0.8
                    )
                )
        } else if visualTheme == .liquidGlass {
            content.liquidGlass(Circle(), tone: tone ?? (onMedia ? .clear : .regular), interactive: true, onMedia: onMedia)
        } else {
            content.background(YMControlSurface(shape: Circle(), onMedia: onMedia, floating: true))
        }
    }
}

/// Round glass icon button (36 / 40 / 44 pt) for bars and floating controls; 44 pt hit area.
struct LiquidGlassIconButton: View {
    let systemName: String
    var label: String
    var size: CGFloat = 40
    var tint: Color? = nil
    var selected = false
    var onMedia = false
    let action: () -> Void
    @Environment(\.onGlass) private var onGlass

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint ?? (selected ? STVTheme.accent : (onMedia ? Color.white : STVTheme.text)))
                .frame(width: size, height: size)
                .modifier(LiquidCircleGround(onGlass: onGlass, onMedia: onMedia))
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(GlassPress())
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

import SwiftUI
import UIKit
import UserNotifications

/// Single authoritative owner for root-level status bar visibility (`prefersStatusBarHidden`)
/// and icon style (`preferredStatusBarStyle`).
///
/// Using a dedicated `StatusBarHostVC` under the `WindowGroup` root lets pushed dark screens
/// (e.g. `VerticalPlayerView` in light mode) force white status bar icons (`.lightContent`)
/// WITHOUT mutating `overrideUserInterfaceStyle` on `UIWindow` or underlying `NavigationStack`
/// pages (so light-mode interactive back-swipe never flashes black).
@MainActor
final class StatusBarGate: ObservableObject {
    static let shared = StatusBarGate()

    struct Override: Equatable {
        let owner: UUID
        var hidden: Bool
        var style: UIStatusBarStyle?
        var homeIndicatorAutoHidden: Bool = false
    }

    @Published private(set) var hidden = false
    @Published private(set) var styleOverride: UIStatusBarStyle? = nil
    @Published private(set) var homeIndicatorAutoHidden = false

    private var baseHidden = false
    private var overrides: [Override] = []
    private weak var hostController: UIViewController?

    /// Pure style resolver: explicit screen override wins, otherwise follows user appearance mode.
    static func resolveStyle(override: UIStatusBarStyle?, appearance: AppAppearanceMode) -> UIStatusBarStyle {
        if let override { return override }
        switch appearance {
        case .light: return .darkContent
        case .dark: return .lightContent
        case .system: return .default
        }
    }

    var resolvedStatusBarStyle: UIStatusBarStyle {
        Self.resolveStyle(override: styleOverride, appearance: AppThemeStore.shared.appearance)
    }

    func attach(host: UIViewController) {
        hostController = host
        refreshAppearance(animated: false, reason: "attach")
    }

    func acquire(
        owner: UUID,
        hidden: Bool,
        style: UIStatusBarStyle?,
        homeIndicatorAutoHidden: Bool = false,
        animated: Bool = false
    ) {
        if let idx = overrides.firstIndex(where: { $0.owner == owner }) {
            overrides[idx].hidden = hidden
            overrides[idx].style = style
            overrides[idx].homeIndicatorAutoHidden = homeIndicatorAutoHidden
        } else {
            overrides.append(
                Override(
                    owner: owner,
                    hidden: hidden,
                    style: style,
                    homeIndicatorAutoHidden: homeIndicatorAutoHidden
                )
            )
        }
        recomputeAndRefresh(animated: animated, reason: "acquire")
    }

    func update(
        owner: UUID,
        hidden: Bool,
        style: UIStatusBarStyle?,
        homeIndicatorAutoHidden: Bool = false,
        animated: Bool = true
    ) {
        if let idx = overrides.firstIndex(where: { $0.owner == owner }) {
            overrides[idx].hidden = hidden
            overrides[idx].style = style
            overrides[idx].homeIndicatorAutoHidden = homeIndicatorAutoHidden
        } else {
            overrides.append(
                Override(
                    owner: owner,
                    hidden: hidden,
                    style: style,
                    homeIndicatorAutoHidden: homeIndicatorAutoHidden
                )
            )
        }
        recomputeAndRefresh(animated: animated, reason: "update")
    }

    func release(owner: UUID, animated: Bool = true) {
        overrides.removeAll { $0.owner == owner }
        recomputeAndRefresh(animated: animated, reason: "release")
    }

    func setHidden(_ value: Bool, animated: Bool = true) {
        baseHidden = value
        recomputeAndRefresh(animated: animated, reason: "setHidden")
    }

    func resetForTests() {
        overrides.removeAll()
        baseHidden = false
        recomputeAndRefresh(animated: false, reason: "reset")
    }

    private func recomputeAndRefresh(animated: Bool, reason: String) {
        let nextHidden = overrides.last?.hidden ?? baseHidden
        let nextStyle = overrides.last(where: { $0.style != nil })?.style
        let nextHomeIndicatorAutoHidden = overrides.last?.homeIndicatorAutoHidden ?? false
        if hidden != nextHidden { hidden = nextHidden }
        if styleOverride != nextStyle { styleOverride = nextStyle }
        if homeIndicatorAutoHidden != nextHomeIndicatorAutoHidden {
            homeIndicatorAutoHidden = nextHomeIndicatorAutoHidden
        }
        // Always sync UIKit status bar appearance even when Swift values appear unchanged so
        // UIKit recovers immediately if a transition/rotation left status bar state stale.
        refreshAppearance(animated: animated, reason: reason)
    }

    func refreshAppearance(animated: Bool = false, reason: String = "refresh") {
        let apply = {
            if let host = self.hostController {
                host.setNeedsStatusBarAppearanceUpdate()
                host.setNeedsUpdateOfHomeIndicatorAutoHidden()
            }
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for win in scene.windows {
                    win.rootViewController?.setNeedsStatusBarAppearanceUpdate()
                    win.rootViewController?.presentedViewController?.setNeedsStatusBarAppearanceUpdate()
                    win.rootViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                    win.rootViewController?.presentedViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                }
            }
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["STV_STATUSBAR_DIAG"] == "1" {
            let host = hostController
            let mgr = host?.view.window?.windowScene?.statusBarManager
            NSLog(
                "[STV.StatusBar] %@ hidden=%d style=%d overrides=%d host=%@ hostOv=%d hostTrait=%d mgrStyle=%d mgrHidden=%d",
                reason,
                hidden ? 1 : 0,
                resolvedStatusBarStyle.rawValue,
                overrides.count,
                host.map { String(describing: type(of: $0)) } ?? "nil",
                host?.overrideUserInterfaceStyle.rawValue ?? -1,
                host?.traitCollection.userInterfaceStyle.rawValue ?? -1,
                mgr?.statusBarStyle.rawValue ?? -1,
                (mgr?.isStatusBarHidden ?? false) ? 1 : 0
            )
        }
        #endif
    }
}

/// Root UIKit host under `WindowGroup` that owns `preferredStatusBarStyle` and `prefersStatusBarHidden`
/// via `StatusBarGate`, while delegating SwiftUI content & user color scheme to its full-bleed child
/// `UIHostingController`.
struct StatusBarContainer<Content: View>: UIViewControllerRepresentable {
    let appearance: AppAppearanceMode
    let content: Content

    init(appearance: AppAppearanceMode, @ViewBuilder content: () -> Content) {
        self.appearance = appearance
        self.content = content()
    }

    func makeUIViewController(context: Context) -> StatusBarHostVC<Content> {
        let vc = StatusBarHostVC(rootView: content)
        vc.applyAppearance(appearance)
        return vc
    }

    func updateUIViewController(_ uiViewController: StatusBarHostVC<Content>, context: Context) {
        uiViewController.hosting.rootView = content
        uiViewController.applyAppearance(appearance)
        StatusBarGate.shared.attach(host: uiViewController)
    }
}

final class StatusBarHostVC<Content: View>: UIViewController {
    let hosting: UIHostingController<Content>
    private var fgObserver: NSObjectProtocol?
    private var lastLargeCanvas: Bool?

    init(rootView: Content) {
        self.hosting = UIHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyAppearance(_ appearance: AppAppearanceMode) {
        let uiStyle: UIUserInterfaceStyle
        switch appearance {
        case .system: uiStyle = .unspecified
        case .light: uiStyle = .light
        case .dark: uiStyle = .dark
        }
        if hosting.overrideUserInterfaceStyle != uiStyle {
            hosting.overrideUserInterfaceStyle = uiStyle
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        hosting.view.backgroundColor = .clear
        addChild(hosting)
        hosting.view.frame = view.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hosting.view)
        hosting.didMove(toParent: self)
        StatusBarGate.shared.attach(host: self)
        fgObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                StatusBarGate.shared.attach(host: self)
            }
        }
    }

    deinit {
        if let fgObserver { NotificationCenter.default.removeObserver(fgObserver) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        StatusBarGate.shared.attach(host: self)
        syncOrientationForBounds(view.bounds)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncOrientationForBounds(view.bounds)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let targetBounds = CGRect(origin: .zero, size: size)
        OrientationGate.setPendingBounds(targetBounds)
        syncOrientationForBounds(targetBounds, immediate: true)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                OrientationGate.setPendingBounds(nil)
                guard let self else { return }
                self.syncOrientationForBounds(self.view.bounds, immediate: true)
            }
        }
    }

    private func syncOrientationForBounds(_ bounds: CGRect, immediate: Bool = false) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let large = OrientationPolicy.isLargeCanvas(idiom: UIDevice.current.userInterfaceIdiom, bounds: bounds)
        guard lastLargeCanvas != large else { return }
        lastLargeCanvas = large
        if immediate {
            OrientationGate.refresh()
        } else {
            DispatchQueue.main.async {
                OrientationGate.refresh()
            }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    override var childForStatusBarStyle: UIViewController? { nil }
    override var childForStatusBarHidden: UIViewController? { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { StatusBarGate.shared.resolvedStatusBarStyle }
    override var prefersStatusBarHidden: Bool { StatusBarGate.shared.hidden }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var childForHomeIndicatorAutoHidden: UIViewController? { nil }
    override var prefersHomeIndicatorAutoHidden: Bool { StatusBarGate.shared.homeIndicatorAutoHidden }
    override var childForScreenEdgesDeferringSystemGestures: UIViewController? { hosting }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OrientationGate.resolvedMask(for: view.window, fallbackBounds: view.bounds)
    }
}

/// Pure orientation rules shared by `OrientationGate` and unit tests.
enum OrientationPolicy {
    /// Tablet-class canvas: iPad, or an unfolded foldable display (e.g. iPhone Duo inner screen `669×951` / `951×669`,
    /// shorter side >= 600 pt). Folded iPhone Duo (`466×678`) and standard phones stay compact (`false`).
    static func isLargeCanvas(idiom: UIUserInterfaceIdiom, bounds: CGRect?) -> Bool {
        if idiom == .pad { return true }
        guard let b = bounds, b.width > 0, b.height > 0 else { return false }
        return min(b.width, b.height) >= 600
    }

    static func supportedMask(
        idiom: UIUserInterfaceIdiom,
        bounds: CGRect?,
        phoneMask: UIInterfaceOrientationMask
    ) -> UIInterfaceOrientationMask {
        if idiom == .pad { return .all }
        if isLargeCanvas(idiom: idiom, bounds: bounds) { return .allButUpsideDown }
        return phoneMask
    }
}

/// Portrait by default on compact iPhones; unlock rotation on iPad, unfolded foldables (e.g. iPhone Duo),
/// and while a landscape video player is on screen.
final class OrientationGate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    static var mask: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    private static var pendingBounds: CGRect?
    private static var rotationGeneration = 0

    static func setPendingBounds(_ bounds: CGRect?) {
        pendingBounds = bounds
    }

    private static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }

    private static func sceneBounds(for window: UIWindow? = nil, fallback: CGRect? = nil) -> CGRect? {
        if let pending = pendingBounds, pending.width > 0, pending.height > 0 { return pending }
        if let scene = window?.windowScene ?? activeWindowScene() {
            let b = scene.coordinateSpace.bounds
            if b.width > 0, b.height > 0 { return b }
            if let wb = scene.windows.first?.bounds, wb.width > 0, wb.height > 0 { return wb }
        }
        if let wb = window?.bounds, wb.width > 0, wb.height > 0 { return wb }
        if let fb = fallback, fb.width > 0, fb.height > 0 { return fb }
        return nil
    }

    static func isLargeCanvas(for window: UIWindow? = nil, fallbackBounds: CGRect? = nil) -> Bool {
        OrientationPolicy.isLargeCanvas(
            idiom: UIDevice.current.userInterfaceIdiom,
            bounds: sceneBounds(for: window, fallback: fallbackBounds)
        )
    }

    static func resolvedMask(for window: UIWindow? = nil, fallbackBounds: CGRect? = nil) -> UIInterfaceOrientationMask {
        OrientationPolicy.supportedMask(
            idiom: UIDevice.current.userInterfaceIdiom,
            bounds: sceneBounds(for: window, fallback: fallbackBounds),
            phoneMask: mask
        )
    }

    static var currentMask: UIInterfaceOrientationMask { resolvedMask() }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated {
            RealtimeSubscriptionEngine.shared.registerBackgroundTask()
        }
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let seriesID = userInfo["seriesID"] as? String
        let resumeIndex = userInfo["resumeIndex"] as? Int
        await MainActor.run {
            var payload: [AnyHashable: Any] = [:]
            if let seriesID { payload["seriesID"] = seriesID }
            if let resumeIndex { payload["resumeIndex"] = resumeIndex }
            RealtimeSubscriptionEngine.shared.handleNotificationResponse(userInfo: payload)
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.resolvedMask(for: window)
    }

    @MainActor static func unlock() {
        rotationGeneration += 1
        mask = isPad ? .all : .allButUpsideDown
        refresh()
    }
    /// 横屏 button: rotate now; rotation stays unlocked so turning the phone back to portrait exits.
    @MainActor static func enterLandscape() {
        rotationGeneration += 1
        mask = isPad ? .all : .allButUpsideDown
        refresh()
        guard let scene = activeWindowScene() else { return }
        if isLargeCanvas() {
            let b = sceneBounds() ?? .zero
            // Never twist an already-landscape unfolded foldable (e.g. iPhone Duo landscapeLeft) upside-down.
            if b.width < b.height {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
            }
        } else {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
    }
    /// 退出横屏 button. When `reunlockAfter` is false (portrait videos on phone), keep auto-rotation locked to portrait.
    @MainActor static func exitLandscape(reunlockAfter: Bool = true) {
        rotationGeneration += 1
        let generation = rotationGeneration
        if isLargeCanvas() {
            mask = isPad ? .all : .allButUpsideDown
            refresh()
            return
        }
        // UIKit may ignore a portrait geometry request made while the supported mask remains unrestricted.
        // Constrain during the rotation, then optionally restore sensor rotation after the transition completes.
        mask = .portrait
        refresh()
        if let scene = activeWindowScene() {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
        guard reunlockAfter else { return }
        // `requestGeometryUpdate`'s closure is an errorHandler (never called on success).
        // Restore sensor rotation after the portrait transition settles.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            // A dismissed player must not unlock a subsequent portrait-only screen.
            if generation == rotationGeneration { mask = .allButUpsideDown; refresh() }
        }
    }
    @MainActor static func lockPortrait() {
        rotationGeneration += 1
        mask = isPad ? .all : .portrait
        if !isLargeCanvas(), let scene = activeWindowScene() {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
        refresh()
    }
    @MainActor static func refresh() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for win in scene.windows {
                win.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}

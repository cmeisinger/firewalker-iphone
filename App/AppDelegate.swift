import SwiftUI
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options _: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark // questions are shown by the window, and would be light
        window.makeKeyAndVisible()
        self.window = window
        if Lock.isOn { lock(scene) } else { start() }
    }

    private let lock = LockWindow()
    private var left: Date?

    /// Nothing looks for the Pi before this.
    private func start() {
        window?.makeKeyAndVisible()
        if window?.rootViewController == nil { window?.rootViewController = RootController() }
        window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }

    private func lock(_ scene: UIWindowScene) {
        lock.show(in: scene) { [weak self] in self?.start() }
    }

    func sceneDidEnterBackground(_: UIScene) {
        if !lock.isShown { left = .now }
        hasAsked = false
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        guard let scene = scene as? UIWindowScene, Lock.isOn, window?.rootViewController != nil, Lock.isDue(left: left)
        else { return }
        lock(scene)
    }

    /// iOS can only ask now. Its own question makes the app inactive for a moment, and that must not ask again and again.
    func sceneDidBecomeActive(_: UIScene) {
        guard lock.isShown, !hasAsked else { return }
        hasAsked = true
        lock.ask { [weak self] in self?.start() }
    }

    private var hasAsked = false
}

/// Shows either the search for the Pi or, once it is found, Firewalker's screens.
@MainActor
final class RootController: UIViewController {
    private static let kept = "address"
    private var shown: UIViewController?

    /// Where the Pi was the last time.
    private var last: PiAddress? {
        #if DEBUG
            if let told = ProcessInfo.processInfo.environment["FIREWALKER_ADDRESS"] { return PiAddress(told) }
        #endif
        return UserDefaults.standard.string(forKey: Self.kept).flatMap(PiAddress.init)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "Ground")
        #if DEBUG
            for (name, kept) in [("FIREWALKER_FORGET_COPY", OfflineCopy.home), ("FIREWALKER_FORGET_EDITS", OfflineEdits.home)]
                where ProcessInfo.processInfo.environment[name] != nil { try? FileManager.default.removeItem(at: kept) }
        #endif
        connect(byHand: false)
    }

    override var childForStatusBarStyle: UIViewController? { shown }

    private func connect(byHand: Bool) {
        let connecting = Connecting(last: last, byHand: byHand, copy: OfflineCopy()) { [weak self] address in self?.open(address) }
        connecting.onOffline = { [weak self] copy in self?.open(copy) }
        show(ConnectController(connecting))
    }

    private func open(_ address: PiAddress) {
        UserDefaults.standard.set(address.url.absoluteString, forKey: Self.kept)
        guard NoticeView.wasRead else {
            let notice = NoticeView { [weak self] in self?.open(ScreensController(address: address)) }
            return show(DarkController(rootView: notice))
        }
        open(ScreensController(address: address))
    }

    private func open(_ copy: OfflineCopy) {
        // The address is only for show. Nothing is asked for there.
        guard let address = PiAddress(copy.about.address.absoluteString) else { return }
        open(ScreensController(address: address, copy: copy))
    }

    private func open(_ screens: ScreensController) {
        screens.onChoose = { [weak self] in self?.connect(byHand: true) }
        screens.onLeave = { [weak self] in self?.connect(byHand: false) }
        screens.onNeedsFiles = { [weak self] in self?.connect(byHand: false) }
        show(screens)
    }

    private func show(_ next: UIViewController) {
        if let shown {
            (shown as? ScreensController)?.finish()
            shown.dismiss(animated: false)
            shown.willMove(toParent: nil)
            shown.view.removeFromSuperview()
            shown.removeFromParent()
        }
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(next.view)
        next.didMove(toParent: self)
        shown = next
        setNeedsStatusBarAppearanceUpdate()
    }
}

/// A page of the app's own, always in dark colors, as the start page is.
class DarkController<Content: View>: UIHostingController<Content> {
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}

/// The search for the Pi.
private final class ConnectController: DarkController<ConnectView> {
    private let connecting: Connecting

    init(_ connecting: Connecting) {
        self.connecting = connecting
        super.init(rootView: ConnectView(connecting: connecting))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { connecting.stop() }
    }
}

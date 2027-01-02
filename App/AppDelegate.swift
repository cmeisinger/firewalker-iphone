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
        window?.accessibilityElementsHidden = false
        window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }

    private func lock(_ scene: UIWindowScene) {
        // What lies below must not be read aloud either.
        window?.accessibilityElementsHidden = true
        lock.show(in: scene) { [weak self] in self?.start() }
    }

    /// iOS shows a picture of the app in the list of open apps, and for a moment when somebody comes back.
    private var cover: UIWindow?

    func sceneWillResignActive(_ scene: UIScene) {
        guard let scene = scene as? UIWindowScene, Lock.isOn, !lock.isShown, cover == nil else { return }
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.overrideUserInterfaceStyle = .dark
        cover.rootViewController = DarkController(rootView: CoverView())
        cover.isHidden = false
        cover.layoutIfNeeded()
        self.cover = cover
    }

    private func uncover() {
        cover?.isHidden = true
        cover?.windowScene = nil
        cover = nil
        window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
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
        uncover() // the lock is there already, if it is due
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

    /// Changes that were made offline are for one pedal. At another address, somebody has to say whether it is the same.
    private func settle(for address: PiAddress, then goOn: @escaping () -> Void) {
        let (edits, copied) = (OfflineEdits(), OfflineCopy().flatMap { PiAddress($0.about.address.absoluteString) })
        let isDamaged = edits.putDamagedAside()
        let proceed = { [weak self] (isSame: Bool) in
            do {
                try edits.open(for: address, copied: copied, isSame: isSame)
            } catch {
                self?.say("Your offline changes cannot be opened", "They are still on this device. Close the app and open it again.") {
                    self?.connect(byHand: true)
                }
                return
            }
            guard isDamaged else { return goOn() }
            self?.say("Some offline changes are damaged", "They cannot be read, so they do not show. Under Settings and privacy, "
                + "on the page that looks for your Pi, you may find an earlier version.", then: goOn)
        }
        guard let other = edits.another(than: address, copied: copied) else { return proceed(false) }
        let changes = edits.count == 1 ? "1 preset" : "\(edits.count) presets"
        let question = UIAlertController(
            title: "Is this the same pedal?",
            message: "You changed \(changes) offline, from \(other.shown). This is \(address.shown). If it is another pedal, your "
                + "changes wait until you are back at \(other.shown).",
            preferredStyle: .alert
        )
        question.addAction(UIAlertAction(title: "Same pedal", style: .default) { _ in proceed(true) })
        question.addAction(UIAlertAction(title: "Another pedal", style: .default) { _ in proceed(false) })
        question.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.connect(byHand: true) })
        present(question, animated: true)
    }

    private func say(_ title: String, _ words: String, then goOn: @escaping () -> Void) {
        let news = UIAlertController(title: title, message: words, preferredStyle: .alert)
        news.addAction(UIAlertAction(title: "OK", style: .default) { _ in goOn() })
        present(news, animated: true)
    }

    private func open(_ address: PiAddress) {
        settle(for: address) { [weak self] in self?.openSettled(address) }
    }

    private func openSettled(_ address: PiAddress) {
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
        settle(for: address) { [weak self] in
            let leave = { [weak self] in
                // Somebody was here for a while, and wants to see what there is before something opens.
                PagesModel.goesOnByItself = false
                self?.connect(byHand: false)
            }
            guard let offline = OfflineController(address: address, copy: copy, onLeave: leave) else {
                self?.say("The copy cannot be opened", "Connect to your Pi once, and the app makes a new one. Your changes are still here.") {
                    self?.connect(byHand: true)
                }
                return
            }
            self?.show(offline)
        }
    }

    private func open(_ screens: ScreensController) {
        screens.onChoose = { [weak self] in self?.connect(byHand: true) }
        screens.onOffline = { [weak self] in if let copy = OfflineCopy() { self?.open(copy) } }
        screens.onNeedsFiles = { [weak self] in self?.connect(byHand: false) }
        show(screens)
    }

    private func show(_ next: UIViewController) {
        if let shown {
            (shown as? Closing)?.finish()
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

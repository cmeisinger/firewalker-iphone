import Combine
import SwiftUI
import UIKit
import WebKit

/// Shows Firewalker's screens, for one Pi, or for the copy of it.
@MainActor
final class ScreensController: UIViewController {
    private let address: PiAddress
    private let copy: OfflineCopy?
    private let edits: OfflineEdits
    private var isFinished = false
    /// Whether something changed while the copy was made.
    private var isCopyOld = false
    /// Bring the copy for later up to date. If it does not work out, the old one stays.
    var updateCopy: () async -> Bool
    private let screens: Screens
    private var links: LiveLinks!
    private var web: WKWebView!
    /// The start page and the list of offline changes, over the page's own.
    private let pages: PagesModel
    private let link: PiLink?
    private let sender: Sender?
    /// While the app sends the edits, the page must not keep any.
    private var isHeld = false
    /// Somebody tapped Work offline, and the page is on its way there.
    private var isGoingOffline = false
    private var waking: NSObjectProtocol?
    private var following: AnyCancellable?
    private var arranged = PagesModel.Shown.nothing
    private var cover: UIHostingController<PagesView>!
    private var watching: NSKeyValueObservation?
    private var downloaded: URL?
    private var copying: Task<Void, Never>?
    private var fetching: Task<Void, Never>?
    /// Somebody wants another Pi.
    var onChoose: () -> Void = {}
    var onNeedsFiles: () -> Void = {}
    /// Somebody is done with the copy.
    var onLeave: () -> Void = {}

    init(address: PiAddress, copy: OfflineCopy? = nil, edits: OfflineEdits = OfflineEdits()) {
        self.address = address
        self.copy = copy
        self.edits = edits
        screens = Screens(address: address, copy: copy)
        link = copy == nil ? PiLink(address: address) : nil
        sender = link.map { Sender(link: $0, edits: edits) }
        pages = PagesModel(address: address.shown, link: link)
        updateCopy = { (try? await Copier(address).update()) != nil }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func loadView() {
        links = LiveLinks(address: address) { [weak self] id, news in self?.pass(id, news) }
        screens.onNeedsFiles = { [weak self] in self?.onNeedsFiles() }
        let settings = WKWebViewConfiguration()
        settings.setURLSchemeHandler(screens, forURLScheme: Screens.scheme)
        settings.userContentController.add(Listener(self), name: "firewalker")
        // Edits go away once they are on the pedal. Then the copy has to have what was stored there.
        let keeper = Keeper(edits, isHeld: { [weak self] in self?.isHeld == true }) { [weak self] in
            self?.sender?.readAgain()
            self?.copyForLater(in: .milliseconds(500))
        }
        settings.userContentController.addScriptMessageHandler(keeper, contentWorld: .page, name: "firewalkerEdits")
        web = WKWebView(frame: .zero, configuration: settings)
        prepare()
        web.navigationDelegate = self
        web.uiDelegate = self
        // The screens keep clear of the notch themselves.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        web.backgroundColor = UIColor(named: "Ground")
        #if DEBUG
            web.isInspectable = true
        #endif
        view = UIView()
        view.backgroundColor = UIColor(named: "Ground")
        fill(with: web)
        addCover()
        // Each palette has its own background, and the clock has to be readable on it.
        watching = web.observe(\.themeColor) { [weak self] _, _ in
            Task { @MainActor in self?.setNeedsStatusBarAppearanceUpdate() }
        }
        web.load(URLRequest(url: Screens.start))
        link?.onNeedsFiles = { [weak self] in self?.onNeedsFiles() }
        link?.start()
        waking = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.link?.wakeUp() } }
    }

    private func fill(with page: UIView) {
        page.frame = view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page)
    }

    private func addCover() {
        pages.onAction = { [weak self] in
            if $0 == .goOffline { self?.goingOffline() }
            self?.tellPage("firewalkerStart", [$0.rawValue])
        }
        pages.onAnswer = { [weak self] in self?.sender?.answer($0) }
        pages.onOpenSending = { [weak self] in self?.sender?.open() }
        pages.onSending = { [weak self] in self?.sender?.act($0) }
        sender?.onShow = { [weak self] in self?.show($0) }
        sender?.onHold = { [weak self] in await self?.holdEdits() }
        sender?.onRelease = { [weak self] in self?.releaseEdits(isChanged: $0) }
        pages.onPresets = { [weak self] in self?.tellPage("firewalkerPresets", [$0.rawValue, $1, $2]) }
        pages.onOpen = { [weak self] in self?.tellPage("firewalkerOpen", [$0]) }
        // The page has to ask again for all that it was refused.
        pages.onSignedIn = { [weak self] in self?.web.load(URLRequest(url: Screens.start)) }
        pages.onChoose = { [weak self] in self?.onChoose() }
        cover = UIHostingController(rootView: PagesView(model: pages))
        cover.overrideUserInterfaceStyle = .dark // its questions too
        addChild(cover)
        fill(with: cover.view)
        cover.didMove(toParent: self)
        cover.view.isHidden = true
        // Somebody can go to another of the app's own pages without the page having a part in it.
        following = pages.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated { self?.arrange() }
        }
    }

    /// Call one of the bridge's functions.
    private func tellPage(_ function: String, _ values: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        web.evaluateJavaScript("\(function)?.(...\(String(decoding: data, as: UTF8.self))); null")
    }

    private func goingOffline() {
        pages.staysAt = nil
        isGoingOffline = true
        sender?.askAgain()
        tellSender()
    }

    private func tellSender() {
        sender?.asLine6 = pages.state.asLine6
        sender?.isStartShown = pages.state.isShown && !isGoingOffline && !isHeld
    }

    /// Take the edits from the page, with the last change that somebody made there. If it does not answer, it has none.
    private func holdEdits() async {
        _ = try? await web.callAsyncJavaScript("await firewalkerLetGo?.()", contentWorld: .page)
        isHeld = true
    }

    /// The page begins anew with what is kept now, as it still has those from before.
    private func releaseEdits(isChanged: Bool) {
        isHeld = false
        if isChanged {
            pages.state.canContinue = false // until it is there again
            pages.state.canGoOffline = false
            web.load(URLRequest(url: Screens.start))
            copyForLater(in: .milliseconds(500))
        }
        tellSender()
    }

    private func show(_ unsent: Sender.Shown) {
        pages.unsent = unsent
        arrange()
    }

    private func show(_ start: StartState, _ presets: PresetsState? = nil, _ inside: InsideState? = nil) {
        (pages.state, pages.presets, pages.inside) = (start, presets, inside)
        pages.live?.asLine6 = start.asLine6
        if !start.isShown { isGoingOffline = false }
        if let inside {
            if inside.page != "sound" || inside.isMenuOpen { pages.showsTools = false }
            pages.staysAt = inside.isOffline ? nil : pages.shown == .live ? .live : pages.shown == .presets ? .presets : nil
        }
        // Somebody has let go of the pedal, or the passcode is another one: that is for the start page.
        if start.wantsPasscode || link?.state?.released == true && link?.isOnline == true { pages.staysAt = nil }
        // The page is at its start page, as it does not wait long. Once the pedal is back, it has to be where the app is.
        if start.isShown, start.canContinue, pages.staysAt != nil, !isGoingOffline {
            tellPage("firewalkerStart", [PagesModel.Action.goOn.rawValue])
        }
        arrange()
        tellSender()
    }

    /// Show the page that is on now, or get out of the way of one that the app does not draw.
    private func arrange() {
        let now = pages.shown
        guard arranged != now else { return }
        arranged = now
        let isBar = if case .page = now { true } else { false }
        cover.view.isHidden = now == .nothing
        // What is covered must not be read aloud.
        web.accessibilityElementsHidden = now != .nothing && !isBar
        tellPage("firewalkerBar", [isBar])
        layOut()
        setNeedsStatusBarAppearanceUpdate()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layOut()
    }

    /// The app's own pages are over the page, but its bar is below it, or beside it on an iPhone on its side.
    private func layOut() {
        var (page, own) = (view.bounds, view.bounds)
        if case .page = arranged {
            let isLow = traitCollection.verticalSizeClass == .compact
            (own, page) = isLow ? view.bounds.divided(atDistance: Bar.width + view.safeAreaInsets.right, from: .maxXEdge)
                : view.bounds.divided(atDistance: Bar.height + view.safeAreaInsets.bottom, from: .maxYEdge)
        }
        if web.frame != page { web.frame = page }
        if cover.view.frame != own { cover.view.frame = own }
    }

    private static func parsed(_ json: String?) -> String { json.map { "JSON.parse(\(quoted($0)))" } ?? "null" }

    /// What runs before the page does. Each page has to begin with the edits that were kept last: one that began with
    /// older ones would keep those, and the newer ones would be lost.
    private func prepare() {
        let content = web.configuration.userContentController
        content.removeAllUserScripts()
        let (kept, sent) = (Self.parsed(edits.kept()), Self.parsed(edits.sent()))
        for source in [about(), "window.firewalkerApp.edits = \(kept); window.firewalkerApp.sent = \(sent);", bridge()] {
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
    }

    /// Let go of the Pi.
    func finish() {
        isFinished = true
        copying?.cancel()
        fetching?.cancel()
        links.finish()
        sender?.finish()
        link?.finish()
        if let waking { NotificationCenter.default.removeObserver(waking) }
        UIApplication.shared.isIdleTimerDisabled = false
        // The page may still have a change to hand over, and does not hear that it is closed. It stays until that is done.
        let content = web.configuration.userContentController
        web.evaluateJavaScript("dispatchEvent(new Event('pagehide')); null") { [web] _, _ in
            withExtendedLifetime(web) { content.removeAllScriptMessageHandlers() }
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if web?.accessibilityElementsHidden == true { return .lightContent }
        var brightness: CGFloat = 0
        web?.themeColor?.getWhite(&brightness, alpha: nil)
        return brightness > 0.5 ? .darkContent : .lightContent
    }

    /// What the bridge has to know.
    private func about() -> String {
        let about: [String: Any] = ["address": address.shown, "isOffline": copy != nil]
        let json = try! JSONSerialization.data(withJSONObject: about)
        return "window.firewalkerApp = \(String(decoding: json, as: UTF8.self));"
    }

    private func bridge() -> String {
        try! String(contentsOf: Bundle.main.bundleURL.appending(path: "Web/bridge.js"), encoding: .utf8)
    }

    /// Bring the copy for later up to date, if this is not the copy. The page itself comes first, so this waits a moment.
    private func copyForLater(in moment: Duration) {
        guard copy == nil, !isFinished else { return }
        guard copying == nil else { return isCopyOld = true }
        copying = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: moment)
                if Task.isCancelled { return }
                self?.isCopyOld = false
                let isNew = await self?.updateCopy() == true
                // If something was kept meanwhile, this copy may be too old for it.
                if isNew, self?.isCopyOld == false { self?.edits.forgetSent() }
            } while self?.isCopyOld == true
            self?.copying = nil
        }
    }

    /// Tell the page about one of its links.
    private func pass(_ id: Int, _ news: LiveLinks.News) {
        if case .open = news { copyForLater(in: .seconds(3)) }
        let words = switch news {
        case .open: "\"open\""
        case let .message(text): "\"message\", \(Self.quoted(text))"
        case .closed: "\"closed\""
        }
        web.evaluateJavaScript("firewalkerLink(\(id), \(words)); null")
    }

    /// Text as JavaScript would write it.
    static func quoted(_ text: String) -> String {
        String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
    }

    fileprivate func hear(_ message: [String: Any]) {
        // Until the page has handed over its last change, it is still there, and may ask for a link or to keep the screen on.
        guard !isFinished else { return }
        let id = message["id"] as? Int ?? 0
        switch message["type"] as? String {
        case "start": links.closeAll()
        case "open" where copy != nil: break // there is nobody to talk to
        case "open": links.open(id, message["path"] as? String ?? "/live")
        case "send": links.send(id, message["data"] as? String ?? "")
        case "close": links.close(id)
        case "awake": UIApplication.shared.isIdleTimerDisabled = message["on"] as? Bool ?? false
        case "choose": onChoose()
        case "download" where copy == nil: fetch(message["path"] as? String ?? "", message["name"] as? String ?? "")
        case "pages":
            show(.fromPage(message["start"]) ?? StartState(), .fromPage(message["presets"]), .fromPage(message["inside"]))
        case "leave" where copy != nil: onLeave() // a Pi's page has no business with that
        default: break
        }
    }
}

/// The page's messages. The web view holds on to whoever listens, and this does not hold on to the controller.
private final class Listener: NSObject, WKScriptMessageHandler {
    private weak var controller: ScreensController?

    init(_ controller: ScreensController) { self.controller = controller }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        controller?.hear(body)
    }
}

/// Keeps the page's offline edits. The page hears whether that worked.
private final class Keeper: NSObject, WKScriptMessageHandlerWithReply {
    private let edits: OfflineEdits
    private let isHeld: () -> Bool
    private let onKept: () -> Void

    init(_ edits: OfflineEdits, isHeld: @escaping () -> Bool, onKept: @escaping () -> Void) {
        self.edits = edits
        self.isHeld = isHeld
        self.onKept = onKept
    }

    func userContentController(
        _: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame, let json = message.body as? String else { return replyHandler(nil, "not edits") }
        if isHeld() { return replyHandler(nil, "the app has them") }
        do {
            try edits.keep(json)
            replyHandler(true, nil)
            onKept()
        } catch {
            replyHandler(nil, error.localizedDescription)
        }
    }
}

extension ScreensController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        if action.request.url?.scheme == Screens.scheme {
            // The page can load itself again.
            if action.targetFrame?.isMainFrame == true { prepare() }
            return decisionHandler(.allow)
        }
        // Links that ask for a window of their own come below. Nothing else may take the place of the screens.
        decisionHandler(action.targetFrame == nil ? .allow : .cancel)
    }

    func webView(
        _: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme) { UIApplication.shared.open(url) }
        return nil
    }

    func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        links.closeAll()
        show(StartState())
        web.load(URLRequest(url: Screens.start))
    }
}

/// Presets and setlists that are saved as a file: iOS asks where to put them.
extension ScreensController: WKDownloadDelegate {
    func download(
        _: WKDownload, decideDestinationUsing _: URLResponse, suggestedFilename name: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let place = Screens.place(for: name)
        try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        downloaded = place
        completionHandler(place)
    }

    func downloadDidFinish(_: WKDownload) {
        if let downloaded { offer(downloaded) }
    }

    func download(_: WKDownload, didFailWithError _: Error, resumeData _: Data?) { sayItFailed() }

    /// Get a file from the Pi. One at a time, as they can be large.
    private func fetch(_ path: String, _ name: String) {
        guard fetching == nil else { return }
        fetching = Task { [weak self, screens] in
            let file = try? await screens.file(path, name: name)
            guard let self, !self.isFinished else { return }
            self.fetching = nil
            if let file { self.offer(file) } else { self.sayItFailed() }
        }
    }

    private func sayItFailed() {
        let news = UIAlertController(title: "The file did not arrive", message: "Try again.", preferredStyle: .alert)
        news.addAction(UIAlertAction(title: "OK", style: .default))
        present(news, animated: true)
    }

    private func offer(_ downloaded: URL) {
        let sheet = UIActivityViewController(activityItems: [downloaded], applicationActivities: nil)
        // An iPad wants to know where it comes from.
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        // It has gone where somebody sent it, and nobody would find this one again.
        sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: downloaded.deletingLastPathComponent())
        }
        present(sheet, animated: true)
    }
}

import Combine
import SwiftUI
import UIKit
import WebKit

/// Shows Firewalker's screens, for one Pi.
@MainActor
final class ScreensController: UIViewController, Closing {
    private let address: PiAddress
    private let edits: OfflineEdits
    private var isFinished = false
    /// Whether something changed while the copy was made.
    private var isCopyOld = false
    /// Bring the copy for later up to date. If it does not work out, the old one stays.
    var updateCopy: () async -> Bool
    private let screens: Screens
    private var links: LiveLinks!
    private var web: WKWebView!
    /// The app's own pages, over the page's.
    private let pages: PagesModel
    private let link: PiLink
    private let sender: Sender
    private let copied: () -> OfflineCopy?
    private var waking: NSObjectProtocol?
    private var following: [AnyCancellable] = []
    private var arranged = PagesModel.Shown.nothing
    private var cover: UIHostingController<PagesView>!
    private var watching: NSKeyValueObservation?
    private var downloaded: URL?
    private var copying: Task<Void, Never>?
    private var fetching: Task<Void, Never>?
    /// Somebody wants another Pi.
    var onChoose: () -> Void = {}
    var onNeedsFiles: () -> Void = {}
    /// Somebody wants to go on with the copy.
    var onOffline: () -> Void = {}

    init(address: PiAddress, edits: OfflineEdits = OfflineEdits(), copied: @escaping () -> OfflineCopy? = { OfflineCopy() }) {
        (self.address, self.edits, self.copied) = (address, edits, copied)
        screens = Screens(address: address)
        link = PiLink(address: address)
        sender = Sender(link: link, edits: edits)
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
        link.onNeedsFiles = { [weak self] in self?.onNeedsFiles() }
        link.start()
        waking = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.link.wakeUp() } }
    }

    private func fill(with page: UIView) {
        page.frame = view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page)
    }

    private func addCover() {
        pages.onAction = { [weak self] in
            if $0 == .goOffline { self?.onOffline() } else { self?.tellPage("firewalkerStart", [$0.rawValue]) }
        }
        pages.onAnswer = { [weak self] in self?.sender.answer($0) }
        pages.onOpenSending = { [weak self] in self?.sender.open() }
        pages.onSending = { [weak self] in self?.sender.act($0) }
        sender.onShow = { [weak self] in self?.show($0) }
        sender.onClose = { [weak self] in self?.copyForLater(in: .milliseconds(500)) }
        pages.onDownload = { [weak self] in self?.fetch($0, $1) }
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
        following = [
            pages.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in MainActor.assumeIsolated { self?.arrange() } },
            // The copy is from the newest backup.
            link.$state.map { $0?.backups?.latest }.removeDuplicates().dropFirst(2).receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.copyForLater(in: .milliseconds(500)) }
            },
            link.$favorites.combineLatest(link.$notes, link.$presets).debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.keepMarks() }
            },
        ]
        pages.copy = ownCopy?.about
    }

    /// Call one of the bridge's functions.
    private func tellPage(_ function: String, _ values: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        web.evaluateJavaScript("\(function)?.(...\(String(decoding: data, as: UTF8.self))); null")
    }

    private func tellSender() {
        sender.asLine6 = pages.state.asLine6
        sender.isStartShown = pages.state.isShown
    }

    /// What somebody sees of the presets without the Pi, as far as the copy does not have it.
    private func keepMarks() {
        guard !isFinished, !link.presets.isEmpty else { return }
        Marks(
            address: address.url, favorites: link.favorites, notes: link.notes,
            names: Dictionary(link.presets.map { ($0.index, $0.name) }) { first, _ in first },
            isNumbered: link.state?.isNumbered == true, asLine6: pages.state.asLine6
        ).keep()
    }

    /// Until there is one of this Pi, the copy on the phone can be of another.
    private var ownCopy: OfflineCopy? { copied().flatMap { $0.about.address == address.url ? $0 : nil } }

    /// There is a new copy. What was sent before it was made is in there.
    private func useCopy() {
        guard let copy = ownCopy else { return }
        pages.copy = copy.about
        edits.forgetSent(in: copy)
        sender.readAgain()
    }

    private func show(_ unsent: Sender.Shown) {
        pages.unsent = unsent
        arrange()
    }

    private func show(_ start: StartState, _ inside: InsideState? = nil) {
        (pages.state, pages.inside) = (start, inside)
        if pages.live.asLine6 != start.asLine6 {
            pages.live.asLine6 = start.asLine6
            keepMarks()
        }
        // The web page has links to its own. Its tuner would listen beside the app's.
        if let page = inside?.page, let own = ["tuner": Bar.Place.tuner, "ideas": .ideas][page] {
            pages.own = own
            tellPage("firewalkerOpen", ["sound"])
        }
        if inside != nil {
            pages.staysAt = pages.shown == .live ? .live : pages.shown == .presets ? .presets : nil
        }
        // Somebody has let go of the pedal, or the passcode is another one: that is for the start page.
        if start.wantsPasscode || link.state?.released == true && link.isOnline { (pages.staysAt, pages.own) = (nil, nil) }
        // The page is at its start page, as it does not wait long. Once the pedal is back, it has to be where the app is.
        if start.isShown, start.canContinue, pages.staysAt != nil || pages.own != nil {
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

    /// What runs before the page does.
    private func prepare() {
        let content = web.configuration.userContentController
        content.removeAllUserScripts()
        for source in [about(), bridge()] {
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
    }

    /// Let go of the Pi.
    func finish() {
        isFinished = true
        copying?.cancel()
        fetching?.cancel()
        links.finish()
        sender.finish()
        pages.songs.finish()
        link.finish()
        if let waking { NotificationCenter.default.removeObserver(waking) }
        UIApplication.shared.isIdleTimerDisabled = false
        web.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if web?.accessibilityElementsHidden == true { return .lightContent }
        var brightness: CGFloat = 0
        web?.themeColor?.getWhite(&brightness, alpha: nil)
        return brightness > 0.5 ? .darkContent : .lightContent
    }

    /// What the bridge has to know.
    private func about() -> String {
        let json = try! JSONSerialization.data(withJSONObject: ["address": address.shown])
        return "window.firewalkerApp = \(String(decoding: json, as: UTF8.self));"
    }

    private func bridge() -> String {
        try! String(contentsOf: Bundle.main.bundleURL.appending(path: "Web/bridge.js"), encoding: .utf8)
    }

    /// Bring the copy for later up to date. What somebody looks at comes first, so this waits a moment.
    private func copyForLater(in moment: Duration) {
        guard !isFinished else { return }
        guard copying == nil else { return isCopyOld = true }
        copying = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: moment)
                if Task.isCancelled { return }
                self?.isCopyOld = false
                if await self?.updateCopy() == true { self?.useCopy() }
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
        guard !isFinished else { return }
        let id = message["id"] as? Int ?? 0
        switch message["type"] as? String {
        case "start": links.closeAll()
        case "open": links.open(id, message["path"] as? String ?? "/live")
        case "send": links.send(id, message["data"] as? String ?? "")
        case "close": links.close(id)
        case "awake": UIApplication.shared.isIdleTimerDisabled = message["on"] as? Bool ?? false
        case "choose": onChoose()
        case "download": fetch(message["path"] as? String ?? "", message["name"] as? String ?? "")
        case "pages":
            show(.fromPage(message["start"]) ?? StartState(), .fromPage(message["inside"]))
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

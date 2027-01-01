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
    private var watching: NSKeyValueObservation?
    private var downloaded: URL?
    private var copying: Task<Void, Never>?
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
        let keeper = Keeper(edits) { [weak self] in self?.copyForLater(in: .milliseconds(500)) }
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
        view = web
        // Each palette has its own background, and the clock has to be readable on it.
        watching = web.observe(\.themeColor) { [weak self] _, _ in
            Task { @MainActor in self?.setNeedsStatusBarAppearanceUpdate() }
        }
        web.load(URLRequest(url: Screens.start))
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
        links.finish()
        UIApplication.shared.isIdleTimerDisabled = false
        // The page may still have a change to hand over, and does not hear that it is closed. It stays until that is done.
        let content = web.configuration.userContentController
        web.evaluateJavaScript("dispatchEvent(new Event('pagehide')); null") { [web] _, _ in
            withExtendedLifetime(web) { content.removeAllScriptMessageHandlers() }
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        var brightness: CGFloat = 0
        web?.themeColor?.getWhite(&brightness, alpha: nil)
        return brightness > 0.5 ? .darkContent : .lightContent
    }

    /// What the bridge says on the start page.
    private func about() -> String {
        var notes: [String] = []
        let validity = Validity.inWords(Validity.end)
        if let validity { notes.append(validity.words) }
        let about: [String: Any] = [
            "address": address.shown, "notes": notes, "isUrgent": validity?.isUrgent ?? false,
            "isOffline": copy != nil,
        ]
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
        case "about" where presentedViewController == nil: present(AboutView.controller(), animated: true)
        case "leave": onLeave()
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
    private let onKept: () -> Void

    init(_ edits: OfflineEdits, onKept: @escaping () -> Void) {
        self.edits = edits
        self.onKept = onKept
    }

    func userContentController(
        _: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame, let json = message.body as? String else { return replyHandler(nil, "not edits") }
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
        web.load(URLRequest(url: Screens.start))
    }
}

/// Presets and setlists that are saved as a file: iOS asks where to put them.
extension ScreensController: WKDownloadDelegate {
    func download(
        _: WKDownload, decideDestinationUsing _: URLResponse, suggestedFilename name: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        downloaded = folder.appending(path: name)
        completionHandler(downloaded)
    }

    func downloadDidFinish(_: WKDownload) {
        guard let downloaded else { return }
        let sheet = UIActivityViewController(activityItems: [downloaded], applicationActivities: nil)
        // An iPad wants to know where it comes from.
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(sheet, animated: true)
    }
}

import Combine
import SwiftUI
import UIKit

/// The app with one Pi: its pages, the sending of what was changed offline, and the copy for later.
@MainActor
final class PiController: DarkController<PagesView>, Closing {
    private let address: PiAddress
    private let edits: OfflineEdits
    private var isFinished = false
    /// Whether something changed while the copy was made.
    private var isCopyOld = false
    /// Bring the copy for later up to date. If it does not work out, the old one stays.
    var updateCopy: () async -> Bool
    private let files: PiFiles
    let pages: PagesModel
    private let link: PiLink
    private let sender: Sender
    private let copied: () -> OfflineCopy?
    private var waking: NSObjectProtocol?
    private var following: [AnyCancellable] = []
    private var shown: PagesModel.Shown
    private var copying: Task<Void, Never>?
    private var fetching: Task<Void, Never>?
    /// Where somebody tapped last, for a window that points there.
    private var touched: CGPoint?
    /// Somebody wants another Pi.
    var onChoose: () -> Void = {}
    var onNeedsFiles: () -> Void = {}
    /// Somebody wants to go on with the copy.
    var onOffline: () -> Void = {}

    init(address: PiAddress, edits: OfflineEdits = OfflineEdits(), copied: @escaping () -> OfflineCopy? = { OfflineCopy() }) {
        (self.address, self.edits, self.copied) = (address, edits, copied)
        // Before there was a page for it, the choice came from the Pi's page, and this is where the app had kept it.
        UserDefaults.standard.register(defaults: [Chosen.line6Names: Marks.kept(for: address.url).asLine6, Chosen.staysAwake: true])
        files = PiFiles(address: address)
        link = PiLink(address: address)
        sender = Sender(link: link, edits: edits)
        pages = PagesModel(address: address, link: link)
        shown = pages.shown
        updateCopy = { (try? await Copier(address).update()) != nil }
        super.init(rootView: PagesView(model: pages))
        overrideUserInterfaceStyle = .dark // its questions too
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "Ground")
        let looker = UITapGestureRecognizer()
        looker.delegate = self
        view.addGestureRecognizer(looker)
        pages.onOffline = { [weak self] in self?.onOffline() }
        pages.onAnswer = { [weak self] in self?.sender.answer($0) }
        pages.onOpenSending = { [weak self] in self?.sender.open() }
        pages.onSending = { [weak self] in self?.sender.act($0) }
        pages.onDownload = { [weak self] in self?.fetch($0, $1) }
        pages.onChoose = { [weak self] in self?.onChoose() }
        sender.onShow = { [weak self] in self?.pages.unsent = $0 }
        sender.onClose = { [weak self] in self?.copyForLater(in: .milliseconds(500)) }
        link.onNeedsFiles = { [weak self] in self?.onNeedsFiles() }
        pages.copy = ownCopy?.about
        follow()
        takeChoices()
        link.start()
        waking = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.link.wakeUp() } }
    }

    private func follow() {
        let main = DispatchQueue.main
        following = [
            // They tell before they change.
            pages.objectWillChange.receive(on: main).sink { [weak self] in MainActor.assumeIsolated { self?.look() } },
            link.$state.map { $0 != nil && $0?.problem == nil }.combineLatest(link.$isOnline).removeDuplicates { $0 == $1 }.receive(on: main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.stayAwake() } },
            link.$isOnline.removeDuplicates().filter { $0 }.receive(on: main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.copyForLater(in: .seconds(3))
                    Task { await self?.pages.live.loadGear() }
                }
            },
            // The copy is from the newest backup.
            link.$state.map { $0?.backups?.latest }.removeDuplicates().dropFirst(2).receive(on: main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.copyForLater(in: .milliseconds(500)) }
            },
            link.$favorites.combineLatest(link.$notes, link.$presets).debounce(for: .seconds(1), scheduler: main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.keepMarks() }
            },
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.takeChoices() }
            },
        ]
    }

    private func look() {
        sender.isStartShown = pages.shown == .page(.start)
        stayAwake()
        guard shown != pages.shown else { return }
        shown = pages.shown
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// What somebody chose under Look and screen.
    private func takeChoices() {
        stayAwake()
        let isLine6 = Chosen.isLine6
        sender.asLine6 = isLine6
        guard pages.live.asLine6 != isLine6 else { return }
        pages.live.asLine6 = isLine6
        keepMarks()
    }

    /// The screen stays on while both hands are on the guitar. While something is sent, `Sender` sees to that.
    private func stayAwake() {
        guard !isFinished, pages.shown != .sending else { return }
        let isOn = pages.isPlayedOn && link.isPedalThere && UserDefaults.standard.bool(forKey: Chosen.staysAwake)
        if UIApplication.shared.isIdleTimerDisabled != isOn { UIApplication.shared.isIdleTimerDisabled = isOn }
    }

    // MARK: The copy for later

    /// What somebody sees of the presets without the Pi, as far as the copy does not have it.
    private func keepMarks() {
        guard !isFinished, !link.presets.isEmpty else { return }
        Marks(
            address: address.url, favorites: link.favorites, notes: link.notes,
            names: Dictionary(link.presets.map { ($0.index, $0.name) }) { first, _ in first },
            isNumbered: link.state?.isNumbered == true, asLine6: Chosen.isLine6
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

    /// Let go of the Pi.
    func finish() {
        isFinished = true
        following = []
        copying?.cancel()
        fetching?.cancel()
        files.finish()
        sender.finish()
        pages.songs.finish()
        link.finish()
        if let waking { NotificationCenter.default.removeObserver(waking) }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: Files to keep

    /// Get a file from the Pi. One at a time, as they can be large.
    private func fetch(_ path: String, _ name: String) {
        guard fetching == nil else { return link.say("One file is still on its way.") }
        link.say("Getting the file from your Pi…")
        fetching = Task { [weak self, files] in
            let file = try? await files.file(path, name: name)
            guard let self, !self.isFinished else {
                if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } // nobody waits for it any more
                return
            }
            self.fetching = nil
            if let file { self.offer(file) } else { self.link.say("The file did not arrive. Try again.") }
        }
    }

    private func offer(_ file: URL) {
        link.hush()
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        // An iPad wants to know where it comes from.
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: touched ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY), size: CGSize(width: 1, height: 1))
        let forget = { _ = try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // It has gone where somebody sent it, and nobody would find this one again.
        sheet.completionWithItemsHandler = { _, _, _, _ in forget() }
        // Another question can be open by now.
        guard presentedViewController == nil else {
            forget()
            return link.say("The file arrived while something else was open. Try again.")
        }
        present(sheet, animated: true)
    }
}

/// Only looks where a touch is, and leaves it to what is there.
extension PiController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touched = touch.location(in: view)
        return false
    }
}

import Combine
import UIKit

/// Sends what was changed offline, once somebody asks for it. `SendingBook` has the rules, and this the connection.
///
/// Only one may hold the edits. Offline is closed while this is there.
@MainActor
final class Sender {
    /// What the start page shows of it.
    struct Shown: Equatable {
        /// The list, while it is open.
        var list: SendingState?
        /// How many presets have changes that could be sent from here.
        var count = 0
        var canSend = false
        /// Whether to look at them, once the pedal is there.
        var question: Question?
    }

    /// The Pi can take this long for one preset, in seconds. A real pedal needed about three.
    nonisolated static let patience: TimeInterval = 45
    /// And this long, if the pedal has to build the preset.
    nonisolated static let buildPatience: TimeInterval = 90
    /// When it takes so long that it could look as if the app hangs.
    private static let slow: Duration = .seconds(5)
    /// A new question comes to where something else was tapped.
    private static let fresh: Duration = .milliseconds(500)

    private let link: PiLink
    private let edits: OfflineEdits
    private var book = SendingBook()
    private var shown = Shown()
    private var following: AnyCancellable?
    private var isOpen = false
    private var isFinished = false
    /// Whether this Pi takes offline edits, once it has said so.
    private var takes: Bool?
    private var hasAsked = false
    private var isAsking = false
    private var wasOnline = false
    private var ownFrom: Int??
    /// Something was sent, and the copy on this phone is older.
    private var needsBackup = false
    private var hasKept = false
    /// The app's start page shows, and nothing over it.
    var isStartShown = false { didSet { if isStartShown != oldValue { follow() } } }
    /// Gear has Line 6's names.
    var asLine6 = false

    var onShow: (Shown) -> Void = { _ in }
    /// The list is closed, and something was sent.
    var onClose: () -> Void = {}

    init(link: PiLink, edits: OfflineEdits) {
        (self.link, self.edits) = (link, edits)
        book.read(edits.kept())
        // It tells before it changes.
        following = link.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    func finish() {
        isFinished = true
        following = nil
    }

    /// There are other edits now.
    func readAgain() {
        guard !isOpen else { return }
        book.read(edits.kept())
        follow()
    }

    // MARK: The Pi

    private func follow() {
        guard !isFinished else { return }
        book.presets = link.presets
        book.isConnected = link.isPedalThere && !link.isLate
        book.isReadOnly = link.state?.readOnly == true
        book.isNumbered = link.state?.isNumbered == true
        book.latestBackup = link.state?.backups?.latest
        book.asLine6 = asLine6
        if link.isOnline != wasOnline {
            wasOnline = link.isOnline
            if wasOnline { Task { await askWhetherTaken() } }
        }
        // Only for where a copy came from, so not before somebody changed something.
        if link.isOnline, !book.pending.isEmpty, ownFrom != .some(book.latestBackup) {
            ownFrom = .some(book.latestBackup)
            Task { await loadOwn() }
        }
        backUpSent()
        ask()
        show()
    }

    /// The app can be opened long before the Pi is there, so this is asked with each connection. No answer is not a no.
    private func askWhetherTaken() async {
        struct Answer: Decodable { var takes: Bool; var blocks: Bool? }
        guard let (data, response) = await link.ask("/offline-edits") else { return }
        if response.statusCode == 200 {
            let answer = try? JSONDecoder().decode(Answer.self, from: data)
            takes = answer?.takes == true
            book.buildsBlocks = answer?.blocks == true
        }
        if response.statusCode == 404 { takes = false } // it is too old
        follow()
    }

    private func loadOwn() async {
        guard let (data, response) = await link.ask("/own-presets"), response.statusCode == 200 else { return ownFrom = nil }
        let own = await Task.detached { SendingBook.Own((try? JSONSerialization.jsonObject(with: data))) }.value
        if let own { book.own = own }
        follow()
    }

    private var canSend: Bool { takes == true && book.isConnected && !book.isReadOnly }

    /// Ask once about what was changed offline, on the start page and when it can be sent.
    private func ask() {
        if isAsking, !canSend || !isStartShown {
            isAsking = false
            hasAsked = false // nobody answered
        }
        // What cannot be sent would be asked about every time, and nobody could do anything about it.
        guard canSend, isStartShown, book.own != nil, !hasAsked, !isOpen, book.canSendAny else { return }
        (hasAsked, isAsking) = (true, true)
    }

    private func show() {
        var now = Shown()
        let count = book.pending.count
        now.list = isOpen ? book.state : nil
        now.count = takes == false || book.isReadOnly ? 0 : count
        now.canSend = canSend
        if isAsking {
            now.question = Question(
                title: "You changed \(count) preset\(count == 1 ? "" : "s") offline",
                text: "Look at the list first. Nothing is sent before you tap.",
                answers: [.init(words: "Not now", isDangerous: false), .init(words: "Review and send", isDangerous: false)]
            )
        }
        if now == shown { return }
        shown = now
        onShow(now)
    }

    // MARK: The list

    /// Answer the question on the start page, with the place of the button.
    func answer(_ at: Int) {
        guard isAsking else { return }
        isAsking = false
        if at == 1 { open() } else { show() }
    }

    func open() {
        guard canSend, !isOpen, !isFinished else { return }
        (isOpen, isAsking, hasAsked, hasKept) = (true, false, true, false)
        book.read(edits.kept())
        book.open()
        follow()
        Task {
            await learnWords()
            await learnWhatCanBeBuilt()
        }
    }

    func act(_ action: SendingView.Action) {
        guard isOpen else { return }
        switch action {
        case .close: close()
        case .stop: book.stop()
        case .sendAll:
            if book.buildCount > 0 { (book.tries, book.isAskingToBuild) = (link.playing.value?.tries.count ?? 0, true) } else { send(book.jobs, isRun: true) }
        case let .build(answer):
            guard book.isAskingToBuild else { break }
            book.isAskingToBuild = false
            if answer == 1 { send(book.jobs, isRun: true) }
        case let .tick(slot): book.tick(slot)
        case let .unfold(slot): book.unfold(slot)
        case let .answer(slot, answer): if let job = book.job(slot, answer) { send([job], isRun: false) }
        case let .putOff(slot):
            book.putOff(slot)
            backUpSent()
        }
        show()
    }

    private func close() {
        guard !book.isSending else { return }
        isOpen = false
        backUpSent()
        if hasKept { onClose() }
    }

    /// Ask how the pedal writes what was turned offline. Without an answer, the list only says up or down.
    private func learnWords() async {
        let wanted = book.unwritten
        guard !wanted.isEmpty, let body = try? JSONSerialization.data(withJSONObject: wanted.map(\.asSent)),
              let (data, response) = await link.ask("/offline-edits/values", json: body), response.statusCode == 200,
              let texts = try? JSONDecoder().decode([String?].self, from: data)
        else { return }
        for (turned, text) in zip(wanted, texts) { if let text, !text.isEmpty { book.asWritten[turned] = text } }
        show()
    }

    /// Ask the Pi about what the pedal has to build, one preset at a time, as each takes a look at the pedal.
    private func learnWhatCanBeBuilt() async {
        for slot in book.toCheck {
            guard isOpen, !book.isSending, !isFinished,
                  let body = book.body(.init(slot: slot), isCheck: true).flatMap({ try? JSONSerialization.data(withJSONObject: $0) })
            else { return }
            let reply = await offer(body, Self.buildPatience)
            guard isOpen, !book.isSending, !isFinished, book.takeCheck(reply, slot) else { return show() }
            show()
        }
    }

    /// Send these one after another, each with what somebody agreed to.
    private func send(_ jobs: [SendingBook.Job], isRun: Bool) {
        guard !jobs.isEmpty, !book.isSending else { return }
        book.begin(jobs[0], 0, of: jobs.count) // at once, so that a second tap does nothing
        // iOS gives it a moment to finish one if somebody leaves the app.
        let task = UIApplication.shared.beginBackgroundTask(withName: "Sending to the pedal")
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            for (at, job) in jobs.enumerated() {
                book.begin(job, at, of: jobs.count)
                show()
                let slow = Task {
                    try await Task.sleep(for: Self.slow)
                    book.isSlow = true
                    show()
                }
                let goesOn = await sendOne(job)
                slow.cancel()
                show()
                if !goesOn || isFinished || book.isStopping { break }
            }
            book.end()
            if isRun || !book.hasQuestion { book.settle() }
            book.isFresh = true
            UIApplication.shared.isIdleTimerDisabled = false
            backUpSent()
            show()
            UIApplication.shared.endBackgroundTask(task)
            try? await Task.sleep(for: Self.fresh)
            book.isFresh = false
            show()
        }
    }

    private func sendOne(_ job: SendingBook.Job) async -> Bool {
        // The same again has to have the same name, also after the app was closed halfway.
        if book.name(job.slot), !keep() {
            book.refuse(job.slot)
            return false
        }
        guard let body = book.body(job).flatMap({ try? JSONSerialization.data(withJSONObject: $0) }) else { return true }
        let reply = await offer(body, job.agreed?.isEvenBuilding == true ? Self.buildPatience : Self.patience)
        let goesOn = book.take(reply, for: job)
        if reply.answer == .done {
            needsBackup = true
            _ = keep() // if that fails, sending it again does no harm
        }
        return goesOn
    }

    private func offer(_ body: Data, _ patience: TimeInterval) async -> SendingBook.Reply {
        guard let (data, response) = await link.ask("/offline-edits", json: body, patience: patience) else { return .none }
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        if response.statusCode == 200, let reply = try? reader.decode(SendingBook.Reply.self, from: data) { return reply }
        return [400, 413, 422].contains(response.statusCode) ? .unreadable : .none
    }

    private func keep() -> Bool {
        guard let json = book.json, (try? edits.keep(json)) != nil else { return false }
        hasKept = true
        return true
    }

    /// Have what was sent backed up, so that the copy on this phone is as new. Not while a question is open, as nothing can be
    /// sent during a backup.
    private func backUpSent() {
        guard needsBackup, !book.isSending, !(isOpen && book.hasQuestion), link.isPedalThere, !link.isLate else { return }
        needsBackup = !link.send("back_up")
    }
}

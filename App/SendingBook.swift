import Foundation

/// A preset that was changed offline, as `OfflineEdits` keeps it.
struct OfflineEdit {
    enum Origin: Equatable {
        /// It was changed in its own slot.
        case none
        /// It is a copy of the preset with this fingerprint.
        case copy(String)
        /// Nobody noted that yet when it was made.
        case unknown
    }

    private(set) var all: [String: Any]
    let stored: StoredPreset
    /// The preset as it was when the change began.
    let base: StoredPreset

    init?(_ json: Any?) {
        guard let all = json as? [String: Any], let stored = StoredPreset(all["stored"]), let base = StoredPreset(all["base"])
        else { return nil }
        (self.all, self.stored, self.base) = (all, stored, base)
    }

    private func has(_ name: String) -> Bool { all[name].map { !($0 is NSNull) } ?? false }

    /// What the Pi knows this version by.
    var id: String? {
        get { all["id"] as? String }
        set { all["id"] = newValue }
    }

    var origin: Origin {
        if let from = all["copied_from"] as? String { return .copy(from) }
        return all["copied_from"] == nil ? .unknown : .none
    }

    /// Whether it has something that is not saved yet.
    var isPlaying: Bool { has("playing") }
    /// Whether something in it is not on the pedal. What was sent stays until a backup has it.
    var isPending: Bool { !has("sent") || isPlaying }
    var isDeletion: Bool { stored.isEmpty && stored.name.trimmingCharacters(in: .whitespaces) == "New Preset" }
}

/// The list of offline changes as somebody uses it: what it shows, what can be answered, and what goes to the Pi. It has no
/// connection. Firewalker's `web/app/sending.js` has the same rules, and its `docs/api-offline.md` what is sent and answered.
struct SendingBook {
    /// What somebody agreed to, for one preset.
    struct Agreed: Equatable {
        /// Another slot than its own.
        var slot: Int?
        /// The fingerprint of what may be replaced.
        var replace: String?
        var isEvenPlaying = false
        /// The pedal may be heard while it builds the preset.
        var isEvenBuilding = false
        var isOnlyIfBlank = false

        func replacing(_ fingerprint: String) -> Agreed {
            Agreed(replace: fingerprint, isEvenPlaying: isEvenPlaying, isEvenBuilding: isEvenBuilding)
        }

        func going(to blank: Int) -> Agreed {
            Agreed(slot: blank, isEvenPlaying: isEvenPlaying, isEvenBuilding: isEvenBuilding, isOnlyIfBlank: true)
        }
    }

    struct Reply: Decodable {
        struct Now: Decodable {
            var name: String
            var fingerprint: String?
            var isBlank: Bool
            var movedTo: Int?
        }

        enum Answer: String, Decodable { case done, ask, ready, wait, refused, failed }
        var answer: Answer
        var words: String
        var why: String?
        var now: Now?
        var fingerprint: String?
        var at: Int?

        /// If there is no answer, it may have arrived or not. To send the same again is safe.
        static let none = Reply(answer: .wait, words: "The server did not answer. Send it again to see whether it arrived.")
        /// It would be the same the next time, and hold up those after it.
        static let unreadable = Reply(answer: .refused, words: "The server cannot read this one. It stays on this phone.")
    }

    /// Something to send, with what somebody agreed to.
    struct Job: Equatable {
        var slot: Int
        var agreed: Agreed?
    }

    /// The presets of the newest backup, as far as they say where a copy came from.
    struct Own {
        private let stored: [Any]
        private let fingerprints: [Any]

        init?(_ json: Any?) {
            guard let all = json as? [String: Any], let stored = all["stored"] as? [Any] else { return nil }
            (self.stored, fingerprints) = (stored, all["fingerprints"] as? [Any] ?? [])
        }

        func preset(_ fingerprint: String) -> StoredPreset? {
            let at = fingerprints.firstIndex { $0 as? String == fingerprint }
            return at.flatMap { stored.indices.contains($0) ? StoredPreset(stored[$0]) : nil }
        }
    }

    /// What became of an edit since the list was opened.
    private struct Outcome {
        var slot: Int
        var words: String
        /// It is on the pedal now, in this slot and with this name.
        var sent: (slot: Int, name: String, isGone: Bool)?
        /// The Pi asks this.
        var why: String?
        var now: Reply.Now?
        var agreed = Agreed()
        /// The pedal has something else than what the change began from.
        var isOlder = false
        /// It has to be sent again, as it may not have arrived.
        var isWaiting = false
        /// It went wrong, and somebody has to see that.
        var isProblem = false
    }

    /// The format of the edits that this app knows.
    static let format = 1
    private static let fewChanges = 3

    private var kept: [String: Any] = ["format": format, "slots": [String: Any]()]
    private(set) var edits: [Int: OfflineEdit] = [:]
    var presets: [PresetEntry] = []
    var own: Own?
    var isConnected = false
    var isReadOnly = false
    /// The Pi also takes presets with other blocks, which the pedal has to build.
    var buildsBlocks = false
    /// Why the pedal could build none now, as the Pi said.
    var hindrance = ""
    /// Somebody tapped the button, and has to know first that building can be heard.
    var isAskingToBuild = false
    /// How many tries the preset that plays has.
    var tries = 0
    var isNumbered = false
    /// Gear has Line 6's names.
    var asLine6 = false
    var asWritten: [StoredPreset.Turned: String] = [:]
    /// When the Pi made its newest backup.
    var latestBackup: Int?
    private(set) var isSending = false
    /// Since a run or an answer ended, no moment has passed: what is there now came to where something else was tapped.
    var isFresh = false
    /// The slot that is being sent now, and how far the run is.
    private var running: (slot: Int, at: Int, count: Int, isBuilt: Bool)?
    /// The preset that is sent takes so long that it could look as if the app hangs.
    var isSlow = false
    /// Somebody wants no more after the one on its way.
    private(set) var isStopping = false
    /// How many were left when somebody stopped, until something is sent again.
    private var stoppedBefore = 0
    /// The groups as they were put in order last. Nothing may move from under a finger.
    private var placed: [(slot: Int, group: SendingState.Group)] = []
    private(set) var settledTimes = 0
    private var leftOut: Set<Int> = []
    /// What the Pi cannot have built, and why.
    private var unbuildable: [Int: String] = [:]
    private var unfolded: Set<Int> = []
    private var outcomes: [Outcome] = []

    // MARK: The edits

    /// Take what the app keeps. Of a later format nothing is known, so it is left alone.
    mutating func read(_ json: String?) {
        edits = [:]
        kept = json.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
            ?? ["format": Self.format, "slots": [String: Any]()]
        guard kept["format"] as? Int == Self.format, let slots = kept["slots"] as? [String: Any] else { return }
        for (slot, edit) in slots { if let slot = Int(slot), let edit = OfflineEdit(edit) { edits[slot] = edit } }
    }

    /// What the app has to keep now. An edit that could not be read is still in it.
    var json: String? {
        (try? JSONSerialization.data(withJSONObject: kept)).map { String(decoding: $0, as: UTF8.self) }
    }

    private mutating func put(_ edit: [String: Any]?, in slot: Int) {
        var slots = kept["slots"] as? [String: Any] ?? [:]
        slots[String(slot)] = edit
        kept["slots"] = slots
        edits[slot] = OfflineEdit(edit)
    }

    /// Those that are not on the pedal yet, by their slot.
    var pending: [(slot: Int, edit: OfflineEdit)] {
        edits.filter(\.value.isPending).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Whether the Pi would take any of them. It cannot be told of a copy before its original is known.
    var canSendAny: Bool { pending.contains { whyNot($0.edit) == nil } }

    /// Give an edit a name, if it has none. The same again has to have the same one, also after the app was closed.
    /// Says whether it is new.
    mutating func name(_ slot: Int) -> Bool {
        guard var edit = edits[slot], edit.id == nil else { return false }
        edit.id = UUID().uuidString
        put(edit.all, in: slot)
        return true
    }

    // MARK: What an edit is

    /// The preset that it was made from. `nil` if it is a copy of one that is not in the backup any more.
    private func original(_ edit: OfflineEdit) -> StoredPreset? {
        if case let .copy(from) = edit.origin { return own?.preset(from) }
        return edit.base
    }

    /// The preset that its values are compared with, if there is one that says much.
    private func compared(_ edit: OfflineEdit) -> StoredPreset? {
        edit.isDeletion ? nil : original(edit).flatMap { $0.blocks.isEmpty ? nil : $0 }
    }

    /// Whether the pedal has to build it, as it has other blocks.
    func needsBuilding(_ edit: OfflineEdit) -> Bool {
        !edit.isDeletion && original(edit).map { !$0.hasSameBlocks(as: edit.stored) } ?? false
    }

    /// The same, or what the Pi said when it was asked.
    private func problem(_ slot: Int, _ edit: OfflineEdit) -> String? { whyNot(edit) ?? unbuildable[slot].map(asOnPedal) }

    /// Why there is no use in sending it, as far as can be told here.
    func whyNot(_ edit: OfflineEdit) -> String? {
        let (stored, base) = (edit.stored, edit.base)
        if stored.isSame(as: base) { return "You have not saved these changes yet. Save them in Offline first." }
        if !buildsBlocks, needsBuilding(edit) {
            return "Your Pi cannot send presets with added, replaced, moved or removed blocks. This one stays on this phone."
        }
        // A copy can look the same, and differ in what snapshots do.
        if edit.origin == .unknown, !base.blocks.isEmpty, stored.name != base.name, !edit.isDeletion {
            return "It may be a copy of another preset, so it cannot be sent. It stays on this phone."
        }
        let isPlain = ([stored.name] + stored.snapshots.map(\.name)).allSatisfy { $0.unicodeScalars.allSatisfy { (" "..."~").contains($0) } }
        return isPlain ? nil : "The pedal can only show plain letters, numbers and signs. Change the name of the preset or its snapshot"
            + " in Offline first."
    }

    /// What it is, if it is more than changes to the preset in its slot.
    private func inWords(_ edit: OfflineEdit, isAsked: Bool) -> String {
        let (stored, base) = (edit.stored, edit.base)
        if edit.isDeletion { return "Deletes “\(base.name)” from the pedal.\(isAsked ? "" : " Tick it if you want that.")" }
        if case .copy = edit.origin {
            let copy = compared(edit).map { "A copy of “\($0.name)”" } ?? "A copy of another preset"
            return base.isEmpty ? copy : "\(copy). It replaces “\(base.name)”."
        }
        return !base.blocks.isEmpty || stored.isSame(as: base) ? "" : "New in an empty slot"
    }

    /// The values that only the Pi can write as the pedal does.
    var unwritten: [StoredPreset.Turned] {
        let shown = pending.flatMap { [compared($0.edit), $0.edit.stored].compactMap { $0 } }
        return Array(Set(shown.flatMap(\.unwritten)).subtracting(asWritten.keys))
    }

    // MARK: What shows

    private func label(_ slot: Int) -> String {
        asOnPedal(presets.first { $0.index == slot }?.label ?? Self.label(slot))
    }

    private static func label(_ slot: Int) -> String {
        guard slot >= 0 else { return "another slot" }
        return String(format: "%02d", slot / 4 + 1) + ["A", "B", "C", "D"][slot % 4]
    }

    /// The Pi writes `01A`, and some pedals show `000`.
    private func asOnPedal(_ words: String) -> String {
        guard isNumbered else { return words }
        return PresetBook.numbered(words)
    }

    private func outcome(_ slot: Int) -> Outcome? { outcomes.first { $0.slot == slot } }

    /// Whether the Pi wants to know something about any of them.
    var hasQuestion: Bool { outcomes.contains { $0.why != nil } }

    private func count(_ count: Int, _ thing: String) -> String { "\(count) \(thing)\(count == 1 ? "" : "s")" }

    private func group(_ slot: Int) -> SendingState.Group {
        guard let edit = edits[slot], edit.isPending, outcome(slot)?.sent == nil else { return .done }
        return outcome(slot)?.why != nil ? .asks : problem(slot, edit) != nil ? .stays : .ready
    }

    /// Put the list in order. Each preset is in the group that it belongs to now.
    mutating func settle() {
        let slots = Set(placed.map(\.slot) + pending.map(\.slot)).sorted()
        placed = slots.filter { slot in outcome(slot) != nil || pending.contains { $0.slot == slot } }.map { ($0, group($0)) }
        settledTimes += 1
    }

    /// The list as it is now.
    var state: SendingState {
        let groups = SendingState.Group.allCases.map { group in
            SendingState.Section(group: group, rows: placed.filter { $0.group == group }.compactMap { row($0.slot) })
        }.filter { !$0.rows.isEmpty }
        return SendingState(
            sections: groups, bottom: bottom, isSending: isSending, settledTimes: settledTimes, stop: stopWords, question: buildQuestion
        )
    }

    /// The slots that the button sends now. What waits for an answer is not among them.
    private var chosen: [Int] { pending.map(\.slot).filter { group($0) == .ready && !leftOut.contains($0) } }

    /// How many it sends, and how many of them are gone then.
    private var sendWords: String {
        let gone = chosen.filter { edits[$0]?.isDeletion == true }.count
        let sent = chosen.count - gone
        let words = [sent > 0 ? "send \(count(sent, "preset"))" : nil,
                     gone > 0 ? "delete \(sent > 0 ? "\(gone)" : count(gone, "preset"))" : nil].compactMap { $0 }
        let isAgain = chosen.contains { outcome($0)?.isWaiting == true }
        let all = words.isEmpty ? "send" : isAgain && chosen.count == 1 && gone == 0 ? "send again"
            : words.joined(separator: ", ") + (isAgain ? " again" : "")
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    /// Building takes long and can be heard, so somebody needs a way out. Not for the last one, as nothing comes after it.
    private var stopWords: String? {
        guard let running, !isStopping, running.at + 1 < running.count else { return nil }
        return "Stop after \(label(running.slot))"
    }

    /// What is below the list: what it is about, and the one button.
    private var bottom: SendingState.Bottom {
        if let running {
            let which = running.count > 1 ? ", \(running.at + 1) of \(running.count)" : ""
            let line = isStopping ? "Stops after \(label(running.slot)). Leave the pedal alone."
                // That nobody may touch it holds until the end.
                : isSlow ? running.isBuilt ? "This can take a minute or two. You can hear it. Leave the pedal alone."
                    : "This can take up to a minute. Leave the pedal alone."
                : "\(running.isBuilt ? "Building and sending" : "Sending") \(label(running.slot))\(which). "
                    + (running.isBuilt ? "You can hear it. Leave the pedal alone." : "Leave the pedal alone.")
            return .init(line: line, words: "Sending…", kind: .progress(Double(running.at) / Double(running.count)))
        }
        let (open, sent) = (outcomes.filter { $0.why != nil }.count, outcomes.filter { $0.sent != nil }.count)
        let stays = pending.filter { group($0.slot) == .stays }.count
        // What nobody ticked stays here, and that is no reason to leave somebody without a way on.
        if sent > 0, open == 0, chosen.isEmpty, !outcomes.contains(where: \.isProblem) {
            let left = pending.count
            let isGone = outcomes.contains { $0.sent?.isGone == true }
            let line = left == 0 ? "All your changes are on the pedal."
                : "\(sent) \(sent == 1 ? "is" : "are") \(isGone ? "done" : "on the pedal"). \(left) \(left == 1 ? "stays" : "stay") on this phone."
            return .init(line: line, words: "Done", kind: .done)
        }
        let isOnlyGone = !chosen.isEmpty && chosen.allSatisfy { edits[$0]?.isDeletion == true }
        let needs = "\(count(open, "preset")) \(open == 1 ? "needs" : "need") an answer from you."
        let stopped = outcomes.last { $0.isWaiting && chosen.contains($0.slot) }
        let line = !isConnected ? "The pedal is not connected right now."
            : isReadOnly ? "Your Pi only looks at the pedal now, so nothing can be sent."
            : open > 0 ? needs
            : stopped.map { "It stopped at \(label($0.slot)).\(chosen.count > 1 ? " The ones after it were not sent." : "")" }
            ?? (stoppedBefore > 0 ? "\(stoppedBefore) \(stoppedBefore == 1 ? "was" : "were") not sent, as you stopped."
                : chosen.isEmpty ? stays == pending.count ? "None of these can be sent yet." : "Tick what you want to send."
                : isOnlyGone ? "A copy is kept on your Pi."
                : !hindrance.isEmpty && chosen.contains(where: isBuilt) ? asOnPedal(hindrance)
                : "This replaces what is in these slots. The old ones are backed up first.")
        let words = chosen.isEmpty && open > 0 ? "Answer \(count(open, "question")) first" : sendWords
        let canSend = !chosen.isEmpty && isConnected && !isReadOnly && !isFresh
        return .init(line: line, words: words, kind: .send(isOnlyGone: isOnlyGone, canTap: canSend))
    }

    private func row(_ slot: Int) -> SendingState.Row? {
        let outcome = outcome(slot)
        if let outcome, let sent = outcome.sent {
            return .init(slot: slot, title: "\(label(sent.slot)) \(sent.name)", state: .done, words: asOnPedal(outcome.words))
        }
        guard let edit = edits[slot] else { return nil }
        let (problem, isOpen) = (problem(slot, edit), outcome?.why != nil)
        let (changes, more) = changes(slot, edit)
        let isCopy = if case .copy = edit.origin { true } else { false }
        return .init(
            slot: slot, title: "\(label(slot)) \(edit.isDeletion ? edit.base.name : edit.stored.name)",
            state: running?.slot == slot ? .sending : isOpen ? .asks : problem != nil ? .stays
                : .ready(isTicked: !leftOut.contains(slot), canTick: !isSending),
            what: inWords(edit, isAsked: isOpen),
            note: problem != nil ? "" : [
                isBuilt(slot) && outcome?.why != "building" ? "The pedal has to build this one." : nil,
                edit.isPlaying ? "Only what you saved is sent. Your newer changes stay on this phone." : nil,
            ].compactMap { $0 }.joined(separator: " "),
            words: problem ?? outcome.map { isOpen ? question($0, edit) : asOnPedal($0.words) } ?? "",
            isWrong: outcome?.isWaiting == true || outcome?.isProblem == true,
            // The pedal has something else by now, so its values are not those on the left.
            isOlder: outcome?.isOlder == true && !isCopy && !changes.isEmpty,
            changes: changes, more: more,
            answers: isOpen && problem == nil ? outcome.map { answers($0, edit).map(\.answer) } ?? [] : [],
            canAnswer: !isSending && !isFresh && isConnected
        )
    }

    /// What is different in one preset, and how much of that does not show. A long list shows the rest after a tap.
    private func changes(_ slot: Int, _ edit: OfflineEdit) -> ([SendingState.Change], Int) {
        guard let from = compared(edit) else { return ([], 0) }
        // A copy mostly has a name of its own, which is no change.
        let isCopy = if case .copy = edit.origin { true } else { false }
        let before = isCopy ? from.renamed(edit.stored.name) : from
        let all = before.changes(to: edit.stored, asWritten: asWritten, asLine6: asLine6)
        let count = all.reduce(0) { $0 + $1.how.count }
        if unfolded.contains(slot) || count <= Self.fewChanges + 1 { return (all, 0) }
        var left = Self.fewChanges
        let shown = all.compactMap { change -> SendingState.Change? in
            let how = change.how.prefix(left)
            left -= how.count
            return how.isEmpty ? nil : .init(what: change.what, how: Array(how))
        }
        return (shown, count - Self.fewChanges)
    }

    /// What a question of the Pi means for this preset.
    private func question(_ outcome: Outcome, _ edit: OfflineEdit) -> String {
        guard let now = outcome.now, ["changed", "unknown"].contains(outcome.why) else { return asOnPedal(outcome.words) }
        let isIn = now.movedTo.map { " The version you started from is in \(label($0)) now." } ?? ""
        if now.isBlank { return "\(label(outcome.slot)) on the pedal is empty now.\(isIn)" }
        let verb = edit.isDeletion ? "delete" : "replace"
        return "\(asOnPedal(outcome.words)) It has “\(now.name)” now.\(isIn) If you \(verb) that, it is backed up first."
    }

    /// What can be answered, and what is sent with it. First the one that loses nothing.
    private func answers(_ outcome: Outcome, _ edit: OfflineEdit) -> [(answer: SendingState.Answer, agreed: Agreed)] {
        let isGone = edit.isDeletion
        if let why = outcome.why, ["playing", "building"].contains(why) {
            var agreed = outcome.agreed
            if why == "playing" { agreed.isEvenPlaying = true } else { agreed.isEvenBuilding = true }
            return [(isGone ? .init(words: "Delete it now", kind: .danger)
                : .init(words: why == "building" ? "Build it now" : "Send it now", kind: .main), agreed)]
        }
        // What the Pi asks in a later version, this app cannot answer.
        guard let now = outcome.now, ["changed", "unknown", "taken"].contains(outcome.why) else { return [] }
        var answers: [(answer: SendingState.Answer, agreed: Agreed)] = []
        // Without knowing what it was made from, the Pi could not put it in another slot.
        let blank = presets.first { $0.unused && edits[$0.index] == nil }
        if let blank, !isGone, outcome.why != "unknown", !now.isBlank {
            answers.append((.init(words: "Keep both, put mine in \(label(blank.index))", kind: .main),
                            outcome.agreed.going(to: blank.index)))
        }
        // Without a fingerprint of it, nobody can agree to replace it.
        if outcome.why != "taken", let fingerprint = now.fingerprint {
            let answer: SendingState.Answer = isGone ? .init(words: "Delete “\(now.name)”", kind: .danger)
                : now.isBlank ? .init(words: "Put it in \(label(outcome.slot))", kind: .main)
                : .init(words: "Replace the one on the pedal", kind: .second)
            answers.append((answer, outcome.agreed.replacing(fingerprint)))
        }
        return answers
    }

    // MARK: What somebody does

    /// The list was opened. What is gone for good needs a tick of its own, as somebody may have been trying things out.
    mutating func open() {
        (outcomes, unfolded, placed, unbuildable) = ([], [], [], [:])
        (hindrance, isAskingToBuild, stoppedBefore) = ("", false, 0)
        leftOut = Set(pending.filter(\.edit.isDeletion).map(\.slot))
        settle()
    }

    mutating func tick(_ slot: Int) {
        guard !isSending, edits[slot] != nil else { return }
        if leftOut.remove(slot) == nil { leftOut.insert(slot) }
    }

    mutating func unfold(_ slot: Int) { unfolded.insert(slot) }

    /// All that is ticked. To try again is to send the same with the same yes. Otherwise "Keep both" could make a second copy.
    var jobs: [Job] {
        if isSending || isFresh || !isConnected || isReadOnly { return [] }
        return chosen.map { slot in
            var job = Job(slot: slot, agreed: outcome(slot)?.agreed)
            // Somebody was asked about that, once for all of them.
            if isBuilt(slot) { job.agreed = job.agreed ?? Agreed(); job.agreed?.isEvenBuilding = true }
            return job
        }
    }

    private func isBuilt(_ slot: Int) -> Bool { edits[slot].map(needsBuilding) ?? false }

    /// How many of those that are ticked the pedal has to build.
    var buildCount: Int { jobs.filter { isBuilt($0.slot) }.count }

    private var buildQuestion: Question? {
        guard isAskingToBuild else { return nil }
        let count = buildCount
        return Question(
            title: "The pedal builds \(self.count(count, "preset"))",
            text: "Each takes some seconds and can be heard. Turn your amp down, and leave the pedal alone.\n\n"
                + "What plays now is loaded again afterwards. After that, Undo cannot go back any further."
                + (tries == 0 ? "" : " The preset that is playing has \(tries == 1 ? "one try" : "\(tries) tries"), which will be gone. Save the one you want first."),
            answers: [.init(words: "Not now", isDangerous: false), .init(words: "Build and send", isDangerous: false)]
        )
    }

    /// Those to ask the Pi about before somebody sends them, so that the list says at once what cannot be built.
    var toCheck: [Int] { pending.filter { needsBuilding($0.edit) && problem($0.slot, $0.edit) == nil }.map(\.slot) }

    /// Take what the Pi said about one that is not sent yet. Says whether to ask about the next one.
    mutating func takeCheck(_ reply: Reply, _ slot: Int) -> Bool {
        if reply.answer == .wait { hindrance = reply.words } // it is the same for all of them
        if reply.answer == .refused { unbuildable[slot] = reply.words }
        return reply.answer != .wait
    }

    /// Answer a question with one of the buttons that showed. Says what to send then. If it is not among them any more,
    /// nothing happens.
    func job(_ slot: Int, _ answer: SendingState.Answer) -> Job? {
        guard !isSending, !isFresh, isConnected, let edit = edits[slot], let outcome = outcome(slot), outcome.why != nil
        else { return nil }
        return answers(outcome, edit).first { $0.answer == answer }.map { Job(slot: slot, agreed: $0.agreed) }
    }

    /// Somebody does not want to decide now.
    mutating func putOff(_ slot: Int) {
        guard !isSending, let outcome = outcome(slot), outcome.why != nil else { return }
        note(Outcome(slot: slot, words: "Not sent. It stays on this phone.", isOlder: outcome.isOlder))
        leftOut.insert(slot)
        if !hasQuestion { settle() }
    }

    private mutating func note(_ outcome: Outcome) {
        if let at = outcomes.firstIndex(where: { $0.slot == outcome.slot }) { outcomes[at] = outcome } else { outcomes.append(outcome) }
    }

    // MARK: Sending

    mutating func begin(_ job: Job, _ at: Int, of count: Int) {
        (isSending, isSlow, isAskingToBuild, hindrance) = (true, false, false, "")
        running = (job.slot, at, count, job.agreed?.isEvenBuilding == true)
        stoppedBefore = 0
    }

    /// Somebody stopped. What is on its way still arrives.
    mutating func stop() { if stopWords != nil { isStopping = true } }

    mutating func end() {
        if isStopping, let running { stoppedBefore = running.count - running.at - 1 }
        (isSending, isSlow, isStopping, running) = (false, false, false, nil)
    }

    /// The phone could not note how this one is called, so it must not go out.
    mutating func refuse(_ slot: Int) {
        note(Outcome(slot: slot, words: "Your phone has no room left, so it was not sent.", isProblem: true))
    }

    /// What goes to the Pi for it. With `isCheck`, the Pi only says what it thinks of it.
    func body(_ job: Job, isCheck: Bool = false) -> [String: Any]? {
        guard let edit = edits[job.slot] else { return nil }
        let agreed = job.agreed ?? Agreed()
        var body: [String: Any] = [
            // What is only looked at can be another version by the time it is sent, so it gets no name yet.
            "id": edit.id ?? "unnamed", "slot": agreed.slot ?? job.slot, "what": edit.isDeletion ? "delete" : "change",
            "fingerprint": edit.all["fingerprint"] ?? NSNull(), "base": edit.base.all, "stored": edit.stored.all,
        ]
        if case let .copy(from) = edit.origin { body["copied_from"] = from }
        if let replace = agreed.replace { body["replace"] = replace }
        if agreed.isEvenPlaying { body["even_playing"] = true }
        if agreed.isEvenBuilding { body["even_building"] = true }
        if agreed.isOnlyIfBlank { body["only_if_blank"] = true }
        if isCheck { (body["even_building"], body["only_check"]) = (true, true) }
        return body
    }

    /// Take the Pi's answer. Says whether the next one can follow.
    mutating func take(_ reply: Reply, for job: Job) -> Bool {
        guard let edit = edits[job.slot] else { return true }
        let (before, agreed) = (outcome(job.slot), job.agreed ?? Agreed())
        if reply.answer == .done {
            let wasEmpty = agreed.isOnlyIfBlank || (before?.now?.isBlank ?? edit.base.blocks.isEmpty)
            // The Pi keeps no earlier version of a sound that stays.
            let isOnlyName = before?.now == nil && edit.base.renamed("").isSame(as: edit.stored.renamed(""))
            let to = agreed.slot ?? job.slot
            let more = to != job.slot ? " \(label(job.slot)) on the pedal stays as it was."
                : wasEmpty || isOnlyName ? "" : " The old one is under Earlier versions."
            note(Outcome(
                slot: job.slot, words: reply.words + more,
                sent: (to, edit.isDeletion ? edit.base.name : edit.stored.name, edit.isDeletion)
            ))
            markSent(edit, job.slot, to, reply)
            return true
        }
        if [.refused, .failed].contains(reply.answer) { leftOut.insert(job.slot) }
        let isAsking = reply.answer == .ask
        note(Outcome(
            slot: job.slot, words: reply.words, why: isAsking ? reply.why ?? "" : nil, now: isAsking ? reply.now : before?.now,
            agreed: agreed, isOlder: ["changed", "unknown"].contains(reply.why) || before?.isOlder == true,
            isWaiting: reply.answer == .wait, isProblem: reply.answer == .failed
        ))
        return reply.answer != .wait
    }

    /// The slot has what was saved offline. It stays here until a backup has it too, as Offline shows that one.
    private mutating func markSent(_ edit: OfflineEdit, _ from: Int, _ to: Int, _ reply: Reply) {
        let (fingerprint, at): (Any, Any) = (reply.fingerprint ?? NSNull(), reply.at ?? Int(Date.now.timeIntervalSince1970))
        var sent: [String: Any] = [
            "taken": at, "fingerprint": fingerprint, "base": edit.stored.all, "stored": edit.stored.all, "copied_from": NSNull(),
            "sent": ["fingerprint": fingerprint, "at": at, "before": latestBackup.map { $0 as Any } ?? NSNull()],
        ]
        if edit.isPlaying { for name in ["playing", "snapshot"] { sent[name] = edit.all[name] } }
        put(nil, in: from)
        put(sent, in: to)
    }
}

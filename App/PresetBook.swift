import Foundation

/// A slot of the pedal, as the Pi lists it.
struct PresetEntry: Decodable, Equatable {
    var index: Int
    /// What the pedal's own screen calls it, such as `01A`.
    var label: String
    var name: String
    /// Nobody has put anything in it, as far as is known.
    var unused: Bool
}

/// The list of presets as somebody uses it: what they look for, what they picked, and what they are asked. It works like the
/// page's own, whose rules are in Firewalker's `web/app/presets.js`. The Pi checks each command again.
struct PresetBook: Equatable {
    /// What goes to the Pi once somebody said yes.
    enum Command: Equatable {
        case star(index: Int, isOn: Bool)
        case delete(index: Int, name: String, discard: Bool)
        case move(from: Int, to: Int, swap: Bool, name: String, discard: Bool)
        case putBack(index: Int)

        var type: String {
            switch self {
            case .star: "set_favorite"
            case .delete: "delete_preset"
            case .move: "move_preset"
            case .putBack: "put_back"
            }
        }

        var values: [String: Any] {
            switch self {
            case let .star(index, isOn): ["index": index, "starred": isOn]
            case let .delete(index, name, discard): ["index": index, "name": name, "discard": discard]
            case let .move(from, to, swap, name, discard):
                ["from": from, "to": to, "swap": swap, "name": name, "discard": discard]
            case let .putBack(index): ["index": index]
            }
        }
    }

    private enum Asked: Equatable {
        case delete(PresetEntry)
        case move(PresetEntry, to: PresetEntry)
        case putBack(PresetEntry, Question)
    }

    var presets: [PresetEntry] = []
    var favorites: Set<Int> = []
    var pedal: PedalState?

    private(set) var mode = PresetsState.Mode.play
    private(set) var find = ""
    var which = PresetsState.Which.all
    /// What is only on this phone. `nil` with the Pi.
    var here: Here?
    var showsUnused = false
    struct Here: Equatable {
        var changed: Set<Int>
        /// The names of those that were emptied.
        var deleted: [Int: String]
        /// When the copy was made.
        var taken: Date?
        var questions: [Int: Question]
    }

    private var picked: PresetEntry?
    private var asked: Asked?
    /// What somebody read before they answered.
    private var askedInWords: Question?
    /// The version of the backups when a move was asked for here. It goes up once that has ended, well or not.
    private var movedAt: Int?
    /// The Pi started again before it said how a move went.
    private var isCutOff = false

    // MARK: What somebody does

    /// What a tap leads to. `words` is what was on it, or what was typed. If it says something else by now, nothing happens.
    mutating func tap(_ action: PresetsView.Action, _ at: Int, _ words: String) -> Command? {
        refresh()
        if action == .answer { return answer(at, words) }
        guard asked == nil else { return nil }
        switch action {
        case .find: find = words
        case .show: which = PresetsState.Which(rawValue: words) ?? .all
        case .unused: showsUnused.toggle()
        case .move: (mode, picked) = (mode == .move ? .play : .move, nil)
        case .delete: (mode, picked) = (mode == .delete ? .play : .delete, nil)
        case .putBack: (mode, picked) = (mode == .putBack ? .play : .putBack, nil)
        case .preset, .star:
            guard let preset = presets.first(where: { $0.index == at }), spoken(preset) == words, pedal?.readOnly == false
            else { return nil }
            if action == .star { return here != nil ? nil : .star(index: at, isOn: !favorites.contains(at)) }
            choose(preset)
        case .answer: break
        }
        return nil
    }

    private mutating func choose(_ preset: PresetEntry) {
        switch mode {
        case .play: break // that leads to another page
        case .delete: if !preset.unused { ask(.delete(preset)) }
        case .putBack: if let question = here?.questions[preset.index] { ask(.putBack(preset, question)) }
        case .move:
            guard let from = picked else { return picked = preset }
            if from == preset { picked = nil } else { ask(.move(from, to: preset)) }
        }
    }

    private mutating func ask(_ new: Asked) {
        asked = new
        askedInWords = question
    }

    private mutating func answer(_ at: Int, _ title: String) -> Command? {
        guard let question, question.title == title, let asked else { return nil }
        self.asked = nil
        guard question.answers.indices.contains(at), at > 0 else { return nil }
        switch asked {
        case let .putBack(preset, _): return .putBack(index: preset.index)
        case let .delete(preset):
            return .delete(index: preset.index, name: preset.name, discard: losesByDeleting(preset))
        case let .move(from, to):
            let swap = at == 2
            picked = nil
            (movedAt, isCutOff) = (pedal?.backups?.version, false)
            return .move(from: from.index, to: to.index, swap: swap, name: from.name, discard: loses(from, to, swap))
        }
    }

    /// Another phone, or the pedal itself, may have changed what was picked. Then it is not what somebody meant.
    mutating func refresh() {
        // A Pi that starts again counts from the beginning, and does not know of the move any more.
        if let before = movedAt, let now = pedal?.backups?.version, now < before { (movedAt, isCutOff) = (nil, true) }
        let isSame = { [presets] (preset: PresetEntry) in presets.contains(preset) }
        if let picked, !isSame(picked) { self.picked = nil }
        switch asked {
        case let .delete(preset) where !isSame(preset): asked = nil
        case let .putBack(preset, question) where !isSame(preset) || here?.questions[preset.index] != question: asked = nil
        case let .move(from, to) where !isSame(from) || !isSame(to): asked = nil
        default: break
        }
        // Something else is lost by now, such as a change from a moment ago. Nobody said yes to that.
        if asked != nil, question != askedInWords { asked = nil }
        if which == .changed, here?.changed.isEmpty != false { which = .all }
        if mode == .putBack, here?.changed.isEmpty != false { mode = .play }
        if pedal?.readOnly != false { (mode, picked, asked) = (.play, nil, nil) }
    }

    // MARK: What is lost

    private func losesByDeleting(_ preset: PresetEntry) -> Bool { pedal?.edited == true && pedal?.preset == preset.index }

    private func loses(_ from: PresetEntry, _ to: PresetEntry, _ swap: Bool) -> Bool {
        guard let pedal, pedal.edited else { return false }
        return Self.place(of: pedal.preset, from: from.index, to: to.index, swap: swap) != pedal.preset
    }

    /// Where the preset in this slot is after a move, as the Pi works it out.
    static func place(of index: Int, from: Int, to: Int, swap: Bool) -> Int {
        if index == from { return to }
        if swap { return index == to ? from : index }
        if from < index, index <= to { return index - 1 }
        return to <= index && index < from ? index + 1 : index
    }

    private var droppedInWords: String {
        let playing = presets.first { $0.index == pedal?.preset }.map { shown($0.label) } ?? ""
        return "Your unsaved changes to the preset that is playing "
            + (pedal?.backups == nil ? "will be lost." : "will only be kept under Earlier versions of \(playing).")
    }

    // MARK: What shows

    private var question: Question? {
        switch asked {
        case nil: nil
        case let .delete(preset): aboutDeleting(preset)
        case let .move(from, to): aboutMoving(from, to)
        case let .putBack(_, question): question
        }
    }

    private func aboutDeleting(_ preset: PresetEntry) -> Question {
        var words = [here != nil ? "The slot will be empty here. Your pedal keeps its preset until you send your changes."
            : pedal?.simulated == true ? "The pretend pedal has it again when your Pi restarts."
            : "This empties the slot on the pedal. A copy is kept on your Pi first, so you can put it back from Backups."]
        if losesByDeleting(preset) { words.append(droppedInWords) }
        return Question(title: "Delete \(shown(preset.label)) \(preset.name)?", text: words.joined(separator: " "), answers: [
            .init(words: "Keep it", isDangerous: false), .init(words: "Delete", isDangerous: true),
        ])
    }

    private func aboutMoving(_ from: PresetEntry, _ to: PresetEntry) -> Question {
        let isNext = abs(from.index - to.index) == 1
        let (way, first, last) = from.index < to.index ? ("up", from.index + 1, to.index) : ("down", to.index, from.index - 1)
        let label = { (index: Int) in presets.first { $0.index == index }.map { shown($0.label) } ?? "" }
        var words = [isNext ? "It changes places with “\(to.name)”."
            : "Make room: everything from \(label(first)) to \(label(last)) goes \(way) one slot."
                + " Swap: only “\(to.name)” moves, to \(shown(from.label))."]
        if pedal?.simulated != true {
            words.append("What is replaced is copied to your Pi first, so you can put it back from Backups.")
        }
        if loses(from, to, true) {
            words.append(droppedInWords)
        } else if loses(from, to, false) {
            words.append("If you make room: \(droppedInWords)")
        }
        let ways = isNext ? ["Move"] : ["Make room", "Swap"]
        return Question(
            title: "Move \(shown(from.label)) \(from.name) to \(shown(to.label))?", text: words.joined(separator: " "),
            answers: (["Cancel"] + ways).map { .init(words: $0, isDangerous: false) }
        )
    }

    /// What was emptied here only has its name in what was changed.
    private func name(_ preset: PresetEntry) -> String {
        which == .changed || mode == .putBack ? here?.deleted[preset.index] ?? preset.name : preset.name
    }

    private func spoken(_ preset: PresetEntry) -> String {
        let words = "\(shown(preset.label)) \(name(preset))"
        switch mode {
        case .play: return words
        case .delete: return "Delete \(words)"
        case .putBack: return "Put back \(words)"
        case .move: return picked == nil || picked == preset ? "Move \(words)" : "To \(words)"
        }
    }

    private func shown(_ words: String) -> String { pedal?.isNumbered == true ? Self.numbered(words) : words }

    /// Words with slots called `000` in place of `01A`, as some people set up their pedal.
    static func numbered(_ words: String) -> String {
        words.replacing(/\b(\d\d)([A-D])\b/) { found in
            let number = ((Int(found.1) ?? 1) - 1) * 4 + (["A": 0, "B": 1, "C": 2, "D": 3][found.2] ?? 0)
            return String(format: "%03d", number)
        }
    }

    private var notes: [String] {
        var notes: [String] = []
        if mode == .move {
            notes.append(picked.map { "Tap the slot for \($0.name), or tap it again to choose another." } ?? "Tap the preset to move.")
        }
        if mode == .delete { notes.append("Tap a preset to delete it.") }
        if mode == .putBack { notes.append("Tap a preset to have it as it was.") }
        if let backups = pedal?.backups {
            if let percent = backups.restoring {
                notes.append("Writing to the pedal… \(percent)%. Leave it alone until this is done.")
            } else if let movedAt, backups.version > movedAt, let how = backups.problem ?? backups.restored {
                notes.append(shown(how))
            }
        }
        if isCutOff {
            notes.append("Your Pi started again during the move, so look whether every preset is where it belongs. "
                + "What was replaced is in Backups.")
        }
        return notes
    }

    var state: PresetsState {
        let canChange = pedal?.readOnly == false
        let isChanged = which == .changed || mode == .putBack
        let matching = presets.filter {
            Self.has("\(shown($0.label)) \(name($0))", find)
                && (isChanged ? here?.changed.contains($0.index) == true : which == .all || favorites.contains($0.index))
        }
        // The one that plays always shows, and so do favorites. An empty slot is a good place to move one to.
        let isKept = { (preset: PresetEntry) in
            isChanged || mode == .move || !preset.unused || preset.index == pedal?.preset || favorites.contains(preset.index)
        }
        let hidden = matching.filter { !isKept($0) }.count
        let found = matching.filter { showsUnused || isKept($0) }
        var banks: [[PresetsState.Preset]] = []
        var bank = ""
        for entry in found {
            let own = find.isEmpty && which == .all && !isChanged ? String(entry.label.dropLast()) : "all"
            if banks.isEmpty || own != bank { banks.append([]) }
            bank = own
            banks[banks.count - 1].append(PresetsState.Preset(
                id: entry.index, label: shown(entry.label), name: name(entry), spoken: spoken(entry),
                canTap: canChange && !(mode == .delete && entry.unused), isPlaying: entry.index == pedal?.preset,
                isPicked: entry == picked, isChangedHere: here?.changed.contains(entry.index) == true,
                isDeletedHere: isChanged && here?.deleted[entry.index] != nil, isStarred: favorites.contains(entry.index), canStar: canChange && here == nil
            ))
        }
        let empty = hidden > 0 ? "Only unused slots match, and they are hidden."
            : which != .favorites ? "No presets match."
            : !find.isEmpty ? "No favorites match."
            : here != nil ? "No favorites. They are kept on your Pi, and can only be changed there."
            : "No favorites yet. Tap All, then the star on a preset to add it here."
        return PresetsState(
            mode: mode, banks: banks, notes: notes, find: find, which: which, changed: here?.changed.count ?? 0, isOffline: here != nil,
            from: here?.taken.map { "Your presets from \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "", canMove: canChange && here == nil, canDelete: canChange, empty: found.isEmpty && !presets.isEmpty ? empty : "",
            unused: hidden == 0 ? "" : "\(showsUnused ? "Hide" : "Show") \(hidden) unused slot\(hidden == 1 ? "" : "s")",
            question: question
        )
    }

    // MARK: Finding

    /// The words without accents, apostrophes and capitals: `Ram's Head` is `rams` and `head`.
    private static func words(_ text: String) -> [String] {
        text.lowercased().decomposedStringWithCanonicalMapping
            .replacing(/[\u{300}-\u{36f}'’]/.matchingSemantics(.unicodeScalar), with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Whether a text has every word, in any order. `ac30` is also in `AC-30`.
    static func has(_ text: String, _ search: String) -> Bool {
        let all = words(text)
        return words(search).allSatisfy { part in
            all.indices.contains { all[$0].contains(part) || all[$0...].joined().hasPrefix(part) }
        }
    }
}

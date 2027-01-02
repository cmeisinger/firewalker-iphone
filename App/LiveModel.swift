import Combine
import SwiftUI

/// Which preset to load, if somebody taps faster than the pedal loads. As in Firewalker's `web/app/choosing.js`.
struct Steps: Equatable {
    /// After this long, a load is not waited for any more.
    static let patience: TimeInterval = 5

    private var from = 0
    private var epoch = 0
    private var asked = 0
    private var since = Date.distantPast
    private(set) var to: Int?

    /// Somebody wants this one. Says whether the pedal has to be told now, or is still at the one before.
    mutating func want(_ slot: Int, now playing: Playing, at time: Date) -> Bool {
        if to != nil, time.timeIntervalSince(since) < Self.patience {
            to = slot
            return false
        }
        (from, epoch, asked, since, to) = (playing.preset, playing.epoch, slot, time, slot)
        return true
    }

    /// The pedal has said something. Gives the one to load next, if taps since then lead further.
    mutating func hear(_ playing: Playing, at time: Date) -> Int? {
        guard let wanted = to else { return nil }
        let isLate = time.timeIntervalSince(since) >= Self.patience
        // A busy pedal says at first that it loads, and only then which one.
        if !isLate, playing.epoch == epoch || playing.preset == from { return nil }
        to = nil
        // If it is another one, somebody else has chosen it.
        return !isLate && playing.preset == asked && wanted != asked ? wanted : nil
    }

    mutating func forget() { to = nil }
}

/// What somebody does on the Live page, and what plays. The Pi checks each command again.
@MainActor
final class LiveModel: ObservableObject {
    struct KnobKey: Hashable {
        var block: Int
        var param: Int
    }

    /// The sheet about changes that are not saved, which is only good for one preset load.
    struct Asked: Equatable, Identifiable {
        enum What: Equatable {
            case save
            case leave(to: Int)
        }

        var what: What
        var epoch: Int
        var id: Int { if case let .leave(to) = what { to } else { -1 } }
    }

    private static let longestLook: Duration = .milliseconds(1500)
    /// How long the pedal is waited for after undo and the like.
    private static let longestStep: Duration = .seconds(5)

    let link: PiLink
    @Published private(set) var now: Playing?
    /// Where somebody has turned knobs to, until the pedal says the same.
    @Published private(set) var turned: [KnobKey: Double] = [:]
    /// The block whose knobs show.
    @Published var open: Int?
    @Published private(set) var asked: Asked?
    @Published private(set) var saved: SavedVersion?
    @Published private(set) var isSaving = false
    /// Undo and the like need a moment, and once is enough.
    @Published private(set) var isStepping = false
    @Published private(set) var steps = Steps()
    /// What went well, for a few seconds.
    @Published private(set) var news = ""
    var asLine6 = false

    private var pace = KnobPace()
    private var pacing: Task<Void, Never>?
    private var settling: [KnobKey: Task<Void, Never>] = [:]
    private var held: Set<KnobKey> = []
    private var loadsAfterSaving: (to: Int, epoch: Int)?
    private var taps: [Date] = []
    private var hush: Task<Void, Never>?
    private var following: [AnyCancellable] = []

    init(link: PiLink) {
        self.link = link
        // It tells before it changes, and what shows also depends on the connection.
        following = [
            link.playing.sink { [weak self] now in MainActor.assumeIsolated { self?.take(now) } },
            link.objectWillChange.sink { [weak self] in MainActor.assumeIsolated { self?.objectWillChange.send() } },
        ]
    }

    /// Whether what is tapped can reach the pedal.
    var isThere: Bool { link.isPedalThere && !link.isLate }
    var isReadOnly: Bool { link.state?.readOnly == true }
    var canEdit: Bool { isThere && !isReadOnly && now?.comparing == false }

    var preset: PresetEntry? { now.flatMap { now in link.presets.first { $0.index == now.preset } } }
    func label(_ preset: PresetEntry?) -> String {
        guard let preset else { return "" }
        return link.state?.isNumbered == true ? PresetBook.numbered(preset.label) : preset.label
    }

    /// The presets beside the one that plays, or beside where the last taps lead.
    func neighbor(_ by: Int) -> PresetEntry? {
        guard let now, !link.presets.isEmpty else { return nil }
        let count = link.presets.count
        return link.presets[((steps.to ?? now.preset) + by + count) % count]
    }

    // MARK: News

    private func take(_ playing: Playing?) {
        let before = now
        now = playing
        guard let playing else { return }
        if let before, before.epoch != playing.epoch {
            pace.forget()
            (turned, held) = ([:], [])
            isStepping = false
            follow(before, playing)
        }
        if let asked, asked.epoch != playing.epoch || !playing.edited { self.asked = nil }
        if let next = steps.hear(playing, at: .now) { load(next) }
        if let next = loadsAfterSaving, !playing.edited || next.epoch != playing.epoch {
            loadsAfterSaving = nil
            if !playing.edited, next.epoch == playing.epoch { load(next.to) }
        }
    }

    /// The pedal may number the blocks anew. The same knobs stay open if the block is still there.
    private func follow(_ before: Playing, _ now: Playing) {
        guard let id = open, let block = before.blocks.first(where: { $0.id == id }), before.preset == now.preset
        else { return open = nil }
        open = (now.blocks.first { $0.id == id && $0.name == block.name } ?? now.blocks.first { $0.name == block.name })?.id
    }

    func say(_ words: String) {
        news = words
        hush?.cancel()
        hush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.news = "" }
        }
    }

    /// Send a command about what plays. Says whether it was accepted. What the Pi refuses shows in its own words.
    @discardableResult
    private func run(_ type: String, _ values: [String: Any] = [:]) async -> Bool {
        guard let now else { return false }
        switch await link.run(type, values.merging(["epoch": now.epoch]) { $1 }) {
        case .accepted: return true
        case let .refused(words): link.say(words)
        case .unknown: break // the page shows that the connection is gone
        }
        return false
    }

    private func edit(_ type: String, _ values: [String: Any] = [:]) { if canEdit { Task { await run(type, values) } } }

    // MARK: Playing

    func step(_ by: Int) { if let to = neighbor(by) { choose(to.index) } }

    /// Load a preset, after the question about what is not saved.
    func choose(_ slot: Int) {
        guard let now, isThere, !isReadOnly else { return }
        if slot == now.preset, steps.to == nil { return }
        if now.edited { ask(.leave(to: slot)) } else { load(slot) }
    }

    private func load(_ slot: Int, discard: Bool = false) {
        guard let now, steps.want(slot, now: now, at: .now) else { return }
        Task {
            switch await link.run("select_preset", ["index": slot, "discard": discard]) {
            case .accepted: break
            case let .refused(words):
                steps.forget()
                link.say(words)
            case .unknown: steps.forget()
            }
        }
    }

    func play(snapshot: Int) { edit("select_snapshot", ["index": snapshot]) }
    func rename(snapshot: Int, _ name: String) { edit("rename_snapshot", ["index": snapshot, "name": name]) }
    func copy(snapshot: Int, to: Int) { edit("copy_snapshot", ["from": snapshot, "to": to]) }

    /// The tempo is the average of the last few taps. A single one changes nothing.
    func tapTempo(at time: Date = .now) {
        guard canEdit else { return }
        taps = Self.taps(taps, and: time)
        if let bpm = Self.tempo(of: taps) { edit("set_tempo", ["bpm": bpm]) }
    }

    func set(tempo: Double) { edit("set_tempo", ["bpm": min(max(tempo.rounded(), 40), 240)]) }

    nonisolated static func taps(_ taps: [Date], and time: Date) -> [Date] {
        let isNew = taps.last.map { time.timeIntervalSince($0) > 2.5 } ?? true
        return Array(((isNew ? [] : taps) + [time]).suffix(5))
    }

    nonisolated static func tempo(of taps: [Date]) -> Double? {
        guard let (first, last) = taps.first.flatMap({ first in taps.last.map { (first, $0) } }), last > first else { return nil }
        return min(max((60 * Double(taps.count - 1) / last.timeIntervalSince(first)).rounded(), 40), 240)
    }

    // MARK: Blocks and knobs

    func turn(on isOn: Bool, _ block: Playing.Block) { edit("set_enabled", ["block": block.id, "enabled": isOn]) }

    func value(_ block: Int, _ knob: Knob) -> Double { turned[.init(block: block, param: knob.id)] ?? knob.value }

    /// Somebody has a finger on the knob, or lets go of it.
    func hold(_ block: Int, _ knob: Int, _ isHeld: Bool) {
        let key = KnobKey(block: block, param: knob)
        if isHeld { held.insert(key) } else {
            held.remove(key)
            settle(key)
        }
    }

    func turn(_ block: Int, _ knob: Knob, to value: Double) {
        guard let now, canEdit, value != self.value(block, knob) else { return }
        let key = KnobKey(block: block, param: knob.id)
        turned[key] = value
        pace.add(.init(epoch: now.epoch, block: block, param: knob.id, value: value))
        settle(key)
        sendTurns()
    }

    /// Leave news alone for a moment, as it may be from before. Then show what the pedal has.
    private func settle(_ key: KnobKey) {
        settling[key]?.cancel()
        settling[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(KnobPace.settle))
            guard !Task.isCancelled, let self, !self.held.contains(key) else { return }
            self.turned[key] = nil
            self.settling[key] = nil
        }
    }

    private func sendTurns() {
        guard pacing == nil else { return }
        pacing = Task { [weak self] in
            while let self, !self.pace.isEmpty, let epoch = self.now?.epoch {
                if let turn = self.pace.next(at: .now, epoch: epoch) {
                    // It is not waited for. The next state says where the knob is.
                    Task { await self.run("set_param", ["block": turn.block, "param": turn.param, "value": turn.value]) }
                }
                if !self.isThere { self.pace.forget() }
                try? await Task.sleep(for: .milliseconds(10))
            }
            self?.pacing = nil
        }
    }

    // MARK: Going back, and saving

    private func step(_ type: String, _ values: [String: Any] = [:]) {
        guard isThere, !isReadOnly, !isStepping else { return }
        isStepping = true
        Task {
            if await !run(type, values) { isStepping = false }
            try? await Task.sleep(for: Self.longestStep)
            isStepping = false
        }
    }

    func undo() { step("undo") }
    func redo() { step("redo") }
    func compare(_ isSaved: Bool) { step("compare", ["saved": isSaved]) }
    func bringBack(_ isWanted: Bool) { Task { await link.run("bring_back", ["wanted": isWanted]) } }

    /// The sheet comes with its list. If that came later, the buttons would move from under a finger.
    func ask(_ what: Asked.What) {
        guard let epoch = now?.epoch else { return }
        Task {
            let saved = await lookAtSaved()
            guard let now, now.epoch == epoch, now.edited else { return }
            (self.saved, asked) = (saved, Asked(what: what, epoch: epoch))
        }
    }

    private func lookAtSaved() async -> SavedVersion? {
        let link = link
        return await withTaskGroup(of: SavedVersion?.self) { both in
            both.addTask {
                guard let (data, response) = await link.ask("/saved"), response.statusCode == 200 else { return nil }
                return SavedVersion.read(data)
            }
            both.addTask {
                try? await Task.sleep(for: Self.longestLook)
                return nil
            }
            let first = await both.next() ?? nil
            both.cancelAll()
            return first
        }
    }

    func stay() { asked = nil }

    /// Save over the slot, and then go on to another preset if that was the question.
    func save() {
        guard let asked, asked.epoch == now?.epoch, canEdit, !isSaving else { return }
        let label = label(preset)
        self.asked = nil
        isSaving = true
        if case let .leave(to) = asked.what { loadsAfterSaving = (to, asked.epoch) }
        Task {
            if await run("save") { say("Saved in \(label)") } else { loadsAfterSaving = nil }
            isSaving = false
        }
    }

    func saveAs(_ name: String, in slot: PresetEntry) {
        guard let asked, asked.epoch == now?.epoch, canEdit, !isSaving else { return }
        self.asked = nil
        isSaving = true
        Task {
            if await run("save_as", ["to": slot.index, "name": name]) { say("\(name) is in \(label(slot)) now, and playing.") }
            isSaving = false
        }
    }

    func leaveUnsaved() {
        guard let asked, case let .leave(to) = asked.what, asked.epoch == now?.epoch, isThere else { return }
        self.asked = nil
        load(to, discard: true)
    }

    func rename(_ name: String) { edit("rename", ["name": name]) }

    // MARK: Recording

    func record() {
        guard let now, let preset, isThere else { return }
        Task {
            if link.recorder?.isOn == true { return _ = await link.run("stop_recording") }
            // With changes that are not saved, the preset alone would not sound like this later.
            let words = "\(preset.label) \(preset.name)\(now.edited ? ", edited" : "")"
            if case let .refused(why) = await link.run("record_idea", ["preset": words]) { link.say(why) }
        }
    }
}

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

    /// Tells when a knob is somewhere else.
    final class Knobs: ObservableObject {}

    private static let longestLook: Duration = .milliseconds(1500)
    /// How long the pedal is waited for after undo and the like.
    private static let longestStep: Duration = .seconds(5)

    let link: PiLink
    /// It tells of everything but where the knobs are, as that is new with each step of one. Who shows that follows `knobs`.
    private(set) var now: Playing?
    let knobs = Knobs()
    /// Where somebody has turned knobs to, until the pedal says the same.
    private(set) var turned: [KnobKey: Double] = [:] { didSet { knobs.objectWillChange.send() } }
    /// The block whose knobs show.
    @Published var open: Int?
    /// The one that was open before the saved version played.
    private var compared: Playing.Block?
    @Published private(set) var asked: Asked?
    @Published private(set) var saved: SavedVersion?
    @Published private(set) var isLooking = false
    @Published private(set) var isSaving = false
    /// Undo and the like need a moment, and once is enough.
    @Published private(set) var isStepping = false
    @Published private(set) var steps = Steps()
    /// What went well, for a few seconds.
    @Published private(set) var news = ""
    var asLine6 = false
    /// Everything that the pedal can have in a block. Empty until the Pi has said it.
    @Published private(set) var gear: [Gear] = []
    /// The block that somebody wants somewhere else.
    @Published var moving: Int?
    /// What was removed, for a few seconds, as that is undone easily.
    @Published private(set) var removed = ""
    private var removing: Task<Void, Never>?
    /// The earlier version that somebody wanted to hear, which shows as long as it plays.
    @Published private(set) var heard: EarlierVersion?
    private var surprise: (epoch: Int, chosen: [Gear])?
    /// A block is on its way, so nothing else can be.
    @Published private(set) var isBuilding = false
    /// The block that somebody just put in, once the pedal has it.
    private var awaited: ((Playing) -> Int?)?
    /// The amp that the pedal had no room for, so that the next tap goes past it.
    private var passed: (block: Int, name: String)?

    private var pace = KnobPace()
    private var pacing: Task<Void, Never>?
    private var settling: [KnobKey: Task<Void, Never>] = [:]
    private var held: Set<KnobKey> = []
    private var loadsAfterSaving: (to: Int, epoch: Int)?
    /// What somebody wants once another preset plays.
    private var afterLoading: (slot: Int, work: () -> Void)?
    private var taps: [Date] = []
    private var hush: Task<Void, Never>?
    private var following: [AnyCancellable] = []

    init(link: PiLink) {
        self.link = link
        link.onNews = { [weak self] in self?.say($0) }
        // It tells before it changes, and what shows also depends on the connection.
        following = [
            link.playing.sink { [weak self] now in MainActor.assumeIsolated { self?.take(now) } },
            link.objectWillChange.sink { [weak self] in MainActor.assumeIsolated { self?.objectWillChange.send() } },
        ]
    }

    /// Whether what is tapped can reach the pedal.
    var isThere: Bool { link.isPedalThere && !link.isLate }
    var isReadOnly: Bool { link.state?.readOnly == true }
    var canEdit: Bool { isThere && !isReadOnly && now?.comparing == false && !link.isDamaged }
    var isOffline: Bool { link.isOffline }
    /// What plays has changes that are only on this phone.
    var isChangedHere: Bool { now.map { now in (link as? OfflineLink)?.pedal.changed.contains(now.preset) == true } == true }

    /// The phone's copy has only one value for a knob that snapshots change.
    func isLocked(_ block: Int, _ param: Int) -> Bool {
        isOffline && now?.movers(of: block, param).contains { $0.kind == "snapshots" } == true
    }

    /// The question before what plays is as in the backup again.
    var aboutPuttingBack: Question? { now.flatMap { now in (link as? OfflineLink)?.pedal.question(puttingBack: now.preset, label(preset)) } }
    func putBack() {
        guard let preset else { return }
        Task {
            if case let .refused(words) = await link.run("put_back", ["index": preset.index]) { link.say(words) } else { say("\(label(preset)) is as it was.") }
        }
    }

    var preset: PresetEntry? { now.flatMap { now in link.presets.first { $0.index == now.preset } } }
    func label(_ preset: PresetEntry?) -> String {
        guard let preset else { return "" }
        return link.state?.isNumbered == true ? PresetBook.numbered(preset.label) : preset.label
    }

    /// The presets beside the one that plays, or beside where the last taps lead.
    func neighbor(_ by: Int) -> PresetEntry? {
        guard let now, !link.presets.isEmpty else { return nil }
        let count = link.presets.count
        return link.presets[(((steps.to ?? now.preset) % count + by) % count + count) % count]
    }

    // MARK: News

    private func take(_ playing: Playing?) {
        let before = now
        if playing?.isSame(butForKnobs: before) != true { objectWillChange.send() }
        knobs.objectWillChange.send()
        now = playing
        guard let playing else { return }
        if let before, before.epoch != playing.epoch {
            pace.forget()
            (turned, held) = ([:], [])
            isStepping = false
            moving = nil
            if before.preset != playing.preset { forgetRemoved() }
            follow(before, playing)
            tellSurprise(playing)
        }
        if let id = awaited?(playing) { (open, awaited) = (id, nil) }
        if let after = afterLoading, after.slot == playing.preset {
            afterLoading = nil
            after.work()
        }
        if let asked, asked.epoch != playing.epoch || !playing.edited { self.asked = nil }
        // Asking it counts as a change of it, and would draw the page anew with each step of a knob.
        if steps.to != nil, let next = steps.hear(playing, at: .now) { load(next) }
        if let next = loadsAfterSaving, !playing.edited || next.epoch != playing.epoch {
            loadsAfterSaving = nil
            if !playing.edited, next.epoch == playing.epoch { load(next.to) }
        }
    }

    /// The pedal may number the blocks anew. The same knobs stay open if the block is still there.
    private func follow(_ before: Playing, _ now: Playing) {
        guard before.preset == now.preset else { return (open, compared) = (nil, nil) }
        let block = before.blocks.first { $0.id == open }
        if now.comparing, !before.comparing { compared = block }
        // What somebody opened meanwhile goes first.
        let wanted = block ?? (before.comparing && !now.comparing ? compared : nil)
        if !now.comparing { compared = nil }
        open = wanted.flatMap { Self.find($0, of: before.blocks.count, in: now.blocks) }
    }

    /// The same one, or what is in its place now, such as the amp from before. With more or fewer blocks than the `count`
    /// from before, one was added or removed, and another one there is only its neighbor.
    nonisolated static func find(_ block: Playing.Block, of count: Int, in blocks: [Playing.Block]) -> Int? {
        (blocks.first { $0.id == block.id && $0.name == block.name } ?? blocks.first { $0.name == block.name }
            ?? (blocks.count == count ? blocks.first { $0.lane == block.lane && $0.position == block.position && $0.category == block.category } : nil))?.id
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

    private func edit(_ type: String, _ values: [String: Any] = [:]) {
        guard canEdit else { return }
        forgetRemoved()
        Task { await run(type, values) }
    }

    /// The button beside it is the usual undo, so it is only right until something else changes.
    private func forgetRemoved() {
        removing?.cancel()
        if !removed.isEmpty { removed = "" }
    }

    // MARK: Playing

    func step(_ by: Int) { if let to = neighbor(by) { choose(to.index) } }

    /// Load a preset, after the question about what is not saved.
    func choose(_ slot: Int) {
        guard let now, isThere, !isReadOnly else { return }
        if slot == now.preset, steps.to == nil { return }
        if now.edited { ask(.leave(to: slot)) } else { load(slot) }
    }

    /// The same, with something to do once it plays. If somebody stays where they are, it is not done.
    func choose(_ slot: Int, then work: @escaping () -> Void) {
        guard now?.preset != slot, isThere, !isReadOnly else { return }
        afterLoading = (slot, work)
        choose(slot)
    }

    private func load(_ slot: Int, discard: Bool = false) {
        if afterLoading?.slot != slot { afterLoading = nil }
        guard let now, steps.want(slot, now: now, at: .now) else { return }
        forgetRemoved()
        Task {
            switch await link.run("select_preset", ["index": slot, "discard": discard]) {
            case .accepted: break
            case let .refused(words):
                steps.forget()
                afterLoading = nil
                link.say(words)
            case .unknown:
                steps.forget()
                afterLoading = nil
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
        forgetRemoved()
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

    // MARK: Other blocks

    /// Ask for the list until the Pi has it.
    func loadGear() async {
        while gear.isEmpty, link.isOnline, !Task.isCancelled {
            if let (data, response) = await link.ask("/models"), response.statusCode == 200, let all = Gear.read(data) { gear = all }
            if gear.isEmpty { try? await Task.sleep(for: Self.longestStep) }
        }
    }

    func gear(of block: Playing.Block) -> Gear? { gear.first { $0.name == block.name && $0.kind == block.category } }

    /// What a block can be changed to: everything of its kind.
    func others(like block: Playing.Block) -> [Gear] { gear.filter { $0.kind == block.category && !$0.choices.isEmpty } }

    /// Send a change of the blocks, and wait for it. What the Pi refuses comes back in its own words.
    private func build(_ type: String, _ values: [String: Any], _ find: @escaping (Playing) -> Int?) async -> String? {
        guard let now, canEdit, !isBuilding else { return "That did not work right now. Try again." }
        forgetRemoved()
        isBuilding = true
        defer { isBuilding = false }
        awaited = find
        switch await link.run(type, values.merging(["epoch": now.epoch]) { $1 }) {
        case .accepted:
            Task {
                try? await Task.sleep(for: Self.longestStep)
                awaited = nil
            }
            return nil
        case let .refused(words):
            awaited = nil
            return words
        case .unknown:
            awaited = nil
            return "The connection was lost. Look whether it is there."
        }
    }

    private func values(_ choice: Gear.Choice, _ kept: KeptBlock?) -> [String: Any] {
        ["model": choice.model, "cab": choice.cab as Any? ?? NSNull(), "knobs": kept?.knobs.map(\.json) ?? [],
         "paired": kept?.cab as Any? ?? NSNull()]
    }

    /// Put one in a free place. Says what went wrong.
    func add(_ choice: Gear.Choice, at place: Playing.Place, kept: KeptBlock? = nil) async -> String? {
        let before = now?.wholeBlocks ?? []
        let values = values(choice, kept).merging(["spot": place.spot, "before": place.before as Any? ?? NSNull()]) { $1 }
        return await build("add_block", values) { [weak self] now in
            let (id, isThere) = Self.added(at: place, to: before, in: now)
            if id != nil, !isThere { self?.link.say("It could only be added at the end. Use Move to try again.") }
            return id
        }
    }

    /// The new block, and whether it is where it was wanted. The pedal numbers blocks by their place.
    nonisolated static func added(at place: Playing.Place, to before: [Playing.Block], in now: Playing) -> (id: Int?, isThere: Bool) {
        let all = now.wholeBlocks
        guard all.count > before.count else { return (nil, false) }
        guard let next = place.before else { return (all.first { $0.id == place.spot }?.id, true) }
        if let at = before.firstIndex(where: { $0.id == next }), all.indices.contains(at),
           (all[..<at] + all[(at + 1)...]).map(\.name) == before.map(\.name) { return (all[at].id, true) }
        return (all.last?.id, false)
    }

    /// Put another one in the place of a block. With `isStep`, one undo takes back all that were tried in a row.
    func change(_ block: Playing.Block, to gear: Gear, _ choice: Gear.Choice, keep: Bool, isStep: Bool = false,
                kept: KeptBlock? = nil) async -> String? {
        let values = values(choice, kept).merging(["block": block.id, "keep": keep && kept == nil, "step": isStep]) { $1 }
        return await build("change_block", values) { now in now.blocks.first { $0.id == block.id && $0.name == gear.name }?.id }
    }

    /// The amps to hear one after another: those for the same instrument, in the order of the list.
    func amps(like block: Playing.Block) -> [Gear] {
        guard block.isAmp, let kind = gear(of: block)?.subtypes.first else { return [] }
        return GearBook.groups(others(like: block).filter { $0.subtypes.contains(kind) }, asLine6: asLine6).flatMap(\.gear)
    }

    /// The amp that many steps on. One that the pedal had no room for is passed over.
    func amp(after block: Playing.Block, _ by: Int) -> Gear? {
        let all = amps(like: block)
        let from = passed?.block == block.id ? passed?.name : block.name
        guard all.count > 1, let at = all.firstIndex(where: { $0.name == from }) else { return nil }
        let next = all[(at + by + all.count) % all.count]
        return next.name == block.name ? all[(at + 2 * by + 2 * all.count) % all.count] : next
    }

    func stepAmp(_ block: Playing.Block, _ by: Int, keep: Bool) {
        guard !isBuilding, let to = amp(after: block, by) else { return }
        let hasCab = now?.cab(of: block) != nil
        guard let choice = to.choices.first(where: { ($0.cab != nil) == hasCab }) ?? to.choices.first else { return }
        Task {
            let problem = await change(block, to: to, choice, keep: keep, isStep: true)
            passed = problem == nil ? nil : (block.id, to.name)
            if let problem { link.say("\(to.title(asLine6: asLine6)) was not put in. \(problem)") }
        }
    }

    func move(to target: Playing.Target) {
        guard let moving else { return }
        self.moving = nil
        edit("move_block", ["block": moving, "to": target.to])
    }

    /// Without a question, as undo brings all of it back.
    func remove(_ block: Playing.Block) {
        guard canEdit else { return }
        let name = block.title(asLine6: asLine6)
        open = nil
        forgetRemoved()
        removing = Task {
            guard await run("remove_block", ["block": block.id]), !Task.isCancelled else { return }
            removed = "\(name) removed"
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { removed = "" }
        }
    }

    // MARK: Footswitches and pedals

    // What is `nil` is sent too: that takes it away.
    func assign(_ block: Playing.Block, switch number: Int?) {
        edit("assign_switch", ["block": block.id, "number": number as Any? ?? NSNull()])
    }

    func assign(_ block: Playing.Block, midi number: Int?) {
        edit("assign_midi", ["block": block.id, "cc": number as Any? ?? NSNull()])
    }

    func assign(_ block: Int, _ param: Int, to mover: Playing.Controller?) {
        edit("assign_control", ["block": block, "param": param, "controller": mover?.json as Any? ?? NSNull()])
    }

    func setTravel(_ block: Int, _ param: Int, _ end: String, to value: Double) {
        edit("set_travel", ["block": block, "param": param, "end": end, "value": value])
    }

    func set(_ footswitch: Playing.Footswitch) { edit("set_footswitch", ["footswitch": footswitch.json]) }

    // MARK: Paths, and keeping

    func divide(_ paths: Paths) { edit("set_paths", ["paths": paths.json]) }

    func keep(_ block: Playing.Block, as name: String) {
        // As it is now, as somebody may have turned a knob while the question was open.
        guard isThere, let block = now?.blocks.first(where: { $0.id == block.id }) else { return }
        let kept = KeptBlock(name: name, block: block, cab: now?.cab(of: block))
        Task {
            switch await link.run("keep_block", ["block": kept.json]) {
            case .accepted: say("\(name) is kept. You will find it when you add or change a block.")
            case let .refused(words): link.say(words)
            case .unknown: break
            }
        }
    }

    func forget(_ kept: KeptBlock) {
        Task { if case let .refused(words) = await link.run("forget_block", ["name": kept.name]) { link.say(words) } }
    }

    // MARK: Going back, and saving

    private func step(_ type: String, _ values: [String: Any] = [:]) {
        guard isThere, !isReadOnly, !isStepping else { return }
        forgetRemoved()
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

    func bringBack(_ isWanted: Bool) {
        Task {
            switch await link.run("bring_back", ["wanted": isWanted]) {
            case .accepted: say(isWanted ? "Your changes are back. Save to keep them." : "They are kept under Earlier versions of that preset.")
            case let .refused(words): link.say(words)
            case .unknown: break
            }
        }
    }

    /// The sheet comes with its list. If that came later, the buttons would move from under a finger. Before another
    /// preset the list is folded away, so there the question comes at once: the next song does not wait.
    func ask(_ what: Asked.What) {
        guard let epoch = now?.epoch else { return }
        if case .leave = what {
            guard now?.edited == true else { return }
            (saved, isLooking, asked) = (nil, true, Asked(what: what, epoch: epoch))
            Task {
                let saved = await lookAtSaved()
                if asked?.epoch == epoch { self.saved = saved }
                isLooking = false
            }
            return
        }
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

    func stay() { (asked, afterLoading) = (nil, nil) }

    /// Save over the slot, and then go on to another preset if that was the question.
    func save() {
        guard let asked, asked.epoch == now?.epoch, canEdit, !isSaving else { return }
        let label = label(preset)
        self.asked = nil
        isSaving = true
        if case let .leave(to) = asked.what { loadsAfterSaving = (to, asked.epoch) }
        Task {
            if await run("save") { say(isOffline ? "Saved on this \(Look.device)" : "Saved in \(label)") } else { (loadsAfterSaving, afterLoading) = (nil, nil) }
            isSaving = false
        }
    }

    func saveAs(_ name: String, in slot: PresetEntry) {
        guard let asked, asked.epoch == now?.epoch, canEdit, !isSaving else { return }
        self.asked = nil
        isSaving = true
        Task {
            if await run("save_as", ["to": slot.index, "name": name]) { say(isOffline ? "\(name) is saved in \(label(slot)), on this \(Look.device)." : "\(name) is in \(label(slot)) now, and playing.") }
            isSaving = false
        }
    }

    func leaveUnsaved() {
        guard let asked, case let .leave(to) = asked.what, asked.epoch == now?.epoch, isThere else { return }
        self.asked = nil
        load(to, discard: true)
    }

    func rename(_ name: String) { edit("rename", ["name": name]) }

    // MARK: The whole preset

    /// Slots that nobody uses, as nothing is ever replaced. The next one after this is the easiest to find with a foot.
    var blank: [PresetEntry] {
        let at = now?.preset ?? 0
        let all = link.presets.filter { $0.unused && $0.index != at }
        return all.filter { $0.index > at } + all.filter { $0.index < at }
    }

    /// The Pi only knows the slot. So nothing is sent if there is another preset in it by now, or another note.
    func note(_ words: String, about preset: PresetEntry, insteadOf before: String) async -> Bool {
        guard link.presets.first(where: { $0.index == preset.index })?.name == preset.name, link.notes[preset.index] ?? "" == before else {
            link.say("Something has changed in this slot in the meantime, so the note was not kept. Copy it, and open the note again.")
            return false
        }
        switch await link.run("set_note", ["index": preset.index, "note": words]) {
        case .accepted: return true
        case let .refused(why): link.say(why)
        case .unknown: link.say("The connection was lost. Try again.")
        }
        return false
    }

    /// As many as the Pi keeps.
    static let mostTries = 6
    var canKeepTry: Bool { canEdit && now.map { $0.trying == nil && $0.tries.count < Self.mostTries } == true }
    func keepTry() { edit("keep_try") }
    func hear(try number: Int) { if canEdit { step("hear_try", ["number": number]) } }
    func drop(try number: Int) { edit("drop_try", ["number": number]) }

    func hear(_ version: EarlierVersion) -> Bool {
        guard canEdit, !isStepping else { return false }
        heard = version
        step("hear_version", ["backup": version.id])
        return true
    }

    /// The pedal is written to, over what the slot has. `discard` is what somebody was told about their changes.
    func putBack(_ version: EarlierVersion, in preset: PresetEntry, discard: Bool) -> Bool {
        guard canEdit, now?.preset == preset.index, self.preset == preset, now?.edited == discard else {
            link.say("It was changed meanwhile, so nothing was put back.")
            return false
        }
        write("restore", ["backup": version.id, "parts": ["presets"], "index": preset.index, "discard": discard],
              done: "\(label(preset)) is as it was on \(version.when).")
        return true
    }

    func copy(_ preset: PresetEntry, to slot: PresetEntry) {
        write("copy_preset", ["from": preset.index, "to": slot.index, "name": preset.name], done: "\(preset.name) is in \(label(slot)) now too.")
    }

    func delete(_ preset: PresetEntry, discard: Bool) {
        guard isThere, now?.preset == preset.index, self.preset == preset, now?.edited == discard else {
            return link.say("It was changed meanwhile, so nothing was deleted.")
        }
        Task {
            if case let .refused(words) = await link.run("delete_preset", ["index": preset.index, "name": preset.name, "discard": discard]) {
                link.say(words)
            }
        }
    }

    /// These go on after they were accepted. The Pi then counts on, and says how it went.
    private func write(_ type: String, _ values: [String: Any], done: String) {
        let before = link.state?.backups?.version
        Task {
            switch await link.run(type, values) {
            case .accepted: break
            case let .refused(words): return link.say(words)
            case .unknown: return link.say("The connection was lost. Look whether it was done.")
            }
            // The pretend pedal keeps no backups, and is done at once.
            guard let before else { return say(done) }
            while !Task.isCancelled {
                if let now = link.state?.backups, link.isOnline {
                    if now.version < before { return link.say("Your Pi started again. Look whether it was done.") }
                    if now.version > before, now.restoring == nil, now.running == nil, now.problem != nil || now.restored != nil {
                        if let problem = now.problem { link.say(problem) } else { say(done) }
                        return
                    }
                    say("Writing to the pedal… Leave it alone until this is done.")
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func surpriseMe() {
        guard let now, canEdit, !isStepping else { return }
        let new = Surprise(now, gear)
        guard !new.parts.isEmpty else { return }
        surprise = (now.epoch, new.chosen)
        step("put_in", ["parts": new.parts.map(\.json)])
    }

    /// Say what there is now. The pedal may have refused one, if it has no power left for it.
    private func tellSurprise(_ now: Playing) {
        guard let surprise, surprise.epoch != now.epoch else { return }
        self.surprise = nil
        let there = surprise.chosen.filter { gear in now.blocks.contains { $0.name == gear.name } }.map { $0.title(asLine6: asLine6) }
        if !there.isEmpty { say("Surprise: \(there.joined(separator: ", ")). Undo brings your sound back.") }
    }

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

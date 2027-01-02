import Foundation

/// A pretend pedal with a copy of the presets, for when the real one is not there. It takes the same commands as the Pi, and
/// keeps what is changed as edits, in the form of Firewalker's `docs/developing.md`. Nothing here reaches a pedal.
struct OfflinePedal {
    typealias Object = [String: Any]

    private static let format = 1
    /// What sends many values for one change, and for how long it is still the same one.
    private static let turned = ["set_param", "set_travel", "set_tempo"]
    private static let sameChange: TimeInterval = 1
    /// What does not change the sound that plays, so it is not undone.
    private static let noChange = ["rename", "delete_preset", "copy_preset", "put_back", "select_preset", "select_snapshot", "compare", "undo", "redo",
                                   "save", "save_as"]
    /// What needs the version with the changes to be the one that plays.
    private static let forEdited = ["undo", "redo", "save", "save_as"]
    static let power = "Your pedal may not have enough processing power for all blocks in this preset. This phone cannot tell."
    private static let needsPedal = "That needs the pedal."

    private struct Step {
        var playing: OfflinePreset
        var snapshot: Int
    }

    private let new: NewBlocks?
    /// The presets are somebody's own. Examples are nobody's, so their changes do not stay.
    let isOwn: Bool
    /// When the copy was made, in seconds.
    let taken: Int?
    private(set) var presets: [PresetEntry]
    private var stored: [OfflinePreset]
    /// What each edit began from, or would begin from: `taken`, `fingerprint`, `base` and `copied_from`.
    private var bases: [Object]
    /// All edits, as they are kept.
    private(set) var edits: Object
    /// The edits are from a newer version of the app, which this one must leave alone.
    let isKeptByNewer: Bool

    private(set) var slot = 0
    private var playing: OfflinePreset
    private var snapshot = 0
    private var epoch = 0
    private var isEdited = false
    private var (before, after): ([Step], [Step]) = ([], [])
    /// The version with the changes, while the saved one plays.
    private var aside: OfflinePreset?
    /// What was turned last, and when, as more of the same is one change.
    private var last: (what: String?, at: Date) = (nil, .distantPast)
    private var isMore = false
    /// Amps that were tried one after another, as they were left.
    private var replaced: [[Object]] = []
    private var isToldOfPower = false
    /// What somebody should know after a command, which is no problem.
    private(set) var news = ""

    /// `own` is from `/own-presets`, and `examples` from `/placeholder`. The edits are what was kept last.
    init?(own: Data?, examples: Data?, new: NewBlocks?, edits kept: String?) {
        func read(_ data: Data?) -> Object? { data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? Object } }
        let mine = read(own)
        guard let all = mine ?? read(examples), let stored = all["stored"] as? [Object], !stored.isEmpty,
              let list = all["presets"], let data = try? JSONSerialization.data(withJSONObject: list),
              let presets = try? JSONDecoder().decode([PresetEntry].self, from: data), presets.count == stored.count
        else { return nil }
        (isOwn, self.new, self.presets) = (mine != nil, new, presets)
        taken = all["taken"] as? Int
        let edits = kept.flatMap { read(Data($0.utf8)) } ?? ["format": Self.format, "slots": Object()]
        isKeptByNewer = edits["format"] as? Int != Self.format
        self.edits = edits
        self.stored = stored.map { OfflinePreset(all: $0, apart: mine == nil ? 1 : 2) }
        let fingerprints = all["fingerprints"] as? [Any]
        bases = stored.indices.map { at in
            var base: Object = ["taken": all["taken"] ?? NSNull(), "base": stored[at], "copied_from": NSNull()]
            if let fingerprints, fingerprints.indices.contains(at) { base["fingerprint"] = fingerprints[at] }
            return base
        }
        playing = self.stored[0]
        if keeps { bringEdits(fingerprints) } else { play(0) }
    }

    /// Whether what is changed here stays.
    var keeps: Bool { isOwn && !isKeptByNewer }
    private var slots: Object { get { edits["slots"] as? Object ?? [:] } set { edits["slots"] = newValue } }

    /// Put the edits over the copy, and play the preset that was being changed.
    private mutating func bringEdits(_ fingerprints: [Any]?) {
        for (index, edit) in slots {
            guard let at = Int(index), stored.indices.contains(at), var edit = edit as? Object, let own = edit["stored"] as? Object else { continue }
            // From before there were fingerprints. The one of the copy is right while that still has what the edit began from.
            if edit["fingerprint"] == nil, let fingerprint = bases[at]["fingerprint"], edit["taken"] as? Int == taken,
               StoredPreset.isSame(edit["base"], stored[at].all) {
                edit["fingerprint"] = fingerprint
                slots[index] = edit
            }
            bases[at] = edit.filter { !["stored", "playing", "snapshot", "id"].contains($0.key) }
            stored[at].all = own
            if let new { stored[at].write(new) }
            list(at)
        }
        let last = slots.first { ($0.value as? Object)?["playing"] != nil }
        guard let last, let at = Int(last.key), stored.indices.contains(at), let edit = last.value as? Object, let all = edit["playing"] as? Object
        else { return play(0) }
        play(at)
        playing.all = all
        if let new { playing.write(new) }
        (snapshot, isEdited) = (edit["snapshot"] as? Int ?? 0, true)
    }

    // MARK: What there is

    private static func isPending(_ edit: Any?) -> Bool {
        guard let edit = edit as? Object else { return false }
        return edit["sent"] == nil || edit["playing"] != nil
    }

    /// The slots with changes that are only on this phone.
    var changed: Set<Int> { keeps ? Set(slots.filter { Self.isPending($0.value) }.keys.compactMap(Int.init)) : [] }
    /// Those that were emptied here.
    var deleted: [Int: String] {
        Dictionary(uniqueKeysWithValues: changed.compactMap { at in
            guard presets.indices.contains(at), presets[at].unused, let base = bases[at]["base"] as? Object else { return nil }
            let old = OfflinePreset(all: base)
            return old.blocks.isEmpty ? nil : (at, old.name)
        })
    }

    /// What is in the slot as it was copied, and when that was.
    func base(of slot: Int) -> (name: String, taken: Date?, isEmpty: Bool)? {
        guard bases.indices.contains(slot), let base = bases[slot]["base"] as? Object else { return nil }
        let preset = OfflinePreset(all: base)
        return (preset.name, (bases[slot]["taken"] as? Double).map(Date.init(timeIntervalSince1970:)), preset.blocks.isEmpty && !preset.isDamaged)
    }

    /// What somebody has to know before a slot is as in the backup again.
    @MainActor
    func question(puttingBack slot: Int, _ label: String) -> Question? {
        guard changed.contains(slot), let base = base(of: slot) else { return nil }
        let day = base.taken?.formatted(date: .abbreviated, time: .omitted) ?? "that day"
        let text = base.isEmpty
            ? "The slot was empty on \(day). “\(presets[slot].name)” is only on this \(Look.device), and will be lost."
            : "This brings back “\(base.name)”, as it was backed up on \(day). Everything you changed in this slot will be lost, also what you saved."
        return Question(title: "Put \(label) back as it was?", text: text, answers: [
            .init(words: "Keep changes", isDangerous: false), .init(words: "Put back", isDangerous: true),
        ])
    }

    /// Whether the preset that plays could not be read from the backup.
    var isDamaged: Bool { playing.isDamaged }
    var canBuild: Bool { new != nil && keeps && !playing.isDamaged }

    /// What plays, as the Pi would say it.
    var state: Playing? {
        let about: Object = [
            "epoch": epoch, "preset": slot, "edited": isEdited, "comparing": aside != nil, "can_undo": !before.isEmpty, "can_redo": !after.isEmpty,
            "tries": [Int](), "spots": [Object](),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: playing.described(in: snapshot).merging(about) { $1 }),
              var now = Playing.read(data)
        else { return nil }
        now.spots = canBuild ? playing.spots : []
        return now
    }

    /// The saved version, with what is different in the snapshots that do not play now. As `/saved` of the Pi.
    var saved: Data? {
        let old = stored[slot]
        let ids = { (preset: OfflinePreset) in preset.blocks.map { "\($0["id"] ?? "") \($0["name"] ?? "")" } }
        let isAlike = ids(old) == ids(playing)
        let elsewhere = playing.snapshots.indices.filter { $0 != snapshot && isAlike }.compactMap { at -> Object? in
            let (now, was) = (playing.enabled(at), old.enabled(at))
            let switched = playing.blocks.enumerated().filter { place, block in
                block["part_of"] as? Int == nil && now.indices.contains(place) && was.indices.contains(place) && now[place] != was[place]
            }.map { place, block in [block["id"] ?? 0, now[place]] }
            return switched.isEmpty ? nil : ["snapshot": at, "switched": switched, "has_more": false]
        }
        let all = old.described(in: snapshot).merging(["elsewhere": elsewhere]) { $1 }
        return try? JSONSerialization.data(withJSONObject: all)
    }

    /// What to say before saving, if the preset has a block that it did not have before.
    var powerInWords: String {
        var old = stored[slot].blocks.compactMap { $0["name"] as? String }
        let hasMore = playing.blocks.compactMap { $0["name"] as? String }.contains { name in
            guard let at = old.firstIndex(of: name) else { return true }
            old.remove(at: at)
            return false
        }
        return hasMore && !playing.isOneBlock ? Self.power : ""
    }

    // MARK: Commands

    /// Do what the pedal would, to the copy. Says why not, if it cannot be done.
    mutating func run(_ type: String, _ values: Object, at time: Date = .now) -> String? {
        news = ""
        if let problem = whyNot(type, values) { return problem }
        if aside != nil, Self.forEdited.contains(type) || !Self.noChange.contains(type) {
            return "This is the saved version. Go back to your changes first."
        }
        if let asked = values["epoch"] as? Int, asked != epoch { return "The preset changed meanwhile. Try again." }
        let (old, playedBefore) = (self, slot)
        remember(type, values, at: time)
        if let problem = carryOut(type, values) {
            self = old
            return problem
        }
        // What was changed back is no change.
        if !Self.noChange.contains(type) { isEdited = !playing.isSame(as: stored[slot]) }
        if keeps {
            var places: Set = [playedBefore, slot]
            if let other = (type == "delete_preset" || type == "put_back" ? values["index"] : values["to"]) as? Int,
               ["delete_preset", "put_back", "copy_preset", "save_as"].contains(type) { places.insert(other) }
            for place in places { slots["\(place)"] = edit(of: place) }
        }
        return nil
    }

    private func whyNot(_ type: String, _ values: Object) -> String? {
        guard keeps else { return nil }
        if let name = values["name"] as? String, !["delete_preset", "copy_preset"].contains(type), let problem = PedalName.problem(name, longest: .max) {
            return problem
        }
        for number in [values["model"], values["cab"]].compactMap({ $0 as? Int }) where new?.blocks[number] == nil {
            return "This phone does not know that block yet. Close the app, and open it again while your Pi is on."
        }
        let isOfPlaying = !Self.noChange.contains(type) || type == "rename" || type == "save_as"
        if isOfPlaying && playing.isDamaged
            || type == "copy_preset" && (values["from"] as? Int).map({ stored.indices.contains($0) && stored[$0].isDamaged }) == true {
            return "The copy of this preset in the backup cannot be read, so it cannot be changed or copied here."
        }
        let isSnapshots = { (one: Object) in (one["controller"] as? Object)?["kind"] as? String == "snapshots" }
        if type == "copy_snapshot", playing.assignments.contains(where: isSnapshots) {
            return "Snapshots change knobs in this preset, and the copy on this phone does not have all of their values. "
                + "Copy the snapshot with the pedal connected."
        }
        guard let block = values["block"] as? Int, let param = values["param"] as? Int else { return nil }
        let isTheirs = playing.assignments.contains {
            isSnapshots($0) && $0["block"] as? Int == block && $0["param"] as? Int == param
        }
        return isTheirs || isSnapshots(values) ? "Knobs that snapshots change need the pedal." : nil
    }

    /// Keep what plays as it is before a change, unless this is more of the last one.
    private mutating func remember(_ type: String, _ values: Object, at time: Date) {
        if Self.noChange.contains(type) {
            if type == "save" { last.what = nil }
            return
        }
        let isStep = values["step"] as? Bool == true
        let what = isStep || Self.turned.contains(type)
            ? [type] + ["block", "param", "end"].map { values[$0].map { "\($0)" } ?? "" } : nil
        let words = what?.joined(separator: ",")
        // One amp after another, to hear which is best, may take a while.
        isMore = words != nil && words == last.what && (isStep || time.timeIntervalSince(last.at) < Self.sameChange)
        last = (words, time)
        if isMore { return }
        before.append(Step(playing: playing, snapshot: snapshot))
        after = []
    }

    private mutating func carryOut(_ type: String, _ values: Object) -> String? {
        let number = { (key: String) in values[key] as? Int }
        let name = values["name"] as? String ?? ""
        let value = (values["value"] as? NSNumber)?.doubleValue
        let (block, param) = (number("block") ?? -1, number("param"))
        switch type {
        case "rename":
            (stored[slot].name, playing.name) = (name, name)
            aside?.name = name
            list(slot)
        case "rename_snapshot", "copy_snapshot":
            let (from, to) = (number("from"), number("index") ?? number("to") ?? -1)
            guard playing.snapshots.indices.contains(to) else { return Self.needsPedal }
            if let from { playing.snapshots[to]["enabled"] = playing.enabled(from) } else { playing.snapshots[to]["name"] = name }
        case "delete_preset":
            guard let at = number("index"), stored.indices.contains(at) else { return Self.needsPedal }
            // What an empty slot has is only known from another one.
            guard let blank = presets.first(where: { $0.unused && $0.index != at }) else {
                return "Nothing was deleted. Offline, this needs another slot that is empty."
            }
            stored[at] = stored[blank.index]
            noteOrigin(at)
            list(at)
            if at == slot { play(at) }
        case "copy_preset":
            guard let from = number("from"), let to = number("to"), stored.indices.contains(from), stored.indices.contains(to), presets[to].unused
            else { return "That slot is in use." }
            stored[to] = stored[from]
            noteOrigin(to, from)
            list(to)
        case "put_back":
            guard let at = number("index"), stored.indices.contains(at), let base = bases[at]["base"] as? Object else { return Self.needsPedal }
            stored[at].all = base
            noteOrigin(at)
            list(at)
            if at == slot { play(at) }
        case "compare":
            let name = playing.name
            if values["saved"] as? Bool == true {
                guard aside == nil else { return nil }
                (aside, playing) = (playing, stored[slot])
            } else if let edited = aside { (playing, aside) = (edited, nil) }
            playing.name = name
            epoch -= 1
        case "undo", "redo":
            guard type == "undo" ? !before.isEmpty : !after.isEmpty else { return nil }
            step(isBack: type == "undo")
        case "select_preset":
            guard let at = number("index"), stored.indices.contains(at) else { return Self.needsPedal }
            play(at)
            if playing.isDamaged { news = "This preset looks empty here, as its copy in the backup cannot be read." }
        case "select_snapshot": snapshot = min(max(number("index") ?? 0, 0), max(playing.snapshots.count - 1, 0))
        case "save_as":
            guard let to = number("to"), stored.indices.contains(to), presets[to].unused else { return "That slot is in use." }
            let snapshot = snapshot
            stored[to] = playing
            stored[to].name = name
            noteOrigin(to, slot)
            list(to)
            play(to)
            self.snapshot = snapshot
        case "save":
            stored[slot] = playing
            isEdited = false
            list(slot)
        case "set_tempo": playing.tempo = (values["bpm"] as? NSNumber)?.doubleValue ?? playing.tempo
        case "set_enabled": playing.turn(on: values["enabled"] as? Bool ?? true, block, in: snapshot)
        case "set_param": if let param, let value { playing.turn(block, param, to: value, new) }
        case "assign_switch", "assign_midi":
            let kind = type == "assign_midi" ? "midi" : "footswitch"
            let to = number(type == "assign_midi" ? "cc" : "number")
            playing.assign(block, nil, to.map { ["kind": kind, "number": $0] }, travel: nil, kind: kind)
        case "assign_control":
            guard let param, let knob = playing.param(block, param)?.param else { return Self.needsPedal }
            let controller = values["controller"] as? Object
            let all: Object = ["min": knob["min"] ?? 0, "max": knob["max"] ?? 1]
            playing.assign(block, param, controller, travel: playing.written(playing.travel(block, param) ?? all, block, param, new))
        case "set_travel":
            guard let param, let value, let end = values["end"] as? String, ["min", "max"].contains(end), var travel = playing.travel(block, param),
                  let at = playing.assignments.firstIndex(where: { $0["block"] as? Int == block && $0["param"] as? Int == param })
            else { return Self.needsPedal }
            (travel[end], travel["\(end)_text"]) = (value, NSNull())
            playing.assignments[at]["travel"] = playing.written(travel, block, param, new)
        case "set_footswitch":
            guard let footswitch = values["footswitch"] as? Object,
                  let at = playing.footswitches.firstIndex(where: { $0["number"] as? Int == footswitch["number"] as? Int })
            else { return Self.needsPedal }
            playing.footswitches[at].merge(footswitch) { $1 }
        case "move_block":
            playing.move(block, to: number("to") ?? -1)
            replaced = []
            epoch -= 1
        case "remove_block":
            playing.remove(block)
            replaced = []
        case "add_block":
            guard let new, let model = number("model"), let spot = number("spot"),
                  playing.add(model, cab: number("cab"), spot: spot, before: number("before"), new)
            else { return Self.needsPedal }
            if let knobs = values["knobs"] as? [Object], !knobs.isEmpty { turn(spot, knobs) }
            if values["before"] as? Int != nil { replaced = [] } // as with any move
            epoch -= 1
            tellOfPower()
        case "change_block": return change(block, number("model") ?? -1, values)
        default: return Self.needsPedal
        }
        return nil
    }

    /// The knobs of a block that somebody kept.
    private mutating func turn(_ block: Int, _ knobs: [Object]) {
        let cab = playing.blocks.first { $0["part_of"] as? Int == block }?["id"] as? Int
        for knob in knobs {
            guard let id = knob["id"] as? Int, let value = (knob["value"] as? NSNumber)?.doubleValue,
                  let to = knob["on_cab"] as? Bool == true ? cab : block, let now = playing.param(to, id)?.param,
                  now["name"] as? String == knob["name"] as? String, let min = now["min"] as? Double, let max = now["max"] as? Double,
                  (min...Swift.max(min, max)).contains(value)
            else { continue }
            playing.turn(to, id, to: value, new)
        }
    }

    private mutating func change(_ block: Int, _ model: Int, _ values: Object) -> String? {
        guard let new, let at = playing.place(of: block) else { return Self.needsPedal }
        let (isStep, keep) = (values["step"] as? Bool == true, values["keep"] as? Bool == true)
        let began = before.last.flatMap { step in step.playing.blocks.first { $0["id"] as? Int == block } }
        // The arrows are back at the amp they began with, so all is as it was before them. Nobody asked for another snapshot.
        if isStep, let began, began["name"] as? String == new.blocks[model]?.block["name"] as? String {
            let snapshot = snapshot
            step(isBack: true)
            self.snapshot = snapshot
            return nil
        }
        let was = playing.parts(of: block)
        let left = isStep ? replaced : []
        // While one is tried after another, only the one that somebody began with.
        if !isMore { replaced = replaced.filter { !OfflinePreset.isSameGear($0, was) } + [was] }
        // With the arrows from where somebody began, as not every amp on the way has all of the knobs.
        let old = keep ? isStep ? began : playing.blocks[at] : nil
        guard playing.change(block, to: model, cab: values["cab"] as? Int, new, left: left, old: old, isStep: isStep, in: snapshot)
        else { return Self.needsPedal }
        if let knobs = values["knobs"] as? [Object], !knobs.isEmpty { turn(block, knobs) }
        epoch -= 1
        tellOfPower()
        return nil
    }

    private mutating func tellOfPower() {
        if isToldOfPower || playing.isOneBlock { return }
        (isToldOfPower, news) = (true, Self.power)
    }

    /// One change back or forth. A new name is stored at once, and is no part of this.
    private mutating func step(isBack: Bool) {
        guard let to = isBack ? before.popLast() : after.popLast() else { return }
        let now = Step(playing: playing, snapshot: snapshot)
        if isBack { after.append(now) } else { before.append(now) }
        let name = playing.name
        (playing, snapshot, last.what) = (to.playing, to.snapshot, nil)
        playing.name = name
        epoch -= 1
        isEdited = !playing.isSame(as: stored[slot])
    }

    private mutating func play(_ at: Int) {
        (slot, playing, aside, isEdited, last.what) = (at, stored[at], nil, false, nil)
        playing.reserved = known(at)
        (before, after, replaced) = ([], [], [])
        snapshot = min(max(playing.snapshot, 0), max(playing.snapshots.count - 1, 0))
        // Counts down, so that it is never mistaken for one that the Pi counted.
        epoch -= 1
    }

    /// The ids of all blocks that the preset in this slot began with, also if they are gone by now.
    private func known(_ at: Int) -> Set<Int> {
        let from = bases[at]["copied_from"] as? String
        // A copy began with those of its original.
        let original = from.flatMap { from in bases.first { $0["fingerprint"] as? String == from } }
        return [bases[at], original].compactMap { $0?["base"] as? Object }.reduce(into: stored[at].ids) { $0.formUnion(OfflinePreset(all: $1).ids) }
    }

    /// What the list says of a slot, with what it holds now.
    private mutating func list(_ at: Int) {
        guard presets.indices.contains(at) else { return }
        let now = stored[at]
        presets[at].name = now.name
        presets[at].unused = now.name.trimmingCharacters(in: .whitespaces) == "New Preset" && now.blocks.isEmpty && !now.isDamaged
    }

    // MARK: Edits

    /// Note which preset a slot has a copy of from now on, or that it has none.
    private mutating func noteOrigin(_ to: Int, _ from: Int? = nil) {
        guard let from else { return bases[to]["copied_from"] = NSNull() }
        // It is missing with edits from before this was noted. Nobody knows what a copy of those is made from either.
        let origin = bases[from]["copied_from"]
        let fingerprint = bases[from]["fingerprint"]
        bases[to]["copied_from"] = origin is NSNull ? fingerprint is NSNull ? nil : fingerprint : origin
    }

    /// What there is to keep of a slot. Nothing if it is as it was in the backup.
    private func edit(of at: Int) -> Object? {
        var edit = bases[at]
        edit["stored"] = stored[at].all
        var isPlaying = false
        if at == slot, let now = aside ?? playing as OfflinePreset?, !now.isSame(as: stored[at]) {
            (edit["playing"], edit["snapshot"], isPlaying) = (now.all, snapshot, true)
        }
        let isOther = !StoredPreset.isSame(stored[at].all, edit["base"])
        if isOther { edit["sent"] = nil }
        // The same version keeps the name that it was sent by.
        if let old = slots["\(at)"] as? Object, let id = old["id"], StoredPreset.isSame(old["stored"], stored[at].all) { edit["id"] = id }
        return isPlaying || isOther || edit["sent"] != nil ? edit : nil
    }
}

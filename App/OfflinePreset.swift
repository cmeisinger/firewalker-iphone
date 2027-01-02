import Foundation

/// A preset that is changed without the pedal, the way the pedal does it. It keeps everything in it as it came, also what the
/// app does not know. The rules are those of Firewalker's `web/app/offline.js` and `building.js`.
struct OfflinePreset {
    typealias Object = [String: Any]

    /// How many places a path has, and how many blocks a preset, with an amp and its cab as one.
    private static let (columns, mostBlocks) = (8, 8)
    /// What the id of a cab is more than that of its amp.
    private static let itsCab = 1000

    var all: Object
    /// What the positions of two places differ by: 2 in a backup, 1 in the examples.
    var apart = 2
    /// What a new block can get. Those of the pedal are lower, and those of cabs begin at 256, so nobody takes it for an old one.
    /// A preset has far fewer blocks than these.
    private static let newIds = 100...255
    /// Ids that a new block must not get. The Pi would take it for the block that had it before, and was only moved.
    var reserved: Set<Int> = []

    var name: String { get { all["name"] as? String ?? "" } set { all["name"] = newValue } }
    var tempo: Double { get { all["tempo"] as? Double ?? 120 } set { all["tempo"] = newValue } }
    var blocks: [Object] { get { all["blocks"] as? [Object] ?? [] } set { all["blocks"] = newValue } }
    var snapshots: [Object] { get { all["snapshots"] as? [Object] ?? [] } set { all["snapshots"] = newValue } }
    var assignments: [Object] { get { all["assignments"] as? [Object] ?? [] } set { all["assignments"] = newValue } }
    var footswitches: [Object] { get { all["footswitches"] as? [Object] ?? [] } set { all["footswitches"] = newValue } }
    /// The snapshot that it is saved with.
    var snapshot: Int { all["snapshot"] as? Int ?? 0 }
    var isDamaged: Bool { all["is_damaged"] as? Bool == true }

    func isSame(as other: OfflinePreset) -> Bool { StoredPreset.isSame(all, other.all) }

    // MARK: Blocks

    private static func id(_ block: Object) -> Int { block["id"] as? Int ?? -1 }
    private static func owner(_ block: Object) -> Int? { block["part_of"] as? Int }
    private static func lane(_ block: Object) -> Int { place(block["lane"]) }
    private static func position(_ block: Object) -> Int { place(block["position"]) }
    /// A path has a few places. With a number far beyond them, moving a block would take forever, or end the app.
    private static func place(_ number: Any?) -> Int { (number as? Int).flatMap { (-1000...1000).contains($0) ? $0 : nil } ?? 0 }
    private static func isPart(_ block: Object, of id: Int) -> Bool { Self.id(block) == id || owner(block) == id }

    var ids: Set<Int> { Set(blocks.map(Self.id)) }
    private var whole: [Object] { blocks.filter { Self.owner($0) == nil } }
    func place(of id: Int) -> Int? { blocks.firstIndex { Self.id($0) == id } }
    /// Whether every pedal has the power for it.
    var isOneBlock: Bool { whole.count < 2 }

    func param(_ block: Int, _ param: Int) -> (block: Object, param: Object)? {
        guard let block = blocks.first(where: { Self.id($0) == block }),
              let found = (block["params"] as? [Object])?.first(where: { $0["id"] as? Int == param })
        else { return nil }
        return (block, found)
    }

    mutating func turn(_ block: Int, _ param: Int, to value: Double, _ new: NewBlocks?) {
        guard let at = place(of: block), var params = blocks[at]["params"] as? [Object],
              let knob = params.firstIndex(where: { $0["id"] as? Int == param })
        else { return }
        params[knob]["value"] = value
        params[knob]["text"] = new?.text(value, of: params[knob], in: blocks[at]) ?? NSNull()
        blocks[at]["params"] = params
    }

    mutating func turn(on isOn: Bool, _ block: Int, in snapshot: Int) {
        let all = blocks
        change(snapshot) { enabled in
            for at in all.indices where Self.isPart(all[at], of: block) && enabled.indices.contains(at) { enabled[at] = isOn }
        }
    }

    private mutating func change(_ snapshot: Int, _ how: (inout [Bool]) -> Void) {
        guard snapshots.indices.contains(snapshot) else { return }
        var enabled = enabled(snapshot)
        how(&enabled)
        snapshots[snapshot]["enabled"] = enabled
    }

    func enabled(_ snapshot: Int) -> [Bool] {
        snapshots.indices.contains(snapshot) ? snapshots[snapshot]["enabled"] as? [Bool] ?? [] : []
    }

    // MARK: Places

    /// Where the two paths part and meet again, if there is anything on the second.
    var fork: (split: Int, join: Int)? {
        guard blocks.contains(where: { Self.lane($0) > 0 }), let fork = all["fork"] as? Object,
              let split = fork["split"] as? Int, let join = fork["join"] as? Int, 0 <= split, split <= join, join <= Self.columns * apart
        else { return nil }
        return (split, join)
    }

    /// Runs of places with no path parting or joining in between.
    private var stretches: [(lane: Int, from: Int, to: Int)] {
        let end = Self.columns * apart
        guard let fork else { return [(0, 0, end)] }
        return [(0, 0, fork.split), (0, fork.split, fork.join), (1, fork.split, fork.join), (0, fork.join, end)]
    }

    /// The middle of each run of free places, which leaves room for more on both sides.
    private static func middles(_ places: [Int], _ isFree: (Int) -> Bool) -> [Int] {
        var runs: [[Int]] = [[]]
        for place in places { if isFree(place) { runs[runs.count - 1].append(place) } else { runs.append([]) } }
        return runs.filter { !$0.isEmpty }.map { $0[($0.count - 1) / 2] }
    }

    /// Where a block can be added. Where a second path begins or ends, a gap is two, as its sides sound different.
    var spots: [Playing.Spot] {
        let whole = whole
        guard !isDamaged, whole.count < Self.mostBlocks else { return [] }
        var ids = reserved.union(ids)
        return stretches.flatMap { lane, from, to in
            let places = stride(from: from, to: to, by: apart).filter { at in
                // A column has room for one block, on either path.
                !whole.contains { Self.position($0) == at && Self.lane($0) != lane }
            }
            return Self.middles(places) { at in !whole.contains { Self.position($0) == at && Self.lane($0) == lane } }.compactMap { position -> Playing.Spot? in
                guard let id = Self.newIds.first(where: { !ids.contains($0) && !ids.contains($0 + Self.itsCab) }) else { return nil }
                ids.insert(id)
                return Playing.Spot(id: id, lane: lane, position: position)
            }
        }
    }

    /// The blocks between move up by one place, past those where the other path has a block. Where a path parts or joins on the
    /// way, they would get in or out of it, so then the two change places. A cab goes along with its amp.
    mutating func move(_ id: Int, to target: Int) {
        let whole = whole
        guard let moving = whole.first(where: { Self.id($0) == id }) else { return }
        let from = (lane: Self.lane(moving), position: Self.position(moving))
        let place = whole.first { Self.id($0) == target }.map { (lane: Self.lane($0), position: Self.position($0)) }
            ?? spots.first { $0.id == target }.map { (lane: $0.lane, position: $0.position) }
        guard let place, place != from else { return }
        let step = place.position < from.position ? -apart : apart
        var steps: [Int] = []
        for at in stride(from: from.position, to: place.position, by: step)
            where !whole.contains(where: { Self.lane($0) != from.lane && Self.position($0) == at }) { steps.append(at) }
        steps.append(place.position)
        let isOneStretch = stretches.contains { lane, start, end in
            [from, place].allSatisfy { $0.lane == lane && $0.position >= start && $0.position < end }
        }
        var going: [Int: (lane: Int, position: Int)] = [:]
        for block in whole {
            let own = (lane: Self.lane(block), position: Self.position(block))
            if Self.id(block) == id { going[id] = place } else if !isOneStretch {
                going[Self.id(block)] = Self.id(block) == target ? from : own
            } else if own.lane == place.lane, let at = steps.firstIndex(of: own.position), at > 0 {
                going[Self.id(block)] = (place.lane, steps[at - 1])
            }
        }
        let before = Dictionary(whole.map { (Self.id($0), Self.position($0)) }) { first, _ in first }
        blocks = blocks.map { block in
            let owner = Self.owner(block) ?? Self.id(block)
            guard let to = going[owner], let was = before[owner] else { return block }
            return block.merging(["lane": to.lane, "position": to.position + Self.position(block) - was]) { $1 }
        }
    }

    // MARK: Other blocks

    /// A new block of this number.
    private static func made(_ number: Int, _ new: NewBlocks, id: Int, owner: Int? = nil, lane: Int, position: Int) -> Object? {
        guard let found = new.blocks[number] else { return nil }
        return found.block.merging([
            "id": id, "number": number, "part_of": owner as Any? ?? NSNull(), "lane": lane, "position": position, "enabled": found.isOn,
        ]) { $1 }
    }

    private static func parts(_ model: Int, _ cab: Int?, _ new: NewBlocks, id: Int, lane: Int, position: Int) -> [Object]? {
        guard let block = made(model, new, id: id, lane: lane, position: position) else { return nil }
        guard let cab else { return [block] }
        return made(cab, new, id: id + itsCab, owner: id, lane: lane, position: position + 1).map { [block, $0] }
    }

    /// Put blocks in there, each on or off as `isOn` says for a snapshot.
    private mutating func put(_ added: [Object], at: Int, _ isOn: ([Bool]) -> Bool) {
        blocks.insert(contentsOf: added, at: at)
        for snapshot in snapshots.indices {
            change(snapshot) { $0.insert(contentsOf: Array(repeating: isOn($0), count: added.count), at: min(at, $0.count)) }
        }
    }

    /// Take out the blocks that go, and what was assigned to them.
    private mutating func takeOut(_ goes: (Object) -> Bool) {
        let stays = blocks.map { !goes($0) }
        for snapshot in snapshots.indices {
            change(snapshot) { $0 = $0.enumerated().filter { !stays.indices.contains($0.offset) || stays[$0.offset] }.map(\.element) }
        }
        blocks = zip(blocks, stays).filter(\.1).map(\.0)
        let ids = ids
        assignments = assignments.filter { ids.contains($0["block"] as? Int ?? -1) }
    }

    mutating func remove(_ id: Int) { takeOut { Self.isPart($0, of: id) } }

    /// In a free place, and then before a block, if that is wanted.
    mutating func add(_ model: Int, cab: Int?, spot: Int, before first: Int?, _ new: NewBlocks) -> Bool {
        guard let place = spots.first(where: { $0.id == spot }), let found = new.blocks[model],
              let parts = Self.parts(model, cab, new, id: spot, lane: place.lane, position: place.position)
        else { return false }
        put(parts, at: blocks.count) { _ in found.isOn }
        assignments += found.assignments.map { $0.merging(["block": spot]) { $1 } }
        if let first { move(spot, to: first) }
        return true
    }

    /// The block and its cab, as they are now.
    func parts(of id: Int) -> [Object] { blocks.filter { Self.isPart($0, of: id) } }

    static func isSameGear(_ one: [Object], _ other: [Object]) -> Bool {
        one.count == other.count && one.first.map(id) == other.first.map(id) && one.first?["name"] as? String == other.first?["name"] as? String
    }

    /// Turn knobs to where those of the same name were. Only where they go from and to the same values.
    private static func turn(_ block: Object, like before: Object?, _ new: NewBlocks, except: String? = nil) -> Object {
        guard let old = before?["params"] as? [Object], let params = block["params"] as? [Object] else { return block }
        let range = { (param: Object) in ["name", "min", "max", "options"].map { param[$0] as? NSObject } }
        var block = block
        block["params"] = params.map { param -> Object in
            guard param["name"] as? String != except, let was = old.first(where: { range($0) == range(param) }),
                  let value = was["value"] as? Double, value != param["value"] as? Double
            else { return param }
            return param.merging(["value": was["value"] ?? value, "text": new.text(value, of: param, in: block) ?? NSNull()]) { $1 }
        }
        return block
    }

    /// Put another one in the place of a block. What switches it stays. Its knobs go to where those of `left` were, or of `old`.
    /// Gives the parts that are there now. With `isStep`, one that is off stays off.
    mutating func change(_ id: Int, to model: Int, cab: Int?, _ new: NewBlocks, left: [[Object]], old: Object?, isStep: Bool, in snapshot: Int) -> Bool {
        guard let at = place(of: id),
              var parts = Self.parts(model, cab, new, id: id, lane: Self.lane(blocks[at]), position: Self.position(blocks[at]))
        else { return false }
        if let left = left.first(where: { Self.isSameGear($0, parts) }) {
            parts = parts.map { part in Self.turn(part, like: left.first { $0["name"] as? String == part["name"] as? String }, new) }
        } else if let old { parts[0] = Self.turn(parts[0], like: old, new, except: "Master") } // that can get loud
        takeOut { Self.owner($0) == id }
        guard let at = place(of: id) else { return false }
        blocks[at] = parts[0]
        if !isStep { change(snapshot) { if $0.indices.contains(at) { $0[at] = true } } }
        assignments = assignments.filter { $0["block"] as? Int != id || $0["param"] as? Int == nil }
        put(Array(parts.dropFirst()), at: at + 1) { $0.indices.contains(at) && $0[at] }
        return true
    }

    // MARK: What moves it

    /// In place of what was, or of what was of the same kind. Without a controller it goes away.
    mutating func assign(_ block: Int, _ param: Int?, _ controller: Object?, travel: Object?, kind: String? = nil) {
        assignments = assignments.filter { old in
            old["block"] as? Int != block || old["param"] as? Int != param
                || kind != nil && (old["controller"] as? Object)?["kind"] as? String != kind
        }
        guard let controller else { return }
        assignments.append(["block": block, "param": param as Any? ?? NSNull(), "controller": controller, "travel": travel as Any? ?? NSNull()])
    }

    func travel(_ block: Int, _ param: Int) -> Object? {
        assignments.first { $0["block"] as? Int == block && $0["param"] as? Int == param }?["travel"] as? Object
    }

    /// Write its ends, as far as they are not written yet.
    func written(_ travel: Object, _ block: Int, _ param: Int, _ new: NewBlocks?) -> Object {
        guard let (block, knob) = self.param(block, param) else { return travel }
        var travel = travel
        for end in ["min", "max"] where travel["\(end)_text"] as? String == nil {
            travel["\(end)_text"] = (travel[end] as? Double).flatMap { new?.text($0, of: knob, in: block) } ?? NSNull()
        }
        return travel
    }

    /// Write all values that were kept when nobody here knew how.
    mutating func write(_ new: NewBlocks) {
        blocks = blocks.map { block in
            guard let params = block["params"] as? [Object], params.contains(where: { $0["text"] as? String == nil }) else { return block }
            return block.merging(["params": params.map { param -> Object in
                guard param["text"] as? String == nil, let value = param["value"] as? Double else { return param }
                return param.merging(["text": new.text(value, of: param, in: block) ?? NSNull()]) { $1 }
            }]) { $1 }
        }
        assignments = assignments.map { one in
            guard let travel = one["travel"] as? Object, let block = one["block"] as? Int, let param = one["param"] as? Int else { return one }
            return one.merging(["travel": written(travel, block, param, new)]) { $1 }
        }
    }

    // MARK: As the Pi would describe it

    func described(in snapshot: Int) -> Object {
        let enabled = enabled(snapshot)
        let used = Set(assignments.compactMap { one -> Int? in
            let controller = one["controller"] as? Object
            return controller?["kind"] as? String == "footswitch" ? controller?["number"] as? Int : nil
        })
        return [
            "tempo": tempo, "snapshot": snapshot, "assignments": assignments, "snapshots": snapshots.map { $0["name"] as? String ?? "" },
            "fork": fork.map { ["split": $0.split, "join": $0.join] } as Any? ?? NSNull(),
            "footswitches": footswitches.filter { used.contains($0["number"] as? Int ?? 0) },
            "blocks": blocks.enumerated().map { at, block in block.merging(["enabled": enabled.indices.contains(at) ? enabled[at] : true]) { $1 } },
        ]
    }
}

import Foundation

/// What the slot that plays has saved, from `/saved`. What is different is found as in Firewalker's `web/app/saving.js`.
struct SavedVersion: Decodable {
    /// A snapshot that is not as it is saved, and does not play now.
    struct Elsewhere: Decodable {
        struct Switched: Decodable {
            var block: Int
            var isOn: Bool

            init(from decoder: Decoder) throws {
                var both = try decoder.unkeyedContainer()
                block = try both.decode(Int.self)
                isOn = try both.decode(Bool.self)
            }
        }

        var snapshot: Int
        var switched: [Switched]
        var hasMore: Bool
    }

    var tempo: Double
    var snapshot: Int
    var snapshots: [String]
    var blocks: [Playing.Block]
    var fork: Playing.Fork?
    var assignments: [Playing.Assignment]
    var footswitches: [Playing.Footswitch]
    var elsewhere: [Elsewhere]

    static func read(_ data: Data) -> SavedVersion? {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try? reader.decode(SavedVersion.self, from: data)
    }

    /// As if it was playing, to compare it with another one.
    var playing: Playing {
        Playing(epoch: 0, preset: 0, edited: false, comparing: false, canUndo: false, canRedo: false, tries: [], tempo: tempo,
                snapshot: snapshot, snapshots: snapshots, blocks: blocks, spots: [], fork: fork, assignments: assignments,
                footswitches: footswitches)
    }

    private typealias Pair = (old: Playing.Block?, new: Playing.Block?)

    /// The saved blocks with what they are now. One of both is missing if it was added or removed.
    private func pairs(_ now: Playing) -> [Pair] {
        var left = blocks
        func take(_ isIt: (Playing.Block) -> Bool) -> Playing.Block? { left.firstIndex(where: isIt).map { left.remove(at: $0) } }
        let isSame = { (one: Playing.Block, other: Playing.Block) in one.name == other.name && one.category == other.category }
        // The pedal numbers blocks by their place, so one that was moved has another number.
        let inPlace = now.blocks.map { block in take { $0.id == block.id && isSame($0, block) } }
        var pairs: [Pair] = []
        for (block, old) in zip(now.blocks, inPlace) { pairs.append((old ?? take { isSame($0, block) }, block)) }
        return pairs + left.map { ($0, nil) }
    }

    /// What is different in what plays.
    func changes(to now: Playing, asLine6: Bool) -> [SendingState.Change] {
        let pairs = pairs(now)
        let staying = pairs.compactMap { pair in pair.old.flatMap { old in pair.new.map { (old: old, new: $0) } } }
        var changes: [SendingState.Change] = []
        if tempo != now.tempo { changes.append(.init(what: "Tempo", how: [.init(old: Self.short(tempo), new: Self.short(now.tempo))])) }
        for pair in pairs {
            let how = Self.how(pair) { knob in
                // Which snapshot plays says nothing about what was changed.
                snapshot != now.snapshot && now.assignments.contains {
                    $0.block == pair.new?.id && $0.param == knob && $0.controller.kind == "snapshots"
                }
            }
            if let block = pair.new ?? pair.old, !how.isEmpty { changes.append(.init(what: block.title(asLine6: asLine6), how: how)) }
        }
        if let places = places(staying, now) { changes.append(.init(what: "Blocks", how: [.init(new: places)])) }
        let isAssignedAnew = Self.assigned(assignments, staying.map(\.old.id)) != Self.assigned(now.assignments, staying.map(\.new.id))
        if isAssignedAnew || footswitches != now.footswitches {
            changes.append(.init(what: "Footswitches and pedals", how: [.init(new: "do something else")]))
        }
        for (at, name) in now.snapshots.enumerated() where at < snapshots.count && snapshots[at] != name {
            changes.append(.init(what: "Snapshot \(at + 1)", how: [.init(old: snapshots[at], new: name)]))
        }
        for other in elsewhere where other.snapshot != now.snapshot {
            var how = other.switched.compactMap { one in
                now.blocks.first { $0.id == one.block }
                    .map { SendingState.How(name: $0.title(asLine6: asLine6), new: one.isOn ? "on" : "off") }
            }
            if other.hasMore || how.isEmpty { how.append(.init(new: "some settings changed")) }
            changes.append(.init(what: "In snapshot \(other.snapshot + 1)", how: how))
        }
        return changes
    }

    /// What the list leaves out, as somebody could take it for all there is.
    func note(for now: Playing, isEmpty: Bool) -> String {
        if snapshot != now.snapshot, now.assignments.contains(where: { $0.controller.kind == "snapshots" }) {
            return "Knobs that snapshots change are not compared here, but they are saved too."
        }
        return isEmpty ? "No difference was found that can be shown here. There may still be one, such as in another snapshot." : ""
    }

    private static func short(_ tempo: Double) -> String { String(format: tempo == tempo.rounded() ? "%.0f" : "%.1f", tempo) }

    private static func how(_ pair: Pair, _ isMovedBySnapshot: (Int) -> Bool) -> [SendingState.How] {
        guard let old = pair.old else { return [.init(new: "added")] }
        guard let new = pair.new else { return [.init(new: "removed")] }
        let words = { (isOn: Bool) in isOn ? "on" : "off" }
        var how = old.enabled == new.enabled ? [] : [SendingState.How(name: "Switch", old: words(old.enabled), new: words(new.enabled))]
        for knob in new.params {
            guard let before = old.params.first(where: { $0.id == knob.id }), before.value != knob.value, !isMovedBySnapshot(knob.id)
            else { continue }
            // The words of one and the mere number of the other do not fit together: 3.5 and 0.8 can mean 3.5 and 8.0.
            if knob.options.isEmpty, (before.text == nil) != (knob.text == nil) {
                how.append(.init(name: knob.name, new: knob.value > before.value ? "turned up" : "turned down"))
                continue
            }
            let (from, to) = (before.inWords(before.value), knob.inWords(knob.value))
            how.append(from == to ? .init(name: knob.name, new: "slightly different") : .init(name: knob.name, old: from, new: to))
        }
        return how
    }

    private func places(_ staying: [(old: Playing.Block, new: Playing.Block)], _ now: Playing) -> String? {
        let (wasSplit, isSplit) = (blocks.contains { $0.lane > 0 }, now.blocks.contains { $0.lane > 0 })
        if wasSplit != isSplit { return isSplit ? "now on two paths" : "now on one path" }
        // Moving one makes others make room, so only their order counts.
        func order(_ side: (Int) -> Playing.Block) -> [Int] {
            staying.indices.sorted { (side($0).lane, side($0).position, $0) < (side($1).lane, side($1).position, $1) }
        }
        func divided(_ fork: Playing.Fork?, _ side: (Int) -> Playing.Block) -> [Int] {
            guard let fork else { return [] }
            return [fork.split, fork.join].map { end in staying.indices.filter { side($0).lane == 0 && side($0).position < end }.count }
        }
        let isMoved = order { staying[$0].old } != order { staying[$0].new }
            || staying.contains { $0.old.lane != $0.new.lane }
            || (fork != nil && now.fork != nil && divided(fork) { staying[$0].old } != divided(now.fork) { staying[$0].new })
        return isMoved ? "in other places" : nil
    }

    /// The assignments of these blocks, by the place of a block here, as its number can change. How a value is written is no
    /// change.
    private static func assigned(_ all: [Playing.Assignment], _ ids: [Int]) -> [String] {
        all.compactMap { one in
            ids.firstIndex(of: one.block).map { at in
                let parts: [Any?] = [at, one.param, one.controller.kind, one.controller.number, one.travel?.min, one.travel?.max]
                return parts.map { $0.map { "\($0)" } ?? "-" }.joined(separator: "|")
            }
        }.sorted()
    }
}

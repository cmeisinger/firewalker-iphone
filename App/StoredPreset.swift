import Foundation

/// A whole preset, as `/own-presets` and the offline edits have it. Firewalker's `docs/api-offline.md` says what is in it.
struct StoredPreset {
    struct Param: Decodable {
        var id: Int
        var name: String
        var value: Double
        var step: Double?
        var unit: String?
        var options: [String]
        /// How the pedal writes the value, if somebody knows.
        var text: String?
    }

    struct Block: Decodable {
        var id: Int
        /// The amp that this cab shares a block with.
        var partOf: Int?
        var lane: Int
        var position: Int
        var name: String
        var basedOn: String?
        var model: String?
        var category: String
        var params: [Param]
    }

    struct Fork: Decodable, Equatable {
        var split: Int
        var join: Int
    }

    struct Snapshot: Decodable {
        var name: String
        /// Whether each block is on, in their order.
        var enabled: [Bool]
    }

    private struct Parts: Decodable {
        var name: String
        var tempo: Double
        var blocks: [Block]
        var fork: Fork?
        var snapshots: [Snapshot]
        var isDamaged: Bool?
    }

    /// As it came, also with what this app does not know.
    private(set) var all: [String: Any]
    private var parts: Parts

    var name: String { parts.name }
    var tempo: Double { parts.tempo }
    var blocks: [Block] { parts.blocks }
    var fork: Fork? { parts.fork }
    var snapshots: [Snapshot] { parts.snapshots }
    var isDamaged: Bool { parts.isDamaged == true }
    /// Nothing is in it, as far as can be told.
    var isEmpty: Bool { blocks.isEmpty && !isDamaged }

    init?(_ json: Any?) {
        guard let all = json as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: all) else { return nil }
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        guard let parts = try? reader.decode(Parts.self, from: data) else { return nil }
        (self.all, self.parts) = (all, parts)
    }

    func renamed(_ name: String) -> StoredPreset {
        var other = self
        other.all["name"] = name
        other.parts.name = name
        return other
    }

    /// Whether both are the same preset. How a value is written does not count, as only the Pi knows that, nor does the order
    /// of the assignments. The snapshots say whether a block is on, so the block itself does not.
    func isSame(as other: StoredPreset) -> Bool { Self.isSame(all, other.all) }

    static func isSame(_ one: Any?, _ other: Any?) -> Bool {
        let both = [one, other].map { plain($0 ?? NSNull()) as? NSObject }
        return both[0] == both[1]
    }

    private static func plain(_ value: Any, _ key: String = "") -> Any? {
        if key.hasSuffix("text") { return nil }
        if let list = value as? [Any] {
            let items = list.map { plain($0) ?? NSNull() }
            return key == "assignments" ? items.sorted { whatItIs($0) < whatItIs($1) } : items
        }
        if key == "enabled" { return nil }
        guard let parts = value as? [String: Any] else { return value }
        return Dictionary(uniqueKeysWithValues: parts.compactMap { key, value in plain(value, key).map { (key, $0) } })
    }

    private static func whatItIs(_ assignment: Any) -> String {
        let parts = assignment as? [String: Any]
        let controller = parts?["controller"] as? [String: Any]
        return [parts?["block"], parts?["param"], controller?["kind"], controller?["number"]]
            .map { $0.map { "\($0)" } ?? "" }.joined(separator: "|")
    }

    /// Whether both have the same blocks in the same places.
    func hasSameBlocks(as other: StoredPreset) -> Bool {
        fork == other.fork && blocks.count == other.blocks.count && zip(blocks, other.blocks).allSatisfy {
            $0.id == $1.id && $0.partOf == $1.partOf && $0.model == $1.model && $0.lane == $1.lane && $0.position == $1.position
        }
    }

    // MARK: What is different

    /// How the pedal writes a value that was turned offline. The Pi knows that.
    struct Turned: Hashable {
        var model: String
        var id: Int
        var value: Double
        var asSent: [Any] { [model, id, value] }
    }

    /// The values that nobody here knows how to write.
    var unwritten: [Turned] {
        blocks.flatMap { block in
            block.params.filter { ($0.text ?? "").isEmpty && $0.options.isEmpty }
                .compactMap { param in block.model.map { Turned(model: $0, id: param.id, value: param.value) } }
        }
    }

    private typealias Pair = (old: Block?, now: Block?)

    /// What is different in `now`, one thing after another, with all of one block together.
    func changes(to now: StoredPreset, asWritten: [Turned: String] = [:], asLine6: Bool = false) -> [SendingState.Change] {
        var changes: [SendingState.Change] = []
        func add(_ what: String, _ how: [SendingState.How]) { if !how.isEmpty { changes.append(.init(what: what, how: how)) } }
        if name != now.name { add("Name", [.init(old: name, new: now.name)]) }
        if tempo != now.tempo {
            let both = [tempo, now.tempo].map { Self.inWords($0) }
            add("Tempo", [both[0] == both[1] ? .init(new: "slightly different") : .init(old: both[0], new: both[1])])
        }
        // The same gear can have another name in another backup.
        let pairs = hasSameBlocks(as: now) ? zip(blocks, now.blocks).map { Pair($0, $1) } : Self.pairUp(blocks, now.blocks)
        for pair in pairs {
            guard let block = pair.now ?? pair.old else { continue }
            add(asLine6 ? block.name : block.basedOn ?? block.name, how(pair, now, asWritten))
        }
        if pairs.allSatisfy({ $0.old != nil && $0.now != nil }), fork != now.fork || pairs.contains(where: {
            $0.old?.lane != $0.now?.lane || $0.old?.position != $0.now?.position
        }) { add("Blocks", [.init(new: "in other places")]) }
        if !Self.isSame(assigned(pairs, \.old), now.assigned(pairs, \.now)) {
            add("Footswitches and pedals", [.init(new: "do something else")])
        }
        for (at, both) in zip(snapshots, now.snapshots).enumerated() where both.0.name != both.1.name {
            add("Snapshot \(at + 1)", [.init(old: both.0.name, new: both.1.name)])
        }
        if changes.isEmpty, !isSame(as: now) { add("Some settings", [.init(new: "changed")]) }
        return changes
    }

    /// What is different in one block.
    private func how(_ pair: Pair, _ now: StoredPreset, _ asWritten: [Turned: String]) -> [SendingState.How] {
        guard let old = pair.old else { return [.init(new: "added")] }
        guard let block = pair.now else { return [.init(new: "removed")] }
        // A cab goes on and off with its amp. Which snapshot is on says nothing about what was switched.
        let switches = block.partOf == nil ? Self.switches(inSnapshots(old), now.inSnapshots(block)) : []
        if old.model != block.model { return switches + [.init(new: "another model with the same name")] }
        return switches + block.params.compactMap { param in
            guard let before = old.params.first(where: { $0.id == param.id }), before.value != param.value else { return nil }
            let texts = [(old, before), (block, param)].map { block, param in
                param.text ?? block.model.flatMap { asWritten[Turned(model: $0, id: param.id, value: param.value)] }
            }
            // The words of one and the mere number of the other do not fit together: 3.5 and 0.8 can mean 3.5 and 8.0.
            if param.options.isEmpty, texts.filter({ $0?.isEmpty == false }).count == 1 {
                return .init(name: param.name, new: "turned \(param.value > before.value ? "up" : "down")")
            }
            let both = zip([before, param], texts).map { param, text in param.option ?? text ?? param.number }
            return both[0] == both[1] ? .init(name: param.name, new: "slightly different")
                : .init(name: param.name, old: both[0], new: both[1])
        }
    }

    private func inSnapshots(_ block: Block) -> [Bool?] {
        let at = blocks.firstIndex { $0.id == block.id } ?? 0
        return snapshots.map { $0.enabled.indices.contains(at) ? $0.enabled[at] : nil }
    }

    /// In which snapshots a block was switched, without them if it was in all.
    private static func switches(_ before: [Bool?], _ now: [Bool?]) -> [SendingState.How] {
        [true, false].compactMap { isOn in
            let places = now.indices.filter { now[$0] == isOn && (before.indices.contains($0) ? before[$0] : nil) != isOn }
                .map { "\($0 + 1)" }
            guard let last = places.last else { return nil }
            let some = places.count > 1 ? "s \(places.dropLast().joined(separator: ", ")) and \(last)" : " \(last)"
            let name = places.count == now.count ? "Switch" : "Switch in snapshot\(some)"
            return .init(name: name, old: isOn ? "off" : "on", new: isOn ? "on" : "off")
        }
    }

    /// Pairs of a block before and the same one now. One of them is missing if it was removed or added.
    private static func pairUp(_ before: [Block], _ now: [Block]) -> [Pair] {
        var left = before
        func take(_ isWanted: (Block) -> Bool) -> Block? { left.firstIndex(where: isWanted).map { left.remove(at: $0) } }
        func isAlike(_ one: Block, _ other: Block) -> Bool { one.name == other.name && one.category == other.category }
        // The pedal numbers blocks by place, so one that was moved has another number.
        let inPlace = now.map { block in take { $0.id == block.id && isAlike($0, block) } }
        let pairs = zip(now, inPlace).map { block, old in Pair(old ?? take { isAlike($0, block) }, block) }
        return pairs + left.map { Pair($0, nil) }
    }

    /// What switches and moves things, by the place of each block among the pairs. What is assigned to a block that was added
    /// or removed comes and goes with it.
    private func assigned(_ pairs: [Pair], _ side: KeyPath<Pair, Block?>) -> [String: Any] {
        let staying = (all["assignments"] as? [[String: Any]] ?? []).compactMap { one -> [String: Any]? in
            let at = pairs.firstIndex { $0.old != nil && $0.now != nil && $0[keyPath: side]?.id == one["block"] as? Int }
            return at.map { one.merging(["block": $0]) { $1 } }
        }
        return ["assignments": staying, "footswitches": all["footswitches"] ?? NSNull()]
    }

    /// With one place behind the point at most.
    private static func inWords(_ number: Double) -> String {
        let text = String(format: "%.1f", number)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}

private extension StoredPreset.Param {
    var option: String? { options.indices.contains(Int(near: value)) && value == value.rounded() ? options[Int(near: value)] : nil }

    /// What is left if nobody knows how the pedal writes it.
    var number: String {
        let isWhole = step.map { $0 == $0.rounded() } == true
        let unit = unit ?? ""
        return String(format: isWhole ? "%.0f" : "%.1f", value) + (unit.isEmpty || unit == "%" ? unit : " \(unit)")
    }
}

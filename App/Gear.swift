import Foundation

/// An amp or effect that the pedal can have in a block. `/models` in Firewalker's `docs/api-addresses.md` has every field.
struct Gear: Decodable, Equatable, Identifiable {
    var id: String
    /// Where it is in HX Edit's list, such as `Distortion`.
    var category: String
    /// What a block calls its `category`, such as `drive`.
    var kind: String
    var subtypes: [String]
    var name: String
    var basedOn: String?
    var picture: String?
    var drawing: String?
    var cab: String?
    var cabName: String?
    var choices: [Choice]

    /// A way to put it in, such as with its cab or in stereo.
    struct Choice: Decodable, Equatable {
        var label: String
        var model: Int
        var cab: Int?
    }

    func title(asLine6: Bool) -> String { asLine6 ? name : basedOn ?? name }
    var isAmp: Bool { ["amp", "preamp"].contains(kind) }

    /// The way that somebody prefers, if there is more than one.
    func choice(_ preferred: [String]) -> Choice? { choices.first { preferred.contains($0.label) } ?? choices.first }

    static func read(_ data: Data) -> [Gear]? {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try? reader.decode([Gear].self, from: data)
    }
}

/// A block that somebody kept with its knobs, to put it in any preset.
struct KeptBlock: Codable, Equatable {
    var name: String
    /// What the pedal calls the amp or effect.
    var gear: String
    var category: String
    /// The cab that shares the block.
    var cab: String?
    var knobs: [Value]

    struct Value: Codable, Equatable {
        var id: Int
        var name: String
        var value: Double
        var isOnCab: Bool
        enum CodingKeys: String, CodingKey {
            case id, name, value
            case isOnCab = "on_cab"
        }

        var json: [String: Any] { ["id": id, "name": name, "value": value, "on_cab": isOnCab] }
    }

    var json: [String: Any] {
        ["name": name, "gear": gear, "category": category, "cab": cab as Any? ?? NSNull(), "knobs": knobs.map(\.json)]
    }

    init(name: String, block: Playing.Block, cab: Playing.Block?) {
        (self.name, gear, category, self.cab) = (name, block.name, block.category, cab?.model)
        knobs = [(block, false), (cab, true)].flatMap { part, isOnCab in
            (part?.params ?? []).map { Value(id: $0.id, name: $0.name, value: $0.value, isOnCab: isOnCab) }
        }
    }
}

/// How somebody finds gear. The rules are those of Firewalker's `web/app/gear.js`.
enum GearBook {
    struct Group: Equatable, Identifiable {
        var category: String
        var gear: [Gear]
        var id: String { category }
    }

    /// Without accents, apostrophes and capitals: `Ram's Head` is `rams` and `head`.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .filter { !"'’".contains($0) }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Whether a text has every word, in any order. `ac30` is also in `AC-30`, and `ts-808` in `TS808`.
    static func has(_ text: String, _ find: String) -> Bool {
        let all = words(text)
        return words(find).allSatisfy { part in
            all.indices.contains { all[$0].contains(part) || all[$0...].joined().hasPrefix(part) }
        }
    }

    static func groups(_ all: [Gear], category: String? = nil, find: String = "", asLine6: Bool) -> [Group] {
        let fitting = all.filter {
            (category == nil || $0.category == category) && has("\($0.basedOn ?? "") \($0.name) \($0.category)", find)
        }
        return Dictionary(grouping: fitting, by: \.category).map { category, gear in
            Group(category: category, gear: gear.sorted {
                $0.title(asLine6: asLine6).localizedStandardCompare($1.title(asLine6: asLine6)) == .orderedAscending
            })
        }.sorted { $0.category < $1.category }
    }

    /// The ways that some of these can be put in, if there is a choice: `["With cab", "Amp only"]`.
    static func ways(_ all: [Gear]) -> [[String]] {
        var ways: [[String]] = []
        for gear in all where gear.choices.count > 1 {
            let labels = gear.choices.map(\.label)
            if !ways.contains(where: { Set($0) == Set(labels) }) { ways.append(labels) }
        }
        return ways
    }
}

/// Another amp, drive and reverb, for a sound that nobody would have thought of. As in Firewalker's `web/app/surprise.js`.
struct Surprise {
    struct Part: Equatable {
        /// The one it takes the place of.
        var block: Int?
        var before: Int?
        var model: Int
        var cab: Int?

        var json: [String: Any] {
            ["block": block as Any? ?? NSNull(), "before": before as Any? ?? NSNull(), "model": model, "cab": cab as Any? ?? NSNull()]
        }
    }

    var chosen: [Gear] = []
    var parts: [Part] = []

    init(_ now: Playing, _ all: [Gear], pick: ([Gear]) -> Gear? = { $0.randomElement() }) {
        let inOrder = now.blocks.filter { $0.partOf == nil }.sorted { ($0.lane, $0.position) < ($1.lane, $1.position) }
        let amp = inOrder.first { $0.category == "amp" }
        for kind in ["amp", "reverb", "drive"] {
            let old = inOrder.first { $0.category == kind }
            // An amp is for guitar or for bass, as the one before.
            let shelf = all.first { $0.name == old?.name && $0.kind == kind }?.subtypes.first ?? "Guitar"
            let others = all.filter {
                $0.kind == kind && !$0.choices.isEmpty && $0.name != old?.name && (kind != "amp" || $0.subtypes.contains(shelf))
            }
            guard let gear = pick(others), let choice = Self.choice(of: gear, in: now, for: old) else { continue }
            chosen.append(gear)
            // Everything but a reverb belongs near the front. A drive goes right before the amp.
            let next = kind == "reverb" ? nil : kind == "drive" && amp?.lane == 0 ? amp : inOrder.first
            parts.append(Part(block: old?.id, before: old == nil ? next?.id : nil, model: choice.model, cab: choice.cab))
        }
        // Adding one moves the others up, and the pedal numbers them by their place. So what is there is changed first.
        parts = parts.filter { $0.block != nil } + parts.filter { $0.block == nil }
    }

    /// An amp with a cab where there would be none, a drive in mono, and a reverb in stereo.
    private static func choice(of gear: Gear, in now: Playing, for old: Playing.Block?) -> Gear.Choice? {
        guard gear.kind == "amp" else { return gear.choice([gear.kind == "reverb" ? "Stereo" : "Mono"]) }
        let hasOther = now.blocks.contains { $0.partOf == nil && ["cab", "ir"].contains($0.category) }
        let isWithCab = old.map { now.cab(of: $0) != nil } ?? !hasOther
        return gear.choices.first { ($0.cab != nil) == isWithCab } ?? gear.choices.first
    }
}

/// Where a block can go.
extension Playing {
    /// Somewhere to add one.
    struct Place: Equatable, Hashable {
        var spot: Int
        /// The one that it goes in front of. The pedal seldom has a free place there, and the others then move up.
        var before: Int?
        var words: String
    }

    /// Somewhere to move one to.
    struct Target: Equatable, Hashable {
        /// A block, whose place it takes, or a free place.
        var to: Int
        /// The block in front of which it shows. `nil` at the end of its path.
        var before: Int?
        var lane: Int
        var words: String
    }

    /// Where the paths part and meet, while there is something on the second one.
    var usedFork: Fork? { blocks.contains { $0.lane > 0 } ? fork : nil }

    private func part(_ position: Int) -> Int { usedFork.map { position < $0.split ? 0 : position < $0.join ? 1 : 2 } ?? 0 }

    /// In the order the sound meets them, without the cabs that share an amp's block. Side by side, the first path goes first.
    var wholeBlocks: [Block] {
        blocks.filter { $0.partOf == nil }.sorted {
            (part($0.position), $0.lane, $0.position) < (part($1.position), $1.lane, $1.position)
        }
    }

    /// The blocks before the split, those on each path, and those after it.
    var parts: (before: [Block], first: [Block], second: [Block], after: [Block]) {
        let all = wholeBlocks
        let at = { (number: Int, lane: Int) in all.filter { self.part($0.position) == number && $0.lane == lane } }
        return (at(0, 0), at(1, 0), all.filter { $0.lane > 0 }, at(2, 0))
    }

    func places(asLine6: Bool) -> [Place] {
        let free = spots.sorted { ($0.lane, $0.position) < ($1.lane, $1.position) }
        let all = wholeBlocks
        guard let end = free.last else { return [] }
        if let fork = usedFork {
            return free.map { spot in
                let last = all.filter { $0.lane == spot.lane && $0.position < spot.position }.max { $0.position < $1.position }
                let after = last.map { "after \($0.title(asLine6: asLine6))" }
                let words = if spot.lane > 0 { "On path 2, \(after ?? "first")" } else if spot.position < fork.split {
                    "\(after.map(Self.capital) ?? "At the start"), before the split"
                } else if spot.position < fork.join { "On path 1, \(after ?? "first")" } else {
                    "\(after.map(Self.capital) ?? "At the end"), after the paths meet"
                }
                return Place(spot: spot.id, words: words)
            }
        }
        var places = all.enumerated().map { at, block in
            Place(spot: end.id, before: block.id, words: at == 0 ? "At the start" : "After \(all[at - 1].title(asLine6: asLine6))")
        }
        if all.last.map({ $0.position < end.position }) ?? true {
            places.append(Place(spot: end.id, words: all.last.map { "After \($0.title(asLine6: asLine6))" } ?? "At the start"))
        }
        return places
    }

    /// Where somebody expects one who did not say where: at the end, and not on the second path.
    func usualPlace(asLine6: Bool) -> Place? {
        let all = places(asLine6: asLine6)
        return all.last { place in spots.contains { $0.id == place.spot && $0.lane == 0 } } ?? all.last
    }

    private static func capital(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() }

    /// Between all others on its own path, where those make room, and the free places on the other one.
    func targets(for id: Int, asLine6: Bool) -> [Target] {
        guard let block = wholeBlocks.first(where: { $0.id == id }) else { return [] }
        let own = wholeBlocks.filter { $0.lane == block.lane }.sorted { $0.position < $1.position }
        guard let at = own.firstIndex(where: { $0.id == id }) else { return [] }
        let path = usedFork == nil ? "" : " on path \(block.lane + 1)"
        var targets: [Target] = []
        for gap in 0...own.count where gap != at && gap != at + 1 {
            targets.append(Target(
                to: gap > at ? own[gap - 1].id : own[gap].id, before: own.indices.contains(gap) ? own[gap].id : nil, lane: block.lane,
                words: gap == 0 ? "First\(path)" : "After \(own[gap - 1].title(asLine6: asLine6))"
            ))
        }
        guard usedFork != nil else { return targets }
        let words = Dictionary(places(asLine6: asLine6).map { ($0.spot, $0.words) }) { first, _ in first }
        for spot in spots where spot.lane != block.lane {
            let next = wholeBlocks.filter { $0.lane == spot.lane && $0.position > spot.position }.min { $0.position < $1.position }
            targets.append(Target(to: spot.id, before: next?.id, lane: spot.lane, words: words[spot.id] ?? "On the other path"))
        }
        return targets
    }
}

/// Dividing a preset over two paths, as in Firewalker's `web/app/paths.js`.
struct Paths: Equatable {
    let blocks: [Playing.Block]
    private(set) var second: Set<Int>
    /// The ends go by the block that they come after, so that they stay there when others change paths. `nil` is the start.
    private(set) var split: Int?
    private(set) var join: Int?

    init(_ now: Playing) {
        blocks = now.wholeBlocks
        second = Set(blocks.filter { $0.lane > 0 }.map(\.id))
        let main = blocks.filter { $0.lane == 0 }
        let last = { (position: Int) in main.last { $0.position < position }?.id }
        if let fork = now.usedFork { (split, join) = (last(fork.split), last(fork.join)) }
    }

    /// The blocks that stay on the first path.
    var first: [Playing.Block] { blocks.filter { !second.contains($0.id) } }

    /// How many blocks of the first path come before the one after which something is, and with it.
    func count(to after: Int?) -> Int { first.firstIndex { $0.id == after }.map { $0 + 1 } ?? 0 }

    /// Give a block the other path.
    mutating func change(_ id: Int) {
        if second.remove(id) == nil {
            let main = first
            guard let at = main.firstIndex(where: { $0.id == id }) else { return }
            let before = { (steps: Int) in main.indices.contains(at - steps) ? main[at - steps].id : nil }
            if second.isEmpty {
                // Beside the block before it, or for the first one, the block after it.
                split = before(2)
                join = before(1) ?? before(-1)
            } else {
                if split == id { split = before(1) }
                if join == id { join = before(1) }
            }
            second.insert(id)
        }
        tidy()
    }

    mutating func setSplit(_ after: Int?) {
        split = after
        tidy()
    }

    mutating func setJoin(_ after: Int?) {
        join = after
        tidy()
    }

    private mutating func tidy() { if count(to: join) < count(to: split) { join = split } }

    /// What is on the first path between both ends.
    var beside: [Playing.Block] { Array(first[count(to: split)..<max(count(to: join), count(to: split))]) }

    var json: [String: Any] {
        second.isEmpty ? ["second": [Int](), "split": 0, "join": 0]
            : ["second": second.sorted(), "split": count(to: split), "join": count(to: join)]
    }
}

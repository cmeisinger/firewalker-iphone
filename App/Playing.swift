import Foundation

/// The preset that plays, as the Pi sends it with each change. `docs/api-messages.md` in Firewalker has every field.
struct Playing: Decodable, Equatable {
    /// Commands need it. It goes up when blocks may have other numbers.
    var epoch: Int
    var preset: Int
    var edited: Bool
    /// The saved version plays for now, and the changes are kept aside.
    var comparing: Bool
    var canUndo: Bool
    var canRedo: Bool
    /// The earlier version that plays.
    var version: String?
    var tries: [Int]
    var trying: Int?
    var tempo: Double
    var snapshot: Int
    var snapshots: [String]
    var blocks: [Block]
    var spots: [Spot]
    var fork: Fork?
    var assignments: [Assignment]
    var footswitches: [Footswitch]
    var unsaved: Unsaved?

    struct Block: Decodable, Equatable, Identifiable {
        var id: Int
        /// The amp that this cab shares a block with. It is switched, moved and removed with that.
        var partOf: Int?
        var lane: Int
        var position: Int
        var name: String
        var basedOn: String?
        var model: String?
        var picture: String?
        var drawing: String?
        var category: String
        var enabled: Bool
        var params: [Knob]

        func title(asLine6: Bool) -> String { asLine6 ? name : basedOn ?? name }
        var isAmp: Bool { ["amp", "preamp"].contains(category) }
    }

    struct Spot: Decodable, Equatable, Identifiable {
        var id: Int
        var lane: Int
        var position: Int
    }

    struct Fork: Decodable, Equatable {
        var split: Int
        var join: Int
    }

    struct Assignment: Decodable, Equatable {
        var block: Int
        /// `nil` if it switches the block.
        var param: Int?
        var controller: Controller
        var travel: Travel?
    }

    struct Controller: Decodable, Equatable {
        var kind: String
        var number: Int?

        var json: [String: Any] { number.map { ["kind": kind, "number": $0] } ?? ["kind": kind] }

        /// Such as `EXP 1`, for where there is little room.
        var inShort: String {
            let number = number.map(String.init) ?? ""
            return switch kind {
            case "pedal": "EXP \(number)"
            case "footswitch": "FS\(number)"
            case "midi": "CC \(number)"
            default: "Snapshots"
            }
        }
    }

    struct Travel: Decodable, Equatable {
        var min: Double
        var max: Double
        var minText: String?
        var maxText: String?
    }

    struct Footswitch: Decodable, Equatable {
        var number: Int
        var name: String?
        var momentary: Bool
        var color: Int

        var json: [String: Any] { ["number": number, "name": name as Any? ?? NSNull(), "momentary": momentary, "color": color] }
    }

    /// Changes from before the pedal was last off.
    struct Unsaved: Decodable, Equatable {
        var index: Int
        var name: String
        var taken: Int
    }

    static func read(_ data: Data) -> Playing? {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try? reader.decode(Playing.self, from: data)
    }

    /// Whether nothing is new but where the knobs are.
    func isSame(butForKnobs other: Playing?) -> Bool {
        guard let other, blocks.count == other.blocks.count else { return false }
        var mine = self
        for at in blocks.indices where blocks[at].params.count == other.blocks[at].params.count {
            for knob in blocks[at].params.indices {
                let then = other.blocks[at].params[knob]
                (mine.blocks[at].params[knob].value, mine.blocks[at].params[knob].text) = (then.value, then.text)
            }
        }
        return mine == other
    }

    func cab(of block: Block) -> Block? { blocks.first { $0.partOf == block.id } }

    /// What moves this knob, or switches the block if there is none.
    func movers(of block: Int, _ param: Int?) -> [Controller] {
        assignments.filter { $0.block == block && $0.param == param }.map(\.controller)
    }

    /// What somebody called a snapshot. The pedal's own `SNAPSHOT 1` says no more than its number.
    func ownName(ofSnapshot at: Int) -> String {
        guard snapshots.indices.contains(at) else { return "" }
        return snapshots[at].uppercased() == "SNAPSHOT \(at + 1)" ? "" : snapshots[at]
    }
}

/// A knob, or a choice if it has options. The rules are those of Firewalker's `web/app/controls.js`.
struct Knob: Decodable, Equatable, Identifiable {
    var id: Int
    var name: String
    var value: Double
    var min: Double
    var max: Double
    var step: Double
    var unit: String
    var options: [String]
    /// How the pedal writes the value.
    var text: String?

    /// Hearing is logarithmic, so frequencies are too.
    private var isLogarithmic: Bool { unit == "Hz" && min > 0 }

    /// Where a value is between both ends, from 0 to 1.
    func place(of value: Double) -> Double {
        guard max > min else { return 0 }
        let place = isLogarithmic ? log(value / min) / log(max / min) : (value - min) / (max - min)
        return Swift.min(Swift.max(place, 0), 1)
    }

    func value(at place: Double) -> Double {
        let place = Swift.min(Swift.max(place, 0), 1)
        return snapped(isLogarithmic ? min * pow(max / min, place) : min + place * (max - min))
    }

    /// The next value of its own steps, so many further.
    func value(_ steps: Int, from value: Double) -> Double { snapped(value + Double(steps) * step) }

    private func snapped(_ value: Double) -> Double {
        let near = step > 0 ? (value / step).rounded() * step : value
        return (Swift.min(Swift.max(near, min), max) * 10000).rounded() / 10000
    }

    /// A value as it shows. Only the pedal's side knows how it writes one, so its words come first.
    func inWords(_ value: Double) -> String {
        if !options.isEmpty { return options.indices.contains(Int(near: value)) ? options[Int(near: value)] : "" }
        if let text, value == self.value { return text }
        let number = String(format: step == step.rounded() ? "%.0f" : "%.1f", value)
        return unit.isEmpty ? number : unit == "%" ? "\(number)%" : "\(number) \(unit)"
    }

    /// The options with their places. Names are sorted, and steps such as note lengths keep their order.
    var choices: [(at: Int, words: String)] {
        let all = options.enumerated().map { (at: $0.offset, words: $0.element) }
        let hasNames = ["Mic", "Pattern", "Fdbk Type"].contains(name) || name.hasSuffix("Shape") || name.hasSuffix("Scale")
        return hasNames ? all.sorted { $0.words.localizedStandardCompare($1.words) == .orderedAscending } : all
    }
}

/// How fast turns of knobs may go to the pedal. Too much can lock up a real one until its power is pulled, so this counts
/// for all knobs together.
struct KnobPace {
    struct Turn: Equatable {
        var epoch: Int
        var block: Int
        var param: Int
        var value: Double
    }

    /// In seconds.
    static let every: TimeInterval = 0.04
    /// So long after a turn, news of that knob may still be from before.
    static let settle: TimeInterval = 0.4

    private var waiting: [Turn] = []
    private var last = Date.distantPast

    var isEmpty: Bool { waiting.isEmpty }

    /// Only the last value of each knob counts.
    mutating func add(_ turn: Turn) {
        if let at = waiting.firstIndex(where: { ($0.epoch, $0.block, $0.param) == (turn.epoch, turn.block, turn.param) }) {
            waiting[at] = turn
        } else {
            waiting.append(turn)
        }
    }

    /// What may go now, if anything. What is for another preset load than this would be refused, so it is left out.
    mutating func next(at now: Date, epoch: Int) -> Turn? {
        waiting.removeAll { $0.epoch != epoch }
        guard !waiting.isEmpty, now.timeIntervalSince(last) >= Self.every else { return nil }
        last = now
        return waiting.removeFirst()
    }

    /// The connection is gone. Nobody expects these later.
    mutating func forget() { waiting = [] }
}

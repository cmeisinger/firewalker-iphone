import Foundation

/// How the pedal writes the values of a knob. Firewalker's `docs/api-offline.md` has the rules, under "How values are written".
struct Written {
    private struct Piece {
        var from: Float
        var below: Float
        var factor: Float
        var pattern: String?
    }

    var min: Double
    var max: Double
    private var first = 0.0
    private var words: [String]?
    private var (factor, plus): (Float, Float) = (1, 0)
    private var pieces: [Piece]?

    init(min: Double, max: Double, _ way: [String: Any]) {
        (self.min, self.max) = (min, max)
        let number = { (from: [String: Any], key: String, other: Float) in (from[key] as? NSNumber)?.floatValue ?? other }
        first = (way["first"] as? NSNumber)?.doubleValue ?? 0
        words = way["words"] as? [String]
        (factor, plus) = (number(way, "factor", 1), number(way, "plus", 0))
        pieces = (way["pieces"] as? [[String: Any]])?.map {
            Piece(from: number($0, "from", -.infinity), below: number($0, "below", .infinity), factor: number($0, "factor", 1),
                  pattern: $0["pattern"] as? String)
        }
    }

    /// The Pi counts with 32 bits, so this does too. `nil` if nobody knows how it is written.
    func text(_ value: Double) -> String? {
        if let words {
            let at = (value - first + 0.5).rounded(.down)
            return at >= 0 && at < Double(words.count) ? words[Int(at)] : nil
        }
        guard let pieces else { return nil }
        let number = Float(value) * factor + plus
        let piece = pieces.first { number >= $0.from && number < $0.below }
        let shown = Double(number * (piece?.factor ?? 1))
        return piece?.pattern.map { Self.text(shown, in: $0) } ?? Self.short(shown)
    }

    /// With up to two decimals, or none if they say nothing.
    private static func short(_ value: Double) -> String {
        var text = String(format: "%.2f", abs(value))
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return (value < 0 ? "-" : "") + text
    }

    /// A number in a pattern such as `%+.1f dB` or `%03d`. The pattern comes from outside, so iOS does not get to see it.
    static func text(_ value: Double, in pattern: String) -> String {
        pattern.replacing(/%(?:%|(\+?)(0?)(\d{0,2})(?:\.(\d))?([fd]))/) { found in
            guard let kind = found.5 else { return "%" }
            let size = abs(value)
            let digits = kind == "d" ? String(format: "%.0f", (size + 0.5).rounded(.down)) : String(format: "%.*f", Int(found.4 ?? "0") ?? 0, size)
            let sign = value < 0 && !(kind == "d" && digits == "0") ? "-" : String(found.1 ?? "")
            let width = Int(found.3 ?? "") ?? 0
            let fill = { (text: String, width: Int, with: String) in String(repeating: with, count: Swift.max(width - text.count, 0)) + text }
            return found.2 == "0" ? sign + fill(digits, width - sign.count, "0") : fill(sign + digits, width, " ")
        }
    }
}

/// What the Pi says each block is like when it was just added, from `/new-blocks`.
struct NewBlocks {
    struct Block {
        var block: [String: Any]
        var isOn: Bool
        var assignments: [[String: Any]]
    }

    private(set) var blocks: [Int: Block] = [:]
    /// By the model and the knob.
    private var ways: [String: [Int: Written]] = [:]

    init?(_ data: Data?) {
        guard let data, let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], all["format"] as? Int == 1,
              let found = all["blocks"] as? [String: [String: Any]]
        else { return nil }
        let known = all["ways"] as? [Any] ?? []
        for (number, new) in found {
            guard let number = Int(number), let block = new["block"] as? [String: Any] else { continue }
            blocks[number] = Block(block: block, isOn: new["is_on"] as? Bool ?? true, assignments: new["assignments"] as? [[String: Any]] ?? [])
            guard let model = block["model"] as? String else { continue }
            let places = new["ways"] as? [Any] ?? []
            for (at, param) in (block["params"] as? [[String: Any]] ?? []).enumerated() where places.indices.contains(at) {
                guard let id = param["id"] as? Int, let min = param["min"] as? Double, let max = param["max"] as? Double,
                      let place = places[at] as? Int, known.indices.contains(place), let way = known[place] as? [String: Any]
                else { continue }
                ways[model, default: [:]][id] = Written(min: min, max: max, way)
            }
        }
    }

    /// A value as the pedal writes it. `nil` if the app does not know how.
    func text(_ value: Double, of param: [String: Any], in block: [String: Any]) -> String? {
        guard let model = block["model"] as? String, let id = param["id"] as? Int, let way = ways[model]?[id],
              (param["options"] as? [Any] ?? []).isEmpty, param["min"] as? Double == way.min, param["max"] as? Double == way.max
        else { return nil }
        return way.text(value)
    }
}

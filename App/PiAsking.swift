import Foundation

/// Asking the Pi at its addresses, as `docs/api-addresses.md` of Firewalker has them.
extension PiLink {
    /// What became of something that the Pi was told at an address.
    enum Told: Equatable {
        case done(Data)
        /// In words for people.
        case refused(String)
        case silent

        static let lost = "Your Pi did not answer. Try again."
        /// `nil` if it went well.
        var problem: String? {
            switch self {
            case .done: nil
            case let .refused(words): words
            case .silent: Self.lost
            }
        }
    }

    /// `nil` if the Pi did not answer, or not with this.
    func read<Answer: Decodable>(_: Answer.Type, at path: String, patience: TimeInterval = 0) async -> Answer? {
        guard let (data, response) = await ask(path, patience: patience), response.statusCode == 200 else { return nil }
        return Self.read(Answer.self, data)
    }

    nonisolated static func read<Answer: Decodable>(_: Answer.Type, _ data: Data) -> Answer? {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try? reader.decode(Answer.self, from: data)
    }

    func tell(_ path: String, _ values: [String: Any]? = nil) async -> Told {
        let json = values.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        return Self.told(await ask(path, json: json, patience: 1))
    }

    nonisolated static func told(_ answer: (Data, HTTPURLResponse)?) -> Told {
        guard let (data, response) = answer else { return .silent }
        struct Problem: Decodable { var problem: String }
        if (200..<300).contains(response.statusCode) { return .done(data) }
        return .refused((try? JSONDecoder().decode(Problem.self, from: data))?.problem ?? "That did not work.")
    }

    /// Words with slots as the pedal's screen calls them now: `01A`, or `000`.
    func asOnPedal(_ words: String) -> String {
        guard state?.isNumbered == true else { return words }
        return words.replacing(/\b\d\d[A-D]\b/) { PresetBook.numbered(String($0.output)) }
    }

    /// How a backup or a restore goes, or went. `nil` if nothing goes on and there is nothing to say.
    var workInWords: String? {
        guard let backups = state?.backups else { return nil }
        if let part = backups.running { return "Copying and checking… \(part)%" }
        if let part = backups.restoring { return "Writing to the pedal… \(part)%. Leave it alone until this is done." }
        return [backups.problem, backups.restored].compactMap { $0 }.first.map(asOnPedal)
    }

    /// From 0 to 1, while something is copied or written.
    var work: Double? { (state?.backups).flatMap { $0.running ?? $0.restoring }.map { Double($0) / 100 } }
}

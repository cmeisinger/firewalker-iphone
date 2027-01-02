import Foundation

/// What somebody chose on this phone. The names are those of `UserDefaults`.
enum Chosen {
    static let line6Names = "line6Names"
    static let stereoSide = "stereoSide"
    static let staysAwake = "staysAwake"
    static let bar = "barPlaces"

    /// Whether gear goes by Line 6's names.
    static var isLine6: Bool { UserDefaults.standard.bool(forKey: line6Names) }
}

/// The pages that can have a place in the bar at the bottom, in the order of the menu. Firewalker's web page has the same rules.
enum Shortcuts {
    static let all: [Bar.Place] = [.live, .presets, .tracks, .tuner, .ideas, .setlists, .gear, .settings]
    static let usual: [Bar.Place] = [.live, .presets, .tuner, .ideas]
    static let most = 4
    static let isFull = "Four are on. Switch one off first."

    /// As it is kept. `nil` if nobody has chosen, and an empty text is none.
    static func read(_ kept: String?) -> [Bar.Place] {
        guard let kept else { return usual }
        let names = kept.split(separator: ",").compactMap { Bar.Place(rawValue: String($0)) }
        return Array(all.filter(names.contains).prefix(most))
    }

    static func written(_ places: [Bar.Place]) -> String { all.filter(places.contains).map(\.rawValue).joined(separator: ",") }

    /// With one more or one less. `nil` if there is no place. Gear gives way if the pedal has none to show.
    static func changed(_ places: [Bar.Place], _ place: Bar.Place, hasGear: Bool) -> [Bar.Place]? {
        if places.contains(place) { return places.filter { $0 != place } }
        var now = places
        if now.count >= most, !hasGear { now.removeAll { $0 == .gear } }
        return now.count < most ? all.filter { now.contains($0) || $0 == place } : nil
    }
}

/// How to get back to a Pi that has changed its Wi-Fi. It shows wherever the app looks for the Pi.
struct WayBack: Codable, Equatable {
    private static let place = "wayBack"
    private static let lasts: TimeInterval = 15 * 60
    var words: String
    var since: Date

    static var now: String? {
        guard let kept = UserDefaults.standard.data(forKey: place), let way = try? JSONDecoder().decode(Self.self, from: kept),
              (0..<lasts).contains(Date.now.timeIntervalSince(way.since)) else { return nil }
        return way.words
    }

    static func keep(_ words: String?) {
        let data = words.flatMap { try? JSONEncoder().encode(Self(words: $0, since: .now)) }
        UserDefaults.standard.set(data, forKey: place)
    }
}

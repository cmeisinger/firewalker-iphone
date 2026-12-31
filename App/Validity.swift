import Foundation

/// How long iOS lets this copy of the app open. With a free Apple account that is 7 days from when it was installed.
enum Validity {
    static let end: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url)
        else { return nil } // such as in the simulator
        return end(in: data)
    }()

    /// The profile is a signed message with a property list in it.
    static func end(in profile: Data) -> Date? {
        guard let first = profile.range(of: Data("<?xml".utf8)),
              let last = profile.range(of: Data("</plist>".utf8), in: first.lowerBound..<profile.endIndex)
        else { return nil }
        let list = try? PropertyListSerialization.propertyList(
            from: profile[first.lowerBound..<last.upperBound], format: nil
        )
        return (list as? [String: Any])?["ExpirationDate"] as? Date
    }

    /// What the start page says about it, and whether it is time to do something.
    static func inWords(_ end: Date?, now: Date = .now) -> (words: String, isUrgent: Bool)? {
        guard let end else { return nil }
        let day = end.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())
        let isUrgent = end.timeIntervalSince(now) < 2 * 24 * 60 * 60
        return isUrgent
            ? ("Install this app from the Mac again before \(day), or it stops opening.", true)
            : ("This app works until \(day).", false)
    }
}

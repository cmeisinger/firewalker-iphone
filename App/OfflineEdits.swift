import Foundation

/// The presets that were changed offline, as Firewalker's screens describe them. They are nowhere else until they are
/// synced, so nothing here may lose them. Firewalker's `web/app/offline.js` says what is in them.
struct OfflineEdits {
    /// Apart from the copy, as a newer one of those takes the place of the old one.
    static let home = URL.applicationSupportDirectory.appending(path: "Edits", directoryHint: .isDirectory)

    enum Problem: Error {
        case notEdits
    }

    var folder = home
    private var file: URL { folder.appending(path: "edits.json") }

    /// What was kept last, as JSON. What cannot be read is put aside, so that the next edits do not replace it.
    func kept() -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        if let data = try? Data(contentsOf: file), Self.slots(in: data) != nil { return String(decoding: data, as: UTF8.self) }
        let aside = folder.appending(path: "unreadable-\(UUID().uuidString).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return nil
    }

    /// Keep these in place of those from before. The text is stored as it is, so that no number is rounded.
    func keep(_ json: String) throws {
        let data = Data(json.utf8)
        guard Self.slots(in: data) != nil else { throw Problem.notEdits }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// How many presets have changes that are only here. One that was sent stays until the copy has it too, with `sent`, and
    /// does not count unless something in it is not saved yet.
    var count: Int {
        let slots = (try? Data(contentsOf: file)).flatMap(Self.slots) ?? [:]
        return slots.values.filter { edit in
            let edit = edit as? [String: Any]
            return edit?["sent"] == nil || edit?["playing"] != nil
        }.count
    }

    private static func slots(in data: Data) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["slots"] as? [String: Any]
    }
}

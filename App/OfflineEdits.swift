import Foundation

/// The presets that were changed offline, as Firewalker's screens describe them. They are nowhere else until they are
/// synced, so nothing here may lose them. Firewalker's `web/app/offline.js` says what is in them.
///
/// Earlier versions stay here too. Those of another Pi are parked until the app is at that one again.
struct OfflineEdits {
    /// Apart from the copy, as a newer one of those takes the place of the old one.
    static let home = URL.applicationSupportDirectory.appending(path: "Edits", directoryHint: .isDirectory)

    enum Problem: Error {
        case notEdits, tooLarge
    }

    /// A few hundred presets have less, in bytes.
    private static let largest = 20 << 20

    /// What was there before, to bring it back.
    struct Version: Identifiable, Equatable {
        let file: URL
        let date: Date
        /// The slots with changes that are only here.
        let slots: [Int]
        var id: URL { file }
    }

    var folder = home
    private var file: URL { folder.appending(path: "edits.json") }
    /// Where older versions of the app held what was sent, and no edit any more, until the copy had it.
    private var sentFile: URL { folder.appending(path: "sent.json") }
    private var ownerFile: URL { folder.appending(path: "from.txt") }
    private var earlier: URL { folder.appending(path: "Earlier", directoryHint: .isDirectory) }
    private var parked: URL { folder.appending(path: "Parked", directoryHint: .isDirectory) }

    /// What was kept last, as JSON. What is damaged is put aside, so that the next edits do not replace it.
    func kept() -> String? {
        putDamagedAside()
        guard let data = try? Data(contentsOf: file), Self.slots(in: data) != nil else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Says whether there was something damaged. A file that only cannot be read right now stays where it is.
    @discardableResult
    func putDamagedAside() -> Bool {
        guard let data = try? Data(contentsOf: file), Self.slots(in: data) == nil else { return false }
        let aside = folder.appending(path: "unreadable-\(UUID().uuidString).json")
        return (try? FileManager.default.moveItem(at: file, to: aside)) != nil
    }

    /// Keep these in place of those from before. The text is stored as it is, so that no number is rounded.
    func keep(_ json: String) throws {
        let data = Data(json.utf8)
        if data.count > Self.largest { throw Problem.tooLarge }
        guard let slots = Self.slots(in: data) else { throw Problem.notEdits }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path) {
            let old = try Data(contentsOf: file) // what cannot be read must not be replaced
            let before = Self.slots(in: old) ?? [:]
            if before.contains(where: { slot, edit in Self.isUnsent(edit) && slots[slot] == nil }) { try save(old, as: .gone) }
        }
        try data.write(to: file, options: .atomic)
    }

    /// Forget what was sent, once the copy has it: that comes from a backup that was made after it. Until then it stays, so
    /// that Offline does not show what was there before.
    func forgetSent(in copy: OfflineCopy) {
        takeInSent()
        guard let data = try? Data(contentsOf: file), let slots = Self.slots(in: data), slots.contains(where: { Self.sent($0.value) != nil }),
              var all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], all["format"] as? Int == 1,
              let found = copy.file("/own-presets")?.data, let own = (try? JSONSerialization.jsonObject(with: found)) as? [String: Any],
              let taken = own["taken"] as? Int
        else { return }
        let fingerprints = own["fingerprints"] as? [Any] ?? []
        var left = slots
        for (slot, edit) in slots {
            guard let sent = Self.sent(edit), let at = Int(slot), var edit = edit as? [String: Any] else { continue }
            let isSame = fingerprints.indices.contains(at) && fingerprints[at] as? String == sent["fingerprint"] as? String
                && sent["fingerprint"] is String
            let isLater = (sent["at"] as? Double).map { Double(taken) > $0 } == true && taken != sent["before"] as? Int
            guard isSame || isLater else { continue }
            edit["sent"] = nil
            left[slot] = edit["playing"] == nil ? nil : edit
        }
        if left.count == slots.count, !left.contains(where: { Self.sent($0.value) == nil && Self.sent(slots[$0.key]) != nil }) { return }
        all["slots"] = left
        if let data = try? JSONSerialization.data(withJSONObject: all) { try? data.write(to: file, options: .atomic) }
    }

    private static func sent(_ edit: Any?) -> [String: Any]? { (edit as? [String: Any])?["sent"] as? [String: Any] }

    /// Put what an older version of the app held beside the edits among them.
    private func takeInSent() {
        guard let held = try? Data(contentsOf: sentFile) else { return }
        let read = { (data: Data?) in data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        let now = try? Data(contentsOf: file)
        if var all = read(held), let old = Self.slots(in: held), now == nil || read(now)?["format"] as? Int == all["format"] as? Int {
            all["slots"] = old.merging(now.flatMap(Self.slots) ?? [:]) { _, newer in newer }
            guard let data = try? JSONSerialization.data(withJSONObject: all), (try? data.write(to: file, options: .atomic)) != nil else { return }
        }
        try? FileManager.default.removeItem(at: sentFile)
    }

    /// How many presets have changes that are only here. One that was sent stays until the copy has it too, with `sent`, and
    /// does not count unless something in it is not saved yet.
    var count: Int { unsent(in: file).count }

    private func unsent(in file: URL) -> [String: Any] {
        ((try? Data(contentsOf: file)).flatMap(Self.slots) ?? [:]).filter { Self.isUnsent($0.value) }
    }

    private static func isUnsent(_ edit: Any) -> Bool {
        let edit = edit as? [String: Any]
        return edit?["sent"] == nil || edit?["playing"] != nil
    }

    private static func slots(in data: Data) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["slots"] as? [String: Any]
    }

    // MARK: Earlier versions

    /// The app makes one of the first kind each time it opens a Pi or the copy, and one of the second before a change goes
    /// away. A version stays for a month. Of too many, the one goes that came soonest after the one before, so that the
    /// newest is always kept, and something from each time.
    private enum Reason: String {
        case opened, gone
    }

    /// Above the first number, old ones go. Above the second, others make room.
    private static let (enough, most) = (20, 200)
    private static let mostBytes = 200 << 20
    static let month: TimeInterval = 30 * 86400

    /// The names begin with the time, so they are in order.
    private func versions(_ reason: Reason) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: earlier, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.hasSuffix("-\(reason.rawValue).json") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func date(of file: URL) -> Date? {
        file.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    private func save(_ data: Data, as reason: Reason) throws {
        var old = versions(reason)
        if let last = old.last, (try? Data(contentsOf: last)) == data { return }
        for file in old.dropLast(Self.enough - 1) where Self.date(of: file).map({ -$0.timeIntervalSinceNow > Self.month }) == true {
            try? FileManager.default.removeItem(at: file)
        }
        old = versions(reason)
        let time = String(format: "%015.0f", Date().timeIntervalSince1970 * 1000)
        let name = "\(time)-\(UUID().uuidString.prefix(8))-\(reason.rawValue).json"
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        try data.write(to: earlier.appending(path: name), options: .atomic)
        // Only now, so that nothing is lost if it could not be written.
        makeRoom(versions(reason))
    }

    private func makeRoom(_ all: [URL]) {
        var all = all.map { (file: $0, date: Self.date(of: $0) ?? .distantPast, size: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        var size = all.reduce(0) { $0 + $1.size }
        // The oldest and the newest stay.
        while all.count > 2, all.count > Self.most || size > Self.mostBytes {
            let at = (1..<all.count - 1).min { all[$0].date.timeIntervalSince(all[$0 - 1].date) < all[$1].date.timeIntervalSince(all[$1 - 1].date) }!
            try? FileManager.default.removeItem(at: all[at].file)
            size -= all.remove(at: at).size
        }
    }

    /// Those with changes that are not among the edits now, the newest first.
    func earlierVersions() -> [Version] {
        let now = unsent(in: file) as NSDictionary
        var seen: [NSDictionary] = []
        return (versions(.opened) + versions(.gone)).sorted { $0.lastPathComponent > $1.lastPathComponent }.compactMap { file in
            let then = unsent(in: file)
            let isThere = then.allSatisfy { slot, edit in (now[slot] as? NSObject)?.isEqual(edit) == true }
            guard !isThere, !seen.contains(then as NSDictionary),
                  let date = Self.date(of: file)
            else { return nil }
            seen.append(then as NSDictionary)
            return Version(file: file, date: date, slots: then.keys.compactMap { Int($0) }.sorted())
        }
    }

    /// Put its changes back among the edits. Other slots stay as they are, and what is replaced is an earlier version then.
    func bringBack(_ version: Version) throws {
        let data = try Data(contentsOf: version.file)
        guard var all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem.notEdits }
        var slots: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            let now = try Data(contentsOf: file)
            slots = Self.slots(in: now) ?? [:]
            if !slots.isEmpty {
                try save(now, as: .gone)
                // Two formats do not go into one file. What was there is an earlier version now.
                let format = ((try? JSONSerialization.jsonObject(with: now)) as? [String: Any])?["format"] as? Int
                if format != all["format"] as? Int { slots = [:] }
            }
        }
        all["slots"] = slots.merging(unsent(in: version.file)) { _, old in old }
        try JSONSerialization.data(withJSONObject: all).write(to: file, options: .atomic)
    }

    // MARK: Whose they are

    /// Where the Pi is whose presets these are changes of. Nobody noted that before there was this.
    private var owner: PiAddress? { Self.owner(in: folder) }

    private static func owner(in folder: URL) -> PiAddress? {
        (try? String(contentsOf: folder.appending(path: "from.txt"), encoding: .utf8)).flatMap(PiAddress.init)
    }

    /// Whose unsent changes are here, if that is another Pi than this one. Somebody has to say then whether both are the same.
    /// `copied` is where the copy is from, as changes from before there was an owner were made in that.
    func another(than address: PiAddress, copied: PiAddress?) -> PiAddress? {
        guard count > 0, let owner = owner ?? copied, !owner.isSame(as: address), parkedFolder(of: address) == nil else { return nil }
        return owner
    }

    /// From now on these are the changes for this Pi. Unless it is the same one as before, by another address, those of the
    /// other are parked, and the ones that were parked for this come back.
    func open(for address: PiAddress, copied: PiAddress?, isSame: Bool = false) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if !isSame, let old = owner ?? copied, !old.isSame(as: address) {
            let place = parked.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            if Self.contents.contains(where: { files.fileExists(atPath: folder.appending(path: $0).path) }) {
                try files.createDirectory(at: place, withIntermediateDirectories: true)
                // First whose they are. If the app ends in the middle, the next time goes on with the rest.
                try Data(old.url.absoluteString.utf8).write(to: place.appending(path: "from.txt"), options: .atomic)
                try Self.move(from: folder, to: place)
            }
        }
        try Data(address.url.absoluteString.utf8).write(to: ownerFile, options: .atomic)
        while let place = parkedFolder(of: address), !files.fileExists(atPath: file.path) {
            try Self.move(from: place, to: folder)
            try files.removeItem(at: place)
        }
        if count > 0 { try save(Data(contentsOf: file), as: .opened) }
    }

    private static let contents = ["sent.json", "Earlier", "edits.json"]

    /// Never replaces anything.
    private static func move(from old: URL, to new: URL) throws {
        for name in contents {
            let (there, here) = (old.appending(path: name), new.appending(path: name))
            guard FileManager.default.fileExists(atPath: there.path) else { continue }
            let isFree = !FileManager.default.fileExists(atPath: here.path)
            try FileManager.default.moveItem(at: there, to: isFree ? here : new.appending(path: "\(UUID().uuidString)-\(name)"))
        }
    }

    private func parkedFolder(of address: PiAddress) -> URL? {
        let all = (try? FileManager.default.contentsOfDirectory(at: parked, includingPropertiesForKeys: nil)) ?? []
        return all.first { Self.owner(in: $0)?.isSame(as: address) == true }
    }
}

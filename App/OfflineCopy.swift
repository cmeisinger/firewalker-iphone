import Foundation

/// What the app keeps of a Pi, to look at without it: its screens, the presets of its newest backup, and the gear.
/// Line 6's own pictures stay on the Pi.
struct OfflineCopy {
    /// Goes up when another version of the app would keep something else. 2 is without Line 6's pictures.
    static let format = 2

    struct About: Codable, Equatable {
        struct File: Codable, Equatable {
            /// Its name in the folder of the copy.
            let name: String
            let type: String
        }

        /// The Pi it is from.
        let address: URL
        let build: String
        /// When the presets were backed up. `nil` if the Pi has no presets to give, and only placeholders are there.
        let backedUp: Date?
        /// By what a page asks for, such as `/models`.
        let files: [String: File]
        /// Copies from before there was this have none.
        var format: Int?
    }

    /// Beside what else the app keeps, where iOS does not clear it away.
    static let home = URL.applicationSupportDirectory.appending(path: "Offline", directoryHint: .isDirectory)
    static let list = "about.json"

    let folder: URL
    let about: About

    /// The copy in this folder, if there is a whole one.
    init?(in folder: URL = home) {
        guard let data = try? Data(contentsOf: folder.appending(path: Self.list)),
              let about = try? JSONDecoder().decode(About.self, from: data)
        else { return nil }
        self.folder = folder
        self.about = about
    }

    /// What the Pi gave for this path.
    func file(_ path: String) -> (data: Data, type: String)? {
        guard let file = about.files[Self.plain(path)],
              let data = try? Data(contentsOf: folder.appending(path: file.name))
        else { return nil }
        return (data, file.type)
    }

    /// A path can be written in more than one way, as in `/models/57%20Dynamic`.
    static func plain(_ path: String) -> String { path.removingPercentEncoding ?? path }
}

/// Makes the copy. A new one takes the place of the old one only when all of it is there.
struct Copier {
    struct Answer {
        let status: Int
        let type: String
        let data: Data
    }

    enum Problem: Error, Equatable {
        /// The Pi said something else than what was asked for.
        case refused(String, Int)
        /// It became another version meanwhile, and the parts may not fit each other.
        case updated
        /// More than a Pi has to give. It would fill the phone.
        case tooLarge
    }

    let address: PiAddress
    var folder = OfflineCopy.home
    /// How much all of it may be together, in bytes.
    var most = 300 << 20
    /// Ask the Pi for a path.
    let ask: @Sendable (String) async throws -> Answer

    /// Without these there is nothing to show.
    private static let needed = ["/", "/app.js", "/app.css", "/placeholder", "/models"]
    /// A Pi may do without these, or its version may not have them.
    private static let welcome = [
        "/photos", "/settings", "/manifest.webmanifest", "/logo.svg", "/microphone.svg", "/stripes.svg",
        "/stripes-yellow.svg", "/stripes-white.svg", "/icon-180.png",
    ]
    /// What can change while the Pi runs the same version. An older one does not have all of them.
    private static let changing = ["/own-presets", "/models", "/new-blocks"]
    /// How many are asked for at once. A small Pi has a pedal to look after too.
    private static let together = 3

    /// Bring the copy up to date. Says whether there was something new.
    @discardableResult
    func update() async throws -> Bool {
        let build = try await self.build()
        // These say whether anything changed. They come first, so that most of the time nothing else is asked for.
        var answers: [String: Answer] = [:]
        for path in Self.changing { answers[path] = try await get(path) }
        if let old = OfflineCopy(in: folder), old.about.address == address.url, old.about.build == build,
           old.about.format == OfflineCopy.format,
           Self.changing.allSatisfy({ old.file($0)?.data == answers[$0]?.data }) { return false }

        let new = folder.deletingLastPathComponent().appending(path: folder.lastPathComponent + "-new", directoryHint: .isDirectory)
        let files = FileManager.default
        try? files.removeItem(at: new)
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: new) }

        var kept: [String: OfflineCopy.About.File] = [:]
        var size = 0
        func count(_ answer: Answer) throws {
            size += answer.data.count
            if size > most { throw Problem.tooLarge }
        }
        func keep(_ path: String, _ answer: Answer) throws {
            let name = String(kept.count)
            try answer.data.write(to: new.appending(path: name))
            kept[OfflineCopy.plain(path)] = .init(name: name, type: answer.type)
        }

        let screens = (Self.needed + Self.welcome).filter { !Self.changing.contains($0) }
        try await each(screens) { path, answer in
            try count(answer)
            answers[path] = answer
        }
        for path in Self.needed where answers[path] == nil { throw Problem.refused(path, 404) }
        var (pictures, theirs) = (Set<String>(), Set<String>())
        func note(_ answer: Answer) {
            pictures.formUnion(Self.files("picture", in: answer.data))
            theirs.formUnion(Self.files("drawing", in: answer.data))
        }
        for (path, answer) in answers {
            try keep(path, answer)
            if path == "/placeholder" || Self.changing.contains(path) { note(answer) }
        }
        let gear = Self.gear(in: answers["/models"]!.data).map { "/models/\(Self.escaped($0))" }
        try await each(gear) { path, answer in
            try count(answer)
            try keep(path, answer)
            note(answer)
        }
        // Gear without a photo is shown with Line 6's own picture, which is not for copying. A photo needs its credits, and
        // Firewalker's own drawings do not.
        pictures.subtract(theirs)
        if answers["/photos"] == nil { pictures = pictures.filter { $0.hasSuffix(".svg") } }
        try await each(pictures.sorted().map { "/pictures/\(Self.escaped($0))" }) { path, answer in
            try count(answer)
            try keep(path, answer)
        }
        guard try await self.build() == build else { throw Problem.updated }

        let about = OfflineCopy.About(
            address: address.url, build: build, backedUp: answers["/own-presets"].flatMap { Self.backedUp($0.data) }, files: kept,
            format: OfflineCopy.format
        )
        try JSONEncoder().encode(about).write(to: new.appending(path: OfflineCopy.list))
        try Task.checkCancellation()
        // It can be had again from the Pi, so it does not belong in the phone's backups.
        var place = new
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try place.setResourceValues(values)
        if files.fileExists(atPath: folder.path) {
            _ = try files.replaceItemAt(folder, withItemAt: new, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: new, to: folder)
        }
        return true
    }

    private func build() async throws -> String {
        guard let answer = try await get("/build") else { throw Problem.refused("/build", 404) }
        return String(decoding: answer.data, as: UTF8.self)
    }

    /// `nil` if the Pi has nothing there. Anything else than an answer ends the copy.
    private func get(_ path: String) async throws -> Answer? {
        let answer = try await ask(path)
        switch answer.status {
        case 200: return answer
        case 404: return nil
        default: throw Problem.refused(path, answer.status)
        }
    }

    /// Ask for all of these, a few at a time.
    private func each(_ paths: [String], then: (String, Answer) throws -> Void) async throws {
        try await withThrowingTaskGroup(of: (String, Answer?).self) { group in
            var left = paths.makeIterator()
            func next() {
                guard let path = left.next() else { return }
                group.addTask { (path, try await get(path)) }
            }
            for _ in 0..<Self.together { next() }
            while let (path, answer) = try await group.next() {
                if let answer { try then(path, answer) }
                next()
            }
        }
    }

    /// As `encodeURIComponent` does it, which the screens use.
    static func escaped(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? text
    }

    static func gear(in models: Data) -> [String] {
        let list = (try? JSONSerialization.jsonObject(with: models)) as? [[String: Any]] ?? []
        return list.compactMap { $0["id"] as? String }
    }

    /// The files that are named as this somewhere in there. A `drawing` is Line 6's own. A `picture` is what shows, and can be
    /// the same.
    static func files(_ kind: String, in data: Data) -> Set<String> {
        var found = Set<String>()
        func look(_ thing: Any) {
            if let list = thing as? [Any] { list.forEach(look) }
            guard let object = thing as? [String: Any] else { return }
            for (key, value) in object {
                if key == kind, let file = value as? String { found.insert(file) } else { look(value) }
            }
        }
        if let all = try? JSONSerialization.jsonObject(with: data) { look(all) }
        return found
    }

    static func backedUp(_ presets: Data) -> Date? {
        let known = (try? JSONSerialization.jsonObject(with: presets)) as? [String: Any]
        return (known?["taken"] as? Double).map(Date.init(timeIntervalSince1970:))
    }
}

extension Copier {
    /// Copies from a real Pi.
    init(_ address: PiAddress, to folder: URL = OfflineCopy.home) {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.timeoutIntervalForRequest = 30
        settings.httpMaximumConnectionsPerHost = Self.together
        let session = URLSession(configuration: settings)
        self.init(address: address, folder: folder) { path in
            guard let url = URL(string: path, relativeTo: address.url) else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            request.setValue("1", forHTTPHeaderField: "X-Firewalker")
            Keys.add(to: &request, for: address)
            let (data, response) = try await session.data(for: request, delegate: Redirects())
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let type = response.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
            return Answer(status: response.statusCode, type: type, data: data)
        }
    }
}

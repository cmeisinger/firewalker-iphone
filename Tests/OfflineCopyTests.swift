import XCTest
@testable import Firewalker

final class OfflineCopyTests: XCTestCase {
    /// A pretend Pi. It answers 404 to what it does not have.
    private final class Pi: @unchecked Sendable {
        private let lock = NSLock()
        private var has: [String: (Int, String)]
        private var count = 0

        init(_ has: [String: String]) { self.has = has.mapValues { (200, $0) } }

        var asked: Int { lock.withLock { count } }

        func set(_ path: String, _ status: Int, _ text: String = "") { lock.withLock { has[path] = (status, text) } }

        /// Does something when a path is asked for.
        var onAsk: (String) throws -> Void = { _ in }

        func answer(_ path: String) throws -> Copier.Answer {
            try onAsk(path)
            let (status, text) = lock.withLock { count += 1; return has[path] ?? (404, "") }
            return .init(status: status, type: "text/plain", data: Data(text.utf8))
        }
    }

    private let address = PiAddress("test-pi.local")!
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "Offline")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    private func pi() -> Pi {
        Pi([
            "/": "page", "/app.js": "script", "/app.css": "style", "/build": "abc1234", "/placeholder": #"{"stored": []}"#,
            "/own-presets": #"{"taken": 1798760000, "stored": [{"blocks": [{"picture": "a b.jpg", "drawing": null}]}]}"#,
            "/models": #"[{"id": "57 Dynamic", "picture": "mic.svg", "drawing": "mic.png"}, {"id": "Amp/1", "drawing": "amp.png"}]"#,
            "/models/57%20Dynamic": "about 57", "/models/Amp%2F1": #"{"picture": "amp.png", "cabs": [{"picture": "cab.jpg"}]}"#,
            "/pictures/a%20b.jpg": "photo", "/pictures/mic.png": "theirs", "/pictures/amp.png": "theirs",
            "/pictures/mic.svg": "drawn", "/pictures/cab.jpg": "cab", "/photos": "[]",
        ])
    }

    private func copier(_ pi: Pi) -> Copier { Copier(address: address, folder: folder) { try pi.answer($0) } }

    private func text(_ path: String) -> String? {
        OfflineCopy(in: folder)?.file(path).map { String(decoding: $0.data, as: UTF8.self) }
    }

    func testAllOfItIsKept() async throws {
        XCTAssertNil(OfflineCopy(in: folder))
        let isNew = try await copier(pi()).update()
        XCTAssertTrue(isNew)
        let copy = try XCTUnwrap(OfflineCopy(in: folder))
        XCTAssertEqual(copy.about.address, address.url)
        XCTAssertEqual(copy.about.backedUp, Date(timeIntervalSince1970: 1_798_760_000))
        XCTAssertEqual(text("/"), "page")
        XCTAssertEqual(text("/models/57%20Dynamic"), "about 57")
        for (path, was) in ["/pictures/a%20b.jpg": "photo", "/pictures/mic.svg": "drawn", "/pictures/cab.jpg": "cab"] {
            XCTAssertEqual(text(path), was)
        }
        XCTAssertNil(text("/backups"))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    /// Whoever answers in the Pi's place could fill the phone. The copy from before stays then.
    func testTooMuchIsNotKept() async throws {
        let pi = pi()
        try await copier(pi).update()
        pi.set("/build", 200, "abc1235")
        pi.set("/pictures/cab.jpg", 200, String(repeating: "x", count: 5000))
        var copier = copier(pi)
        copier.most = 4000
        do {
            try await copier.update()
            XCTFail("all of it was kept")
        } catch { XCTAssertEqual(error as? Copier.Problem, .tooLarge) }
        XCTAssertEqual(text("/pictures/cab.jpg"), "cab")
        copier.most = 40000
        try await copier.update()
        XCTAssertEqual(text("/pictures/cab.jpg")?.count, 5000)
    }

    /// Line 6's own pictures stay on the Pi, also where they stand in for a photo. Photos need their credits.
    func testLine6sPicturesAreNotKept() async throws {
        let pi = pi()
        pi.onAsk = { if $0.hasSuffix(".png") && $0.hasPrefix("/pictures") { XCTFail("asked for \($0)") } }
        try await copier(pi).update()
        for path in ["/pictures/mic.png", "/pictures/amp.png"] { XCTAssertNil(text(path), path) }
        pi.set("/photos", 404)
        pi.set("/build", 200, "def5678")
        try await copier(pi).update()
        XCTAssertNil(text("/pictures/cab.jpg"))
        XCTAssertEqual(text("/pictures/mic.svg"), "drawn")
    }

    /// One from an older version of the app can have more in it than this one keeps.
    func testACopyFromAnOlderAppIsMadeAnew() async throws {
        let pi = pi()
        try await copier(pi).update()
        let list = folder.appending(path: OfflineCopy.list)
        var about = try XCTUnwrap(OfflineCopy(in: folder)).about
        about.format = nil
        try JSONEncoder().encode(about).write(to: list)
        XCTAssertNotNil(OfflineCopy(in: folder), "it can still be opened")
        let isNew = try await copier(pi).update()
        XCTAssertTrue(isNew)
        XCTAssertEqual(OfflineCopy(in: folder)?.about.format, OfflineCopy.format)
    }

    func testOnlyWhatIsNewIsFetched() async throws {
        let pi = pi()
        try await copier(pi).update()
        let before = pi.asked
        var isNew = try await copier(pi).update()
        XCTAssertFalse(isNew)
        XCTAssertEqual(pi.asked - before, 4)
        pi.set("/own-presets", 200, #"{"taken": 1798850000, "stored": []}"#)
        isNew = try await copier(pi).update()
        XCTAssertTrue(isNew)
        XCTAssertEqual(OfflineCopy(in: folder)?.about.backedUp, Date(timeIntervalSince1970: 1_798_850_000))
        XCTAssertNil(text("/pictures/a%20b.jpg"), "nothing shows it any more")
    }

    /// Firewalker gives these from a later version on. A copy from before the app knew them is made anew.
    func testNewBlocksAreAddedToAnOldCopy() async throws {
        let pi = pi()
        try await copier(pi).update()
        XCTAssertNil(text("/new-blocks"))
        pi.set("/new-blocks", 200, #"{"format": 1, "blocks": {"100": {"block": {"picture": "new.jpg"}}}}"#)
        pi.set("/pictures/new.jpg", 200, "new")
        let isNew = try await copier(pi).update()
        XCTAssertTrue(isNew)
        XCTAssertNotNil(text("/new-blocks"))
        XCTAssertEqual(text("/pictures/new.jpg"), "new")
    }

    /// Whatever goes wrong, the copy from before is still whole.
    func testHalfACopyIsNone() async throws {
        let first = pi()
        try await copier(first).update()
        let before = OfflineCopy(in: folder)?.about
        let lost = pi(), closed = pi(), updated = pi(), broken = pi()
        for pi in [lost, closed, updated, broken] { pi.set("/build", 200, "def5678") }
        lost.onAsk = { if $0.hasPrefix("/pictures") { throw URLError(.networkConnectionLost) } }
        closed.set("/models", 401)
        updated.onAsk = { [unowned updated] in if $0 == "/app.js" { updated.set("/build", 200, "0123456") } }
        broken.set("/app.js", 404)
        for (pi, name) in [(lost, "lost"), (closed, "closed"), (updated, "updated"), (broken, "broken")] {
            do {
                try await copier(pi).update()
                XCTFail("\(name) made a copy")
            } catch {}
            XCTAssertEqual(OfflineCopy(in: folder)?.about, before, name)
            XCTAssertEqual(text("/"), "page", name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path), ["Offline"])
        }
    }

    /// Versions up to 1.2.2 have no presets of somebody's own to give, and a new Pi has no backup yet.
    func testAPiWithoutPresetsOfItsOwn() async throws {
        let (old, new) = (pi(), pi())
        old.set("/own-presets", 404)
        try await copier(old).update()
        XCTAssertNil(OfflineCopy(in: folder)?.about.backedUp)
        XCTAssertNil(text("/own-presets"))
        let isNew = try await copier(old).update()
        XCTAssertFalse(isNew)
        new.set("/own-presets", 200, "null")
        try await copier(new).update()
        XCTAssertNil(OfflineCopy(in: folder)?.about.backedUp)
        XCTAssertEqual(text("/own-presets"), "null")
    }

    /// With Firewalker's own server, if `tools/test.sh` started one.
    func testACopyOfARealServer() async throws {
        guard let there = ProcessInfo.processInfo.environment["PI"] else { throw XCTSkip("tools/test.sh says where it is") }
        try await Copier(try XCTUnwrap(PiAddress(there)), to: folder).update()
        let copy = try XCTUnwrap(OfflineCopy(in: folder))
        XCTAssertEqual(copy.file("/")?.type, "text/html; charset=utf-8")
        let page = try XCTUnwrap(text("/"))
        for match in page.matches(of: /(?:src|href)="(\/[^"]+)"/) {
            XCTAssertNotNil(copy.file(String(match.1)), String(match.1))
        }
        let gear = Copier.gear(in: try XCTUnwrap(copy.file("/models")).data)
        XCTAssertFalse(gear.isEmpty)
        for id in gear { XCTAssertNotNil(copy.file("/models/\(Copier.escaped(id))"), id) }
        XCTAssertTrue(copy.about.files.keys.contains { $0.hasPrefix("/pictures/") })
    }
}

import XCTest
@testable import Firewalker

final class OfflineEditsTests: XCTestCase {
    private var edits = OfflineEdits()

    override func setUp() {
        edits.folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: edits.folder) }

    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: edits.folder.path)) ?? [] }

    func testTheyComeBackAsTheyWere() throws {
        XCTAssertNil(edits.kept())
        XCTAssertEqual(edits.count, 0)
        // A number that would be rounded, and letters that end a line in JavaScript.
        let some = #"{"format":1,"slots":{"3":{"stored":{"name":"Höhe \u2028 \"x\"","value":0.30000001192092896}}}}"#
        try edits.keep(some)
        XCTAssertEqual(edits.kept(), some)
        XCTAssertEqual(edits.count, 1)
        try edits.keep(#"{"format":1,"slots":{}}"#)
        XCTAssertEqual(edits.count, 0)
        XCTAssertEqual(files.sorted(), ["Earlier", "edits.json"])
    }

    private func slots() throws -> [String: Any] {
        let all = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(edits.kept()).utf8)) as? [String: Any]
        return try XCTUnwrap(all?["slots"] as? [String: Any])
    }

    /// The page comes from whoever answers, and could throw away what was not sent.
    func testAPageCannotPushOutWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        for turn in 0..<300 { // more than there is room for
            try edits.keep(#"{"format":1,"slots":{"5":{"stored":{"name":"Junk \#(turn)"}}}}"#)
            try edits.keep(#"{"format":1,"slots":{}}"#)
        }
        XCTAssertEqual(edits.count, 0)
        let mine = try XCTUnwrap(edits.earlierVersions().first { $0.slots == [3] })
        try edits.keep(#"{"format":1,"slots":{"8":{"stored":{}}}}"#)
        try edits.bringBack(mine)
        XCTAssertEqual(Set(try slots().keys), ["3", "8"])
        XCTAssertEqual(((try slots()["3"] as? [String: Any])?["stored"] as? [String: String])?["name"], "Mine")
        XCTAssertFalse(edits.earlierVersions().contains { $0.slots == [3] }, "it is there already")
        let all = try FileManager.default.contentsOfDirectory(atPath: edits.folder.appending(path: "Earlier").path)
        XCTAssertLessThanOrEqual(all.count, 410)
    }

    /// Nor by making the app open the Pi again and again.
    func testOpeningAgainDoesNotPushOutWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        for turn in 0..<25 {
            for slot in 10..<35 { try edits.keep(#"{"format":1,"slots":{"\#(slot)":{"stored":{"name":"Junk \#(turn)"}}}}"#) }
            try edits.open(for: pi, copied: nil)
        }
        XCTAssert(edits.earlierVersions().contains { $0.slots == [3] })
    }

    /// Those that are older than a month go, if there are enough others.
    func testOldVersionsGo() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        let earlier = edits.folder.appending(path: "Earlier", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        for day in 1...40 {
            let time = String(format: "%015.0f", (Date().timeIntervalSince1970 - Double(day) * 86400) * 1000)
            try Data(#"{"format":1,"slots":{"\#(day)":{}}}"#.utf8).write(to: earlier.appending(path: "\(time)-abcd-opened.json"))
        }
        try edits.keep(#"{"format":1,"slots":{"99":{}}}"#)
        try edits.open(for: pi, copied: nil)
        let slots = edits.earlierVersions().flatMap(\.slots)
        // The one of day 30 is a moment older than that by now. What is there now is not listed.
        XCTAssertEqual(slots.sorted(), Array(1...29))
    }

    /// Many within a short time make room, and neither the newest nor what is from another day does.
    func testTheNewestAlwaysFindsRoom() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        let earlier = edits.folder.appending(path: "Earlier", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        func put(_ slot: Int, ago seconds: Double) throws {
            let time = String(format: "%015.0f", (Date().timeIntervalSince1970 - seconds) * 1000)
            try Data(#"{"format":1,"slots":{"\#(slot)":{}}}"#.utf8).write(to: earlier.appending(path: "\(time)-abcd-opened.json"))
        }
        for day in 1...5 { try put(day, ago: Double(day) * 86400) }
        for at in 0..<200 { try put(1000 + at, ago: 3600 + Double(at) * 10) }
        try edits.keep(#"{"format":1,"slots":{"99":{}}}"#)
        try edits.open(for: pi, copied: nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: earlier.path).sorted()
        XCTAssertEqual(files.count, 200)
        XCTAssert(try String(contentsOf: earlier.appending(path: XCTUnwrap(files.last)), encoding: .utf8).contains(#""99""#))
        XCTAssertEqual(edits.earlierVersions().flatMap(\.slots).filter { $0 <= 5 }.sorted(), Array(1...5))
    }

    func testAnotherFormatDoesNotKeepThemAway() throws {
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.keep(#"{"format":99,"slots":{"4":{}}}"#)
        try edits.bringBack(XCTUnwrap(edits.earlierVersions().first))
        XCTAssertEqual(Array(try slots().keys), ["3"])
        XCTAssertEqual(edits.earlierVersions().map(\.slots), [[4]])
    }

    func testTooMuchIsRefused() throws {
        try edits.keep(#"{"format":1,"slots":{"3":{}}}"#)
        XCTAssertThrowsError(try edits.keep(#"{"format":1,"slots":{"4":"\#(String(repeating: "x", count: 21 << 20))"}}"#))
        XCTAssertEqual(edits.count, 1)
        XCTAssertNotNil(try slots()["3"])
    }

    /// Not a slot less, but another content.
    func testAPageCannotReplaceWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Junk"}}}}"#)
        try edits.bringBack(XCTUnwrap(edits.earlierVersions().first))
        XCTAssertEqual(((try slots()["3"] as? [String: Any])?["stored"] as? [String: String])?["name"], "Mine")
    }

    /// Changes for one pedal must not end up on another one.
    func testEachPedalHasItsOwn() throws {
        let (one, two) = (try XCTUnwrap(PiAddress("one.local")), try XCTUnwrap(PiAddress("two.local")))
        let secure = try XCTUnwrap(PiAddress("https://one.local"))
        let (mine, other) = (#"{"format":1,"slots":{"1":{"stored":{}}}}"#, #"{"format":1,"slots":{"2":{"stored":{}}}}"#)
        try edits.keep(mine) // from before the app noted whose they are
        XCTAssertNil(edits.another(than: one, copied: nil))
        XCTAssertEqual(edits.another(than: two, copied: one), one)
        try edits.open(for: one, copied: nil)
        XCTAssertNil(edits.another(than: secure, copied: nil))
        try edits.open(for: secure, copied: nil)
        XCTAssertEqual(edits.another(than: two, copied: two), secure)
        try edits.open(for: two, copied: nil)
        XCTAssertNil(edits.kept())
        XCTAssertEqual(edits.earlierVersions(), [])
        try edits.keep(other)
        XCTAssertNil(edits.another(than: secure, copied: nil), "its own are waiting, so it is known")
        try edits.open(for: secure, copied: nil)
        XCTAssertEqual(edits.kept(), mine)
        try edits.open(for: two, copied: nil)
        XCTAssertEqual(edits.kept(), other)
        // The same one under another address.
        let moved = try XCTUnwrap(PiAddress("192.168.1.20"))
        XCTAssertEqual(edits.another(than: moved, copied: nil), two)
        try edits.open(for: moved, copied: nil, isSame: true)
        XCTAssertEqual(edits.kept(), other)
        XCTAssertNil(edits.another(than: moved, copied: nil))
    }

    /// As while the device is locked.
    func testWhatCannotBeReadNowIsNotReplaced() throws {
        let (some, file) = (#"{"format":1,"slots":{"0":{}}}"#, edits.folder.appending(path: "edits.json"))
        try edits.keep(some)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertNil(edits.kept())
        XCTAssertThrowsError(try edits.keep(#"{"format":1,"slots":{}}"#))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(edits.kept(), some)
    }

    /// What was sent stays until the copy has it, but it is no change any more, unless there is something new.
    func testWhatWasSentDoesNotCount() throws {
        let sent = #""stored":{},"sent":{"fingerprint":"1f0c","at":1798790000,"before":null}"#
        try edits.keep(#"{"format":1,"slots":{"1":{"stored":{}},"2":{\#(sent)},"3":{\#(sent),"playing":{}}}}"#)
        XCTAssertEqual(edits.count, 2)
    }

    func testWhatIsNoneDoesNotReplaceThem() throws {
        let some = #"{"format":1,"slots":{"0":{}}}"#
        try edits.keep(some)
        for bad in ["", "null", "[]", #"{"format":1}"#, #"{"format":1,"slots":{"0""#] {
            XCTAssertThrowsError(try edits.keep(bad), bad)
        }
        XCTAssertEqual(edits.kept(), some)
    }

    func testWhatCannotBeReadIsPutAside() throws {
        try edits.keep(#"{"format":1,"slots":{"0":{}}}"#)
        try Data("half a fi".utf8).write(to: edits.folder.appending(path: "edits.json"))
        XCTAssertNil(edits.kept())
        try edits.keep(#"{"format":1,"slots":{"1":{}}}"#)
        XCTAssertEqual(files.count, 2)
        let aside = try XCTUnwrap(files.first { $0.hasPrefix("unreadable") })
        XCTAssertEqual(try String(contentsOf: edits.folder.appending(path: aside), encoding: .utf8), "half a fi")
    }

    /// A newer format is not for this version. It has to stay as it is.
    func testALaterFormatIsPassedOn() throws {
        let later = #"{"format":9,"slots":{"0":{}},"more":true}"#
        try edits.keep(later)
        XCTAssertEqual(edits.kept(), later)
    }

    /// A copy with the presets of a backup.
    private func copy(taken: Int, _ fingerprints: [String]) throws -> OfflineCopy {
        let folder = edits.folder.appending(path: "copy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["taken": taken, "fingerprints": fingerprints]).write(to: folder.appending(path: "0"))
        let about = OfflineCopy.About(address: URL(string: "http://test-pi.local")!, build: "abc1234", backedUp: nil,
                                      files: ["/own-presets": .init(name: "0", type: "application/json")])
        try JSONEncoder().encode(about).write(to: folder.appending(path: OfflineCopy.list))
        return try XCTUnwrap(OfflineCopy(in: folder))
    }

    /// What was sent stays until the copy has it. If the app ended in between, Offline would show the old preset.
    func testWhatWasSentStaysUntilTheCopyHasIt() throws {
        let sent = { (print: String) in #""stored":{"tempo":0.30000001192092896},"sent":{"fingerprint":"\#(print)","at":2000,"before":1000}"# }
        let all = #"{"format":1,"slots":{"0":{\#(sent("new"))},"1":{\#(sent("new")),"playing":{}},"2":{"stored":{}}}}"#
        try edits.keep(all)
        for (taken, prints) in [(1000, ["old", "old", "old"]), (1500, ["old", "old", "old"])] {
            edits.forgetSent(in: try copy(taken: taken, prints))
            XCTAssertEqual(edits.kept(), all, "\(taken)")
        }
        // The same preset is in a backup from before, or there is a later backup.
        for (taken, prints) in [(1000, ["new", "new", "old"]), (2001, ["old", "old", "old"])] {
            try edits.keep(all)
            edits.forgetSent(in: try copy(taken: taken, prints))
            XCTAssertEqual(try slots().keys.sorted(), ["1", "2"], "\(taken)")
            XCTAssertNil((try slots()["1"] as? [String: Any])?["sent"], "only what is not saved yet is left")
            XCTAssertEqual(edits.count, 2)
        }
    }

    /// Older versions of the app held what was sent in a file of its own.
    func testWhatAnOlderAppHeldIsTakenIn() throws {
        let held = #"{"stored":{"tempo":80},"sent":{"fingerprint":"new","at":2000,"before":1000}}"#
        try edits.keep(#"{"format":1,"slots":{"2":{"stored":{"tempo":90}}}}"#)
        let file = edits.folder.appending(path: "sent.json")
        try Data(#"{"format":1,"slots":{"1":\#(held),"2":\#(held)}}"#.utf8).write(to: file)
        edits.forgetSent(in: try copy(taken: 1000, ["old", "old", "old"]))
        XCTAssertEqual(try slots().keys.sorted(), ["1", "2"])
        XCTAssertEqual(((try slots()["2"] as? [String: Any])?["stored"] as? [String: Int])?["tempo"], 90, "the newer one wins")
        XCTAssertEqual(edits.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// The system ends the app if a link is asked for after the links are done.
    @MainActor
    func testNoLinkOpensAfterTheLast() throws {
        let links = LiveLinks(address: try XCTUnwrap(PiAddress("127.0.0.1:9"))) { _, _ in }
        links.finish()
        links.open(1, "/live")
    }
}

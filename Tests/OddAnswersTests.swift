import XCTest
import SwiftUI
@testable import Firewalker

/// Numbers and names that no Pi sends. None of them may end the app.
final class OddAnswersTests: XCTestCase {
    private func stored(_ value: String, options: String = #"["a","b"]"#) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(#"{"name":"n","tempo":120,"blocks":[{"id":1,"lane":0,"position":0,"name":"b","category":"amp","params":[{"id":1,"name":"p","value":\#(value),"options":\#(options)}]}],"snapshots":[]}"#.utf8))
    }
    func testAHugeValue() { let a = StoredPreset(stored("1e300"))!, b = StoredPreset(stored("1"))!; _ = b.changes(to: a) }
    func testAHugeTime() { _ = clock(1e300) }
    func testAHugeKnob() { _ = Knob(id: 0, name: "", value: 1e300, min: 0, max: 1, step: 1, unit: "", options: ["a"], text: nil).inWords(1e300) }
    func testAHugeClock() {
        let r = PiLink.read(Resources.self, Data(#"{"cores":[1],"clock":{"now":1e300,"limit":1,"highest":1},"memory":{"used":1,"spare":1,"free":1,"swap_used":0,"swap":0},"app_up":1}"#.utf8))!
        _ = r.facts
    }
    func testAnotherSlotBelowZero() {
        var book = SendingBook()
        let p = #"{"name":"n","tempo":120,"blocks":[],"snapshots":[]}"#, q = #"{"name":"m","tempo":120,"blocks":[],"snapshots":[]}"#
        book.read(#"{"format":1,"slots":{"3":{"base":\#(p),"stored":\#(q),"copied_from":null}}}"#)
        book.open()
        let reader = JSONDecoder(); reader.keyDecodingStrategy = .convertFromSnakeCase
        let reply = try! reader.decode(SendingBook.Reply.self, from: Data(#"{"answer":"ask","words":"w","why":"changed","now":{"name":"x","is_blank":false,"moved_to":-3}}"#.utf8))
        _ = book.take(reply, for: .init(slot: 3))
        book.settle()
        _ = book.state
    }
    private func pedal(_ preset: String) -> OfflinePedal? {
        OfflinePedal(own: Data(#"{"taken":1,"presets":[{"index":0,"label":"01A","name":"n","unused":false}],"stored":[\#(preset)]}"#.utf8), examples: nil,
                     new: NewBlocks(Data(#"{"format":1,"blocks":{}}"#.utf8)), edits: nil)
    }
    func testAForkFarAway() {
        let p = pedal(#"{"name":"n","tempo":120,"blocks":[{"id":1,"lane":1,"position":0,"name":"b","category":"amp","enabled":true,"params":[]}],"fork":{"split":0,"join":40000000},"snapshots":[]}"#)!
        let done = expectation(description: "spots")
        DispatchQueue.global().async { _ = p.state?.spots.count; done.fulfill() }
        wait(for: [done], timeout: 5)
    }
    func testEveryIdIsTaken() {
        let parts = (100...999).map { #"{"id":\#($0),"part_of":1,"lane":0,"position":0,"name":"b","category":"amp","enabled":true,"params":[]}"# }.joined(separator: ",")
        _ = pedal(#"{"name":"n","tempo":120,"blocks":[\#(parts)],"snapshots":[]}"#)!.state
    }
    /// The list of presets offline, with an edit in a slot that the copy does not have.
    @MainActor func testAnEditBesideTheCopy() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let own = #"{"taken":1,"presets":[{"index":0,"label":"01A","name":"n","unused":false}],"stored":[{"name":"n","tempo":120,"blocks":[],"snapshots":[]}]}"#
        try Data(own.utf8).write(to: home.appending(path: "0"))
        let about = OfflineCopy.About(address: URL(string: "http://127.0.0.1:9")!, build: "x", backedUp: .now, files: ["/own-presets": .init(name: "0", type: "")], format: 3)
        try JSONEncoder().encode(about).write(to: home.appending(path: OfflineCopy.list))
        let edits = OfflineEdits(folder: home.appending(path: "e"))
        try edits.keep(#"{"format":1,"slots":{"100":{"base":{"name":"n"},"stored":{"name":"m"}}}}"#)
        let link = try XCTUnwrap(OfflineLink(address: PiAddress("127.0.0.1:9")!, copy: OfflineCopy(in: home)!, edits: edits))
        link.start()
        let host = UIHostingController(rootView: LivePresetsView(link: link) { _ in })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        window.rootViewController = host; window.isHidden = false; host.view.layoutIfNeeded()
        RunLoop.main.run(until: .now + 1)
    }
    @MainActor func testAPresetBelowZero() {
        let link = PiLink(address: PiAddress("127.0.0.1:9")!)
        let live = LiveModel(link: link)
        link.take(#"{"type":"presets","presets":[{"index":-5,"label":"01A","name":"n","unused":false},{"index":1,"label":"01B","name":"n","unused":false},{"index":2,"label":"01C","name":"n","unused":false}]}"#)
        link.take(#"{"type":"state","device":"x","simulated":false,"released":false,"read_only":false,"epoch":1,"preset":-5,"edited":false,"comparing":false,"can_undo":false,"can_redo":false,"tries":[],"tempo":1,"snapshot":0,"snapshots":[],"blocks":[],"spots":[],"assignments":[],"footswitches":[]}"#)
        XCTAssertNotNil(live.preset)
        _ = live.neighbor(1)
    }
    @MainActor func testAForkTheWrongWayRound() {
        let p = pedal(#"{"name":"n","tempo":120,"blocks":[{"id":1,"lane":1,"position":0,"name":"b","category":"amp","enabled":true,"params":[]}],"fork":{"split":9,"join":3},"snapshots":[]}"#)!
        XCTAssertNotNil(p.state)
    }
    func testNamesStayInTheirFolder() {
        for name in ["../../x", "..", "a/../../b", "/etc/x", "", "x\u{202E}vaw.exe", "....//"] {
            let place = PiFiles.place(for: name)
            let root = FileManager.default.temporaryDirectory.standardizedFileURL.path
            XCTAssert(place.standardizedFileURL.path.hasPrefix(root), place.path)
            XCTAssertEqual(place.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path, root, name.debugDescription)
        }
    }
}

/// Another phone moves presets while somebody writes a note here.
final class NoteTests: XCTestCase {
    @MainActor
    func testANoteStaysWithItsPreset() async throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9")))
        let live = LiveModel(link: link)
        link.take(#"{"type":"presets","presets":[{"index":0,"label":"01A","name":"Clean","unused":false}]}"#)
        let clean = try XCTUnwrap(link.presets.first)
        link.take(#"{"type":"presets","presets":[{"index":0,"label":"01A","name":"Lead","unused":false}]}"#)
        let isKept = await live.note("for the first song", about: clean, insteadOf: "")
        XCTAssertFalse(isKept)
        XCTAssertTrue(link.message.hasPrefix("Something has changed in this slot"))
    }
}

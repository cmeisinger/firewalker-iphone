@testable import Firewalker
import XCTest

/// The phone in place of the pedal. The presets here are made up, as `/own-presets` would give them.
final class OfflinePedalTests: XCTestCase {
    private typealias Object = [String: Any]

    private func block(_ id: Int, _ name: String, at position: Int) -> Object {
        ["id": id, "part_of": NSNull(), "lane": 0, "position": position, "name": name, "based_on": NSNull(), "model": "M\(id)", "picture": NSNull(),
         "drawing": "drive.png", "category": "drive", "enabled": true,
         "params": [["id": 0, "name": "Gain", "value": 0.42, "min": 0, "max": 1, "step": 0.01, "unit": "", "options": [String](), "text": "4.2"]]]
    }

    private func preset(_ name: String, _ blocks: [Object], assignments: [Object] = [], isDamaged: Bool = false) -> Object {
        ["name": name, "tempo": 120, "blocks": blocks, "fork": NSNull(), "snapshot": 0, "assignments": assignments, "is_damaged": isDamaged,
         "snapshots": (1...4).map { ["name": "SNAPSHOT \($0)", "enabled": blocks.map { _ in true }] as Object },
         "footswitches": (1...8).map { ["number": $0, "name": NSNull(), "momentary": false, "color": 0] as Object }]
    }

    private func own(taken: Int = 1_798_760_000) throws -> Data {
        let moved: Object = ["block": 1, "param": 0, "controller": ["kind": "snapshots"]]
        let stored = [
            preset("Clean", [block(1, "Drive", at: 0), block(2, "Comp", at: 1)]), preset("Lead", [block(1, "Fuzz", at: 0)]),
            preset("New Preset", []), preset("Moved", [block(1, "Drive", at: 0)], assignments: [moved]), preset("Broken", [], isDamaged: true),
        ]
        let presets = stored.enumerated().map { at, preset in
            ["index": at, "label": "0\(at / 4 + 1)\(Array("ABCD")[at % 4])", "name": preset["name"]!, "unused": at == 2] as Object
        }
        return try JSONSerialization.data(withJSONObject: [
            "taken": taken, "presets": presets, "stored": stored, "fingerprints": stored.indices.map { "print\($0)" },
        ] as Object)
    }

    private func pedal(_ edits: String? = nil) throws -> OfflinePedal {
        try XCTUnwrap(OfflinePedal(own: own(), examples: nil, new: nil, edits: edits))
    }

    private func turn(_ value: Double, _ block: Int = 1) -> Object { ["block": block, "param": 0, "value": value] }
    private func text(_ edits: Object) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: edits), as: UTF8.self) }
    private func gain(_ pedal: OfflinePedal) -> Double? { pedal.state?.blocks.first?.params.first?.value }

    func testAChangeComesBackAfterTheAppIsEnded() throws {
        var pedal = try pedal()
        XCTAssertEqual(pedal.changed, [])
        XCTAssertNil(pedal.run("set_param", turn(0.6)))
        XCTAssertEqual(try XCTUnwrap(gain(pedal)), 0.6, accuracy: 1e-6)
        XCTAssertEqual(pedal.state?.edited, true)
        XCTAssertEqual(pedal.changed, [0])

        var again = try self.pedal(text(pedal.edits))
        XCTAssertEqual(try XCTUnwrap(gain(again)), 0.6, accuracy: 1e-6)
        XCTAssertEqual(again.state?.edited, true, "it was not saved")
        XCTAssertNil(again.run("save", [:]))
        XCTAssertEqual(again.state?.edited, false)
        let saved = try self.pedal(text(again.edits))
        XCTAssertEqual(saved.changed, [0])
        XCTAssertEqual(saved.deleted, [:])
    }

    /// The Pi goes by the ids, so a new block may not have one that the pedal or a cab can have, nor one that is taken.
    func testNewBlocksHaveIdsOfTheirOwn() {
        var one = OfflinePreset(all: preset("Clean", [block(1, "Drive", at: 0), block(101, "Comp", at: 2)]))
        one.reserved = [1, 100, 101, 1102]
        let ids = one.spots.map(\.id)
        XCTAssertFalse(ids.isEmpty)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.min(), 103, "100 was there before, 101 is there, and the cab of 102 was there")
        XCTAssert(ids.allSatisfy { (100...999).contains($0) })
    }

    /// After an edit was sent and before there is a newer backup, the next one begins with what was sent, with the same ids.
    func testTheNextEditBeginsWithWhatWasSent() throws {
        let sent = preset("Clean", [block(2, "Comp", at: 0), block(100, "Fuzz", at: 2)])
        let edits = ["version": 1, "slots": ["0": ["taken": 1_798_760_000, "fingerprint": "sent", "base": sent, "stored": sent, "copied_from": NSNull(),
                                                    "sent": ["fingerprint": "sent", "at": 1_798_760_500, "before": 1_798_760_000] as Object] as Object]] as Object
        var pedal = try pedal(text(edits))
        XCTAssertNil(pedal.run("set_param", turn(0.6, 2)))
        XCTAssertNil(pedal.run("save", [:]))
        let next = try XCTUnwrap((pedal.edits["slots"] as? Object)?["0"] as? Object)
        XCTAssertEqual(next["fingerprint"] as? String, "sent")
        XCTAssertEqual(OfflinePreset(all: try XCTUnwrap(next["base"] as? Object)).ids, [2, 100])
        XCTAssertEqual(OfflinePreset(all: try XCTUnwrap(next["stored"] as? Object)).ids, [2, 100])
    }

    func testWhatIsChangedBackIsNoChange() throws {
        var pedal = try pedal()
        XCTAssertNil(pedal.run("set_enabled", ["block": 1, "enabled": false]))
        XCTAssertEqual(pedal.changed, [0])
        XCTAssertNil(pedal.run("undo", [:]))
        XCTAssertEqual(pedal.state?.edited, false)
        XCTAssertEqual(pedal.changed, [])
        XCTAssertNil(pedal.run("redo", [:]))
        XCTAssertEqual(pedal.state?.blocks.first?.enabled, false)
    }

    func testPuttingBack() throws {
        var pedal = try pedal()
        XCTAssertNil(pedal.run("delete_preset", ["index": 1, "name": "Lead", "discard": false]))
        XCTAssertEqual(pedal.deleted, [1: "Lead"])
        XCTAssert(pedal.presets[1].unused)
        XCTAssertEqual(pedal.base(of: 1)?.name, "Lead")
        XCTAssertNil(pedal.run("put_back", ["index": 1]))
        XCTAssertEqual(pedal.presets[1].name, "Lead")
        XCTAssertEqual(pedal.changed, [])
    }

    func testWhatNeedsThePedal() throws {
        var pedal = try pedal()
        for type in ["tuner", "keep_try", "hear_version", "move_preset"] { XCTAssertEqual(pedal.run(type, [:]), "That needs the pedal.", type) }
        XCTAssertNil(pedal.run("select_preset", ["index": 3]))
        XCTAssertEqual(pedal.run("set_param", turn(0.6)), "Knobs that snapshots change need the pedal.")
        XCTAssertNil(pedal.run("select_preset", ["index": 4]))
        XCTAssert(pedal.isDamaged)
        XCTAssertNotNil(pedal.run("set_tempo", ["tempo": 90]))
        XCTAssertEqual(pedal.changed, [])
    }

    /// A later version of the app may have kept more than this one knows. Nothing of it may be lost.
    func testEditsOfALaterVersionAreLeftAlone() throws {
        var pedal = try pedal(#"{"format":99,"slots":{"0":{}}}"#)
        XCTAssert(pedal.isKeptByNewer)
        XCTAssertNil(pedal.run("set_param", turn(0.6)))
        XCTAssertFalse(pedal.keeps)
        XCTAssertEqual(pedal.edits["format"] as? Int, 99)
        XCTAssertEqual((pedal.edits["slots"] as? Object)?.count, 1)
    }

    func testWhatIsNoCopyIsNone() {
        for bad in [nil, Data(), Data("[]".utf8), Data(#"{"presets":[],"stored":[]}"#.utf8)] {
            XCTAssertNil(OfflinePedal(own: bad, examples: bad, new: nil, edits: nil))
        }
    }

    // MARK: In place of the connection

    @MainActor
    private func link(_ edits: OfflineEdits, own: Data?, marks: Marks) throws -> OfflineLink {
        let folder = edits.folder.appending(path: "copy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (data, name) = (try own ?? self.own(), own == nil ? "/own-presets" : "/placeholder")
        try data.write(to: folder.appending(path: "0"))
        let about = OfflineCopy.About(address: marks.address, build: "abc1234", backedUp: own == nil ? .now : nil,
                                      files: [name: .init(name: "0", type: "application/json")])
        try JSONEncoder().encode(about).write(to: folder.appending(path: OfflineCopy.list))
        return try XCTUnwrap(OfflineLink(
            address: XCTUnwrap(PiAddress("test-pi.local")), copy: XCTUnwrap(OfflineCopy(in: folder)), edits: edits, marks: marks
        ))
    }

    private func someEdits() -> OfflineEdits {
        var edits = OfflineEdits()
        edits.folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        addTeardownBlock { [edits] in try? FileManager.default.removeItem(at: edits.folder) }
        return edits
    }

    private var marks: Marks {
        Marks(address: URL(string: "http://test-pi.local")!, favorites: [0, 1], notes: [1: "Solo"], names: [0: "Another", 1: "Lead"], isNumbered: true)
    }

    @MainActor
    func testTheLinkShowsAndKeeps() async throws {
        let edits = someEdits()
        let link = try link(edits, own: nil, marks: marks)
        link.start()
        XCTAssert(link.isOffline && link.isPedalThere)
        XCTAssertEqual(link.presets.count, 5)
        XCTAssertEqual(link.state?.isNumbered, true)
        XCTAssertEqual(link.favorites, [1], "the other slot has another preset by now")
        XCTAssertEqual(link.notes, [1: "Solo"])

        // A knob waits a moment, and everything else does not.
        XCTAssert(link.send("set_param", turn(0.6)))
        XCTAssertNil(edits.kept())
        link.finish()
        XCTAssertEqual(edits.count, 1, "leaving loses nothing")
        let answer = await link.run("set_enabled", ["block": 1, "enabled": false])
        XCTAssertEqual(answer, .accepted)
        XCTAssertEqual(link.playing.value?.blocks.first?.enabled, false)
        let again = try pedal(edits.kept())
        XCTAssertEqual(again.state?.blocks.first?.enabled, false, "it is kept at once")

        let refused = await link.run("keep_try")
        XCTAssertEqual(refused, .refused("That needs the pedal."))
        let (saved, asked) = (await link.ask("/saved"), await link.ask("/backups"))
        XCTAssertNotNil(saved.flatMap { SavedVersion.read($0.0) })
        XCTAssertEqual(asked?.1.statusCode, 404)
    }

    /// The examples are for looking around, and are nobody's presets.
    @MainActor
    func testExamplesAreNotKept() async throws {
        let edits = someEdits()
        let link = try link(edits, own: try own(), marks: marks)
        link.start()
        XCTAssertEqual(link.state?.simulated, true)
        XCTAssertEqual(link.favorites, [])
        let answer = await link.run("set_enabled", ["block": 1, "enabled": false])
        XCTAssertEqual(answer, .accepted)
        link.finish()
        XCTAssertNil(edits.kept())
    }
}

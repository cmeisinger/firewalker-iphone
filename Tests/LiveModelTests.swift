@testable import Firewalker
import XCTest

final class LiveModelTests: XCTestCase {
    private func block(_ id: Int, _ name: String, _ position: Int, lane: Int = 0, isOn: Bool = true, gain: Double = 0.42,
                       text: String? = "4.2") -> Playing.Block {
        Playing.Block(id: id, lane: lane, position: position, name: name, category: "drive", enabled: isOn, params: [
            Knob(id: 0, name: "Gain", value: gain, min: 0, max: 1, step: 0.01, unit: "", options: [], text: text),
            Knob(id: 1, name: "Clip", value: 0, min: 0, max: 1, step: 1, unit: "", options: ["A", "B"]),
        ])
    }

    private func playing(_ blocks: [Playing.Block], epoch: Int = 1, preset: Int = 0, tempo: Double = 120, snapshot: Int = 0,
                         names: [String] = ["A", "B"], assignments: [Playing.Assignment] = []) -> Playing {
        Playing(epoch: epoch, preset: preset, edited: true, comparing: false, canUndo: false, canRedo: false, tries: [], tempo: tempo,
                snapshot: snapshot, snapshots: names, blocks: blocks, spots: [], assignments: assignments, footswitches: [])
    }

    private func saved(_ blocks: [Playing.Block], elsewhere: [SavedVersion.Elsewhere] = [],
                       assignments: [Playing.Assignment] = []) -> SavedVersion {
        SavedVersion(tempo: 120, snapshot: 0, snapshots: ["A", "B"], blocks: blocks, assignments: assignments, footswitches: [],
                     elsewhere: elsewhere)
    }

    private func words(_ saved: SavedVersion, _ now: Playing) -> [String] {
        saved.changes(to: now, asLine6: false).map { "\($0.what): \($0.how.map(\.spoken).joined(separator: ", "))" }
    }

    func testWhatIsNotSaved() throws {
        let old = saved([block(1, "Drive", 0), block(2, "Comp", 1)])
        XCTAssertEqual(words(old, playing([block(1, "Drive", 0), block(2, "Comp", 1)])), [])
        XCTAssertEqual(
            words(old, playing([block(1, "Drive", 0, isOn: false, gain: 0.58, text: "5.8"), block(2, "Comp", 1, gain: 0.3, text: nil)],
                               tempo: 98.5, names: ["A", "Solo"])),
            ["Tempo: from 120 to 98.5", "Drive: Switch from on to off, Gain from 4.2 to 5.8", "Comp: Gain turned down",
             "Snapshot 2: from B to Solo"]
        )
        // The pedal numbers them anew when one is moved.
        XCTAssertEqual(words(old, playing([block(1, "Comp", 0), block(2, "Drive", 1)])), ["Blocks: in other places"])
        XCTAssertEqual(words(old, playing([block(1, "Drive", 0), block(5, "New", 4)])), ["New: added", "Comp: removed"])
        XCTAssertEqual(words(old, playing([block(1, "Drive", 0), block(2, "Comp", 1, lane: 1)])), ["Blocks: now on two paths"])
    }

    /// Undo and A/B bring another amp, and its knobs are to stay in front.
    func testFindingTheOpenBlockAgain() {
        let (old, other) = (block(3, "Deluxe", 1), block(4, "Comp", 0))
        XCTAssertEqual(LiveModel.find(old, of: 2, in: [other, block(9, "Deluxe", 2)]), 9, "moved, with another number")
        XCTAssertEqual(LiveModel.find(old, of: 2, in: [other, block(8, "Plexi", 1)]), 8, "another one in its place")
        XCTAssertNil(LiveModel.find(old, of: 2, in: [other, block(8, "Plexi", 1, lane: 1)]), "that is on the other path")
        XCTAssertNil(LiveModel.find(old, of: 3, in: [other, block(8, "Plexi", 1)]), "it was removed, and that one is its neighbor")
    }

    /// A turned knob must not draw the whole page anew, and anything else must.
    func testWhatIsNewBesideTheKnobs() {
        let old = playing([block(1, "Drive", 0), block(2, "Comp", 1)])
        XCTAssertTrue(playing([block(1, "Drive", 0, gain: 0.9, text: "9.0"), block(2, "Comp", 1)]).isSame(butForKnobs: old))
        XCTAssertFalse(old.isSame(butForKnobs: nil))
        XCTAssertFalse(playing([block(1, "Drive", 0, isOn: false), block(2, "Comp", 1)]).isSame(butForKnobs: old))
        XCTAssertFalse(playing([block(1, "Other", 0), block(2, "Comp", 1)]).isSame(butForKnobs: old))
        XCTAssertFalse(playing([block(1, "Drive", 0)]).isSame(butForKnobs: old))
        XCTAssertFalse(playing([block(1, "Drive", 0), block(2, "Comp", 1)], tempo: 98).isSame(butForKnobs: old))
        XCTAssertFalse(playing([block(1, "Drive", 0), block(2, "Comp", 1)], snapshot: 1).isSame(butForKnobs: old))
    }

    func testOtherSnapshots() throws {
        let data = Data(#"{"snapshot":1,"switched":[[2,true]],"has_more":false}"#.utf8)
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        let other = try reader.decode(SavedVersion.Elsewhere.self, from: data)
        let blocks = [block(1, "Drive", 0), block(2, "Comp", 1)]
        XCTAssertEqual(words(saved(blocks, elsewhere: [other]), playing(blocks)), ["In snapshot 2: Comp on"])
        XCTAssertEqual(words(saved(blocks, elsewhere: [other]), playing(blocks, snapshot: 1)), [], "that one plays")
        // A knob that is another one in each snapshot was not changed by choosing one.
        let assigned = [Playing.Assignment(block: 1, param: 0, controller: .init(kind: "snapshots"))]
        let now = playing([block(1, "Drive", 0, gain: 0.9, text: "9.0"), blocks[1]], snapshot: 1, assignments: assigned)
        let old = saved(blocks, assignments: assigned)
        XCTAssertEqual(words(old, now), [])
        XCTAssert(old.note(for: now, isEmpty: true).contains("not compared here"))
    }

    /// Somebody taps Next faster than the pedal loads.
    func testStepping() {
        let start = Date(timeIntervalSince1970: 100)
        let at = { (epoch: Int, preset: Int) in self.playing([], epoch: epoch, preset: preset) }
        var steps = Steps()
        XCTAssert(steps.want(1, now: at(1, 0), at: start))
        XCTAssertFalse(steps.want(2, now: at(1, 0), at: start + 0.2), "it is still loading")
        XCTAssertFalse(steps.want(3, now: at(1, 0), at: start + 0.3))
        XCTAssertNil(steps.hear(at(1, 0), at: start + 0.4))
        XCTAssertNil(steps.hear(at(2, 0), at: start + 0.5), "it loads, and has not said which one")
        XCTAssertEqual(steps.hear(at(3, 1), at: start + 0.6), 3, "past the one in between")
        XCTAssertNil(steps.to)

        XCTAssert(steps.want(4, now: at(3, 3), at: start + 1))
        XCTAssertFalse(steps.want(5, now: at(3, 3), at: start + 1.1))
        XCTAssertNil(steps.hear(at(4, 9), at: start + 1.2), "somebody else chose another one")
        XCTAssertNil(steps.to)

        XCTAssert(steps.want(4, now: at(4, 9), at: start + 2))
        XCTAssert(steps.want(5, now: at(4, 9), at: start + 8), "the pedal never answered")
    }

    func testTappingTheTempo() {
        let start = Date(timeIntervalSince1970: 100)
        var taps = LiveModel.taps([], and: start)
        XCTAssertNil(LiveModel.tempo(of: taps))
        for beat in 1...6 { taps = LiveModel.taps(taps, and: start + Double(beat) * 0.5) }
        XCTAssertEqual(taps.count, 5)
        XCTAssertEqual(LiveModel.tempo(of: taps), 120)
        taps = LiveModel.taps(taps, and: start + 20)
        XCTAssertNil(LiveModel.tempo(of: taps), "after a rest it begins again")
        XCTAssertEqual(LiveModel.tempo(of: [start, start + 0.01]), 240)
    }
}

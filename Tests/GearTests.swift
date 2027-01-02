@testable import Firewalker
import XCTest

final class GearTests: XCTestCase {
    private func gear(_ name: String, _ basedOn: String? = nil, _ category: String = "Amp", ways: [String] = ["With cab", "Amp only"]) -> Gear {
        Gear(id: name, category: category, kind: category.lowercased(), subtypes: ["Guitar"], name: name, basedOn: basedOn,
             choices: ways.enumerated().map { .init(label: $1, model: $0, cab: $1 == "With cab" ? 9 : nil) })
    }

    private func block(_ id: Int, _ name: String, _ position: Int, lane: Int = 0) -> Playing.Block {
        Playing.Block(id: id, lane: lane, position: position, name: name, category: "drive", enabled: true, params: [])
    }

    private func playing(_ blocks: [Playing.Block], spots: [Playing.Spot] = [], fork: Playing.Fork? = nil) -> Playing {
        Playing(epoch: 1, preset: 0, edited: true, comparing: false, canUndo: false, canRedo: false, tries: [], tempo: 120, snapshot: 0,
                snapshots: [], blocks: blocks, spots: spots, fork: fork, assignments: [], footswitches: [])
    }

    private let one = [(1, "A", 0), (2, "B", 1), (3, "C", 2)]

    func testFinding() {
        XCTAssert(GearBook.has("Electro-Harmonix Ram’s Head Big Muff", "rams muff"))
        XCTAssert(GearBook.has("Vox AC-30", "ac30"))
        XCTAssert(GearBook.has("Ibanez TS808", "ts-808"))
        XCTAssert(GearBook.has("Röck", "rock"))
        XCTAssertFalse(GearBook.has("Vox AC-30", "ac15"))
        let all = [gear("Zed", "Alpha"), gear("Able", "Zulu"), gear("Chorus", nil, "Modulation", ways: ["Stereo", "Mono"])]
        XCTAssertEqual(GearBook.groups(all, asLine6: false).map { $0.gear.map(\.name) }, [["Zed", "Able"], ["Chorus"]])
        XCTAssertEqual(GearBook.groups(all, category: "Amp", asLine6: true).map { $0.gear.map(\.name) }, [["Able", "Zed"]])
        XCTAssertEqual(GearBook.groups(all, find: "zulu", asLine6: true).flatMap(\.gear).map(\.name), ["Able"])
        XCTAssertEqual(GearBook.ways(all), [["With cab", "Amp only"], ["Stereo", "Mono"]])
        XCTAssertEqual(all[0].choice(["Amp only"])?.model, 1)
        XCTAssertEqual(all[2].choice(["Amp only"])?.label, "Stereo", "it has no such way")
    }

    func testWhereToAdd() {
        let now = playing(one.map { block($0, $1, $2) }, spots: [.init(id: 7, lane: 0, position: 7)])
        XCTAssertEqual(now.places(asLine6: false).map(\.words), ["At the start", "After A", "After B", "After C"])
        XCTAssertEqual(now.places(asLine6: false).map(\.before), [1, 2, 3, nil])
        XCTAssertEqual(playing([]).places(asLine6: false), [], "nothing is free")
        XCTAssertEqual(playing([], spots: [.init(id: 0, lane: 0, position: 0)]).places(asLine6: false).map(\.words), ["At the start"])

        // Where it went, and whether that is where it was wanted.
        let place = now.places(asLine6: false)[1]
        let right = playing([block(1, "A", 0), block(2, "New", 1), block(3, "B", 2), block(4, "C", 3)])
        XCTAssert(LiveModel.added(at: place, to: now.wholeBlocks, in: right) == (2, true))
        let atTheEnd = playing(one.map { block($0, $1, $2) } + [block(7, "New", 7)])
        XCTAssert(LiveModel.added(at: place, to: now.wholeBlocks, in: atTheEnd) == (7, false))
        XCTAssertNil(LiveModel.added(at: place, to: now.wholeBlocks, in: now).id, "it is not there yet")
    }

    func testWhereToMove() {
        let now = playing(one.map { block($0, $1, $2) }, spots: [.init(id: 7, lane: 0, position: 7)])
        XCTAssertEqual(now.targets(for: 1, asLine6: false).map(\.to), [2, 3])
        XCTAssertEqual(now.targets(for: 2, asLine6: false).map(\.words), ["First", "After C"])
        XCTAssertEqual(now.targets(for: 3, asLine6: false).map(\.before), [1, 2])
        XCTAssertEqual(now.targets(for: 9, asLine6: false), [])
    }

    private var forked: Playing {
        playing([block(1, "A", 0), block(2, "B", 2), block(3, "C", 5), block(4, "D", 2, lane: 1)],
                spots: [.init(id: 12, lane: 1, position: 3), .init(id: 5, lane: 0, position: 3)], fork: .init(split: 1, join: 4))
    }

    func testTwoPaths() {
        let now = forked
        XCTAssertEqual(now.wholeBlocks.map(\.name), ["A", "B", "D", "C"])
        XCTAssertEqual(now.parts.second.map(\.name), ["D"])
        XCTAssertEqual(now.places(asLine6: false).map(\.words), ["On path 1, after B", "On path 2, after D"])
        XCTAssertEqual(now.usualPlace(asLine6: false)?.spot, 5, "nobody expects it on the second path")
        XCTAssertEqual(now.targets(for: 4, asLine6: false).map(\.to), [5])
        XCTAssertEqual(now.targets(for: 1, asLine6: false).map(\.to), [2, 3, 12])

        var paths = Paths(now)
        XCTAssertEqual(paths.json["second"] as? [Int], [4])
        XCTAssertEqual(paths.json["split"] as? Int, 1)
        XCTAssertEqual(paths.json["join"] as? Int, 2)
        XCTAssertEqual(paths.beside.map(\.name), ["B"])
        paths.change(4)
        XCTAssertEqual(paths.json["second"] as? [Int], [])
        XCTAssertEqual(paths.json["join"] as? Int, 0)
    }

    func testDividing() {
        var paths = Paths(playing(one.map { block($0, $1, $2) }))
        paths.change(3)
        XCTAssertEqual(paths.beside.map(\.name), ["B"], "beside the one before it")
        paths.change(2)
        XCTAssertEqual(paths.beside.map(\.name), [])
        XCTAssertEqual(paths.json["split"] as? Int, 1)
        XCTAssertEqual(paths.json["join"] as? Int, 1)
        paths.setSplit(nil)
        XCTAssertEqual(paths.beside.map(\.name), ["A"])
        paths = Paths(playing(one.map { block($0, $1, $2) }))
        paths.change(1)
        XCTAssertEqual(paths.beside.map(\.name), ["B"], "the first one is beside the one after it")
        paths.setJoin(nil)
        XCTAssertEqual(paths.beside.map(\.name), [])
    }

    func testKeeping() throws {
        var amp = block(1, "WhoWatt 100", 0)
        amp.params = [Knob(id: 0, name: "Drive", value: 0.5, min: 0, max: 1, step: 0.01, unit: "", options: [])]
        var cab = block(2, "4x12", 0)
        (cab.partOf, cab.model) = (1, "HD2_Cab4x12")
        cab.params = [Knob(id: 3, name: "Distance", value: 1, min: 1, max: 12, step: 0.5, unit: "", options: [])]
        let kept = KeptBlock(name: "Mine", block: amp, cab: cab)
        XCTAssertEqual(kept.cab, "HD2_Cab4x12")
        XCTAssertEqual(kept.knobs.map(\.isOnCab), [false, true])
        let data = try JSONSerialization.data(withJSONObject: kept.json)
        XCTAssertEqual(try JSONDecoder().decode(KeptBlock.self, from: data), kept)
        XCTAssert(KeptBlock(name: "Mine", block: amp, cab: nil).json["cab"] is NSNull, "the Pi wants to be told that there is none")
    }

    func testSurprise() {
        var bass = gear("Bass amp"); bass.subtypes = ["Bass"]
        let all = [gear("Old amp"), gear("New amp"), bass, gear("Hall", nil, "Reverb", ways: ["Mono", "Stereo"]),
                   gear("Fuzz", nil, "Drive", ways: ["Stereo", "Mono"])]
        var amp = block(2, "Old amp", 1)
        amp.category = "amp"
        let now = playing([block(1, "Delay", 0), amp].map { var one = $0; if one.name == "Delay" { one.category = "delay" }; return one })
        let new = Surprise(now, all) { $0.first }
        XCTAssertEqual(new.chosen.map(\.name), ["New amp", "Hall", "Fuzz"], "not the same again, and none for a bass")
        XCTAssertEqual(new.parts, [
            .init(block: 2, model: 1), // without a cab, as before
            .init(model: 1), // in stereo, at the end
            .init(before: 2, model: 1), // in mono, right before the amp
        ])
        XCTAssertEqual(Surprise(now, []).parts, [])
        XCTAssert(new.parts[1].json["before"] is NSNull, "it is sent, as the Pi wants it")
    }

    func testChangesInShort() {
        let change = { (what: String) in SendingState.Change(what: what, how: [.init(name: "Gain", old: "1.0", new: "2.0")]) }
        XCTAssertEqual(Comparison.inShort([change("A")]), "A: Gain 1.0 → 2.0")
        XCTAssertEqual(Comparison.inShort(["A", "B", "C", "D"].map(change)), "A: Gain 1.0 → 2.0; B: Gain 1.0 → 2.0; and 2 more")
        XCTAssertEqual(Comparison.inShort([.init(what: "Something", how: [])]), "Something")
    }
}

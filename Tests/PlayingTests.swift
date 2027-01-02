@testable import Firewalker
import XCTest

final class PlayingTests: XCTestCase {
    private func knob(_ min: Double, _ max: Double, _ step: Double, unit: String = "", name: String = "Gain", options: [String] = [],
                      value: Double = 0, text: String? = nil) -> Knob {
        Knob(id: 0, name: name, value: value, min: min, max: max, step: step, unit: unit, options: options, text: text)
    }

    /// As in Firewalker's guide, with a field that this app does not know.
    func testReading() throws {
        let playing = try XCTUnwrap(Playing.read(Data("""
        {"type":"state","device":"HX Stomp XL","epoch":2,"preset":0,"edited":false,"comparing":false,"can_undo":true,"can_redo":false,
         "version":null,"tries":[1],"trying":null,"tempo":120.0,"snapshot":0,"snapshots":["SNAPSHOT 1","Solo"],"new":{"a":1},
         "blocks":[
          {"id":4,"part_of":null,"lane":0,"position":3,"name":"Amp","based_on":null,"model":"M","picture":null,"drawing":null,
           "category":"amp","enabled":true,"params":[]},
          {"id":5,"part_of":4,"lane":0,"position":3,"name":"Cab","based_on":null,"model":"C","picture":null,"drawing":null,
           "category":"cab","enabled":true,"params":[]},
          {"id":1,"part_of":null,"lane":0,"position":0,"name":"Minotaur","based_on":"Klon Centaur","model":"HD2_DistMinotaur",
           "picture":"klon.jpg","drawing":"drive.png","category":"drive","enabled":true,"params":[{"id":0,"name":"Gain","value":0.42,
           "min":0.0,"max":1.0,"step":0.01,"unit":"","options":[],"text":"4.2"}]}],
         "spots":[{"id":7,"lane":0,"position":12}],"fork":{"split":0,"join":3},
         "assignments":[{"block":1,"param":0,"controller":{"kind":"pedal","number":1},
          "travel":{"min":0.0,"max":1.0,"min_text":"0.0","max_text":"10.0"}},
          {"block":1,"param":null,"controller":{"kind":"snapshots"},"travel":null}],
         "footswitches":[{"number":3,"name":"Lead","momentary":true,"color":2}],"unsaved":{"index":3,"name":"S","taken":5}}
        """.utf8)))
        XCTAssertEqual(playing.wholeBlocks.map(\.id), [1, 4])
        XCTAssertEqual(playing.cab(of: playing.wholeBlocks[1])?.id, 5)
        XCTAssertEqual(playing.wholeBlocks[0].title(asLine6: false), "Klon Centaur")
        XCTAssertEqual(playing.wholeBlocks[0].title(asLine6: true), "Minotaur")
        XCTAssertEqual(playing.movers(of: 1, 0).map(\.inShort), ["EXP 1"])
        XCTAssertEqual(playing.movers(of: 1, nil).map(\.inShort), ["Snapshots"])
        XCTAssertEqual([0, 1, 2].map(playing.ownName), ["", "Solo", ""])
        XCTAssertEqual(playing.assignments[0].travel?.maxText, "10.0")
    }

    func testTurning() {
        let gain = knob(0, 1, 0.01, value: 0.42, text: "4.2")
        XCTAssertEqual(gain.value(at: 0.5), 0.5)
        XCTAssertEqual(gain.value(at: 7), 1)
        XCTAssertEqual(gain.value(1, from: 0.42), 0.43)
        XCTAssertEqual(gain.value(-10, from: 0.05), 0)
        XCTAssertEqual(gain.inWords(0.42), "4.2")
        let cut = knob(20, 20000, 1, unit: "Hz")
        XCTAssertEqual(cut.place(of: 632), 0.5, accuracy: 0.001)
        XCTAssertEqual(cut.value(at: 0.5), 632)
        XCTAssertEqual(cut.value(at: cut.place(of: 440)), 440)
        XCTAssertEqual(cut.inWords(440), "440 Hz")
        XCTAssertEqual(knob(0, 100, 0.5, unit: "%").inWords(12.5), "12.5%")
        XCTAssertEqual(knob(1, 1, 0).place(of: 1), 0, "one that cannot move")
    }

    func testChoosing() {
        XCTAssertEqual(knob(0, 2, 1, name: "Mic", options: ["87 Cond", "7 Dyn", "57 Dyn"]).choices.map(\.at), [1, 2, 0])
        XCTAssertEqual(knob(0, 1, 1, name: "Sync", options: ["1/4", "1/16"]).choices.map(\.at), [0, 1])
        XCTAssertEqual(knob(0, 1, 1, options: ["Off", "On"]).inWords(1), "On")
    }

    func testThePace() {
        let start = Date(timeIntervalSince1970: 100)
        let turn = { (param: Int, value: Double) in KnobPace.Turn(epoch: 1, block: 0, param: param, value: value) }
        var pace = KnobPace()
        pace.add(turn(0, 0.1))
        XCTAssertEqual(pace.next(at: start, epoch: 1), turn(0, 0.1), "the first one goes at once")
        for value in [0.2, 0.3, 0.4] { pace.add(turn(0, value)) }
        pace.add(turn(1, 0.9))
        XCTAssertNil(pace.next(at: start + 0.03, epoch: 1))
        XCTAssertEqual(pace.next(at: start + 0.05, epoch: 1), turn(0, 0.4), "only the last value")
        XCTAssertNil(pace.next(at: start + 0.06, epoch: 1), "the pace is that of all knobs")
        XCTAssertEqual(pace.next(at: start + 0.1, epoch: 1), turn(1, 0.9))
        XCTAssert(pace.isEmpty)
        pace.add(turn(0, 0.5))
        XCTAssertNil(pace.next(at: start + 1, epoch: 2), "another preset was loaded")
        XCTAssert(pace.isEmpty)
    }
}

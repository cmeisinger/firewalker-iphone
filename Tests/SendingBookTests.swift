@testable import Firewalker
import XCTest

/// The rules of sending what was changed offline. They are those of Firewalker's page.
final class SendingBookTests: XCTestCase {
    /// A preset with an amp, its cab and an effect. `gain` is as it is stored, and the Pi only knows how it writes 0.42.
    private func preset(
        _ name: String = "Clean", gain: Double = 0.42, isOn: [Bool] = [true, true], tempo: Double = 120, drive: String = "Minotaur",
        position: Int = 0, blocks: Bool = true
    ) -> [String: Any] {
        func block(_ id: Int, _ name: String, _ partOf: Any, _ at: Int, _ params: [[String: Any]]) -> [String: Any] {
            ["id": id, "part_of": partOf, "lane": 0, "position": at, "name": name, "based_on": name == "Minotaur" ? "Klon Centaur" : NSNull(),
             "model": "HD2_\(name)", "category": name, "enabled": true, "params": params]
        }
        func knob(_ id: Int, _ name: String, _ value: Double, _ text: Any, _ options: [String] = []) -> [String: Any] {
            ["id": id, "name": name, "value": value, "min": 0, "max": 1, "step": 0.01, "unit": "", "options": options, "text": text]
        }
        let chain = [
            block(1, drive, NSNull(), position, [knob(0, "Gain", gain, gain == 0.42 ? "4.2" : NSNull()), knob(1, "Clip", 1, NSNull(), ["A", "B"])]),
            block(2, "Amp", NSNull(), 2, []), block(3, "Cab", 2, 2, []),
        ]
        let snapshots = isOn.enumerated().map { ["name": "S\($0 + 1)", "enabled": blocks ? [$1, true, true] : []] as [String: Any] }
        return ["name": name, "tempo": tempo, "blocks": blocks ? chain : [], "fork": NSNull(), "snapshots": snapshots, "snapshot": 0,
                "assignments": [], "footswitches": [], "is_damaged": false, "later": 7]
    }

    private var empty: [String: Any] { preset("New Preset", blocks: false) }

    private func edit(_ base: [String: Any], _ stored: [String: Any], _ more: [String: Any] = [:]) -> [String: Any] {
        ["taken": 5, "fingerprint": "f", "base": base, "stored": stored, "copied_from": NSNull()].merging(more) { $1 }
    }

    private func book(_ slots: [Int: [String: Any]]) throws -> SendingBook {
        var book = SendingBook()
        let all: [String: Any] = ["format": 1, "slots": Dictionary(uniqueKeysWithValues: slots.map { (String($0), $1) })]
        book.read(String(decoding: try JSONSerialization.data(withJSONObject: all), as: UTF8.self))
        book.presets = (0..<8).map {
            PresetEntry(index: $0, label: "0\($0 / 4 + 1)\("ABCD".map(String.init)[$0 % 4])", name: "P\($0)", unused: $0 > 4)
        }
        book.isConnected = true
        book.open()
        return book
    }

    private func reply(_ json: String) throws -> SendingBook.Reply {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try reader.decode(SendingBook.Reply.self, from: Data(json.utf8))
    }

    private func done(_ words: String = "Done.") throws -> SendingBook.Reply {
        try reply(#"{"answer":"done","fingerprint":"n","at":9,"words":"\#(words)"}"#)
    }

    private func ask(_ why: String, isBlank: Bool = false) throws -> SendingBook.Reply {
        try reply("""
        {"answer":"ask","why":"\(why)","words":"01A changed.","now":{"name":"Other","fingerprint":"o","is_blank":\(isBlank),"moved_to":3}}
        """)
    }

    private func row(_ book: SendingBook, _ slot: Int) throws -> SendingState.Row {
        try XCTUnwrap(book.state.sections.flatMap(\.rows).first { $0.slot == slot })
    }

    private func groups(_ book: SendingBook) -> [SendingState.Group: [Int]] {
        Dictionary(uniqueKeysWithValues: book.state.sections.map { ($0.group, $0.rows.map(\.slot)) })
    }

    func testWhatIsDifferent() throws {
        let old = try XCTUnwrap(StoredPreset(preset(isOn: [true, true, false])))
        let new = try XCTUnwrap(StoredPreset(preset(gain: 0.58, isOn: [false, true, true], tempo: 98.5)))
        let turned = StoredPreset.Turned(model: "HD2_Minotaur", id: 0, value: 0.58)
        XCTAssert(new.unwritten.contains(turned))
        let how: [SendingState.How] = [
            .init(name: "Switch in snapshot 3", old: "off", new: "on"), .init(name: "Switch in snapshot 1", old: "on", new: "off"),
        ]
        let tempo = SendingState.Change(what: "Tempo", how: [.init(old: "120", new: "98.5")])
        // Without the Pi's words, the mere number would say something else than 4.2.
        XCTAssertEqual(old.changes(to: new), [tempo, .init(what: "Klon Centaur", how: how + [.init(name: "Gain", new: "turned up")])])
        XCTAssertEqual(
            old.changes(to: new, asWritten: [turned: "5.8"], asLine6: true),
            [tempo, .init(what: "Minotaur", how: how + [.init(name: "Gain", old: "4.2", new: "5.8")])]
        )
        XCTAssertEqual(old.changes(to: old), [])
        let all = try XCTUnwrap(StoredPreset(preset(isOn: [false, false])))
        XCTAssertEqual(try XCTUnwrap(StoredPreset(preset())).changes(to: all).first?.how, [.init(name: "Switch", old: "on", new: "off")])
        let other = try XCTUnwrap(StoredPreset(preset(isOn: [true, true, false], drive: "Screamer")))
        XCTAssertEqual(old.changes(to: other).map(\.what), ["Screamer", "Klon Centaur"])
        XCTAssertEqual(old.changes(to: other).flatMap(\.how).map(\.new), ["added", "removed"])
    }

    func testWhatCountsAsTheSame() throws {
        let one = preset()
        var other = one
        var blocks = try XCTUnwrap(other["blocks"] as? [[String: Any]])
        blocks[0]["enabled"] = false // the snapshots say it
        other["blocks"] = blocks
        let assigned: [[String: Any]] = [1, 2].map { ["block": $0, "param": NSNull(), "controller": ["kind": "footswitch", "number": $0]] }
        var (first, second) = (one, other)
        (first["assignments"], second["assignments"]) = (assigned, Array(assigned.reversed()))
        XCTAssert(try XCTUnwrap(StoredPreset(first)).isSame(as: XCTUnwrap(StoredPreset(second))))
        second["later"] = 8 // what this app does not know counts too
        XCTAssertFalse(try XCTUnwrap(StoredPreset(first)).isSame(as: XCTUnwrap(StoredPreset(second))))
    }

    func testWhatCanBeSent() throws {
        var unnoted = edit(preset(), preset("Copy"))
        unnoted["copied_from"] = nil
        let book = try book([
            0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(position: 1)), 2: unnoted,
            3: edit(preset(), preset("Café")), 4: edit(preset(), empty), 5: edit(preset(), preset(), ["playing": preset(gain: 0.9)]),
            6: edit(preset(), preset(gain: 0.5), ["sent": ["at": 1]]),
        ])
        XCTAssertEqual(groups(book), [.ready: [0, 4], .stays: [1, 2, 3, 5]])
        XCTAssert(try row(book, 1).words.contains("moved or removed blocks"))
        XCTAssert(try row(book, 2).words.contains("may be a copy"))
        XCTAssert(try row(book, 3).words.contains("plain letters"))
        XCTAssert(try row(book, 5).words.contains("not saved these changes yet"))
        // What is gone for good needs a tick of its own.
        XCTAssertEqual(try row(book, 4).state, .ready(isTicked: false, canTick: true))
        XCTAssertEqual(book.jobs.map(\.slot), [0])
        XCTAssertEqual(book.state.bottom.words, "Send 1 preset")
        var ticked = book
        ticked.tick(4)
        XCTAssertEqual(ticked.state.bottom.words, "Send 1 preset, delete 1")
        ticked.tick(0)
        XCTAssertEqual(ticked.state.bottom, .init(line: "A copy is kept on your Pi.", words: "Delete 1 preset",
                                                  kind: .send(isOnlyGone: true, canTap: true)))
        ticked.tick(4)
        XCTAssertEqual(ticked.state.bottom.kind, .send(isOnlyGone: false, canTap: false))
        ticked.isConnected = false
        XCTAssertEqual(ticked.state.bottom.line, "The pedal is not connected right now.")
    }

    func testAnswering() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(gain: 0.6))])
        XCTAssert(book.name(0))
        XCTAssertFalse(book.name(0), "the same version keeps its name")
        let id = try XCTUnwrap(book.edits[0]?.id)
        book.begin(.init(slot: 0), 0, of: 2)
        XCTAssertEqual(book.state.bottom.line, "Sending 01A, 1 of 2. Leave the pedal alone.")
        XCTAssertEqual(try row(book, 0).state, .sending)
        XCTAssert(try book.take(ask("changed"), for: .init(slot: 0)))
        XCTAssert(try book.take(done(), for: .init(slot: 1)))
        XCTAssertEqual(groups(book), [.ready: [0, 1]], "nothing moves while it sends")
        book.end()
        book.settle()
        XCTAssertEqual(groups(book), [.asks: [0], .done: [1]])
        XCTAssertEqual(book.state.bottom.words, "Answer 1 question first")
        let asked = try row(book, 0)
        XCTAssertEqual(asked.answers, [.init(words: "Keep both, put mine in 02B", kind: .main), .init(words: "Replace the one on the pedal", kind: .second)])
        XCTAssertEqual(asked.words, "01A changed. It has “Other” now. The version you started from is in 01D now. If you replace that, it is backed up first.")

        // One question after the other, and what was agreed to stays.
        let replacing = try XCTUnwrap(book.job(0, asked.answers[1]))
        XCTAssertEqual(book.body(replacing)?["replace"] as? String, "o")
        XCTAssertNil(book.body(replacing)?["only_if_blank"])
        for (why, name) in [("playing", "even_playing"), ("building", "even_building")] {
            var asking = book
            XCTAssert(try asking.take(ask(why), for: replacing))
            let answers = try row(asking, 0).answers
            XCTAssertEqual(answers, [.init(words: why == "building" ? "Build it now" : "Send it now", kind: .main)])
            let body = try asking.body(XCTUnwrap(asking.job(0, answers[0])))
            XCTAssertEqual(body?[name] as? Bool, true)
            XCTAssertEqual(body?["replace"] as? String, "o")
            XCTAssertNil(asking.job(0, asked.answers[0]), "that was the question before")
        }
        // A question that only a later version knows has the way out only.
        var later = book
        XCTAssert(try later.take(ask("new"), for: replacing))
        XCTAssertEqual(try row(later, 0).answers, [])
        XCTAssertEqual(try row(later, 0).words, "01A changed.")

        let both = try XCTUnwrap(book.job(0, asked.answers[0]))
        XCTAssertEqual(book.body(both)?["slot"] as? Int, 5)
        XCTAssertEqual(book.body(both)?["id"] as? String, id)
        XCTAssert(try book.take(done(), for: both))
        XCTAssertEqual(try row(book, 0).title, "02B Clean")
        XCTAssertEqual(try row(book, 0).words, "Done. 01A on the pedal stays as it was.")
        XCTAssertEqual(book.state.bottom, .init(line: "All your changes are on the pedal.", words: "Done", kind: .done))
        // It stays until a backup has it.
        XCTAssertEqual(book.edits.keys.sorted(), [1, 5])
        XCTAssertEqual((book.edits[5]?.all["sent"] as? [String: Any])?["fingerprint"] as? String, "n")
        XCTAssert(book.pending.isEmpty)
    }

    /// The pedal builds presets with other blocks, if the Pi can have it do that and somebody knows that it can be heard.
    func testBuilding() throws {
        var book = try book([
            0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(position: 4)), 2: edit(empty, preset("Mine")),
            3: edit(preset(), preset(drive: "Screamer")), 4: edit(preset(), empty),
        ])
        XCTAssertEqual(groups(book), [.ready: [0, 4], .stays: [1, 2, 3]])
        XCTAssertEqual(book.buildCount, 0)
        XCTAssertEqual(book.toCheck, [])
        book.buildsBlocks = true
        book.open()
        XCTAssertEqual(groups(book), [.ready: [0, 1, 2, 3, 4]])
        XCTAssertEqual(try row(book, 0).note, "")
        XCTAssertEqual(try row(book, 1).note, "The pedal has to build this one.")
        XCTAssertEqual(book.toCheck, [1, 2, 3])
        XCTAssertEqual(book.buildCount, 3)

        // To look at it writes nothing, and its name is not used up.
        let check = try XCTUnwrap(book.body(.init(slot: 1), isCheck: true))
        XCTAssertEqual(check["only_check"] as? Bool, true)
        XCTAssertEqual(check["even_building"] as? Bool, true)
        XCTAssertEqual(check["id"] as? String, "unnamed")
        XCTAssertNil(book.edits[1]?.id)
        XCTAssert(book.takeCheck(try reply(#"{"answer":"ready","words":""}"#), 1))
        XCTAssert(book.takeCheck(try ask("changed"), 1), "that is asked when it is sent")
        XCTAssertEqual(try row(book, 1).state, .ready(isTicked: true, canTick: true))
        XCTAssert(book.takeCheck(try reply(#"{"answer":"refused","words":"01C has a knob too many."}"#), 2))
        XCTAssertEqual(try row(book, 2).state, .stays)
        XCTAssertEqual(try row(book, 2).words, "01C has a knob too many.")
        XCTAssertEqual(book.jobs.map(\.slot), [0, 1, 3])
        XCTAssertFalse(book.takeCheck(try reply(#"{"answer":"wait","words":"No slot is blank."}"#), 3), "it is the same for all")
        XCTAssertEqual(book.state.bottom.line, "No slot is blank.")

        // One question for all of them. Only those that are built say so.
        XCTAssertNil(book.state.question)
        book.isAskingToBuild = true
        XCTAssertEqual(book.state.question?.title, "The pedal builds 2 presets")
        let jobs = book.jobs
        XCTAssertEqual(jobs.map { $0.agreed?.isEvenBuilding ?? false }, [false, true, true])
        XCTAssertEqual(book.body(jobs[1])?["even_building"] as? Bool, true)
        XCTAssertNil(book.body(jobs[1])?["only_check"])
        book.begin(jobs[1], 1, of: 3)
        XCTAssertNil(book.state.question)
        XCTAssertEqual(book.state.bottom.line, "Building and sending 01B, 2 of 3. You can hear it. Leave the pedal alone.")
        book.isSlow = true
        XCTAssertEqual(book.state.bottom.line, "This can take a minute or two. You can hear it. Leave the pedal alone.")
        XCTAssertEqual(book.state.stop, "Stop after 01B")
        book.stop()
        XCTAssertNil(book.state.stop)
        XCTAssertEqual(book.state.bottom.line, "Stops after 01B. Leave the pedal alone.")
        // That it may be heard is not asked again with the next question.
        XCTAssert(book.take(try ask("changed"), for: jobs[1]))
        book.end()
        let replacing = try XCTUnwrap(book.job(1, .init(words: "Replace the one on the pedal", kind: .second)))
        XCTAssertEqual(book.body(replacing)?["even_building"] as? Bool, true)
    }

    /// What was not sent yet stays ticked, and the list says why it is still there.
    func testStopping() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(gain: 0.6))])
        let jobs = book.jobs
        XCTAssertNil(book.state.stop)
        book.begin(jobs[0], 0, of: 2)
        book.stop()
        XCTAssert(book.isStopping)
        XCTAssert(book.take(try reply(#"{"answer":"done","words":"It is on the pedal.","index":0}"#), for: jobs[0]))
        book.end()
        XCTAssertFalse(book.isStopping)
        XCTAssertEqual(book.state.bottom.line, "1 was not sent, as you stopped.")
        XCTAssertEqual(book.state.bottom.words, "Send 1 preset")
        book.begin(jobs[1], 0, of: 1)
        XCTAssertNil(book.state.stop, "nothing comes after the last one")
        book.stop()
        XCTAssertFalse(book.isStopping)
    }

    func testPuttingOff() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5))])
        XCTAssert(try book.take(ask("changed", isBlank: true), for: .init(slot: 0)))
        XCTAssertEqual(try row(book, 0).answers, [.init(words: "Put it in 01A", kind: .main)])
        book.putOff(0)
        XCTAssertEqual(try row(book, 0).state, .ready(isTicked: false, canTick: true))
        XCTAssertEqual(try row(book, 0).words, "Not sent. It stays on this phone.")
    }

    /// The same is sent again, with the same yes, as nobody knows whether it arrived.
    func testNoAnswer() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(gain: 0.6))])
        XCTAssert(try book.take(ask("changed"), for: .init(slot: 0)))
        let both = try XCTUnwrap(book.job(0, row(book, 0).answers[0]))
        XCTAssertFalse(book.take(.none, for: both))
        XCTAssertEqual(book.jobs, [both, .init(slot: 1)])
        XCTAssertEqual(book.state.bottom.words, "Send 2 presets again")
        XCTAssertEqual(book.state.bottom.line, "It stopped at 01A. The ones after it were not sent.")
        XCTAssert(try row(book, 0).isWrong)
        XCTAssertNotNil(book.edits[0], "it is still here")
    }

    func testDeleting() throws {
        var book = try book([0: edit(preset("Old"), empty)])
        XCTAssertEqual(try row(book, 0).what, "Deletes “Old” from the pedal. Tick it if you want that.")
        XCTAssertEqual(book.body(.init(slot: 0))?["what"] as? String, "delete")
        XCTAssert(try book.take(ask("changed"), for: .init(slot: 0)))
        XCTAssertEqual(try row(book, 0).answers, [.init(words: "Delete “Other”", kind: .danger)])
        XCTAssertEqual(try row(book, 0).what, "Deletes “Old” from the pedal.")
    }

    /// Something was sent, and nobody ticked the rest.
    func testWhatIsLeft() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5)), 1: edit(preset("Old"), empty), 2: edit(preset("Older"), empty)])
        XCTAssert(try book.take(done(), for: .init(slot: 0)))
        XCTAssertEqual(book.state.bottom, .init(line: "1 is on the pedal. 2 stay on this phone.", words: "Done", kind: .done))
        book.tick(1)
        XCTAssertEqual(book.state.bottom.words, "Delete 1 preset")
        XCTAssert(try book.take(done(), for: .init(slot: 1)))
        XCTAssertEqual(book.state.bottom.line, "2 are done. 1 stays on this phone.")
    }

    func testWhatWentWrong() throws {
        var book = try book([0: edit(preset(), preset(gain: 0.5)), 1: edit(preset(), preset(gain: 0.6))])
        XCTAssert(try book.take(reply(#"{"answer":"failed","words":"The pedal did not take it."}"#), for: .init(slot: 0)))
        XCTAssert(try book.take(done(), for: .init(slot: 1)))
        XCTAssert(try row(book, 0).isWrong)
        XCTAssertEqual(try row(book, 0).state, .ready(isTicked: false, canTick: true))
        XCTAssertEqual(book.state.bottom.kind, .send(isOnlyGone: false, canTap: false), "it is not done")
        book.refuse(0)
        XCTAssert(try row(book, 0).isWrong)
    }

    func testACopy() throws {
        var book = try book([5: edit(empty, preset("Mine", gain: 0.5), ["copied_from": "f2"])])
        XCTAssertEqual(try row(book, 5).what, "A copy of another preset")
        book.own = SendingBook.Own(["stored": [empty, preset("Original")], "fingerprints": [NSNull(), "f2"]])
        XCTAssertEqual(try row(book, 5).what, "A copy of “Original”")
        XCTAssertEqual(try row(book, 5).changes, [.init(what: "Klon Centaur", how: [.init(name: "Gain", new: "turned up")])])
        XCTAssertEqual(book.body(.init(slot: 5))?["copied_from"] as? String, "f2")
    }

    /// Nothing is known of the edits of a later version, so they are not touched.
    func testALaterFormat() throws {
        var book = SendingBook()
        book.read(#"{"format":2,"slots":{"0":{}}}"#)
        XCTAssert(book.pending.isEmpty)
        // One edit that cannot be read stays too.
        book.read(#"{"format":1,"slots":{"0":{"odd":1}}}"#)
        XCTAssert(book.pending.isEmpty)
        XCTAssert(try XCTUnwrap(book.json).contains("odd"))
    }
}

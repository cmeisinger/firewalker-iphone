@testable import Firewalker
import XCTest

/// The rules of the pages under More.
final class PagesTests: XCTestCase {
    func testTheLowerBar() {
        XCTAssertEqual(Shortcuts.read(nil), [.live, .presets, .tuner, .ideas], "nobody has chosen")
        XCTAssertEqual(Shortcuts.read(""), [], "none is a choice too")
        XCTAssertEqual(Shortcuts.read("settings,nonsense,live"), [.live, .settings], "in the order of the menu")
        XCTAssertEqual(Shortcuts.read("gear,tuner,live,ideas,presets").count, 4)
        XCTAssertNil(Shortcuts.changed(Shortcuts.usual, .gear), "four are on")
        XCTAssertEqual(Shortcuts.changed(Shortcuts.usual, .tuner), [.live, .presets, .ideas])
        XCTAssertEqual(Shortcuts.changed([.live, .ideas], .tracks), [.live, .tracks, .ideas])
        for places in [Shortcuts.usual, [], Shortcuts.all.suffix(4)] { XCTAssertEqual(Shortcuts.read(Shortcuts.written(places)), places) }
    }

    private func backup() throws -> Backup {
        let all = #"{"id":"a","taken":0,"replaced":false,"full":false,"automatic":false,"presets":128,"slots":["01A"],"settings":0,"responses":[],"favorites":[]"#
        return try XCTUnwrap(PiLink.read(Backup.self, Data((all + "}").utf8)))
    }

    func testBackupsInWords() throws {
        XCTAssertEqual(try backup().inWords, "All presets (128)")
        var full = try backup()
        (full.full, full.settings, full.responses) = (true, 1, ["A", "B"])
        XCTAssertEqual(full.inWords, "Full system: 128 presets, 1 global setting, 2 impulse responses")
        full.automatic = true
        XCTAssert(full.inWords.hasPrefix("Automatic: "))
        var old = try backup()
        (old.replaced, old.slots) = (true, ["01A", "02B"])
        XCTAssertEqual(old.inWords, "01A, 02B")
        old.slots = Array(repeating: "01A", count: 7)
        XCTAssertEqual(old.inWords, "7 slots")
    }

    @MainActor
    func testWhatRestoringReplaces() throws {
        var full = try backup()
        (full.full, full.settings) = (true, 3)
        let stored = [StoredSlot(index: 0, label: "01A", name: "Lead", file: "a", hasSound: true), StoredSlot(index: 1, label: "01B", name: "", file: nil, hasSound: false)]
        let parts = Restoring.parts(of: full, stored)
        XCTAssertEqual(parts.map(\.restoring.parts), [["presets"], ["settings"]])
        XCTAssert(parts[0].restoring.text.contains("are emptied: 1 slot."))
        let all = try XCTUnwrap(Restoring.all(parts.map(\.restoring)))
        XCTAssertEqual(all.parts, ["presets", "settings"])
        XCTAssertEqual(all.title, "Restore all of it?")
        let now = try JSONDecoder().decode(PedalState.self, from: Data(#"""
        {"device":"HX Stomp XL","simulated":false,"problem":null,"released":false,"read_only":false,"epoch":1,"preset":4,"edited":true}
        """#.utf8))
        XCTAssert(all.loses(now))
        XCTAssertFalse(parts[1].restoring.loses(now), "the settings are no preset")
        XCTAssertFalse(Restoring(title: "", text: "", index: 3).loses(now), "another slot plays")
        XCTAssert(Restoring(title: "", text: "", index: 4).loses(now))
        // Another phone loads 01D and changes that, while the question about the changes in another slot is open.
        let asked = all.fixed(now, [])
        XCTAssert(asked.discards)
        XCTAssertEqual(asked.fixed(now, []), asked)
        var later = now
        (later.epoch, later.preset) = (2, 3)
        XCTAssertNotEqual(asked.fixed(later, []), asked)
    }

    func testWhatImportingLoses() {
        let exact = FoundFile.Preset(name: "A", isEmpty: false, isExact: true, notes: [], blocks: [])
        var built = exact
        built.isExact = false
        let file = FoundFile(id: 1, name: "x.hls", isSetlist: true, presets: [exact, exact])
        XCTAssertFalse(file.loses(0, into: 5, playing: 3, isEdited: true))
        XCTAssert(file.loses(0, into: 3, playing: 3, isEdited: true))
        XCTAssertFalse(file.loses(0, into: 3, playing: 3, isEdited: false))
        XCTAssert(file.loses(nil, into: nil, playing: 1, isEdited: true), "all from the first slot on")
        XCTAssertFalse(file.loses(nil, into: nil, playing: 2, isEdited: true))
        XCTAssert(FoundFile(id: 1, name: "", isSetlist: false, presets: [built]).loses(0, into: 5, playing: 3, isEdited: true), "the pedal plays it to build it")
    }

    @MainActor
    func testNames() {
        XCTAssertEqual(FilesPage.file("01A AC/DC: \"Live\""), "01A AC_DC_ _Live_")
        XCTAssertEqual(ResponsesPage.name(from: "Größe 4x12.wav"), "Gre 4x12")
        XCTAssertEqual(ResponsesPage.name(from: "é.wav"), "IR")
        XCTAssertEqual(ResponsesPage.name(from: String(repeating: "a", count: 50) + ".wav").count, 35)
    }

    func testNewerFirmware() {
        for (one, other, isLater) in [("3.80", "3.71", true), ("3.80", "3.80.0", false), ("3.9", "3.80", false), ("4.0", "3.80", true), ("3.80", "", false)] {
            XCTAssertEqual(FirmwarePage.isLater(one, than: other), isLater, "\(one) \(other)")
        }
    }

    func testNotesOfAnUpdate() {
        XCTAssertEqual(PiUpdate.plain("## New\n\n- **Faster** `tuner`, see [this](https://example.com)\n* More\n"), "New\n\n• Faster tuner, see this\n• More")
    }

    func testUsage() throws {
        let json = #"{"cores":4,"memory":512,"with_helpers":true,"now":[3,1,2,3,4,null],"samples":[[400,1,2,3,4,50],[100,1,2,3,4,null],[40,5,6,7,8,51]]}"#
        let usage = try XCTUnwrap(PiLink.read(Usage.self, Data(json.utf8)))
        XCTAssertEqual(usage.points(1, .hour).map(\.value), [1, 1, 5])
        XCTAssertEqual(usage.points(1, .hour).map(\.piece), [0, 1, 1], "it was off in between")
        XCTAssertEqual(usage.points(5, .hour).map(\.value), [50, 51])
        XCTAssertEqual(usage.points(9, .hour), [])
    }

    func testThePedalsSettings() throws {
        func settings(_ json: String) throws -> PedalState.Settings { try JSONDecoder().decode(PedalState.Settings.self, from: Data(json.utf8)) }
        XCTAssertEqual(try settings(#"{"27":1,"40":2}"#).all, [27: 1, 40: 2])
        XCTAssertEqual(try settings(#"{"27":1}"#).presetNumbering, 1)
    }

    /// The Pi's answer to what the app told it.
    func testWhatThePiRefuses() {
        func told(_ status: Int, _ words: String) -> PiLink.Told {
            PiLink.told((Data(words.utf8), HTTPURLResponse(url: URL(string: "http://pi")!, statusCode: status, httpVersion: nil, headerFields: nil)!))
        }
        XCTAssertEqual(told(422, #"{"problem":"No such bucket."}"#).problem, "No such bucket.")
        XCTAssertEqual(told(500, "oops").problem, "That did not work.")
        XCTAssertNil(told(204, "").problem)
        XCTAssertEqual(PiLink.told(nil).problem, PiLink.Told.lost)
    }

    /// What to do depends on what was lost.
    func testWhatIsSaidOfDamagedFiles() {
        let key = Trouble.inWords(["s3-keys.json", "favorites.json"])
        XCTAssertEqual(key, "Your Pi could not read the S3 key and your favorites when it started. A power cut can cause that. Nothing is copied to S3"
            + " until you type in the key again. After that, Restore from S3 on the same page brings back what was copied.")
        XCTAssert(Trouble.inWords(["remote-storage.json", "s3-keys.json"]).contains("with the key and the same bucket and folder"))
        XCTAssert(Trouble.inWords(["notes.json"]).contains("Otherwise add what is missing again."))
        XCTAssert(Trouble.inWords(["ideas.json", "passcode.txt"]).hasSuffix("Your ideas are still there. There is a new passcode, which every phone has to enter once."))
        XCTAssertFalse(Trouble.needsS3(["ideas.json", "passcode.txt"]))
        XCTAssert(Trouble.needsS3(["tracks.json"]))
        XCTAssert(Trouble.inWords(["later.json"]).contains("later.json"), "a later version can have other files")
    }
}

@testable import Firewalker
import XCTest

/// The rules of the list of presets. They are those of Firewalker's page.
@MainActor
final class PresetBookTests: XCTestCase {
    private func book(playing: Int = 0, edited: Bool = false, readOnly: Bool = false, settings: String = "{}") throws -> PresetBook {
        let names = ["Clean", "Ram's Head", "AC-30", "Lead", "Café", "New Preset", "Bass", "New Preset"]
        var book = PresetBook()
        book.presets = names.enumerated().map { at, name in
            PresetEntry(index: at, label: "0\(at / 4 + 1)\("ABCD".map(String.init)[at % 4])", name: name, unused: name == "New Preset")
        }
        let state = """
        {"device":"HX Stomp XL","simulated":false,"problem":null,"released":false,"read_only":\(readOnly),"epoch":3,
         "preset":\(playing),"edited":\(edited),"settings":\(settings),
         "backups":{"restoring":null,"problem":null,"restored":null,"version":4,"dropped":1}}
        """
        book.pedal = try JSONDecoder().decode(PedalState.self, from: Data(state.utf8))
        return book
    }

    private func names(_ book: PresetBook) -> [[String]] { book.state.banks.map { $0.map(\.name) } }

    func testWhatShows() throws {
        var book = try book()
        XCTAssertEqual(names(book), [["Clean", "Ram's Head", "AC-30", "Lead"], ["Café", "Bass"]])
        XCTAssertEqual(book.state.unused, "Show 2 unused slots")
        for (words, found) in [("rams", "Ram's Head"), ("ac30", "AC-30"), ("cafe", "Café"), ("01d", "Lead"), ("head ram", "Ram's Head")] {
            XCTAssertNil(book.tap(.find, 0, words))
            XCTAssertEqual(names(book), [[found]], words)
        }
        _ = book.tap(.find, 0, "nothing like it")
        XCTAssertEqual(book.state.empty, "No presets match.")
        _ = book.tap(.find, 0, "new")
        XCTAssertEqual(book.state.empty, "Only unused slots match, and they are hidden.")
        _ = book.tap(.find, 0, "")
        _ = book.tap(.unused, 0, "")
        XCTAssertEqual(names(book).joined().count, 8)
        _ = book.tap(.show, 0, "favorites")
        XCTAssertEqual(book.state.empty, "No favorites yet. Tap All, then the star on a preset to add it here.")
        XCTAssertEqual(names(try self.book(playing: 5)).last, ["Café", "New Preset", "Bass"], "the one that plays shows")
    }

    func testNumbers() throws {
        let book = try book(settings: #"{"27":1,"5":"x"}"#)
        XCTAssertEqual(book.state.banks.joined().map(\.label), ["000", "001", "002", "003", "004", "006"])
        XCTAssertEqual(PresetBook.numbered("32D went to 01A"), "127 went to 000")
    }

    func testWithoutThePi() throws {
        var book = try book()
        book.favorites = [2]
        let question = Question(title: "Put 01B back as it was?", text: "", answers: [
            .init(words: "Keep changes", isDangerous: false), .init(words: "Put back", isDangerous: true),
        ])
        book.here = .init(changed: [1, 5], deleted: [5: "Solo"], taken: .now, questions: [1: question, 5: question])
        XCTAssertEqual(book.state.changed, 2)
        XCTAssertFalse(book.state.canMove)
        XCTAssert(book.state.canDelete)
        XCTAssert(book.state.from.hasPrefix("Your presets from "))
        XCTAssertNil(book.tap(.star, 2, "01C AC-30"), "stars are on the Pi")
        _ = book.tap(.show, 0, "changed")
        XCTAssertEqual(names(book), [["Ram's Head", "Solo"]], "what was emptied has its old name here")
        XCTAssertEqual(book.state.banks.joined().map(\.isDeletedHere), [false, true])
        XCTAssertEqual(book.state.banks.joined().map(\.spoken), ["01B Ram's Head", "02B Solo"], "it is read aloud as it shows")

        _ = book.tap(.putBack, 0, "")
        XCTAssertNil(book.tap(.preset, 1, "Put back 01B Ram's Head"))
        XCTAssertEqual(book.state.question, question)
        XCTAssertNil(book.tap(.answer, 0, question.title))
        XCTAssertNil(book.state.question)
        _ = book.tap(.preset, 1, "Put back 01B Ram's Head")
        XCTAssertEqual(book.tap(.answer, 1, question.title), .putBack(index: 1))

        _ = book.tap(.show, 0, "changed")
        if book.state.mode != .putBack { _ = book.tap(.putBack, 0, "") }
        XCTAssertNil(book.tap(.preset, 5, "Put back 02B Solo"))
        XCTAssertEqual(book.state.question, question, "one that was emptied can be put back by the name that it had")

        // Without changes there is nothing to choose.
        book.here = .init(changed: [], deleted: [:], taken: .now, questions: [:])
        book.refresh()
        XCTAssertEqual(book.state.which, .all)
        XCTAssertEqual(book.state.mode, .play)
    }

    func testStarring() throws {
        var book = try book()
        XCTAssertEqual(book.tap(.star, 2, "01C AC-30"), .star(index: 2, isOn: true))
        book.favorites = [2]
        XCTAssertEqual(book.tap(.star, 2, "01C AC-30"), .star(index: 2, isOn: false))
        XCTAssertNil(book.tap(.star, 2, "01C Another"), "it is another one by now")
    }

    func testDeleting() throws {
        var book = try book(edited: true)
        _ = book.tap(.delete, 0, "")
        XCTAssertNil(book.tap(.preset, 1, "Delete 01B Ram's Head"), "a question comes first")
        XCTAssertEqual(book.state.question?.answers.map(\.words), ["Keep it", "Delete"])
        XCTAssertNil(book.tap(.answer, 0, "Delete 01B Ram's Head?"))
        XCTAssertNil(book.state.question)
        _ = book.tap(.preset, 1, "Delete 01B Ram's Head")
        XCTAssertEqual(book.tap(.answer, 1, "Delete 01B Ram's Head?"), .delete(index: 1, name: "Ram's Head", discard: false))
        XCTAssertNil(book.tap(.answer, 1, "Delete 01B Ram's Head?"), "only once")
        // The one that plays has changes that would go.
        _ = book.tap(.preset, 0, "Delete 01A Clean")
        XCTAssertEqual(book.state.question?.text.hasSuffix("will only be kept under Earlier versions of 01A."), true)
        XCTAssertEqual(book.tap(.answer, 1, "Delete 01A Clean?"), .delete(index: 0, name: "Clean", discard: true))
        XCTAssertNil(book.tap(.preset, 5, "Delete 02B New Preset"))
        XCTAssertNil(book.state.question, "that is empty already")
    }

    /// If somebody changes the slot elsewhere, the question is not about it any more.
    func testAnotherPhoneWasFaster() throws {
        var book = try book()
        _ = book.tap(.delete, 0, "")
        _ = book.tap(.preset, 1, "Delete 01B Ram's Head")
        book.presets[1].name = "Another"
        XCTAssertNil(book.tap(.answer, 1, "Delete 01B Ram's Head?"))
        book.refresh()
        XCTAssertNil(book.state.question)
    }

    /// A knob was turned right before the answer. Nobody said that this may go.
    func testSomethingElseIsLostByNow() throws {
        var book = try book()
        _ = book.tap(.delete, 0, "")
        _ = book.tap(.preset, 0, "Delete 01A Clean")
        XCTAssertNotNil(book.state.question)
        book.pedal?.edited = true
        XCTAssertNil(book.tap(.answer, 1, "Delete 01A Clean?"))
        XCTAssertNil(book.state.question)
        _ = book.tap(.preset, 0, "Delete 01A Clean")
        XCTAssertEqual(book.tap(.answer, 1, "Delete 01A Clean?"), .delete(index: 0, name: "Clean", discard: true))
    }

    /// Another phone renames the preset that the question names.
    func testTheOtherPresetIsAnotherOneByNow() throws {
        var book = try book()
        _ = book.tap(.move, 0, "")
        _ = book.tap(.preset, 0, "Move 01A Clean")
        _ = book.tap(.preset, 3, "To 01D Lead")
        XCTAssertNotNil(book.state.question)
        book.presets[3].name = "Solo"
        XCTAssertNil(book.tap(.answer, 1, "Move 01A Clean to 01D?"))
        XCTAssertNil(book.state.question)
    }

    func testMoving() throws {
        var book = try book(playing: 2, edited: true)
        _ = book.tap(.move, 0, "")
        XCTAssertEqual(names(book).joined().count, 8, "an empty slot is a good place")
        _ = book.tap(.preset, 0, "Move 01A Clean")
        XCTAssertEqual(book.state.notes, ["Tap the slot for Clean, or tap it again to choose another."])
        _ = book.tap(.preset, 3, "To 01D Lead")
        let question = try XCTUnwrap(book.state.question)
        XCTAssertEqual(question.title, "Move 01A Clean to 01D?")
        XCTAssertEqual(question.answers.map(\.words), ["Cancel", "Make room", "Swap"])
        XCTAssert(question.text.hasPrefix("Make room: everything from 01B to 01D goes up one slot. Swap: only “Lead” moves, to 01A."))
        XCTAssert(question.text.contains("If you make room: Your unsaved changes"))
        var swapping = book
        XCTAssertEqual(book.tap(.answer, 1, question.title), .move(from: 0, to: 3, swap: false, name: "Clean", discard: true))
        XCTAssertEqual(swapping.tap(.answer, 2, question.title), .move(from: 0, to: 3, swap: true, name: "Clean", discard: false))
        // How it went shows once it is done.
        book.pedal?.backups?.version = 5
        book.pedal?.backups?.restored = "Moved."
        XCTAssertEqual(book.state.notes, ["Tap the preset to move.", "Moved."])
    }

    /// It counts from the beginning then, and what it says is not about the move.
    func testThePiStartsAgainDuringAMove() throws {
        var book = try book()
        _ = book.tap(.move, 0, "")
        _ = book.tap(.preset, 0, "Move 01A Clean")
        _ = book.tap(.preset, 1, "To 01B Ram's Head")
        XCTAssertNotNil(book.tap(.answer, 1, "Move 01A Clean to 01B?"))
        book.pedal?.backups?.version = 0
        book.refresh()
        XCTAssertEqual(book.state.notes.last?.hasPrefix("Your Pi started again during the move"), true)
        book.pedal?.backups?.version = 9
        book.pedal?.backups?.restored = "Something else."
        XCTAssertFalse(book.state.notes.contains("Something else."))
    }

    func testWhereAMoveLeavesTheOthers() {
        let places = { (from: Int, to: Int, swap: Bool) in (0..<5).map { PresetBook.place(of: $0, from: from, to: to, swap: swap) } }
        XCTAssertEqual(places(1, 3, false), [0, 3, 1, 2, 4])
        XCTAssertEqual(places(3, 1, false), [0, 2, 3, 1, 4])
        XCTAssertEqual(places(1, 3, true), [0, 3, 2, 1, 4])
    }

    func testAPedalThatCannotBeChanged() throws {
        var book = try book(readOnly: true)
        XCTAssertFalse(book.state.canDelete)
        XCTAssertNil(book.tap(.star, 2, "01C AC-30"))
        XCTAssertTrue(book.state.banks.joined().allSatisfy { !$0.canTap })
    }
}

import XCTest

/// Uses the app with a pretend pedal. `tools/test.sh` starts one server that lets this computer in, and one at its
/// address in the network, where a passcode is needed.
final class LiveTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func told(_ name: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[name], "tools/test.sh says it")
    }

    private func open(_ address: String) {
        app.launchEnvironment["FIREWALKER_ADDRESS"] = address
        app.launch()
    }

    private func keepPicture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// GitHub's computers can take most of a minute for one look at the screen. What is not there ends the test, as
    /// `continueAfterFailure` does not do that for an async one.
    private func find(_ element: XCUIElement, _ wait: TimeInterval = 90) throws -> XCUIElement {
        guard element.waitForExistence(timeout: wait) || element.exists else { throw Missing(element: "\(element)") }
        return element
    }

    private struct Missing: LocalizedError {
        let element: String
        var errorDescription: String? { "\(element) is not there" }
    }

    /// How long a button of the start page has to stay in its place. The page moves them while its parts arrive, and a tap
    /// can miss then.
    private static let onStart: TimeInterval = 3

    /// Wait until it stays in its place.
    private func settled(_ element: XCUIElement, for still: TimeInterval = 1) -> XCUIElement {
        var (place, since) = (element.frame, Date())
        let end = Date().addingTimeInterval(60)
        while Date().timeIntervalSince(since) < still, Date() < end {
            Thread.sleep(forTimeInterval: 0.25)
            let now = element.frame
            if now != place { (place, since) = (now, Date()) }
        }
        return element
    }

    /// Tap it until the other one is there. On a computer that is busy, a web page can miss a tap, and a person would tap
    /// again too.
    private func tap(_ element: XCUIElement, until next: XCUIElement, still: TimeInterval = 1) throws {
        for _ in 0..<3 where element.exists && !next.exists {
            settled(element, for: still).tap()
            if next.waitForExistence(timeout: 20) { return }
        }
        _ = try find(next)
    }

    /// Ask the server itself what is playing.
    private func state(_ address: String) async throws -> [String: Any] {
        let link = URLSession.shared.webSocketTask(with: try XCTUnwrap(URL(string: "ws://\(address)/live")))
        link.resume()
        defer { link.cancel() }
        while true {
            guard case let .string(text) = try await link.receive() else { continue }
            let heard = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            if let heard, heard["type"] as? String == "state" { return heard }
        }
    }

    /// On the main actor, as an async test runs elsewhere otherwise, and the app may only be used from there.
    @MainActor
    func testPlayingLive() async throws {
        let address = try told("PI")
        open(address)
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        _ = try find(app.buttons["Connected to \(address). Change"])
        keepPicture("start")
        let proceed = try find(app.buttons["Continue"])
        settled(proceed, for: Self.onStart).tap()

        let before = try await state(address)
        // A snapshot's button stays pressed, so iOS takes it for a switch.
        let name = try XCTUnwrap((before["snapshots"] as? [String])?.last)
        try settled(find(app.switches.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch)).tap()
        keepPicture("live")
        XCUIDevice.shared.orientation = .landscapeLeft
        try await Task.sleep(for: .seconds(1))
        keepPicture("live-on-its-side")
        XCUIDevice.shared.orientation = .portrait
        for _ in 0..<20 {
            if try await state(address)["snapshot"] as? Int != before["snapshot"] as? Int { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let after = try await state(address)
        XCTAssertNotEqual(after["snapshot"] as? Int, before["snapshot"] as? Int, "the tap did not reach the pedal")

        // Out of sight and back again, the link has to be there, or come back.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(3))
        app.activate()
        let first = try XCTUnwrap((before["snapshots"] as? [String])?.first)
        try settled(find(app.switches.matching(NSPredicate(format: "label CONTAINS %@", first)).firstMatch)).tap()
        for _ in 0..<40 {
            if try await state(address)["snapshot"] as? Int == 0 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("the live link did not come back")
    }

    func testThePasscodeIsAskedForOnce() throws {
        let (address, passcode) = (try told("PI_WITH_PASSCODE"), try told("PASSCODE"))
        open(address)
        let field = try find(app.textFields["Passcode"])
        // Somebody without the passcode is not stuck there.
        keepPicture("passcode-way-out")
        try tap(app.buttons["This is \(address). Go back"], until: app.staticTexts["Type the address you open Firewalker at."])
        try tap(app.buttons["Connect"], until: field)
        field.tap()
        field.typeText(passcode)
        keepPicture("passcode")
        app.buttons["Connect"].tap()
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        app.terminate()
        open(address)
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertFalse(app.textFields["Passcode"].exists)
    }

    func testAnotherPi() throws {
        open("127.0.0.1:9") // nobody is there
        let field = try find(app.textFields["Address of your Pi"])
        _ = try find(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your Pi does not answer'")).firstMatch)
        keepPicture("not-found")
        // At its end, to take away what is there. The menu with Select All does not always come on a busy computer.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + (try told("PI")) + "\n")
        // On a busy computer the first answers can take longer than the app waits for one. It asks again.
        let change = try find(app.buttons["Connected to \(try told("PI")). Change"])
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertLessThan(settled(change, for: Self.onStart).frame.maxY, app.frame.maxY, "it shows without scrolling")
        keepPicture("start-page")
        try tap(change, until: app.staticTexts["Type the address you open Firewalker at."], still: Self.onStart)
    }

    /// With the largest letters, the buttons still show without scrolling.
    func testVeryLargeText() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        open("127.0.0.1:9")
        let connect = try find(app.buttons["Connect"])
        XCTAssertLessThan(settled(connect).frame.maxY, app.frame.maxY)
        let place = connect.frame
        _ = try find(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your Pi does not answer'")).firstMatch)
        XCTAssertEqual(connect.frame, place)
        keepPicture("very-large-text")
    }

    /// Have the server make a backup, as the Pi does by itself each day.
    private func backUp(_ address: String) async throws {
        let link = URLSession.shared.webSocketTask(with: try XCTUnwrap(URL(string: "ws://\(address)/live")))
        link.resume()
        defer { link.cancel() }
        try await link.send(.string(#"{"type": "back_up"}"#))
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://\(address)/own-presets")))
        request.setValue("1", forHTTPHeaderField: "X-Firewalker")
        for _ in 0..<60 {
            let (data, _) = try await URLSession.shared.data(for: request)
            if data.count > 100 { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail("no backup was made")
    }

    private var copy: XCUIElement { app.buttons["Open offline copy"] }

    /// Whether an earlier test has made a copy of the Pi with presets. Making one takes a while.
    private static var hasCopy = false

    /// Open the app where no Pi is, with a copy of the presets of one, and without changes to them. If there is no such
    /// copy, connect once to get it.
    @MainActor
    private func openWithACopy() async throws {
        if Self.hasCopy {
            app.launchEnvironment["FIREWALKER_FORGET_EDITS"] = "1"
            open("127.0.0.1:9")
            app.launchEnvironment["FIREWALKER_FORGET_EDITS"] = nil
            // A test that connected to another Pi in between has replaced it.
            if words("BEGINSWITH 'Your presets, as backed up on'").waitForExistence(timeout: 10) { return }
            app.terminate()
        }
        let address = try told("PI_WITH_PRESETS")
        try await backUp(address)
        let forget = ["FIREWALKER_FORGET_COPY", "FIREWALKER_FORGET_EDITS"]
        for each in forget { app.launchEnvironment[each] = "1" }
        open(address)
        for each in forget { app.launchEnvironment[each] = nil }
        // Nothing on screen says when the copy is done. A slow computer gets more time.
        for seconds in [10, 30, 90] {
            _ = try find(app.buttons["Connected to \(address). Change"])
            try await Task.sleep(for: .seconds(seconds))
            app.terminate()
            open("127.0.0.1:9") // nobody is there
            if copy.waitForExistence(timeout: 10) {
                Self.hasCopy = true
                break
            }
            app.terminate()
            open(address)
        }
    }

    /// End the app, as iOS may do at any time, and open it where no Pi is.
    private func openAgain() {
        app.terminate()
        open("127.0.0.1:9")
    }

    private func words(_ format: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label \(format)")).firstMatch
    }

    /// The app is opened with the Pi there, and then again without it. The name puts it right after the test that builds a
    /// preset, so that both use one copy.
    @MainActor
    func testCopyOpensWithoutThePi() async throws {
        try await openWithACopy()
        _ = try find(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your presets, as backed up on'")).firstMatch)
        keepPicture("offline-choice")
        // Nothing may move away from a finger when the words above change.
        let place = copy.frame
        _ = try find(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your Pi does not answer'")).firstMatch)
        XCTAssertEqual(copy.frame, place)
        settled(copy).tap()
        // The preset's name is a button in the page.
        let anything = app.webViews.descendants(matching: .any)
        _ = try find(anything.matching(NSPredicate(format: "label CONTAINS 'Changes are not on your pedal'")).firstMatch)
        _ = try find(anything.matching(NSPredicate(format: "label CONTAINS 'Full Rig'")).firstMatch)
        keepPicture("offline-live")
        try tap(find(app.buttons["Menu"]), until: app.links["Presets"])
        try tap(app.links["Presets"], until: anything.matching(NSPredicate(format: "label CONTAINS 'More Drive'")).firstMatch)
        keepPicture("offline-presets")
        try tap(find(app.buttons["Start page"].firstMatch), until: copy)

        // What is changed stays, also if the app is ended right after it.
        settled(copy).tap()
        let effect = app.switches.matching(NSPredicate(format: "label == 'Klon Centaur on'")).firstMatch
        XCTAssertEqual(try find(effect).value as? String, "1")
        settled(effect).tap()
        for _ in 0..<40 where effect.value as? String != "0" { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(effect.value as? String, "0")
        openAgain()
        _ = try find(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You changed 1 preset on this'")).firstMatch)
        keepPicture("offline-changed")
        settled(copy).tap()
        XCTAssertEqual(try find(effect).value as? String, "0", "the change is gone")
        keepPicture("offline-changed-live")
    }

    /// A preset from nothing, as in an airplane. The app is ended after each part, and nothing may be lost.
    @MainActor
    func testBuildingAPresetWithoutThePi() async throws {
        try await openWithACopy()
        let (first, second) = (app.switches["Klon Centaur on"], app.switches["Ibanez TS808 Tube Screamer on"])
        settled(copy).tap()
        // The one before the first is the last, which is empty.
        let atStart = app.buttons["Add a block at the start"]
        try tap(find(app.buttons["Previous preset"]), until: words("CONTAINS 'This preset has no blocks'"))
        try tap(atStart, until: app.buttons["Mono: Klon Centaur"])
        keepPicture("offline-add")
        try tap(app.buttons["Mono: Klon Centaur"], until: first)
        // The page shows the new block's knobs, and the row of blocks can be above the screen then. The tests would scroll to
        // it by themselves, but that tap never reaches the page. So this scrolls as a finger does.
        let after = try find(app.buttons["Add a block after Klon Centaur"])
        if !settled(after).isHittable {
            let from = first.coordinate(withNormalizedOffset: CGVector(dx: -1.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 450)))
        }
        try tap(after, until: app.buttons["Mono: Ibanez TS808 Tube Screamer"])
        try tap(app.buttons["Mono: Ibanez TS808 Tube Screamer"], until: second)
        keepPicture("offline-built")

        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        settled(copy).tap()
        _ = try find(second)
        XCTAssert(first.exists)

        // A button that opens a question is no plain button to the tests.
        let saveAs = words("== 'Save as new…'")
        try tap(find(words("== 'Save…'")), until: saveAs)
        let name = app.textFields["Name"]
        try tap(saveAs, until: name)
        settled(name).tap()
        name.typeText("Airplane")
        // The keyboard must not cover it.
        try tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save to '")).firstMatch,
                until: words("CONTAINS 'Changed here'"))
        keepPicture("offline-saved")

        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        settled(copy).tap()
        try tap(find(app.buttons["Menu"]), until: app.links["Presets"])
        let built = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Airplane' AND NOT label BEGINSWITH 'Favorite'"))
            .firstMatch
        try tap(app.links["Presets"], until: built)
        keepPicture("offline-listed")
        try tap(built, until: second)
        XCTAssert(first.exists)

        try tap(find(words("== 'Back to the backup…'")), until: app.buttons["Put back"])
        app.buttons["Put back"].tap()
        for _ in 0..<40 where second.exists { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertFalse(second.exists)
        openAgain()
        _ = try find(copy)
        XCTAssertFalse(words("CONTAINS 'You changed'").exists)
    }
}

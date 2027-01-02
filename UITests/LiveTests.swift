import XCTest

/// Uses the app with a pretend pedal. `tools/test.sh` starts one server that lets this computer in, and one at its
/// address in the network, where a passcode is needed.
final class LiveTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func told(_ name: String) throws -> String {
        try XCTUnwrap(ProcessInfo.processInfo.environment[name], "tools/test.sh says it")
    }

    private func open(_ address: String, notice: String = "read", forgetEdits: Bool = false, goesOn: Bool = false) {
        app.launchEnvironment["FIREWALKER_NOTICE"] = notice
        app.launchEnvironment["FIREWALKER_STAY"] = goesOn ? "no" : "yes"
        if forgetEdits { app.launchEnvironment["FIREWALKER_FORGET_EDITS"] = "1" }
        defer { if forgetEdits { app.launchEnvironment["FIREWALKER_FORGET_EDITS"] = nil } }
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

    /// For whoever looks at the pictures, as the pages are laid out in another way there.
    private func keepPictureOnItsSide(_ name: String) {
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        keepPicture("\(name)-on-its-side")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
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

    /// Tap it until the other one is there. On a computer that is busy, the app can miss a tap, and a person would tap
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
        // Nothing of the pedal shows before somebody read what to take care of.
        open(address, notice: "show", forgetEdits: true) // what another test left would be asked about
        let understood = try find(app.buttons["I understand"])
        keepPicture("notice")
        XCTAssertFalse(app.buttons["Play"].exists)
        settled(understood).tap()
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        _ = try find(app.buttons["Connected to \(address). Change"])
        keepPicture("start")
        let proceed = try find(app.buttons["Play"])
        settled(proceed, for: Self.onStart).tap()

        let before = try await state(address)
        try tap(find(app.buttons["More"]), until: app.navigationBars["More"])
        keepPicture("more")
        try tap(app.buttons["Live"], until: snapshot(1))
        let count = try XCTUnwrap(before["snapshots"] as? [String]).count
        try settled(find(snapshot(count))).tap()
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
        try settled(find(snapshot(1))).tap()
        for _ in 0..<40 {
            if try await state(address)["snapshot"] as? Int == 0 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("the live link did not come back")
    }

    fileprivate func snapshot(_ number: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Snapshot \(number)")).firstMatch
    }

    func testThePasscodeIsAskedForOnce() throws {
        let (address, passcode) = (try told("PI_WITH_PASSCODE"), try told("PASSCODE"))
        open(address, forgetEdits: true)
        let field = try find(app.textFields["Passcode"])
        // Somebody without the passcode is not stuck there.
        keepPicture("passcode-way-out")
        try tap(app.buttons["This is \(address). Go back"], until: app.staticTexts["Type the address you open Firewalker at."])
        try tap(app.buttons["Connect"], until: field)
        field.tap()
        field.typeText("1")
        try tap(app.buttons["Connect"], until: words("== 'That is not the passcode.'"))
        keepPicture("passcode-wrong")
        settled(field).tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + passcode)
        keepPicture("passcode")
        settled(app.buttons["Connect"]).tap()
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        app.terminate()
        open(address)
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertFalse(app.textFields["Passcode"].exists)
    }

    func testAnotherPi() throws {
        open("127.0.0.1:9", forgetEdits: true) // nobody is there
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
        keepPictureOnItsSide("start-page")
        let about = app.navigationBars["Settings and privacy"]
        try tap(find(app.buttons["Settings and privacy"]), until: about, still: Self.onStart)
        keepPicture("about")
        // The list only has the rows that show.
        for _ in 0..<5 where !app.buttons["Privacy"].isHittable { app.swipeUp() }
        try tap(find(app.buttons["Privacy"]), until: words("BEGINSWITH 'The maker of this app gets nothing from it'"))
        keepPicture("privacy")
        try tap(app.navigationBars["Privacy"].buttons.firstMatch, until: about)
        settled(app.buttons["Done"]).tap()
        XCTAssert(about.waitForNonExistence(timeout: 20))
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

    private func ask(_ address: String, _ path: String) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://\(address)\(path)")))
        request.setValue("1", forHTTPHeaderField: "X-Firewalker")
        let (data, answer) = try await URLSession.shared.data(for: request)
        let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((answer as? HTTPURLResponse)?.statusCode ?? 0, said ?? [:])
    }

    /// Do something to the pretend pedal from outside. Firewalker's docs/developing.md has what there is.
    private func play(_ scene: String, _ more: [String: Any] = [:]) async throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://\(told("CONTROLS"))/")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: more.merging(["do": scene]) { $1 })
        // A connection from before may just be closed at the other end, and a command is not sent twice by itself.
        let (data, answer) = try await URLSession(configuration: .ephemeral).data(for: request)
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        XCTAssert((200..<300).contains(status), "\(scene): \(String(decoding: data, as: UTF8.self))")
    }

    private struct Slot: Equatable {
        let name, fingerprint: String
    }

    /// What the pretend pedal really has.
    private func slots() async throws -> [Slot] {
        let all = try await ask(told("CONTROLS"), "/").1["slots"] as? [[String: String]]
        return try XCTUnwrap(all).map { Slot(name: $0["name"] ?? "", fingerprint: $0["fingerprint"] ?? "") }
    }

    /// Have the server make a backup, as the Pi does by itself each day.
    private func backUp(_ address: String) async throws {
        let link = URLSession.shared.webSocketTask(with: try XCTUnwrap(URL(string: "ws://\(address)/live")))
        link.resume()
        defer { link.cancel() }
        try await link.send(.string(#"{"type": "back_up"}"#))
        let wanted = try await slots().map(\.fingerprint)
        for _ in 0..<60 {
            if try await ask(address, "/own-presets").1["fingerprints"] as? [String] == wanted { return }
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
        // An earlier test may have sent something.
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        try await backUp(address)
        let forget = ["FIREWALKER_FORGET_COPY", "FIREWALKER_FORGET_EDITS"]
        for each in forget { app.launchEnvironment[each] = "1" }
        open(address)
        for each in forget { app.launchEnvironment[each] = nil }
        // The button waits for the copy.
        let ready = app.buttons.matching(NSPredicate(format: "label == 'Work offline' AND enabled == YES")).firstMatch
        _ = try find(ready, 240)
        _ = try find(words("BEGINSWITH 'Offline has your presets from '"))
        Self.hasCopy = true
        openAgain()
        _ = try find(copy)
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
        try tap(copy, until: atTop("01A"))
        _ = try find(words("BEGINSWITH 'Offline · '"))
        XCTAssertFalse(app.buttons["Play"].exists, "nothing sounds here")
        keepPicture("offline-live")
        keepPictureOnItsSide("offline-live")
        try tap(app.buttons["Presets"], until: app.buttons["01C More Drive"])
        _ = try find(words("BEGINSWITH 'Your presets from '"))
        XCTAssertFalse(app.buttons["Favorite 01C More Drive"].exists, "stars are on the Pi")
        keepPicture("offline-presets")
        try tap(app.buttons["Tuner"], until: words("== 'The tuner needs the pedal.'"))
        keepPicture("offline-tuner")
        let leave = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'eave Offline' OR label ENDSWITH 'leaves Offline'")).firstMatch
        try tap(leave, until: copy)

        // What is changed stays, also if the app is ended right after it.
        try tap(copy, until: effect)
        XCTAssertEqual(try find(effect).value as? String, "On")
        try flip()
        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        keepPicture("offline-changed")
        try tap(copy, until: effect)
        XCTAssertEqual(try find(effect).value as? String, "Off", "the change is gone")
        keepPicture("offline-changed-live")

        // A knob too.
        try turnUp("Gain")
        let gain = knob("Gain").value as? String
        openAgain()
        try tap(find(copy), until: effect)
        try openKnobs()
        XCTAssertEqual(try find(knob("Gain")).value as? String, gain)
        keepPicture("offline-knobs")
    }

    /// A preset from nothing, as in an airplane. The app is ended after each part, and nothing may be lost.
    @MainActor
    func testBuildingAPresetWithoutThePi() async throws {
        try await openWithACopy()
        app.launchEnvironment["FIREWALKER_ALONE"] = "1"
        defer { app.launchEnvironment["FIREWALKER_ALONE"] = nil }
        openAgain()
        let (first, second) = (app.switches["Switch Klon Centaur"].firstMatch, app.switches["Switch Ibanez TS808 Tube Screamer"].firstMatch)
        try tap(copy, until: atTop("01A"))
        _ = try find(words("BEGINSWITH 'Offline · only on this '"))
        keepPicture("offline-live-alone")
        keepPictureOnItsSide("offline-live-alone")
        // One that nobody uses.
        try openAnEmptyOne()
        func add(_ name: String, until next: XCUIElement) throws {
            let find = app.textFields["Find by name"]
            for _ in 0..<5 where !(app.buttons["Add a block…"].exists && app.buttons["Add a block…"].isHittable) { app.swipeUp() }
            try tap(app.buttons["Add a block…"], until: find)
            settled(find).tap()
            find.typeText(name)
            let found = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
            settled(try self.find(found)).tap()
            _ = try self.find(next)
        }
        try add("Klon", until: first)
        closeKnobs()
        try add("TS808", until: second)
        keepPicture("offline-built")

        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        try tap(copy, until: second)
        XCTAssert(first.exists)

        // The gear can be read about, as it is in the copy.
        let read = app.buttons["Read about the gear"]
        try tap(app.buttons["More"], until: read)
        try tap(read, until: app.navigationBars["Gear"])
        settled(app.searchFields.firstMatch).tap()
        app.searchFields.firstMatch.typeText("Klon")
        let gear = try find(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Klon Centaur'")).firstMatch)
        try tap(gear, until: words("BEGINSWITH 'With your pedal connected, this says'"))
        XCTAssertFalse(words("BEGINSWITH 'Not all of it could be loaded'").exists)
        keepPicture("offline-gear")
        try tap(app.buttons["Live"], until: second)

        let name = app.textFields["Name of the new preset"]
        try tap(find(app.buttons["Save here…"]), until: app.buttons["Save as new…"])
        keepPicture("offline-save")
        try tap(app.buttons["Save as new…"], until: name)
        name.typeText("Airplane")
        // The keyboard must not cover it.
        try tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save to '")).firstMatch,
                until: words("CONTAINS '· Changed here, Airplane'"))
        keepPicture("offline-saved")

        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        try tap(copy, until: app.buttons["Presets"])
        let built = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' Airplane' AND value CONTAINS 'Changed here'")).firstMatch
        try tap(app.buttons["Presets"], until: app.buttons["Changed 1"])
        settled(app.buttons["Changed 1"]).tap()
        XCTAssert(app.buttons["01B Bypassed"].waitForNonExistence(timeout: 20))
        _ = try find(built)
        keepPicture("offline-listed")
        keepPictureOnItsSide("offline-listed")
        try tap(built, until: second)
        XCTAssert(first.exists)

        try tap(app.buttons["More for this preset"], until: app.buttons["Put back…"])
        keepPicture("offline-menu")
        settled(app.buttons["Put back…"]).tap()
        let back = try find(app.buttons["Put back"])
        keepPicture("offline-put-back")
        // Who swipes it away wants the way back, and can ask again.
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Put ' AND label ENDSWITH ' back as it was?'")).firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssert(back.waitForNonExistence(timeout: 20))
        XCTAssert(second.exists, "nothing is put back before somebody says so")
        // On an iPhone, the knobs are in a sheet of their own, which makes room for the question and comes back.
        let knob = app.descendants(matching: .any).matching(identifier: "knob").firstMatch
        try tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Klon Centaur, '")).firstMatch, until: knob)
        try tap(app.buttons["More for this preset"], until: app.buttons["Put back…"])
        try tap(app.buttons["Put back…"], until: back)
        keepPicture("offline-put-back-knobs")
        settled(app.buttons["Keep changes"]).tap()
        XCTAssert(back.waitForNonExistence(timeout: 20))
        _ = try find(knob)
        try tap(app.buttons["More for this preset"], until: app.buttons["Put back…"])
        try tap(app.buttons["Put back…"], until: back)
        settled(back).tap()
        XCTAssert(second.waitForNonExistence(timeout: 20))
        openAgain()
        _ = try find(copy)
        XCTAssertFalse(words("CONTAINS 'You changed'").exists)
    }
}

/// Sending what was changed offline. The pretend pedal is changed meanwhile, as somebody could do at home.
extension LiveTests {
    private var openList: XCUIElement { words("== 'Send changes to the pedal…'") }
    private var allDone: XCUIElement { words("CONTAINS 'All your changes are on the pedal'") }
    /// The box to tick for a preset in the list.
    private func tick(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND value ENDSWITH 'icked'", name)).firstMatch
    }

    /// The switch of the first effect.
    private var effect: XCUIElement { app.switches["Switch Klon Centaur"].firstMatch }

    /// The name on top of Live, with its slot.
    private func atTop(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "\(label),", "\(label) · ")).firstMatch
    }

    private func knob(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'knob' AND label BEGINSWITH %@", name)).firstMatch
    }

    private func flip() throws {
        let was = try find(effect).value as? String
        settled(effect).tap()
        for _ in 0..<40 where effect.value as? String == was { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertNotEqual(effect.value as? String, was)
    }

    /// Offline, another preset is only in the list.
    private func goTo(_ row: String) throws {
        try tap(app.buttons["Presets"], until: app.buttons[row])
        try tap(app.buttons[row], until: atTop(String(row.prefix(3))))
        _ = try find(effect)
    }

    private func openKnobs() throws {
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Klon Centaur, '")).firstMatch
        if !knob("Gain").exists { try tap(find(card), until: knob("Gain")) }
    }

    /// On an iPhone they are in a sheet over the page.
    private func closeKnobs() {
        if UIDevice.current.userInterfaceIdiom == .phone, knob("Gain").exists {
            app.swipeDown(velocity: .fast)
            XCTAssert(knob("Gain").waitForNonExistence(timeout: 20))
        }
    }

    /// Start with a new copy, and leave none that a later test would take for the pedal's first presets.
    @MainActor
    private func begin() async throws {
        Self.hasCopy = false
        addTeardownBlock { Self.hasCopy = false }
        try await openWithACopy()
        try tap(copy, until: effect)
    }

    /// Open a slot that nobody uses. The app remembers whether the list shows those.
    fileprivate func openAnEmptyOne() throws {
        try tap(app.buttons["Presets"], until: app.textFields["Find a preset"])
        let (empty, unused) = (app.buttons["02A New Preset"], app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Show ' AND label ENDSWITH ' unused slots'")
        ).firstMatch)
        if !empty.waitForExistence(timeout: 2) {
            for _ in 0..<5 where !(unused.exists && unused.isHittable) { app.swipeUp() }
            try tap(find(unused), until: empty)
        }
        for _ in 0..<5 where !empty.isHittable { app.swipeDown() }
        // An iPad has a tile for the first block in place of words.
        try tap(empty, until: app.buttons["Add a block…"])
    }

    /// Switch the first effect of the preset that shows, and save that.
    @MainActor
    private func change(_ label: String) throws {
        _ = try find(atTop(label))
        try flip()
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save on this '")).firstMatch
        try tap(find(app.buttons["Save here…"]), until: save)
        settled(save).tap()
        XCTAssert(save.waitForNonExistence(timeout: 20))
        _ = try find(words("BEGINSWITH '\(label) · Changed here'"))
    }

    /// Turn a knob of the first effect up by about a fifth of its way.
    @MainActor
    private func turnUp(_ name: String) throws {
        try openKnobs()
        let knob = knob(name)
        let was = settled(knob).value as? String ?? ""
        knob.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: knob.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        for _ in 0..<40 where knob.value as? String == was { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertNotEqual(knob.value as? String, was)
    }

    /// Go where the pedal is, and open the list.
    @MainActor
    private func openTheList(until button: String) throws {
        app.terminate()
        open(try told("PI_WITH_PRESETS"))
        // It asks by itself, once the pedal is there.
        try tap(find(app.buttons["Review and send"]), until: app.buttons[button])
    }

    /// Scroll the list as a finger does until this shows. The list moves under its title and the button below it, and the
    /// tests would tap what covers a row.
    private func inList(_ element: XCUIElement) throws -> XCUIElement {
        let bottom = app.buttons.matching(
            NSPredicate(format: "label == 'Send' OR label ENDSWITH ' first' OR label CONTAINS ' preset' AND label BEGINSWITH 'Send '")
        ).firstMatch
        let top = app.buttons["Close"].frame.maxY + 90 // below the words on top
        for _ in 0..<10 {
            let place = settled(try find(element)).frame
            let isAbove = place.minY < top
            if !isAbove, place.maxY < bottom.frame.minY { break }
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: isAbove ? 150 : -150)))
        }
        return element
    }

    /// Only these slots are different, and the others are as they were.
    private func changed(since before: [Slot]) async throws -> [Int] {
        let now = try await slots()
        return now.indices.filter { now[$0] != before[$0] }
    }

    @MainActor
    func testSendingAndAnswering() async throws {
        try await begin()
        try turnUp("Gain") // from 4.2
        // As the pedal writes it, and not the mere number, which is below 1.
        let turned = try XCTUnwrap(knob("Gain").value as? String)
        closeKnobs()
        XCTAssertNotNil(turned.range(of: "^[56][.][0-9]$", options: .regularExpression), turned)
        for (at, row) in ["01A Full Rig", "01B Bypassed", "01C More Drive", "01D Snapshots"].enumerated() {
            if at > 0 { try goTo(row) }
            try change(String(row.prefix(3)))
        }
        try await play("change", ["slot": 1])
        try await play("change", ["slot": 2])
        let before = try await slots()
        try openTheList(until: "Send 4 presets")
        // Only the server knows how the pedal writes the new value, so that comes a moment later.
        _ = try find(words("CONTAINS 'Gain from 4.2 to \(turned).'"))
        XCTAssert(words("CONTAINS 'from on to off'").exists || words("CONTAINS 'from off to on'").exists)
        keepPicture("sending-list")

        // What nobody touched goes at once. The others get a question, and nothing is written before the answer.
        try tap(app.buttons["Send 4 presets"], until: words("CONTAINS '3 presets need an answer from you'"))
        var now = try await changed(since: before)
        XCTAssertEqual(now, [3])
        keepPicture("sending-questions")
        keepPictureOnItsSide("sending-questions")
        let notSent = words("CONTAINS 'Not sent. It stays on this phone.'")
        try tap(inList(app.buttons["Not now"].firstMatch), until: notSent) // the one that plays
        try tap(inList(tick("01A Full Rig")), until: app.buttons["Send 1 preset"])
        let sendIt = app.buttons["Send it now"]
        try tap(app.buttons["Send 1 preset"], until: sendIt)
        try tap(inList(sendIt), until: words("BEGINSWITH '01A has your changes now'"))
        try tap(inList(app.buttons["Replace the one on the pedal"].firstMatch), until: words("BEGINSWITH '01B has your changes now'"))
        try tap(inList(app.buttons["Keep both, put mine in 02A"]), until: allDone)
        keepPicture("sending-done")
        now = try await changed(since: before)
        XCTAssertEqual(now, [0, 1, 3, 4])
        let after = try await slots()
        XCTAssertEqual(after[4].name, before[2].name)
        try tap(find(app.buttons["Done"]), until: app.buttons["Play"])
        XCTAssertFalse(openList.exists)
    }

    /// Presets with other blocks are built by the pedal. Somebody is asked first, once for all of them.
    @MainActor
    func testSendingWhatThePedalBuilds() async throws {
        try await begin()
        try openKnobs()
        let remove = app.buttons["Remove"].firstMatch
        for _ in 0..<5 where !(remove.exists && remove.isHittable) { app.swipeUp() }
        settled(try find(remove)).tap()
        XCTAssert(effect.waitForNonExistence(timeout: 20))
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save on this '")).firstMatch
        for _ in 0..<5 where !(app.buttons["Save here…"].exists && app.buttons["Save here…"].isHittable) { app.swipeDown() }
        try tap(find(app.buttons["Save here…"]), until: save)
        settled(save).tap()
        _ = try find(words("BEGINSWITH '01A · Changed here'"))

        // A new one, in a slot that nobody uses.
        try openAnEmptyOne()
        let search = app.textFields["Find by name"]
        try tap(find(app.buttons["Add a block…"]), until: search)
        settled(search).tap()
        search.typeText("TS808")
        settled(try find(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'TS808'")).firstMatch)).tap()
        _ = try find(app.switches["Switch Ibanez TS808 Tube Screamer"].firstMatch)
        closeKnobs()
        let name = app.textFields["Name of the new preset"]
        try tap(find(app.buttons["Save here…"]), until: app.buttons["Save as new…"])
        try tap(app.buttons["Save as new…"], until: name)
        name.typeText("Airplane")
        try tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save to '")).firstMatch, until: words("CONTAINS 'Airplane'"))

        let before = try await slots()
        try openTheList(until: "Send 2 presets")
        _ = try find(words("CONTAINS 'The pedal has to build this one'"))
        keepPicture("building-list")
        let build = app.buttons["Build and send"]
        try tap(app.buttons["Send 2 presets"], until: build)
        try await Task.sleep(for: .seconds(1)) // it slides in
        keepPicture("building-question")
        keepPictureOnItsSide("building-question")
        var now = try await changed(since: before)
        XCTAssertEqual(now, [], "nothing is built before somebody agreed")
        settled(build).tap()
        // The one that plays needs its own yes.
        let sendIt = app.buttons["Send it now"]
        _ = try find(sendIt, 120)
        keepPicture("building-asks")
        settled(sendIt).tap()
        _ = try find(allDone, 120)
        keepPicture("building-done")
        now = try await changed(since: before)
        XCTAssertEqual(now.count, 2)
        XCTAssert(now.contains(0))
        let after = try await slots()
        XCTAssert(after.contains { $0.name == "Airplane" })
    }

    /// What was changed for one pedal is not offered to another. It is there again with the first one.
    @MainActor
    func testChangesAreForOnePedal() async throws {
        try await begin()
        try change("01A")
        let other = try told("PI")
        app.terminate()
        open(other)
        let another = try find(app.alerts["Is this the same pedal?"].buttons["Another pedal"])
        keepPicture("same-pedal")
        another.tap()
        _ = try find(app.buttons["Connected to \(other). Change"])
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertFalse(app.buttons["Review and send"].waitForExistence(timeout: 5))
        XCTAssertFalse(openList.exists)
        try openTheList(until: "Send 1 preset")
    }

    /// The app is opened while the Pi is off. Once it is back, the app finds it, and asks about the changes by itself.
    @MainActor
    func testTheQuestionOnceThePiIsBack() async throws {
        try await begin()
        try change("01A")
        let before = try await slots()
        try await play("cut")
        addTeardownBlock { try await self.play("reconnect") }
        app.terminate()
        open(try told("PI_WITH_PRESETS"))
        _ = try find(words("BEGINSWITH 'Your Pi does not answer'"))
        XCTAssertFalse(app.buttons["Review and send"].exists)
        try await play("reconnect")
        let question = app.staticTexts["You changed 1 preset offline"]
        _ = try find(question)
        keepPicture("question")
        settled(app.buttons["Not now"]).tap()
        XCTAssert(question.waitForNonExistence(timeout: 20))
        // Once is enough. The button is still there.
        try await Task.sleep(for: .seconds(5))
        XCTAssertFalse(question.exists)
        keepPicture("question-later")
        try tap(openList, until: app.buttons["Send 1 preset"], still: Self.onStart)
        let now = try await changed(since: before)
        XCTAssertEqual(now, [], "nothing is sent before somebody says so")
    }

    /// The Pi goes away while the start page shows, and comes back. The page asks again, as nobody answered.
    @MainActor
    func testTheQuestionIsAskedAgain() async throws {
        try await begin()
        try change("01A")
        app.terminate()
        open(try told("PI_WITH_PRESETS"))
        let question = app.staticTexts["You changed 1 preset offline"]
        _ = try find(question)
        addTeardownBlock { try await self.play("reconnect") }
        try await play("cut")
        XCTAssert(question.waitForNonExistence(timeout: 60))
        try await play("reconnect")
        try tap(find(app.buttons["Review and send"]), until: app.buttons["Send 1 preset"])

        // The button is in reach with very large text too.
        let usual = app.launchArguments
        defer { app.launchArguments = usual }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        try openTheList(until: "Send 1 preset")
        XCTAssert(app.buttons["Send 1 preset"].isHittable)
        keepPicture("sending-very-large")
        keepPictureOnItsSide("sending-very-large")
    }

    /// A copy whose slot has a name by now, and a preset that is deleted here and was changed on the pedal.
    @MainActor
    func testSendingACopyAndADeletion() async throws {
        try await begin()
        try flip()
        let name = app.textFields["Name of the new preset"]
        try tap(find(app.buttons["Save here…"]), until: app.buttons["Save as new…"])
        try tap(app.buttons["Save as new…"], until: name)
        // It has the old name. At its end, to take that away.
        settled(name).coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let old = name.value as? String ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "My Copy")
        try tap(find(app.buttons["Save to 02A"]), until: atTop("02A"))
        try tap(app.buttons["Presets"], until: app.buttons["01B Bypassed"])
        try tap(find(app.buttons["Edit"]), until: app.buttons["Delete presets…"])
        try tap(app.buttons["Delete presets…"], until: app.buttons["Delete 01B Bypassed"])
        let confirm = app.buttons["Delete"]
        try tap(app.buttons["Delete 01B Bypassed"], until: confirm)
        keepPicture("offline-delete")
        settled(confirm).tap()
        XCTAssert(confirm.waitForNonExistence(timeout: 20))
        settled(app.buttons["Done"]).tap()
        let gone = app.buttons.matching(NSPredicate(format: "label == '01B Bypassed' AND value CONTAINS 'Deleted here'")).firstMatch
        settled(try find(app.buttons["Changed 2"])).tap()
        XCTAssert(app.buttons["01C More Drive"].waitForNonExistence(timeout: 20))
        _ = try find(gone)
        keepPicture("offline-deleted")

        try await play("change", ["slot": 1])
        try await play("rename", ["slot": 4, "name": "Taken"])
        let before = try await slots()
        // To delete one takes a tick of its own.
        try openTheList(until: "Send 1 preset")
        keepPicture("sending-deletion")
        try tap(inList(tick("01B Bypassed")), until: app.buttons["Send 1 preset, delete 1"])
        try tap(app.buttons["Send 1 preset, delete 1"], until: words("CONTAINS '2 presets need an answer from you'"))
        var now = try await changed(since: before)
        XCTAssertEqual(now, [])
        keepPicture("sending-deletion-questions")
        let both = app.buttons["Keep both, put mine in 02B"]
        try tap(inList(app.buttons["Delete “Bypassed”"]), until: words("CONTAINS '1 preset needs an answer from you'"))
        try tap(inList(both), until: allDone)
        now = try await changed(since: before)
        XCTAssertEqual(now, [1, 5])
        let after = try await slots()
        XCTAssertEqual(after[1].name.trimmingCharacters(in: .whitespaces), "New Preset")
        XCTAssertEqual(after[5].name, "My Copy")
    }

    /// The pedal is unplugged, and then the connection is lost after the preset was written, but before the answer.
    @MainActor
    func testSendingAgainAfterTheConnectionWasLost() async throws {
        try await begin()
        try change("01A")
        try goTo("01B Bypassed")
        try change("01B")
        try goTo("01C More Drive")
        try change("01C")
        let before = try await slots()
        try openTheList(until: "Send 3 presets")
        try tap(inList(tick("01A Full Rig")), until: app.buttons["Send 2 presets"])
        try await play("unplug")
        _ = try find(words("CONTAINS 'The pedal is not connected right now'"))
        XCTAssertFalse(app.buttons["Send 2 presets"].isEnabled)
        try await play("plug")
        for _ in 0..<120 where !app.buttons["Send 2 presets"].isEnabled { try await Task.sleep(for: .milliseconds(500)) }

        try await play("cut_after_writing")
        settled(app.buttons["Send 2 presets"]).tap()
        _ = try find(words("CONTAINS 'The server did not answer. Send it again to see whether it arrived.'"))
        keepPicture("sending-lost")
        var now = try await changed(since: before)
        XCTAssertEqual(now, [1])
        openAgain()
        _ = try find(words("CONTAINS 'You changed 3 presets on this'"))

        // The one that arrived is known, so there is no question about it, and it is not written twice.
        try await play("reconnect")
        let written = try await slots()
        try openTheList(until: "Send 3 presets")
        try tap(inList(tick("01A Full Rig")), until: app.buttons["Send 2 presets"])
        try tap(app.buttons["Send 2 presets"], until: words("BEGINSWITH '01C has your changes now'"))
        XCTAssert(words("BEGINSWITH '01B has your changes now'").exists)
        now = try await changed(since: written)
        XCTAssertEqual(now, [2])

        // Closed right away, before there can be a new copy, Offline still has what was sent.
        openAgain()
        _ = try find(words("CONTAINS 'You changed 1 preset on this'"))
        try tap(copy, until: atTop("01A"))
        for (row, value) in [("01A Full Rig", "Off"), ("01B Bypassed", "On"), ("01C More Drive", "Off")] {
            try goTo(row)
            XCTAssertEqual(try find(effect).value as? String, value, row)
        }
    }
}

/// The list of presets, which the app draws.
extension LiveTests {
    @MainActor
    func testTheListOfPresets() async throws {
        let address = try told("PI_WITH_PRESETS")
        Self.hasCopy = false // what is moved and deleted here is not for the other tests
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        let before = try await slots()
        open(address, forgetEdits: true)
        let list = app.buttons["Presets"]
        try tap(find(app.buttons["Play"]), until: list, still: Self.onStart)
        let row = { (words: String) in self.app.buttons[words] }
        let first = row("01A Full Rig")
        try tap(list, until: first)
        keepPicture("presets")
        keepPictureOnItsSide("presets")

        let search = app.textFields["Find a preset"]
        settled(search).tap()
        search.typeText("drive")
        XCTAssert(first.waitForNonExistence(timeout: 20))
        _ = try find(row("01C More Drive"))
        settled(app.buttons["Clear"]).tap()
        _ = try find(first)
        search.typeText("\n") // the keyboard goes

        try tap(app.buttons["Favorite 01C More Drive"], until: app.buttons.matching(
            NSPredicate(format: "label == 'Favorite 01C More Drive' AND selected == YES")
        ).firstMatch)
        settled(app.buttons["Favorites"]).tap()
        XCTAssert(first.waitForNonExistence(timeout: 20))
        keepPicture("presets-favorites")
        settled(app.buttons["All"]).tap()

        // A question comes first, and nothing is written if the answer is no.
        try tap(find(app.buttons["Edit"]), until: app.buttons["Delete presets…"])
        try tap(app.buttons["Delete presets…"], until: row("Delete 01B Bypassed"))
        let keep = app.buttons["Keep it"]
        try tap(row("Delete 01B Bypassed"), until: keep)
        keepPicture("presets-delete")
        settled(keep).tap()
        XCTAssert(keep.waitForNonExistence(timeout: 20))
        var now = try await slots()
        XCTAssertEqual(now, before)
        try tap(row("Delete 01B Bypassed"), until: keep)
        settled(app.buttons["Delete"]).tap()
        for _ in 0..<60 where try await slots() == before { try await Task.sleep(for: .milliseconds(500)) }
        now = try await slots()
        XCTAssertEqual(now.indices.filter { now[$0] != before[$0] }, [1])
        settled(app.buttons["Done"]).tap()

        try tap(find(app.buttons["Edit"]), until: app.buttons["Move presets"])
        try tap(app.buttons["Move presets"], until: row("Move 01C More Drive"))
        try tap(row("Move 01C More Drive"), until: row("To 01D Snapshots"))
        try tap(row("To 01D Snapshots"), until: app.buttons["Move"])
        keepPicture("presets-move")
        settled(app.buttons["Move"]).tap()
        // One slot is written after the other.
        let moved = ["Snapshots", "More Drive"]
        for _ in 0..<60 where try await slots()[2...3].map(\.name) != moved { try await Task.sleep(for: .milliseconds(500)) }
        now = try await slots()
        XCTAssertEqual(now[2...3].map(\.name), moved)
        // Further away, there are two ways.
        try tap(find(row("Move 01D More Drive")), until: row("To 01A Full Rig"))
        try tap(row("To 01A Full Rig"), until: app.buttons["Make room"])
        XCTAssert(app.buttons["Swap"].isHittable && app.buttons["Cancel"].isHittable)
        keepPicture("presets-move-ways")
        keepPictureOnItsSide("presets-move-ways")
        settled(app.buttons["Cancel"]).tap()
        XCTAssert(app.buttons["Make room"].waitForNonExistence(timeout: 20))
        let after = try await slots()
        XCTAssertEqual(after, now)
        settled(app.buttons["Done"]).tap()

        try tap(find(row("01D More Drive")), until: app.buttons["01D, More Drive"])
    }
}

/// The lock that somebody can switch on. What iOS would answer is made up, as no test can show it a face.
extension LiveTests {
    func testTheLock() throws {
        app.launchEnvironment["FIREWALKER_LOCK"] = "refuse"
        defer { app.launchEnvironment["FIREWALKER_LOCK"] = nil }
        open(try told("PI"), forgetEdits: true)
        let unlock = try find(app.buttons["Unlock"])
        keepPicture("locked")
        settled(unlock).tap()
        XCTAssertFalse(app.buttons["Play"].waitForExistence(timeout: 5), "it opened without the owner")
        XCTAssert(unlock.exists)
        app.terminate()

        app.launchEnvironment["FIREWALKER_LOCK"] = "allow"
        open(try told("PI"))
        _ = try find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertFalse(unlock.exists)
        // Somebody who comes right back is not asked.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999)).press(
            forDuration: 0.05, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 1
        )
        keepPicture("open-apps") // nothing of the pedal shows there
        app.activate()
        _ = try find(app.buttons["Play"])
        XCTAssertFalse(unlock.exists)
    }
}

/// What the app tells the Pi itself, without a page.
extension LiveTests {
    @MainActor
    func testLettingGoOfThePedal() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        open(address, forgetEdits: true)
        let (disconnect, reconnect) = (app.buttons["Disconnect"], app.buttons["Reconnect"])
        _ = try find(app.staticTexts["Connected to the HX Stomp XL."])
        try tap(find(disconnect), until: reconnect, still: Self.onStart)
        var now = try await state(address)
        XCTAssertEqual(now["released"] as? Bool, true)
        XCTAssertFalse(app.buttons["Play"].isEnabled)
        keepPicture("let-go")
        try tap(reconnect, until: disconnect, still: Self.onStart)
        now = try await state(address)
        XCTAssertEqual(now["released"] as? Bool, false)
        _ = try find(app.staticTexts["Connected to the HX Stomp XL."])
    }
}

/// What leaves the app as a file.
extension LiveTests {
    /// Open one of the pages under More. On an iPad, the list of them stays there.
    private func openFromMore(_ name: String, until next: XCUIElement) throws {
        if !app.navigationBars["More"].exists { try tap(find(app.buttons["More"]), until: app.navigationBars["More"]) }
        let row = app.navigationBars["More"].exists ? app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ", ")).firstMatch : app.buttons[name]
        // At the left, where the list is on an iPad too. The bar covers what is at the bottom.
        let end = app.buttons["More"].frame.minY
        for up in [true, false] {
            for _ in 0..<5 where !(row.exists && row.isHittable && row.frame.maxY < end) {
                let (low, high) = (CGVector(dx: 0.2, dy: 0.75), CGVector(dx: 0.2, dy: 0.35))
                app.coordinate(withNormalizedOffset: up ? low : high).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: up ? high : low))
            }
        }
        try tap(find(row), until: next)
    }

    /// iOS offers where to put the file. Its name has to be there.
    private func expectFile(_ name: String, _ picture: String) throws {
        _ = try find(app.descendants(matching: .any).matching(identifier: "ActivityListView").firstMatch)
        XCTAssert(words("CONTAINS '\(name)'").waitForExistence(timeout: 20), name)
        keepPicture(picture)
        let close = app.buttons["header.closeButton"]
        // An iPad has no button for it there. A tap beside it does the same.
        if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.1)).tap() }
        XCTAssert(app.descendants(matching: .any).matching(identifier: "ActivityListView").firstMatch.waitForNonExistence(timeout: 20))
    }

    @MainActor
    func testSavingFiles() async throws {
        try await play("reset")
        open(try told("PI_WITH_PRESETS"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        let share = app.buttons["Share this preset"]
        try openFromMore("Import and export", until: share)
        settled(share).tap()
        try expectFile("01A Full Rig", "file-preset")
        settled(try find(app.buttons["Share all presets"])).tap()
        try expectFile("HX Stomp XL setlist", "file-setlist")
    }

    func testDownloadingAnIdea() throws {
        open(try told("PI"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        let (record, stop) = (app.buttons["Record an idea"], app.buttons["Stop recording"])
        // The Live page has such a button too.
        try tap(app.buttons["Ideas"], until: app.navigationBars["Ideas"])
        try tap(record, until: stop)
        Thread.sleep(forTimeInterval: 2)
        keepPicture("recording")
        stop.tap()
        _ = try find(record)
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for ' AND NOT label BEGINSWITH 'More for this'")).firstMatch
        let download = app.buttons["Share the sound"]
        try tap(find(more), until: download)
        keepPicture("idea")
        settled(download).tap()
        try expectFile(" sound", "file-idea")
    }
}

/// The pages under More.
extension LiveTests {
    /// Each of them opens, and shows what the Pi said.
    @MainActor
    func testThePagesUnderMore() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        try await backUp(address)
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try tap(app.buttons["More"], until: app.navigationBars["More"])
        keepPicture("more-list")
        keepPictureOnItsSide("more-list")
        let pages: [(name: String, title: String, shows: XCUIElement)] = [
            ("Gear", "Gear", app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.searchFields.firstMatch),
            ("Backups", "Backups", app.buttons["Full system backup"]),
            ("Import and export", "Import and export", app.buttons["Share this preset"]),
            ("Device settings", "Device settings", words("BEGINSWITH 'The pedal did not say how it is set up'")),
            ("Impulse responses", "Impulse responses", words("CONTAINS 'slots are used'")),
            ("Firmware", "Firmware", app.buttons["Check for updates"]),
            ("Wi-Fi", "Wi-Fi", words("CONTAINS 'This only works on a Raspberry Pi'")),
            ("Copies on S3", "Copies on S3", app.buttons["Copy now"]),
            ("Processor and memory", "Processor and memory", words("CONTAINS 'This only works on a Raspberry Pi'")),
            ("Look and screen", "Look and screen", app.switches["Keep the screen on"]),
            ("Lower bar", "Lower bar", words("BEGINSWITH 'Choose up to four pages'")),
            ("Settings and privacy", "Settings and privacy", app.buttons["Privacy"]),
        ]
        for page in pages {
            try openFromMore(page.name, until: app.navigationBars[page.title])
            if page.name == "Settings and privacy" { app.swipeUp() } // it is the last one of a long page
            _ = try find(page.shows, 30)
            keepPicture("page \(page.name)")
            leavePage(page.title)
        }
        // The other pretend pedal comes with all of the server.
        open(try told("PI"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try openFromMore("Updates", until: app.navigationBars["Updates"])
        _ = try find(words("BEGINSWITH 'Your Pi has version'"), 30)
        keepPicture("page Updates")
    }

    /// Back to the list, where that does not stay.
    private func leavePage(_ title: String) {
        let back = app.navigationBars[title].buttons["More"].firstMatch
        if back.exists { settled(back).tap() }
    }

    /// Somebody chooses what the bar has, and it stays that way.
    func testTheLowerBar() throws {
        open(try told("PI"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try openFromMore("Lower bar", until: app.navigationBars["Lower bar"])
        let (tuner, tracks) = (app.switches["Tuner"].firstMatch, app.switches["Tracks"].firstMatch)
        XCTAssertEqual(try find(tuner).value as? String, "1")
        flick(tracks)
        _ = try find(words("== 'Four are on. Switch one off first.'"))
        XCTAssertEqual(tracks.value as? String, "0")
        flick(tuner)
        flick(tracks)
        XCTAssert(app.buttons["Tuner"].waitForNonExistence(timeout: 20))
        keepPicture("lower-bar")
        try tap(app.buttons["Tracks"].firstMatch, until: app.navigationBars["Tracks"])
        keepPicture("tracks")
        // The others have their usual four again.
        app.terminate()
        app.launch()
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        XCTAssert(app.buttons["Tracks"].exists)
        try openFromMore("Lower bar", until: app.navigationBars["Lower bar"])
        flick(tracks)
        flick(tuner)
        _ = try find(app.buttons["Tuner"])
    }

    /// A tap on the words of a switch does nothing in a list, so this is where the switch itself is.
    private func flick(_ element: XCUIElement) {
        settled(element).coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    func testASetList() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try openFromMore("Set lists", until: app.navigationBars["Set lists"])
        let name = app.textFields["Name"]
        try tap(find(app.buttons["New set list…"]), until: name)
        let list = "Friday \(Int.random(in: 100...999))"
        name.typeText(list)
        app.alerts.buttons["Create"].tap()
        _ = try find(app.navigationBars[list])
        try tap(find(app.buttons["Add songs…"]), until: app.buttons["01A Full Rig"])
        for song in ["01C More Drive", "01A Full Rig"] { settled(app.buttons[song]).tap() }
        keepPicture("add-songs")
        settled(app.buttons["Add 2 songs"]).tap()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'More Drive' AND label BEGINSWITH '1'")).firstMatch
        _ = try find(first)
        keepPicture("set-list")
        try tap(first, until: app.buttons["Next song"])
        try await expect(address, "the first song does not play") { $0["preset"] as? Int == 2 }
        keepPicture("set-list-live")
        try tap(find(app.buttons["Play"]), until: words("CONTAINS 'Song 1 of 2'"))
        keepPicture("set-list-play")
        keepPictureOnItsSide("set-list-play")
        settled(app.buttons["Next song"]).tap()
        try await expect(address, "the second song does not play") { $0["preset"] as? Int == 0 }
        _ = try find(words("CONTAINS 'Song 2 of 2'"))
        XCTAssertFalse(app.buttons["Next song"].isEnabled)
        // Somebody goes to another preset without the list.
        let other = app.buttons["01B Bypassed"]
        try tap(app.buttons["Presets"], until: other)
        settled(other).tap()
        try await expect(address, "the other preset does not play") { $0["preset"] as? Int == 1 }
        _ = try find(words("CONTAINS 'Song 2 of 2 is on 01A'"))
        keepPicture("set-list-elsewhere")
        // Nobody else should find it.
        try tap(app.buttons["More"], until: app.navigationBars[list])
        try tap(app.buttons["More for this set list"], until: app.buttons["Delete set list…"])
        try tap(app.buttons["Delete set list…"], until: app.alerts.buttons["Delete"])
        app.alerts.buttons["Delete"].tap()
        XCTAssert(app.buttons["Next song"].waitForNonExistence(timeout: 20))
    }

    func testTheTuner() throws {
        open(try told("PI"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        app.buttons["Tuner"].tap()
        Thread.sleep(forTimeInterval: 4)
        keepPicture("tuner")
        keepPictureOnItsSide("tuner")
        // The pretend pedal has no sound, so the app is told what it would hear.
        for (name, hertz, says) in [("flat", "115.6", "low"), ("right", "82.41", "in tune")] {
            app.launchEnvironment["FIREWALKER_HZ"] = hertz
            open(try told("PI"), forgetEdits: true)
            try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
            app.buttons["Tuner"].tap()
            _ = try find(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", says)).firstMatch)
            keepPicture("tuner-\(name)")
            keepPictureOnItsSide("tuner-\(name)")
        }
    }
}

/// With the pedal there and nothing to look at, nobody has to tap to play. Somebody who goes back to the start page stays.
extension LiveTests {
    func testLiveOpensByItself() throws {
        open(try told("PI"), forgetEdits: true, goesOn: true)
        let (more, offline) = (app.buttons["More for this preset"], app.buttons["Work offline"])
        _ = try find(more)
        XCTAssertFalse(offline.exists)
        try tap(more, until: app.buttons["Start page"])
        try tap(app.buttons["Start page"], until: offline)
        XCTAssertFalse(more.waitForExistence(timeout: 5), "it went on again")
    }
}

/// The Live page with what it can change.
extension LiveTests {
    /// Wait until the pedal says so.
    private func expect(_ address: String, _ what: String, _ isSo: ([String: Any]) -> Bool) async throws {
        for _ in 0..<60 {
            if try await isSo(state(address)) { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail(what)
    }

    private func drive(_ state: [String: Any]) -> [String: Any] {
        (state["blocks"] as? [[String: Any]])?.first { $0["based_on"] as? String == "Klon Centaur" } ?? [:]
    }

    private func gain(_ state: [String: Any]) -> Double {
        (drive(state)["params"] as? [[String: Any]])?.first { $0["name"] as? String == "Gain" }?["value"] as? Double ?? -1
    }

    private func names(_ state: [String: Any]) -> [String] {
        let blocks = (state["blocks"] as? [[String: Any]])?.filter { $0["part_of"] as? Int == nil } ?? []
        let place = { (block: [String: Any]) in (block["lane"] as? Int ?? 0) * 100 + (block["position"] as? Int ?? 0) }
        return blocks.sorted { place($0) < place($1) }.map { $0["based_on"] as? String ?? $0["name"] as? String ?? "" }
    }

    /// The button of a block, in the list or among the cards.
    private func block(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "\(name), on", "\(name), off")).firstMatch
    }

    @MainActor
    func testOtherBlocks() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More for this preset"], still: Self.onStart)
        try tap(app.buttons["Edit"], until: block("Klon Centaur"))
        let before = try await names(state(address))
        XCTAssertEqual(before.first, "Klon Centaur")
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone

        // At the end, as nobody said where.
        let (add, find) = (app.buttons["Add a block…"], app.textFields["Find by name"])
        for _ in 0..<5 where !(add.exists && add.isHittable) { app.swipeUp() }
        try tap(add, until: find)
        keepPicture("gear")
        keepPictureOnItsSide("gear")
        settled(find).tap()
        find.typeText("ts808")
        let screamer = app.buttons.matching(NSPredicate(format: "label CONTAINS 'TS808'")).firstMatch
        _ = try self.find(screamer)
        keepPicture("gear-found")
        settled(screamer).tap()
        try await expect(address, "it was not added") { self.names($0).count == before.count + 1 }
        var now = try await names(state(address))
        XCTAssertEqual(Array(now.dropLast()), before)
        let added = try XCTUnwrap(now.last)
        XCTAssert(added.contains("TS808"), added)

        // Its knobs show. From there to the start.
        let move = app.buttons["Move"]
        for _ in 0..<5 where !(move.exists && move.isHittable) { app.swipeUp() }
        keepPicture("knobs-and-more")
        let first = app.buttons["Move here: First"]
        if isPhone { try tap(move, until: app.buttons["Cancel"]) } else {
            // From the menu of a long press, so that another block has its knobs open.
            for _ in 0..<5 where !(block(added).exists && block(added).isHittable) { app.swipeDown() }
            settled(block(added)).press(forDuration: 1.2)
            settled(app.collectionViews.buttons["Move…"]).tap()
            _ = try self.find(app.buttons["Cancel"])
        }
        for _ in 0..<5 where !(first.exists && first.isHittable) { app.swipeDown() }
        XCTAssert(app.buttons["Cancel"].isHittable, "the way out went away")
        keepPicture("moving")
        settled(first).tap()
        try await expect(address, "it was not moved") { self.names($0) == [added] + before }

        // Gone at once, and back again.
        if block(added).exists, !isPhone || !move.exists { settled(block(added)).tap() }
        let remove = app.buttons["Remove"]
        for _ in 0..<5 where !(remove.exists && remove.isHittable) { app.swipeUp() }
        settled(remove).tap()
        try await expect(address, "it was not removed") { self.names($0) == before }
        keepPicture("removed")
        settled(app.buttons["Undo"].firstMatch).tap()
        try await expect(address, "it did not come back") { self.names($0) == [added] + before }

        // The next amp, without the list.
        for _ in 0..<5 where !(block("Fender Twin Reverb").exists && block("Fender Twin Reverb").isHittable) { app.swipeDown() }
        settled(block("Fender Twin Reverb")).tap()
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Next amp: '")).firstMatch
        settled(try self.find(next)).tap()
        try await expect(address, "the amp is the same") { !self.names($0).contains("Fender Twin Reverb") }
        keepPicture("next-amp")
        let change = app.buttons[isPhone ? "Change to another" : "Change"]
        for _ in 0..<5 where !(change.exists && change.isHittable) { app.swipeUp() }
        try tap(change, until: find)
        keepPicture("changing")
        settled(app.buttons["Cancel"]).tap()
        if isPhone { app.swipeDown(velocity: .fast) }

        try tap(app.buttons["More for this preset"], until: app.buttons["Two paths…"])
        try tap(app.buttons["Two paths…"], until: app.buttons["Done"])
        settled(app.buttons["BOSS DM-2 on path 2"]).tap()
        _ = try self.find(words("CONTAINS 'on path 2: BOSS DM-2'"))
        keepPicture("paths")
        settled(app.buttons["Done"]).tap()
        try await expect(address, "there is no second path") { state in
            (state["blocks"] as? [[String: Any]])?.contains { $0["based_on"] as? String == "BOSS DM-2" && $0["lane"] as? Int == 1 } == true
        }
        now = try await names(state(address))
        XCTAssertEqual(now.count, before.count + 1)
        _ = try self.find(words("== 'Path 2'"))
        keepPicture("two-paths")
        keepPictureOnItsSide("two-paths")
    }

    @MainActor
    func testOtherBlocksWithVeryLargeText() async throws {
        let usual = app.launchArguments
        defer { app.launchArguments = usual }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        try await play("reset")
        open(try told("PI_WITH_PRESETS"), forgetEdits: true, goesOn: true)
        try tap(find(app.buttons["Edit"]), until: block("Klon Centaur"))
        let (add, cancel) = (app.buttons["Add a block…"], app.buttons["Cancel"])
        for _ in 0..<12 where !(add.exists && add.isHittable) { app.swipeUp() }
        try tap(add, until: app.textFields["Find by name"])
        keepPicture("gear-very-large")
        XCTAssert(settled(cancel).isHittable)
        cancel.tap()
        for _ in 0..<12 where !(block("Klon Centaur").exists && block("Klon Centaur").isHittable) { app.swipeDown() }
        settled(block("Klon Centaur")).press(forDuration: 1.2)
        let move = app.collectionViews.buttons["Move…"]
        for _ in 0..<3 where !(move.exists && move.isHittable) { app.swipeUp() }
        try tap(move, until: cancel)
        XCTAssert(settled(cancel).isHittable)
        keepPicture("moving-very-large")
        cancel.tap()
        let paths = app.buttons["Two paths…"]
        try tap(app.buttons["More for this preset"], until: paths)
        for _ in 0..<3 where !paths.isHittable { app.swipeUp() }
        try tap(paths, until: app.buttons["Done"])
        keepPicture("paths-very-large")
    }

    /// Everything about the whole preset: its note, tries, earlier versions, a copy, a surprise, and deleting it.
    @MainActor
    func testWholePreset() async throws {
        let address = try told("PI_WITH_PRESETS")
        Self.hasCopy = false // what is saved here is not for the other tests
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        open(address, forgetEdits: true)
        let more = app.buttons["More for this preset"]
        try tap(find(app.buttons["Play"]), until: more, still: Self.onStart)
        try tap(app.buttons["Edit"], until: block("Klon Centaur"))
        /// Opens the menu, and taps something in it.
        func choose(_ words: String, until next: XCUIElement) throws {
            let button = app.buttons[words]
            try tap(more, until: button)
            _ = settled(button) // the menu opens first
            for _ in 0..<3 where !button.isHittable { app.swipeUp() }
            try tap(button, until: next)
        }
        let before = try await names(state(address))

        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Note' OR placeholderValue BEGINSWITH 'Such as'")).firstMatch
        try choose(app.buttons["Change the note…"].exists ? "Change the note…" : "Add a note…", until: app.navigationBars["Note for 01A"])
        settled(try find(field)).tap()
        field.typeText("For the second song")
        keepPicture("note")
        settled(app.navigationBars.buttons["Keep"]).tap()
        _ = try find(app.buttons["Note: For the second song"])

        // Two tries, and back to the first.
        try choose("Keep as a try", until: app.buttons["Try 1"])
        settled(app.switches["Switch Klon Centaur"].firstMatch).tap()
        try await expect(address, "nothing was changed") { $0["edited"] as? Bool == true }
        try tap(app.buttons["Keep as a try"], until: app.buttons["Try 2"])
        keepPicture("tries")
        settled(app.buttons["Try 1"]).tap()
        try await expect(address, "the first try does not play") { $0["trying"] as? Int == 1 }
        try tap(app.buttons["Compare"], until: words("CONTAINS 'Klon Centaur: Switch'"))
        keepPicture("compare-tries")
        settled(app.buttons["Done"]).tap()

        // A surprise, which is let go of for an earlier version.
        try choose("Surprise me", until: words("BEGINSWITH 'Surprise: '"))
        try await expect(address, "it sounds the same") { self.names($0) != before }
        keepPicture("surprise")
        let save = app.buttons["Save…"]
        let saves = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save to '")).firstMatch
        try tap(save, until: saves)
        settled(saves).tap()
        try await expect(address, "it was not saved") { $0["edited"] as? Bool == false }
        let version = app.cells.buttons.firstMatch
        try choose("Earlier versions…", until: app.navigationBars["Earlier versions of 01A"])
        _ = try find(words("CONTAINS 'more'"))
        keepPicture("versions")
        try tap(version, until: app.buttons["Hear it"])
        keepPicture("version")
        settled(app.buttons["Hear it"]).tap()
        _ = try find(words("CONTAINS 'Save keeps it.'"))
        try await expect(address, "the version does not play") { self.names($0) == before && $0["edited"] as? Bool == true }
        keepPicture("hearing-a-version")
        keepPictureOnItsSide("hearing-a-version")
        try choose("Earlier versions…", until: app.navigationBars["Earlier versions of 01A"])
        let old = app.cells.buttons.matching(NSPredicate(format: "NOT label CONTAINS 'Never saved'")).firstMatch
        try tap(old, until: app.buttons["Put back"])
        settled(app.buttons["Put back"]).tap()
        try await expect(address, "it was not put back") { self.names($0) == before && $0["edited"] as? Bool == false }
        _ = try find(words("CONTAINS 'is as it was on'"))
        XCTAssert(words("CONTAINS 'Save keeps it.'").waitForNonExistence(timeout: 20), "there is nothing left to save")

        try choose("Copy to another slot…", until: app.buttons["Cancel"])
        keepPicture("copy")
        settled(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Copy to ' AND NOT label BEGINSWITH 'Copy to another'")).firstMatch).tap()
        _ = try find(words("CONTAINS 'now too.'"))

        try choose("Delete…", until: app.buttons["Keep it"])
        keepPicture("delete")
        settled(app.buttons["Delete"]).tap()
        try await expect(address, "it is still there") { self.names($0).isEmpty }
    }

    private func movers(_ state: [String: Any]) -> [String] {
        (state["assignments"] as? [[String: Any]] ?? []).map { assignment in
            let controller = assignment["controller"] as? [String: Any] ?? [:]
            let travel = (assignment["travel"] as? [String: Any])?["min"] as? Double
            return "\(assignment["param"] as? Int ?? -1) \(controller["kind"] ?? "")\(controller["number"] ?? "")"
                + (travel.map { $0 > 0 ? " from higher" : "" } ?? "")
        }
    }

    @MainActor
    func testFootswitches() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More for this preset"], still: Self.onStart)
        try tap(app.buttons["Edit"], until: block("Klon Centaur"))
        settled(block("Klon Centaur")).tap()
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Footswitches'")).firstMatch
        _ = try find(open)
        for _ in 0..<5 where !open.isHittable { app.swipeUp() }
        // On an iPad, the button "Footswitches" is still there behind the sheet.
        let footswitch = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Footswitch' AND NOT label BEGINSWITH 'Footswitches'")).firstMatch
        try tap(open, until: app.buttons["Done"])
        let before = try await Set(movers(state(address)))
        try tap(footswitch, until: app.buttons["Footswitch 4"])
        settled(app.buttons["Footswitch 4"]).tap()
        try await expect(address, "the footswitch was not assigned") { self.movers($0).contains("-1 footswitch4") }
        _ = try find(app.buttons["Works while held"])
        keepPicture("footswitches")
        settled(app.buttons["Works while held"]).tap()
        try await expect(address, "it does not work while held") { state in
            (state["footswitches"] as? [[String: Any]])?.contains { $0["number"] as? Int == 4 && $0["momentary"] as? Bool == true } == true
        }

        let gain = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gain'")).firstMatch
        for _ in 0..<5 where !(gain.exists && gain.isHittable) { app.swipeUp() }
        try tap(gain, until: app.buttons["Expression pedal 1"])
        settled(app.buttons["Expression pedal 1"]).tap()
        try await expect(address, "the pedal was not assigned") { Set(self.movers($0)).subtracting(before).contains("0 pedal1") }
        let from = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'knob' AND label BEGINSWITH 'From'")).firstMatch
        for _ in 0..<5 where !(from.exists && from.isHittable) { app.swipeUp() }
        keepPicture("expression-pedal")
        settled(from).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        try await expect(address, "the travel is the same") { self.movers($0).contains("0 pedal1 from higher") }
        keepPictureOnItsSide("expression-pedal")
    }

    /// Nothing that somebody needs may be out of reach, also with the largest text that iOS has.
    func testLiveWithVeryLargeText() throws {
        let usual = app.launchArguments
        defer { app.launchArguments = usual }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        open(try told("PI"), forgetEdits: true, goesOn: true)
        _ = try find(app.buttons["More for this preset"])
        settled(app.buttons["Play"]).tap()
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Snapshot 4'")).firstMatch
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Next: '")).firstMatch
        XCTAssert(settled(last).isHittable)
        XCTAssert(next.isHittable)
        keepPicture("play-very-large")
        keepPictureOnItsSide("play-very-large")
        let save = app.buttons["Save…"]
        try tap(app.buttons["Edit"], until: save)
        XCTAssertLessThanOrEqual(settled(save).frame.maxY, app.buttons["Tuner"].frame.minY)
        keepPicture("edit-very-large")
        keepPictureOnItsSide("edit-very-large")
        if UIDevice.current.userInterfaceIdiom == .phone {
            try tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'MXR Dyna Comp'")).firstMatch, until: app.descendants(matching: .any).matching(identifier: "knob").firstMatch)
        }
        // A tap on the value has the fine steps, also with text of this size.
        let knob = app.descendants(matching: .any).matching(identifier: "knob").firstMatch
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More ' AND label != 'More for this preset'")).firstMatch
        for _ in 0..<5 where !(knob.exists && knob.isHittable) { app.swipeUp() }
        settled(try find(knob)).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)).tap()
        _ = try find(more)
        keepPicture("knobs-very-large")
    }

    @MainActor
    func testEditing() async throws {
        let address = try told("PI_WITH_PRESETS")
        Self.hasCopy = false // what is saved here is not for the other tests
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        open(address, forgetEdits: true)
        let pedal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Klon Centaur'")).firstMatch
        try tap(find(app.buttons["Play"]), until: app.buttons["More for this preset"], still: Self.onStart)
        try tap(app.buttons["Edit"], until: pedal)
        keepPicture("edit")
        let wasOn = try await drive(state(address))["enabled"] as? Bool
        settled(app.descendants(matching: .any)["Switch Klon Centaur"].firstMatch).tap()
        try await expect(address, "the switch did not reach the pedal") { self.drive($0)["enabled"] as? Bool != wasOn }

        // The whole row is the handle.
        settled(pedal).tap()
        let knob = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Gain'")).firstMatch
        settled(try find(knob))
            .coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: knob.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        try await expect(address, "the knob did not reach the pedal") { self.gain($0) > 0.5 }
        keepPicture("knobs")
        keepPictureOnItsSide("knobs")
        // On an iPhone they are in a sheet, which changes to another block that somebody taps above it.
        if UIDevice.current.userInterfaceIdiom == .phone {
            let other = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fender Twin Reverb,'")).firstMatch
            settled(other).tap()
            _ = try find(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Drive'")).firstMatch)
            try await Task.sleep(for: .seconds(1))
            XCTAssert(snapshot(1).isHittable, "the knobs cover the snapshots")
            keepPicture("knobs-of-another")
            XCTAssert(app.buttons["Undo"].isHittable && app.buttons["Play the saved version"].isHittable, "they are not with the knobs")
            app.swipeDown(velocity: .fast)
        }

        let turned = try await gain(state(address))
        settled(app.buttons["Undo"]).tap()
        try await expect(address, "nothing was undone") { self.gain($0) < turned }
        settled(app.buttons["Redo"]).tap()
        try await expect(address, "it was not done again") { self.gain($0) == turned }

        let back = app.buttons["Back to your changes"]
        try tap(app.buttons["Play the saved version"], until: back)
        // In Play too, as nothing else works there until then.
        settled(app.buttons["Play"]).tap()
        _ = try find(back)
        keepPicture("comparing-in-play")
        keepPictureOnItsSide("comparing-in-play")
        try tap(back, until: app.buttons["Next: 01B Bypassed"])
        try tap(app.buttons["Edit"], until: app.buttons["Save…"])
        try await expect(address, "the changes did not come back") { $0["comparing"] as? Bool == false && self.gain($0) == turned }

        // Another preset only after the question.
        try tap(app.buttons["Play"], until: app.buttons["Next: 01B Bypassed"])
        let stay = app.buttons["Stay here"]
        try tap(app.buttons["Next: 01B Bypassed"], until: stay)
        keepPicture("leaving")
        settled(stay).tap()
        XCTAssert(stay.waitForNonExistence(timeout: 20))
        let still = try await state(address)
        XCTAssertEqual(still["preset"] as? Int, 0)
        XCTAssertEqual(still["edited"] as? Bool, true)

        // Without the pedal it stays here, and says so.
        try await play("cut")
        addTeardownBlock { try await self.play("reconnect") }
        let waiting = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reconnecting…' OR label BEGINSWITH 'Waiting for your Pi…'")).firstMatch
        _ = try find(waiting)
        XCTAssertFalse(app.buttons["Next: 01B Bypassed"].isEnabled)
        keepPicture("lost")
        try await play("reconnect")
        _ = try find(app.buttons["01A · Edited, Full Rig"])

        let save = app.buttons["Save to 01A"]
        try tap(app.buttons["Edit"], until: app.buttons["Save…"])
        try tap(app.buttons["Save…"], until: save)
        _ = try find(words("CONTAINS 'Gain from 4.2 to'"))
        keepPicture("save")
        try tap(app.buttons["Save as new…"], until: app.textFields["Name of the new preset"])
        keepPicture("save-as-new")
        app.textFields["Name of the new preset"].typeText(" and far more")
        _ = try find(words("BEGINSWITH 'That is too long'"))
        XCTAssertFalse(app.buttons["Save to 02A"].isEnabled)
        keepPictureOnItsSide("save-as-new")
        try tap(app.buttons["Back"], until: save)
        settled(save).tap()
        try await expect(address, "it was not saved") { $0["edited"] as? Bool == false }
        try tap(app.buttons["Play"], until: app.buttons["Next: 01B Bypassed"])
        settled(app.buttons["Next: 01B Bypassed"]).tap()
        try await expect(address, "the next one was not loaded") { $0["preset"] as? Int == 1 }
        _ = try find(app.buttons["01B, Bypassed"])
        keepPicture("play")
    }
}

/// What is replaced or deleted after a question on a page of its own.
extension LiveTests {
    @MainActor
    func testRestoringAPreset() async throws {
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        try await backUp(address)
        let before = try await slots()
        try await play("change", ["slot": 1])
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try openFromMore("Backups", until: app.navigationBars["Backups"])
        let changed = try await slots()
        XCTAssertNotEqual(changed, before)
        let restore = app.buttons["Restore 01B Bypassed"]
        try tap(find(app.cells.buttons.matching(NSPredicate(format: "label CONTAINS 'All presets'")).firstMatch), until: restore)
        let cancel = app.buttons["Cancel"]
        try tap(restore, until: cancel)
        keepPicture("restore")
        settled(cancel).tap()
        XCTAssert(cancel.waitForNonExistence(timeout: 20))
        let still = try await slots()
        XCTAssertEqual(still, changed, "nobody said yes")
        try tap(restore, until: cancel)
        settled(app.buttons["Restore"]).tap()
        for _ in 0..<60 where try await slots() != before { try await Task.sleep(for: .milliseconds(500)) }
        let after = try await slots()
        XCTAssertEqual(after, before)
        _ = try find(app.navigationBars["Backups"])
        XCTAssert(restore.waitForNonExistence(timeout: 20), "the page before shows how it went")
    }

    func testDeletingAnIdea() throws {
        open(try told("PI"), forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        let (record, stop) = (app.buttons["Record an idea"], app.buttons["Stop recording"])
        try tap(app.buttons["Ideas"], until: app.navigationBars["Ideas"])
        try tap(record, until: stop)
        Thread.sleep(forTimeInterval: 2)
        stop.tap()
        _ = try find(record)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for ' AND NOT label BEGINSWITH 'More for this'"))
        _ = try find(all.firstMatch)
        let count = all.count
        for answer in ["Keep it", "Delete"] {
            try tap(all.firstMatch, until: app.buttons["Delete…"])
            try tap(app.buttons["Delete…"], until: app.buttons["Keep it"])
            keepPicture("idea-delete")
            settled(app.buttons[answer]).tap()
            XCTAssert(app.buttons["Keep it"].waitForNonExistence(timeout: 20))
            if answer == "Keep it" { XCTAssertEqual(all.count, count) }
        }
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for ' AND NOT label BEGINSWITH 'More for this'")).element(boundBy: count - 1).waitForNonExistence(timeout: 20))
    }

    /// Only where the tests may put a file in the simulator's Files.
    @MainActor
    func testImportingAPreset() async throws {
        guard let files = ProcessInfo.processInfo.environment["FILES"] else { throw XCTSkip("no place for a file") }
        let address = try told("PI_WITH_PRESETS")
        try await play("reset")
        for _ in 0..<60 where try await ask(address, "/presets/0").0 != 200 { try await Task.sleep(for: .milliseconds(500)) }
        var source = URLRequest(url: try XCTUnwrap(URL(string: "http://\(address)/presets/2")))
        source.setValue("1", forHTTPHeaderField: "x-firewalker")
        let (data, answer) = try await URLSession.shared.data(for: source)
        XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200)
        try data.write(to: URL(fileURLWithPath: files).appending(path: "firewalker-try.hlx"))
        let before = try await slots()
        open(address, forgetEdits: true)
        try tap(find(app.buttons["Play"]), until: app.buttons["More"], still: Self.onStart)
        try openFromMore("Import and export", until: app.buttons["Share this preset"])
        try tap(find(app.buttons["Choose a file…"]), until: app.buttons["Browse"])
        keepPicture("import-files")
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'firewalker-try'")).firstMatch
        if !file.waitForExistence(timeout: 10) {
            settled(app.buttons["Browse"].firstMatch).tap()
            let here = app.cells.matching(NSPredicate(format: "label CONTAINS 'On My iPhone'")).firstMatch
            if here.waitForExistence(timeout: 10) { here.tap() }
        }
        settled(try find(file)).tap()
        _ = try find(app.buttons["Import More Drive"])
        let cancel = app.buttons["Cancel"]
        try tap(app.buttons["Import More Drive"], until: cancel)
        keepPicture("import-question")
        settled(app.buttons["Import"]).tap()
        for _ in 0..<60 where try await slots() == before { try await Task.sleep(for: .milliseconds(500)) }
        let after = try await slots()
        XCTAssertEqual(after.indices.filter { after[$0] != before[$0] }.count, 1)
        _ = try find(app.buttons["Share this preset"])
    }
}

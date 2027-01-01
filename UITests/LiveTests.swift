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

    private func find(_ element: XCUIElement, _ wait: TimeInterval = 20) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: wait), "\(element) is not there")
        return element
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
        _ = find(app.staticTexts["Simulated pedal. No USB needed."])
        _ = find(app.buttons["Connected to \(address). Change"])
        keepPicture("start")
        let proceed = find(app.buttons["Continue"])
        proceed.tap()

        let before = try await state(address)
        // A snapshot's button stays pressed, so iOS takes it for a switch.
        let name = try XCTUnwrap((before["snapshots"] as? [String])?.last)
        find(app.switches.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch).tap()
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
        find(app.switches.matching(NSPredicate(format: "label CONTAINS %@", first)).firstMatch).tap()
        for _ in 0..<40 {
            if try await state(address)["snapshot"] as? Int == 0 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("the live link did not come back")
    }

    func testThePasscodeIsAskedForOnce() throws {
        let (address, passcode) = (try told("PI_WITH_PASSCODE"), try told("PASSCODE"))
        open(address)
        let field = find(app.textFields["Passcode"])
        field.tap()
        field.typeText(passcode)
        keepPicture("passcode")
        app.buttons["Connect"].tap()
        _ = find(app.staticTexts["Simulated pedal. No USB needed."])
        app.terminate()
        open(address)
        _ = find(app.staticTexts["Simulated pedal. No USB needed."])
        XCTAssertFalse(app.textFields["Passcode"].exists)
    }

    func testAnotherPi() throws {
        open("127.0.0.1:9") // nobody is there
        let field = find(app.textFields["Address of your Pi"])
        _ = find(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your Pi does not answer'")).firstMatch, 40)
        keepPicture("not-found")
        field.tap()
        field.press(forDuration: 1.2)
        find(app.menuItems["Select All"]).tap()
        field.typeText(try told("PI") + "\n")
        // On a busy computer the first answers can take longer than the app waits for one. It asks again.
        let change = find(app.buttons["Connected to \(try told("PI")). Change"], 90)
        // The page moves its buttons until it knows the pedal. A tap before that can miss.
        _ = find(app.staticTexts["Simulated pedal. No USB needed."], 60)
        change.tap()
        _ = find(app.staticTexts["Type the address you open Firewalker at."])
    }
}

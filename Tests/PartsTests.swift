import XCTest
@testable import Firewalker

final class PartsTests: XCTestCase {
    func testAnAddressAsPeopleTypeIt() {
        let typed = [
            "firewalker.local": "http://firewalker.local", " Firewalker.local/ ": "http://firewalker.local",
            "192.168.1.20:8088": "http://192.168.1.20:8088", "http://10.73.71.1/#tuner": "http://10.73.71.1",
            "https://pedal.example.com": "https://pedal.example.com",
        ]
        for (text, url) in typed { XCTAssertEqual(PiAddress(text)?.url.absoluteString, url, text) }
        for bad in ["", "   ", "ftp://pi", "http://", "me@pi", "two words"] { XCTAssertNil(PiAddress(bad), bad) }
        XCTAssertEqual(PiAddress("firewalker.local")?.shown, "firewalker.local")
        XCTAssertEqual(PiAddress("https://pedal.example.com")?.shown, "https://pedal.example.com")
    }

    func testWhatAPageAsksForGoesToThePi() throws {
        let pi = try XCTUnwrap(PiAddress("192.168.1.20:8088"))
        let asked = try XCTUnwrap(URL(string: "firewalker://pi/versions/3/2026-12-28%2010%2F30?side=left%20one"))
        XCTAssertEqual(pi.of(asked)?.absoluteString,
                       "http://192.168.1.20:8088/versions/3/2026-12-28%2010%2F30?side=left%20one")
        XCTAssertEqual(pi.live("/live")?.absoluteString, "ws://192.168.1.20:8088/live")
        XCTAssertEqual(PiAddress("https://pedal.example.com")?.live("/live")?.absoluteString, "wss://pedal.example.com/live")
    }

    func testTheKeyIsKeptForItsOwnPiOnly() throws {
        XCTAssertEqual(Keys.key(in: "firewalker=abc123; Path=/; Max-Age=31536000; HttpOnly"), "abc123")
        XCTAssertNil(Keys.key(in: "other=abc123; Path=/"))
        XCTAssertNil(Keys.key(in: nil))
        let (mine, other) = (try XCTUnwrap(PiAddress("test-pi.local")), try XCTUnwrap(PiAddress("other-pi.local")))
        Keys.keep("first", for: mine)
        Keys.keep("second", for: mine)
        XCTAssertEqual(Keys.key(for: mine), "second")
        XCTAssertNil(Keys.key(for: other))
    }

    func testOnlyFirewalkerIsTakenForIt() {
        for build in ["e771e1b", "unknown", "e771e1b\n"] { XCTAssertTrue(Finder.isBuild(build), build) }
        for page in ["<!DOCTYPE html>", "", "OK"] { XCTAssertFalse(Finder.isBuild(page), page) }
    }

    @MainActor
    func testTheScreensAreInTheApp() throws {
        let page = try XCTUnwrap(Screens.file("/"))
        let text = String(decoding: page.data, as: UTF8.self)
        // Whatever the page itself loads has to be there, as nothing else would have it.
        for match in text.matches(of: /(?:src|href)="(\/[^"]+)"/) {
            XCTAssertNotNil(Screens.file(String(match.1)), String(match.1))
        }
        XCTAssertNil(Screens.file("/models"))
        XCTAssertNil(Screens.file("/../bridge.js"))
        XCTAssertNil(Screens.file("/from.json"))
    }

    func testHowLongTheAppWorks() throws {
        let list = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
        <key>ExpirationDate</key><date>2027-01-07T12:00:00Z</date></dict></plist>
        """
        let end = try XCTUnwrap(Validity.end(in: Data([0x30, 0x82, 0xFF]) + Data(list.utf8) + Data([0xFF, 0x00])))
        XCTAssertEqual(end, ISO8601DateFormatter().date(from: "2027-01-07T12:00:00Z"))
        XCTAssertNil(Validity.end(in: Data("nothing".utf8)))
        XCTAssertNil(Validity.inWords(nil))
        XCTAssertEqual(Validity.inWords(end, now: end.addingTimeInterval(-5 * 86400))?.isUrgent, false)
        XCTAssertEqual(Validity.inWords(end, now: end.addingTimeInterval(-86400))?.isUrgent, true)
    }

    @MainActor
    func testTextForThePage() {
        XCTAssertEqual(ScreensController.quoted("a \"b\"\n\\"), #""a \"b\"\n\\""#)
    }

    func testAPiThatSendsTheAppToHttps() throws {
        let pi = try XCTUnwrap(PiAddress("pi.local"))
        func secured(_ url: String) -> String? { pi.secured(by: URL(string: url))?.url.absoluteString }
        XCTAssertEqual(secured("https://pi.local/build"), "https://pi.local")
        XCTAssertEqual(secured("https://PI.local:8443/build"), "https://pi.local:8443")
        XCTAssertNil(secured("http://pi.local/build"))
        XCTAssertNil(secured("https://another.local/build"))
        XCTAssertNil(pi.secured(by: nil))
        XCTAssertNil(PiAddress("https://pi.local")?.secured(by: URL(string: "https://pi.local:8443/")))
    }

    /// iOS makes a GET without a body of a POST that is answered with 302.
    func testWhatIsSentStaysAsItWasWhenThePiMoves() throws {
        func moved(_ method: String, to place: String) throws -> URLRequest? {
            let old = try XCTUnwrap(URL(string: "http://pi.local/offline-edits"))
            var first = URLRequest(url: old)
            first.httpMethod = method
            first.setValue("1", forHTTPHeaderField: "X-Firewalker")
            if method == "POST" { first.httpBody = Data("edit".utf8) }
            let task = URLSession.shared.dataTask(with: first)
            defer { task.cancel() }
            let answer = try XCTUnwrap(HTTPURLResponse(url: old, statusCode: 302, httpVersion: nil, headerFields: nil))
            let new = URLRequest(url: try XCTUnwrap(URL(string: place)))
            var next: URLRequest?
            Listening(most: 0).urlSession(.shared, task: task, willPerformHTTPRedirection: answer, newRequest: new) { next = $0 }
            return next
        }
        let again = try XCTUnwrap(moved("POST", to: "https://pi.local/offline-edits"))
        XCTAssertEqual(again.url?.absoluteString, "https://pi.local/offline-edits")
        XCTAssertEqual(again.httpMethod, "POST")
        XCTAssertEqual(again.httpBody, Data("edit".utf8))
        XCTAssertEqual(again.value(forHTTPHeaderField: "X-Firewalker"), "1")
        XCTAssertNil(try moved("POST", to: "https://another.local/offline-edits"))
        XCTAssertNil(try moved("POST", to: "http://pi.local/elsewhere"))
        XCTAssertEqual(try moved("GET", to: "https://pi.local/build")?.url?.absoluteString, "https://pi.local/build")
        XCTAssertNotNil(try moved("GET", to: "http://pi.local/elsewhere"))
        // The Pi's key would go along.
        for other in ["https://another.local/build", "http://pi.local:81/build"] { XCTAssertNil(try moved("GET", to: other), other) }
    }

    /// The app shows copies of these files.
    func testTheTextsAreAsInTheProject() throws {
        let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for (text, file) in [(AboutView.Text.privacy, "PRIVACY.md"), (.notice, "NOTICE"), (.license, "LICENSE")] {
            XCTAssertFalse(text.words.isEmpty, file)
            XCTAssertEqual(text.words, try String(contentsOf: project.appending(path: file), encoding: .utf8), file)
        }
        XCTAssertNotNil(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        XCTAssertNotNil(Bundle.main.url(forResource: "no-picture", withExtension: "svg"))
    }

    /// The names of the actions, and of what the page says, are in both files.
    func testThePagesAndTheBridgeKnowEachOther() throws {
        let bridge = try String(contentsOf: Bundle.main.bundleURL.appending(path: "Web/bridge.js"), encoding: .utf8)
        for action in PagesModel.Action.allCases { XCTAssert(bridge.contains("\(action.rawValue): \""), action.rawValue) }
        for action in SendingView.Action.allCases { XCTAssert(bridge.contains("\(action.rawValue): () =>"), action.rawValue) }
        for action in PresetsView.Action.allCases { XCTAssert(bridge.contains("\(action.rawValue): () =>"), action.rawValue) }
        XCTAssert(bridge.contains(#"action === "answer""#))
        let row = SendingState.Row(id: "1", title: "", what: "", isTicked: true, canTick: true, isSent: false, parts: [])
        let list = SendingState(number: 1, text: "", rows: [row], sendWords: "", canSend: true, canClose: true)
        func asSent(_ value: some Encodable) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        }
        let (startSent, listSent, rowSent) = try (asSent(StartState()), asSent(list), asSent(row))
        for name in [startSent, listSent, rowSent].flatMap(\.keys) {
            XCTAssertNotNil(bridge.range(of: "\\b\(name)[:,]", options: .regularExpression), name)
        }
        XCTAssertEqual(StartState.fromPage(startSent), StartState())
        XCTAssertEqual(SendingState.fromPage(listSent), list)
        XCTAssertNil(StartState.fromPage(["isShown": true]))
        XCTAssertNil(SendingState.fromPage(NSNull()))
    }

    /// The page says what a file is called.
    func testAFileStaysInItsFolder() {
        for (name, kept) in ["Riff sound.wav": "Riff sound.wav", "../../x": "_.._x", "..": "file", "": "file", "a/b": "a_b"] {
            let place = Screens.place(for: name)
            XCTAssertEqual(place.lastPathComponent, kept, name)
            XCTAssertEqual(place.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path,
                           FileManager.default.temporaryDirectory.standardizedFileURL.path, name)
        }
    }

    func testWhenTheLockIsDue() {
        let now = Date()
        XCTAssertTrue(Lock.isDue(left: nil, now: now))
        XCTAssertFalse(Lock.isDue(left: now.addingTimeInterval(-Lock.patience + 1), now: now))
        XCTAssertTrue(Lock.isDue(left: now.addingTimeInterval(-Lock.patience - 1), now: now))
        XCTAssertTrue(Lock.isDue(left: now.addingTimeInterval(60), now: now), "the clock was set back")
    }
}

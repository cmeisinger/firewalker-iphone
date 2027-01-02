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

    func testTheAddressOfTheLiveLink() {
        XCTAssertEqual(PiAddress("192.168.1.20:8088")?.live("/live")?.absoluteString, "ws://192.168.1.20:8088/live")
        XCTAssertEqual(PiAddress("https://pedal.example.com")?.live("/live")?.absoluteString, "wss://pedal.example.com/live")
        XCTAssertEqual(PiAddress("192.168.1.20:8088")?.live("/tuner?a=true")?.absoluteString, "ws://192.168.1.20:8088/tuner?a=true")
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
    }

    /// Somebody else can have named the idea.
    func testAFileStaysInItsFolder() {
        for (name, kept) in ["Riff sound.wav": "Riff sound.wav", "../../x": "_.._x", "..": "file", "": "file", "a/b": "a_b"] {
            let place = PiFiles.place(for: name)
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

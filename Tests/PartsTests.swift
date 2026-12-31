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
        XCTAssertEqual(Screens.origin?.commit.count, 40)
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
}

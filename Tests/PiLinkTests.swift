@testable import Firewalker
import XCTest

/// The app's own connection, without a Pi. The screen tests have one.
@MainActor
final class PiLinkTests: XCTestCase {
    private func state(_ more: String = #""problem":null,"released":false"#) -> String {
        #"{"type":"state","device":"HX Stomp XL","simulated":false,\#(more),"blocks":[],"epoch":2,"read_only":false,"preset":0,"edited":false}"#
    }

    func testWhatThePiSays() throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("test-pi.local")))
        XCTAssertFalse(link.isPedalThere)
        for other in [#"{"type":"tick"}"#, #"{"type":"new","state":1}"#, "nothing", #"{"type":"state"}"#] { link.take(other) }
        XCTAssertFalse(link.isOnline, "none of this says how the pedal is")
        link.take(state())
        XCTAssertTrue(link.isPedalThere)
        XCTAssertEqual(PiLink.inWords(link.state, isOnline: true), "Connected to the HX Stomp XL.")
        XCTAssertEqual(PiLink.inWords(link.state, isOnline: false), "Lost your Pi. Reconnecting…")
        link.take(state(#""problem":"No pedal was found.","released":false"#))
        XCTAssertFalse(link.isPedalThere)
        XCTAssertEqual(PiLink.inWords(link.state, isOnline: true), "No pedal was found.")
        XCTAssertEqual(PiLink.inWords(nil, isOnline: false), "Connecting to your Pi…")
    }

    /// Without a connection a command is refused, and not kept for later.
    func testNothingIsSentWithoutAConnection() throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("test-pi.local")))
        link.take(state())
        XCTAssertFalse(link.send("set_connected", ["connected": false]))
        XCTAssertEqual(link.message, "There is no connection right now, so nothing was changed. Try again.")
    }

    func testWhatThePiRefuses() throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("test-pi.local")))
        link.take(state())
        link.take(#"{"type":"error","message":"A backup is being made."}"#)
        XCTAssertEqual(link.message, "A backup is being made.")
        XCTAssertTrue(link.isPedalThere, "that says nothing about the pedal")
    }

    /// As the page does it, so that the Pi is not asked more often than before.
    func testHowLongItWaits() {
        XCTAssertEqual([0, 1, 2, 3, 4, 50].map { PiLink.wait(afterTries: $0) }, [0.5, 1, 2, 4, 5, 5])
        XCTAssertEqual([204, 401, 429, 500, 400].map(PiLink.SignIn.init(status:)), [.right, .wrong, .busy, .silent, .silent])
        XCTAssertEqual([59, 60, 7260, 90_000, 172_800].map(PiLink.lengthInWords),
                       ["less than a minute", "1 minute", "2 hours, 1 minute", "1 day, 1 hour", "2 days"])
    }
}

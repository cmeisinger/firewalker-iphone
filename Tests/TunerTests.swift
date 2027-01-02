@testable import Firewalker
import XCTest

final class TunerTests: XCTestCase {
    func testTheNearestNote() throws {
        for (hz, name, octave) in [(82.41, "E", 2), (110, "A", 2), (146.83, "D", 3), (196, "G", 3), (246.94, "B", 3), (329.63, "E", 4), (233.08, "B♭", 3)] {
            let pitch = try XCTUnwrap(Pitch(hz: hz, after: nil))
            XCTAssertEqual(pitch.name, name)
            XCTAssertEqual(pitch.octave, octave)
            XCTAssertEqual(pitch.inWords, "in tune")
        }
        XCTAssertEqual(Pitch(hz: 109.5, after: nil)?.inWords, "a little low")
        XCTAssertEqual(Pitch(hz: 112, after: nil)?.inWords, "too high")
        for hz in [0, -1, .nan, .infinity] { XCTAssertNil(Pitch(hz: hz, after: nil)) }
    }

    /// A string moves a little while it rings.
    func testItDoesNotFlicker() throws {
        let almost = 440 * pow(2, 4.0 / 1200)
        XCTAssertEqual(Pitch(hz: almost, after: nil)?.isRight, false)
        let right = Pitch(hz: 440, after: nil)
        XCTAssertEqual(Pitch(hz: almost, after: right)?.isRight, true)
        XCTAssertEqual(Pitch(hz: almost * 2, after: right)?.isRight, false, "that is another octave")
        XCTAssertEqual(Pitch(hz: 440 * pow(2, 6.0 / 1200), after: right)?.isRight, false)
    }

    func testTheRingsTurn() throws {
        var rings = Rings()
        XCTAssertNil(rings.rings(at: 0))
        // Half a wave each second ahead. What shows is a moment old.
        for step in 0...25 {
            let time = Double(step) * 0.04
            rings.take(.init(note: 45, ms: time * 1000, gained: [time / 2, time, time * 2], bright: [1, 0.5, 2]), at: 100 + time)
        }
        let now = try XCTUnwrap(rings.rings(at: 100.62))
        XCTAssertEqual(now[0].at, 0.25, accuracy: 0.01)
        XCTAssertEqual(now[1].at, 0.5, accuracy: 0.02)
        XCTAssertEqual(now[0].sharp, 1, accuracy: 0.001)
        XCTAssertEqual(now[2].sharp, 2 / 3, accuracy: 0.01, "two stripes a second begin to blur")
        XCTAssertEqual(now[2].bright, 1)
        XCTAssertNil(rings.rings(at: 103), "it rests without news")
        rings.take(.init(note: 50, ms: 1040, gained: [0, 0, 0], bright: [1, 1, 1]), at: 101.04)
        XCTAssertNil(rings.rings(at: 101.05), "another note begins anew")
    }

    @MainActor
    func testWhatItSays() throws {
        let model = TunerModel(pedal: PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9"))))
        func hear(_ json: String) throws { model.take(try JSONDecoder().decode(Heard.self, from: Data(json.utf8))) }
        try hear(#"{"hz":81.46,"mute":"on","problem":null,"strobe":{"note":40,"ms":960,"gained":[-0.5,-1,-2],"bright":[1,1,1]}}"#)
        XCTAssertEqual(model.pitch?.name, "E")
        XCTAssertEqual(model.words, "too low")
        XCTAssertEqual(model.mute, .on)
        try hear(#"{"hz":null,"mute":"failed","problem":null,"strobe":null}"#)
        XCTAssertEqual(model.pitch?.name, "E", "it stays for a moment")
        XCTAssertEqual(model.mute, .failed)
        try hear(#"{"hz":null,"mute":"off","problem":"The pedal is not connected.","strobe":null}"#)
        XCTAssertNil(model.pitch)
        XCTAssertEqual(model.words, "The pedal is not connected.")
        model.stop()
        XCTAssertEqual(model.words, TunerModel.noNote)
    }

    /// Somebody may begin to record while the tuner looks for the Pi again, and opening it would end that.
    @MainActor
    func testItDoesNotEndARecording() throws {
        let pi = PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9")))
        let model = TunerModel(pedal: pi)
        model.start()
        XCTAssertFalse(model.isHeldUp)
        pi.take(#"{"type":"recorder","is_on":true,"seconds":3}"#)
        model.connect()
        XCTAssertTrue(model.isHeldUp)
        XCTAssertEqual(model.words, "An idea is being recorded. Stop it to tune.")
        pi.take(#"{"type":"recorder","is_on":false}"#)
        model.goOn()
        XCTAssertFalse(model.isHeldUp)
        model.stop()
    }

    /// A track plays, and somebody taps Tuner by mistake. Who leaves within a second hears nothing of it.
    @MainActor
    func testItWaitsASecondIfThatWouldBeHeard() async throws {
        let pi = PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9")))
        let model = TunerModel(pedal: pi)
        pi.take(#"{"type":"player","id":"a","playing":true,"at":1}"#)
        model.start()
        XCTAssertEqual(model.words, TunerModel.starting)
        XCTAssertFalse(model.hasAsked)
        model.stop()
        try await Task.sleep(for: .seconds(1.3))
        XCTAssertFalse(model.hasAsked, "somebody left within the second")
        model.start()
        try await Task.sleep(for: .seconds(1.3))
        XCTAssertTrue(model.hasAsked)
        model.stop()
        // With nothing to hear, it starts at once.
        pi.take(#"{"type":"player","playing":false,"at":0}"#)
        let other = TunerModel(pedal: pi)
        other.start()
        XCTAssertTrue(other.hasAsked)
        other.stop()
    }
}

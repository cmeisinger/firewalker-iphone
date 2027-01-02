@testable import Firewalker
import XCTest

final class SongsTests: XCTestCase {
    /// The Pi only says once in a while where it is.
    func testWhereItIs() {
        let player = Player(id: "a", playing: true, at: 10, tempo: 50, problem: nil)
        XCTAssertEqual(player.place(after: 4, seconds: 60), 12)
        XCTAssertEqual(player.place(after: 400, seconds: 60), 60)
        XCTAssertEqual(player.place(after: 8, seconds: 60, part: 8...12), 10, "it went around once")
        XCTAssertEqual(player.place(after: 8, seconds: 60, part: 2...6), 14, "it is past the loop already")
        var paused = player
        paused.playing = false
        XCTAssertEqual(paused.place(after: 8, seconds: 60), 10)
    }

    func testIdeasByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let idea = { (id: String, made: Double) in Idea(id: id, made: made, preset: "01A Clean", name: nil, seconds: 2) }
        let days = SongsModel.days([idea("a", 86400), idea("b", 86400 * 2 + 5), idea("c", 86400 + 60)], calendar: calendar)
        XCTAssertEqual(days.map { $0.ideas.map(\.id) }, [["b"], ["c", "a"]])
    }

    func testTheNameOfAFile() {
        let idea = Idea(id: "a", made: 0, preset: "", name: "Riff/1: höher?", seconds: 1)
        XCTAssertEqual(SongsModel.file(idea, "sound"), "Riff_1_ höher_ sound.wav")
    }

    func testTheTrainer() {
        let trainer = Track.Trainer(from: 60, step: 5)
        XCTAssertEqual(SongsModel.inWords(trainer, tempo: 100, now: 70), "Now at 70%. It goes up to 100%, the tempo above.")
        XCTAssertEqual(SongsModel.inWords(trainer, tempo: 100, now: 100), "Now at 100%, the tempo above.")
        XCTAssert(SongsModel.inWords(trainer, tempo: 60, now: 60).hasPrefix("To get faster"))
    }

    @MainActor
    func testWhatThePiSays() throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9")))
        link.take(#"{"type":"tracks","may_play":true,"stereo":false,"tracks":[{"id":"6","name":"Slow","seconds":12.0,"bytes":1,"volume":30,"tempo":100,"loop":[2.0,6.0],"trainer":{"from":70,"step":5}},{"id":"7","name":"B","seconds":1,"bytes":1,"volume":30,"tempo":100,"loop":null,"preset":4}]}"#)
        XCTAssertEqual(link.tracks?.tracks.map(\.part), [2...6, nil])
        XCTAssertEqual(link.tracks?.tracks.map(\.preset), [nil, 4])
        link.take(#"{"type":"player","id":null,"playing":false,"at":0,"tempo":null,"problem":null}"#)
        XCTAssertNotNil(link.player)
        link.take(#"{"type":"ideas","ideas":[{"id":"3","made":1798834031,"preset":"01A Glass","name":null,"seconds":1.82}]}"#)
        XCTAssertEqual(link.ideas.first?.preset, "01A Glass")
    }
}

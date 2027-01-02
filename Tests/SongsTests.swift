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

    func testTheCopiesOnS3() throws {
        let known = try XCTUnwrap(PiLink.read(KnownCopies.self, Data(#"{"can_look":true,"whole":["a","b"],"partly":["c"],"coming":[],"problem":null}"#.utf8)))
        XCTAssert(IdeaCopies.inWords(["c", "d"], known).hasPrefix("Ideas are only on your Pi"))
        XCTAssert(IdeaCopies.inWords(["a"], nil).hasPrefix("Ideas are only on your Pi"))
        XCTAssertEqual(IdeaCopies.inWords(["a", "b"], known), "All ideas here have a copy on S3.")
        XCTAssert(IdeaCopies.inWords(["a", "c"], known).hasPrefix("Ideas with a cloud have a copy on S3."))
        var copying = known
        (copying.isCopying, copying.notCopied) = (true, ["c"])
        XCTAssertEqual(IdeaCopies.inWords(["a", "d"], copying), "New ideas are copied to S3 within a few minutes.")
        XCTAssert(IdeaCopies.inWords(["a", "c"], copying).hasSuffix(" One that you deleted from S3 is not copied again."))
        let found = try XCTUnwrap(PiLink.read([CopiedIdea].self, Data("""
        [{"id":"a","has_sound":true,"has_guitar":true,"bytes":20832168,"is_here":true,
          "about":{"id":"a","made":1798834110,"preset":"01A Glass Morning","name":"Riff","seconds":62.0}},
         {"id":"b","has_sound":false,"has_guitar":true,"bytes":200000000,"is_here":false,"about":null}]
        """.utf8)))
        XCTAssertEqual(found.map(\.title), ["Riff", "Unknown idea"])
        XCTAssertEqual(found[0].inWords(isHere: true), "1:02 · 01A Glass Morning · 20.8 MB · also on your Pi")
        XCTAssertEqual(found[1].inWords(isHere: false), "its name is missing · without its sound · 200 MB · only on S3")
    }

    /// Somebody has to know whether it is the last copy.
    func testDeletingWhatIsOnS3() {
        let idea = Idea(id: "a", made: 0, preset: "", name: "Riff", seconds: 1)
        func words(_ there: IdeaCopies.There?, _ canLook: Bool = true) -> String { IdeaCopies.Leaving(idea: idea, there: there, canLook: canLook).words }
        XCTAssert(words(nil, false).contains("cannot be brought back"))
        XCTAssert(words(nil).contains("did not say"))
        XCTAssert(words(.init(isThere: true, isWhole: true)).contains("you can bring the idea back"))
        XCTAssert(words(.init(isThere: true, isWhole: false)).contains("Only a part"))
        XCTAssert(words(.init(isThere: false, isWhole: false)).contains("has no copy"))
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

    /// The tuner stops a track. It stays above the bar then, as if it was paused there.
    @MainActor
    func testATrackIsThereAfterTuning() throws {
        let link = PiLink(address: try XCTUnwrap(PiAddress("127.0.0.1:9")))
        let songs = SongsModel(live: LiveModel(link: link))
        songs.keepForAfterTuning()
        XCTAssertNil(songs.paused, "nothing plays")
        link.take(#"{"type":"player","id":"6","playing":true,"at":3}"#)
        songs.keepForAfterTuning()
        XCTAssertEqual(songs.paused, "6")
    }
}

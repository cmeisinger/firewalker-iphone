import Foundation

/// A song to play along with. It is on the Pi, and comes out of the pedal.
struct Track: Decodable, Equatable, Identifiable {
    /// The loop begins slower, and gets faster each time.
    struct Trainer: Decodable, Equatable {
        var from: Int
        var step: Int
    }

    var id: String
    var name: String
    var seconds: Double
    var volume: Int
    var tempo: Int
    var loop: [Double]?
    /// The slot that it is played with.
    var preset: Int?
    var trainer: Trainer?

    /// The part that is repeated, if there is one.
    var part: ClosedRange<Double>? { loop.flatMap { $0.count == 2 && $0[0] < $0[1] ? $0[0]...$0[1] : nil } }
}

/// What somebody played and recorded.
struct Idea: Decodable, Equatable, Identifiable {
    var id: String
    /// When it was begun, in seconds since 1970.
    var made: Double
    /// The slot and the name of the preset, in words.
    var preset: String
    var name: String?
    var seconds: Double

    var date: Date { Date(timeIntervalSince1970: made) }
    /// To the second, as several goes at the same riff can fit into a minute.
    var time: String { date.formatted(date: .omitted, time: .standard) }
    var title: String { name ?? time }
    /// What tells it from all others, wherever it stands.
    var inFull: String { name ?? date.formatted(date: .abbreviated, time: .standard) }
}

struct AllTracks: Decodable, Equatable {
    var mayPlay: Bool
    var stereo: Bool
    var tracks: [Track]
}

/// The track or the idea that is on.
struct Player: Decodable, Equatable {
    var id: String?
    var playing: Bool
    /// Where it was when the Pi said so, in seconds at its own tempo.
    var at: Double
    var tempo: Double?
    var problem: String?

    /// Where it is so many seconds later. The Pi only says so once in a while.
    func place(after gone: TimeInterval, seconds: Double, part: ClosedRange<Double>? = nil) -> Double {
        let now = at + (playing ? max(gone, 0) * (tempo ?? 100) / 100 : 0)
        if let part, at < part.upperBound, now >= part.upperBound {
            return part.lowerBound + (now - part.lowerBound).truncatingRemainder(dividingBy: part.upperBound - part.lowerBound)
        }
        return min(now, seconds)
    }
}

/// Tracks and ideas: what both pages do. It is there as long as the connection, as adding songs goes on without the page.
@MainActor
final class SongsModel: ObservableObject {
    /// As much of a song as the Pi takes at once, in bytes.
    private static let part = 1 << 20
    /// For each part, as Wi-Fi can be gone for a moment.
    private static let tries = 5
    private static let firstTrainer = ["from": 60, "step": 5]

    struct Adding: Equatable {
        var words: String
        /// From 0 to 1.
        var part: Double
    }

    private struct Problem: Error { var words: String }

    let live: LiveModel
    var link: PiLink { live.link }
    @Published private(set) var adding: Adding?
    /// What became of the songs that were added last.
    @Published private(set) var added = ""
    /// What was paused above the bar. It stays there, to go on with.
    @Published private(set) var paused: String?
    private var work: Task<Void, Never>?

    func pause(_ id: String) {
        paused = id
        toggle(id)
    }

    func forgetPaused() { paused = nil }

    /// The tuner stops what plays. Afterwards it is there to go on with.
    func keepForAfterTuning() { if let player = link.player, player.playing { paused = player.id } }

    init(live: LiveModel) { self.live = live }

    private func send(_ type: String, _ values: [String: Any] = [:]) {
        Task { if case let .refused(words) = await link.run(type, values) { link.say(words) } }
    }

    // MARK: Playing

    /// Play it, or pause it if it plays. A track's own preset comes first, with the question about what is not saved.
    func toggle(_ id: String, with preset: Int? = nil) {
        if link.player?.id == id, link.player?.playing == true { return send("pause_track") }
        // The Pi would say so too, but only after another preset was loaded in the middle of the recording.
        if link.recorder?.isOn == true {
            return link.say("An idea is being recorded, so nothing else can play. Stop the recording first.")
        }
        let isIdea = link.ideas.contains { $0.id == id }
        let play = { [weak self] in self?.send(isIdea ? "play_idea" : "play_track", ["id": id]) ?? () }
        if let preset, preset != live.now?.preset, !live.isReadOnly { live.choose(preset, then: play) } else { play() }
    }

    func seek(_ id: String, to place: Double) { send("seek_track", ["id": id, "at": max(place, 0)]) }

    // MARK: Tracks

    /// The preset that a track is for, if there is still one in that slot.
    func sound(of track: Track) -> PresetEntry? {
        track.preset.flatMap { slot in link.presets.first { $0.index == slot && !$0.unused } }
    }

    func set(volume: Int, of track: Track) { send("set_track_volume", ["id": track.id, "volume": volume]) }
    func set(tempo: Int, of track: Track) { send("set_track_tempo", ["id": track.id, "tempo": tempo]) }
    func set(stereo: Bool) { send("set_track_stereo", ["stereo": stereo]) }
    func loop(_ track: Track, _ part: ClosedRange<Double>?) {
        let ends = part.map { [$0.lowerBound, $0.upperBound] }
        send("loop_track", ["id": track.id, "part": ends as Any? ?? NSNull()])
    }

    func train(_ track: Track, _ trainer: Track.Trainer?) {
        send("train_track", ["id": track.id, "trainer": trainer.map { ["from": $0.from, "step": $0.step] } as Any? ?? NSNull()])
    }

    /// Ready to begin a bit slower than the song.
    static let trainer = Track.Trainer(from: firstTrainer["from"]!, step: firstTrainer["step"]!)

    func rename(_ track: Track, _ name: String) { if name != track.name { send("rename_track", ["id": track.id, "name": name]) } }
    func set(preset: Int?, of track: Track) {
        if preset != track.preset { send("set_track_preset", ["id": track.id, "preset": preset as Any? ?? NSNull()]) }
    }

    func delete(_ track: Track) { send("delete_track", ["id": track.id]) }

    /// How far the loop got that becomes faster.
    nonisolated static func inWords(_ trainer: Track.Trainer, tempo: Int, now: Double?) -> String {
        if trainer.from >= tempo { return "To get faster, the loop has to begin below the tempo above, which is \(tempo)%." }
        guard let now else { return "It goes up to \(tempo)%, the tempo above." }
        if Int(near: now) >= tempo { return "Now at \(tempo)%, the tempo above." }
        return "Now at \(Int(near: now))%. It goes up to \(tempo)%, the tempo above."
    }

    // MARK: Ideas

    func rename(_ idea: Idea, _ name: String) { if name != idea.name { send("rename_idea", ["id": idea.id, "name": name]) } }
    func delete(_ idea: Idea) { send("delete_idea", ["id": idea.id]) }

    /// Some signs in a name cannot be in a file's.
    nonisolated static func file(_ idea: Idea, _ words: String) -> String {
        "\(idea.inFull) \(words)".replacing(/[^\p{L}\p{N} '&()+\-]/, with: "_") + ".wav"
    }

    /// By day, the newest first.
    nonisolated static func days(_ ideas: [Idea], calendar: Calendar = .current) -> [(day: Date, ideas: [Idea])] {
        Dictionary(grouping: ideas) { calendar.startOfDay(for: $0.date) }
            .map { (day: $0.key, ideas: $0.value.sorted { $0.made > $1.made }) }.sorted { $0.day > $1.day }
    }

    // MARK: Adding songs

    func add(_ files: [URL]) {
        guard adding == nil, !files.isEmpty else { return }
        added = ""
        adding = Adding(words: "Adding \(files[0].lastPathComponent)", part: 0)
        work = Task { [weak self] in
            var problems: [String] = []
            for (at, file) in files.enumerated() {
                let which = files.count > 1 ? ", \(at + 1) of \(files.count)" : ""
                do {
                    try await self?.add(file) { part in
                        self?.adding = Adding(
                            words: "Adding \(file.deletingPathExtension().lastPathComponent)\(which)", part: (Double(at) + part) / Double(files.count)
                        )
                    }
                } catch {
                    if Task.isCancelled { return }
                    problems.append("\(file.lastPathComponent): \((error as? Problem)?.words ?? "The file cannot be read.")")
                }
            }
            let count = files.count - problems.count
            self?.adding = nil
            self?.added = ((count > 0 ? ["\(count) \(count == 1 ? "track" : "tracks") added."] : []) + problems).joined(separator: " ")
        }
    }

    func finish() { work?.cancel() }

    private func add(_ file: URL, _ tell: (Double) -> Void) async throws {
        let isOurs = file.startAccessingSecurityScopedResource()
        defer { if isOurs { file.stopAccessingSecurityScopedResource() } }
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        let size = try reader.seekToEnd()
        let about = try JSONSerialization.data(withJSONObject: [
            "name": file.deletingPathExtension().lastPathComponent, "size": size,
        ] as [String: Any])
        guard let id = try await ask("/tracks", json: about)["id"] as? String else { throw Problem(words: "Your Pi cannot take songs.") }
        var at: UInt64 = 0
        while true {
            try Task.checkCancellation()
            tell(size > 0 ? Double(at) / Double(size) : 0)
            try reader.seek(toOffset: min(at, size))
            let answer = try await ask("/tracks/\(id)/\(at)", part: reader.read(upToCount: Self.part) ?? Data())
            if answer["is_done"] as? Bool == true { return }
            // It is all there, and the Pi looks whether it can be played.
            if answer["is_checking"] as? Bool == true { try await Task.sleep(for: .seconds(1)) } else {
                guard let next = answer["at"] as? NSNumber, next.int64Value >= 0 else { throw Problem(words: "Your Pi did not answer. Try again.") }
                at = next.uint64Value
            }
        }
    }

    /// An error says what went wrong. Without an answer it is asked again, as the Pi knows which parts it has.
    private func ask(_ path: String, json: Data? = nil, part: Data? = nil) async throws -> [String: Any] {
        for left in (1...Self.tries).reversed() {
            let answer = if let part { await link.give(path, part) } else { await link.ask(path, json: json) }
            if let (data, response) = answer {
                let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if let words = said?["problem"] as? String { throw Problem(words: words) }
                if let said, response.statusCode == 200 { return said }
                if response.statusCode == 404 { throw Problem(words: "Your Pi has no tracks.") }
            }
            if left > 1 { try await Task.sleep(for: .seconds(1)) }
        }
        throw Problem(words: "Your Pi did not answer. Try again.")
    }
}

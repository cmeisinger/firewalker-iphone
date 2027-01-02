import Combine
import Foundation

/// Songs in the order somebody plays them, each with its preset. The Pi keeps them.
struct Setlist: Decodable, Equatable, Identifiable {
    struct Song: Decodable, Equatable, Identifiable {
        var id: Int
        /// Empty if it is called what its preset is called.
        var name: String
        var preset: Int
    }

    var id: Int
    var name: String
    var songs: [Song]
}

/// Playing through a list. Which song is on is only known on this phone.
@MainActor
final class SetModel: ObservableObject {
    struct Now: Codable, Equatable {
        var list: Int
        var song: Int
    }

    private static let place = "songNow"
    let live: LiveModel
    private var link: PiLink { live.link }
    @Published private(set) var now: Now? {
        didSet { UserDefaults.standard.set(now.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.place) }
    }
    /// The song whose preset the pedal was asked for, until it plays.
    private var next: Now?
    private var following: AnyCancellable?

    init(live: LiveModel) {
        self.live = live
        now = UserDefaults.standard.data(forKey: Self.place).flatMap { try? JSONDecoder().decode(Now.self, from: $0) }
        // Somebody else can change the list that is on.
        following = live.link.$setlists.dropFirst().sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }
    }

    func name(of song: Setlist.Song) -> String {
        song.name.isEmpty ? link.presets.first { $0.index == song.preset }?.name ?? "Song" : song.name
    }

    /// The list that is played from, and the place of a song in it. `nil` if one of them is gone.
    func place(of wanted: Now?) -> (list: Setlist, at: Int)? {
        guard let wanted, let list = link.setlists.first(where: { $0.id == wanted.list }),
              let at = list.songs.firstIndex(where: { $0.id == wanted.song }) else { return nil }
        return (list, at)
    }

    /// Load its preset, unless that is on. The song before stays until the pedal has the new one.
    func play(_ song: Setlist.Song, of list: Setlist) {
        let wanted = Now(list: list.id, song: song.id)
        if live.now?.preset == song.preset, live.steps.to == nil {
            (now, next) = (wanted, nil)
            return
        }
        next = wanted
        live.choose(song.preset) { [weak self] in
            guard let self, self.next == wanted else { return }
            (self.now, self.next) = (wanted, nil)
        }
    }

    /// Quick taps count from where those before them lead.
    func step(_ by: Int) {
        guard let from = place(of: live.steps.to == nil ? now : next ?? now), from.list.songs.indices.contains(from.at + by) else { return }
        play(from.list.songs[from.at + by], of: from.list)
    }

    func stop() { (now, next) = (nil, nil) }
}

import Foundation

/// What the Pi hears while the tuner is open.
struct Heard: Decodable, Equatable {
    /// The same string for the strobe, which is more exact.
    struct Strobe: Decodable, Equatable {
        var note: Int
        /// When this was, in thousandths of a second of sound.
        var ms: Double
        /// How many waves the string is ahead of the note, for the note and for one and two octaves above it.
        var gained: [Double]
        var bright: [Double]
    }

    enum Mute: String, Decodable { case off, on, silent, failed }

    var hz: Double?
    var mute: Mute?
    var problem: String?
    var strobe: Strobe?
}

/// The note that is nearest to what somebody plays.
struct Pitch: Equatable {
    private static let names = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
    /// In hundredths of the way to the next note. Few people hear less.
    static let inTune = 3.0
    /// A string moves a little while it rings, and that should not flicker.
    static let stillInTune = 5.0
    static let near = 10.0

    var name: String
    var octave: Int
    /// How far off it is, in hundredths. Below zero is too low.
    var off: Double
    var isRight = false

    init?(hz: Double, after last: Pitch?) {
        guard hz.isFinite, hz > 8, hz < 20000 else { return nil }
        let exact = 69 + 12 * log2(hz / 440)
        let nearest = Int(exact.rounded())
        (name, octave, off) = (Self.names[nearest % 12], nearest / 12 - 1, (exact - Double(nearest)) * 100)
        let wasRight = last.map { $0.isRight && $0.name == name && $0.octave == octave } == true
        isRight = abs(off) <= (wasRight ? Self.stillInTune : Self.inTune)
    }

    var inWords: String {
        if isRight { return "in tune" }
        return (abs(off) < Self.near ? "a little " : "too ") + (off < 0 ? "low" : "high")
    }
}

/// What a strobe shows: how far its rings have turned, as news of that does not come evenly.
struct Rings {
    struct Ring: Equatable {
        /// Where the stripes are, as a part of one.
        var at: Double
        /// Stripes that are too fast to be seen leave an even light.
        var sharp: Double
        var bright: Double
    }

    /// It shows what was so many seconds ago.
    private static let behind = 0.12
    /// Without news for so long, it rests.
    private static let gap = 0.5
    /// So many stripes a second are still seen sharply, and from `blurred` on they would flicker.
    private static let (sharp, blurred, trace) = (1.5, 3.0, 0.1)

    private var news: [Heard.Strobe] = []
    /// How much later than the sound itself the news of it comes at best, by this phone's clock.
    private var late = 0.0

    mutating func take(_ new: Heard.Strobe?, at now: TimeInterval) {
        guard let new, new.gained.count == 3, new.bright.count == 3 else { return news = [] }
        if let last = news.last {
            if new.note == last.note, new.ms == last.ms { return } // such as when only the muting has changed
            // With another note, or another connection, it begins anew.
            if new.note != last.note || new.ms < last.ms { news = [] }
        }
        let delay = now - new.ms / 1000
        // A little is added each time, so that it finds its way back after some of the sound was lost.
        late = news.isEmpty ? delay : min(delay, late + 0.0005)
        news.append(new)
        if news.count > 50 { news.removeFirst(news.count - 50) }
    }

    /// What to show now, or `nil` if it rests.
    func rings(at now: TimeInterval) -> [Ring]? {
        let at = (now - late - Self.behind) * 1000
        guard let last = news.last, at <= last.ms + Self.gap * 1000, news.count > 1 else { return nil }
        let next = max(1, news.firstIndex { $0.ms > at } ?? news.count - 1)
        let (before, after) = (news[next - 1], news[next])
        let time = after.ms - before.ms
        guard time > 0 else { return nil }
        let part = min(max((at - before.ms) / time, 0), 1)
        return (0..<3).map { ring in
            let way = after.gained[ring] - before.gained[ring]
            let gained = before.gained[ring] + way * part
            let speed = abs(way) / (time / 1000)
            return Ring(
                at: gained - gained.rounded(.down), sharp: min(max((Self.blurred - speed) / (Self.blurred - Self.sharp), Self.trace), 1),
                bright: min(max(after.bright[ring], 0), 1)
            )
        }
    }
}

/// The Pi listens to the string while this is open, and stops a track for it. It would also stop a recording, so that is
/// asked about first.
@MainActor
final class TunerModel: ObservableObject {
    /// How long a note stays after the string is quiet, in seconds.
    private static let linger = 1.0
    /// Such as after the pedal was switched on.
    private static let tryAgain = 3.0
    /// For whoever taps Tuner by mistake in the middle of a song, in seconds.
    private static let second = 1.0
    /// The Pi says something many times a second, so by then it is gone.
    private static let noNews = 5.0
    static let noNote = "Play one string."
    static let starting = "Starting…"

    @Published private(set) var pitch: Pitch?
    /// What to do, or why there is nothing to hear.
    @Published private(set) var words = noNote
    @Published private(set) var mute = Heard.Mute.off
    @Published private(set) var isOpen = false
    /// An idea is recorded, and nobody has said yet to stop that.
    @Published private(set) var isHeldUp = false
    /// Not published, as the strobe looks at it with each picture.
    private(set) var rings = Rings()

    let pedal: PiLink
    /// The phone remembers whether somebody mutes while tuning.
    private let kept: UserDefaults
    private var links: LiveLinks?
    private var link = 0
    /// Whether the Pi was asked to listen.
    var hasAsked: Bool { link > 0 }
    private var (again, quiet, silence): (Task<Void, Never>?, Task<Void, Never>?, Task<Void, Never>?)

    init(pedal: PiLink, kept: UserDefaults = .standard) { (self.pedal, self.kept) = (pedal, kept) }

    var wantsMute: Bool { kept.bool(forKey: "mutesWhileTuning") }
    var canMute: Bool { isOpen && pedal.state?.readOnly == false }

    func start() {
        guard links == nil else { return }
        if holdUp() { return }
        #if DEBUG
            // The pretend pedal has no tuner.
            if let told = ProcessInfo.processInfo.environment["FIREWALKER_HZ"].flatMap(Double.init) { return pretend(told) }
        #endif
        let links = pedal.moreLinks { [weak self] in self?.hear($0, $1) }
        self.links = links
        guard isHeard else { return connect() }
        words = Self.starting
        again = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.second))
            if !Task.isCancelled { self?.connect() }
        }
    }

    /// In the second before it listens, the switch shows what was chosen.
    var isAboutToMute: Bool { words == Self.starting && wantsMute && pedal.state?.readOnly == false }

    /// Whether opening it changes what is heard at once: it mutes the pedal, or a track stops for it.
    private var isHeard: Bool { wantsMute && pedal.state?.readOnly == false || pedal.player?.playing == true }

    /// Leave it alone while an idea is recorded.
    private func holdUp() -> Bool {
        guard pedal.recorder?.isOn == true else { return false }
        stop()
        (isHeldUp, words) = (true, "An idea is being recorded. Stop it to tune.")
        return true
    }

    /// Once the recording has ended, here or elsewhere.
    func goOn() {
        guard isHeldUp else { return }
        (isHeldUp, words) = (false, Self.noNote)
        start()
    }

    /// The pedal is heard again once the link is closed.
    func stop() {
        for task in [again, quiet, silence] { task?.cancel() }
        (again, quiet, silence) = (nil, nil, nil)
        links?.finish()
        (links, isHeldUp) = (nil, false)
        forget(Self.noNote)
    }

    func setMute(_ isOn: Bool) {
        objectWillChange.send() // the switch shows it before the Pi does
        kept.set(isOn, forKey: "mutesWhileTuning")
        askMute(isOn)
    }

    private func askMute(_ isOn: Bool) { if isOpen { links?.send(link, #"{"mute":\#(isOn)}"#) } }

    /// Also again and again while the Pi does not answer, and somebody may have begun to record by then.
    func connect() {
        if holdUp() { return }
        if words == Self.starting { words = Self.noNote }
        link += 1
        // The Pi refuses it too, if this phone does not know of the recording yet.
        links?.open(link, "/tuner?unless_recording=true")
        waitForNews()
    }

    private func forget(_ why: String) {
        quiet?.cancel()
        quiet = nil
        (isOpen, mute, pitch, rings) = (false, .off, nil, Rings())
        words = why
    }

    private func isGone() {
        silence?.cancel()
        links?.close(link)
        link += 1
        // What the Pi said about it is better than that it says nothing now.
        forget(words == Self.noNote || pitch != nil ? "Your Pi does not answer." : words)
        again = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.tryAgain))
            if !Task.isCancelled { self?.connect() }
        }
    }

    private func waitForNews() {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.noNews))
            if !Task.isCancelled { self?.isGone() }
        }
    }

    private func hear(_ id: Int, _ news: LiveLinks.News) {
        guard id == link, links != nil else { return }
        switch news {
        case .open:
            isOpen = true
            if wantsMute, pedal.state?.readOnly == false { askMute(true) }
        case let .message(text):
            waitForNews()
            if let heard = try? JSONDecoder().decode(Heard.self, from: Data(text.utf8)) { take(heard) }
        case .closed: isGone()
        }
    }

    func take(_ heard: Heard, at now: TimeInterval = Date.now.timeIntervalSinceReferenceDate) {
        let mute = heard.mute ?? .off
        if mute != self.mute { self.mute = mute }
        rings.take(heard.strobe, at: now)
        if let problem = heard.problem {
            show(nil, problem)
        } else if let new = heard.hz.flatMap({ Pitch(hz: $0, after: pitch) }) {
            show(new, new.inWords)
        } else if quiet == nil {
            quiet = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.linger))
                if !Task.isCancelled { self?.show(nil, Self.noNote) }
            }
        }
    }

    private func show(_ pitch: Pitch?, _ words: String) {
        quiet?.cancel()
        quiet = nil
        if pitch != self.pitch { self.pitch = pitch }
        if words != self.words { self.words = words }
    }

    #if DEBUG
        private func pretend(_ hz: Double) {
            (isOpen, mute) = (true, wantsMute ? .on : .off)
            let began = Date.now
            silence = Task { [weak self] in
                while !Task.isCancelled {
                    let time = Date.now.timeIntervalSince(began)
                    let note = (69 + 12 * log2(hz / 440)).rounded()
                    let gained = (hz - 440 * pow(2, (note - 69) / 12)) * time
                    self?.take(Heard(
                        hz: hz, mute: self?.wantsMute == true ? .on : .off,
                        strobe: .init(note: Int(note), ms: time * 1000, gained: [gained, gained * 2, gained * 4], bright: [1, 0.7, 0.4])
                    ))
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
        }
    #endif
}

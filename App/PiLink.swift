import Combine
import Foundation
import UIKit

/// What the Pi says about the pedal, as far as the app's own pages need it. `State` in Firewalker's `src/device.rs` has all.
struct PedalState: Decodable, Equatable {
    var device: String
    var simulated: Bool
    /// What is wrong, if the pedal cannot be shown.
    var problem: String?
    /// Somebody disconnected it in the app, so it is not looked for.
    var released: Bool
    /// The pedal can be looked at but not changed.
    var readOnly: Bool
    /// Goes up each time a preset is loaded.
    var epoch: Int
    /// The slot that plays.
    var preset: Int
    /// It has changes that are not saved.
    var edited: Bool
    /// `nil` with the pretend pedal.
    var backups: Backups?
    /// How the pedal itself is set up, as far as the app follows it.
    var settings: Settings?
    /// What runs on the pedal, such as `3.80`.
    var firmware: String?
    /// The impulse responses that the pedal has.
    var responses: [Response]?

    struct Response: Decodable, Equatable, Identifiable {
        var slot: Int
        var name: String
        var id: Int { slot }
    }

    struct Backups: Decodable, Equatable {
        /// How far a backup is, in percent.
        var running: Int?
        /// The same for a restore or a move.
        var restoring: Int?
        /// When the newest one was made.
        var latest: Int?
        /// When the Pi last found nothing new.
        var checked: Int?
        /// Why there was no automatic one for days.
        var stopped: String?
        var problem: String?
        var restored: String?
        /// Goes up when something that was asked for is done.
        var version: Int
        /// How often unsaved changes were let go of, and kept.
        var dropped: Int
    }

    struct Settings: Decodable, Equatable {
        /// By the number that `/settings` has for each.
        var all: [Int: Int]
        var presetNumbering: Int? { all[27] }

        init(all: [Int: Int] = [:]) { self.all = all }
        init(presetNumbering: Int?) { all = presetNumbering.map { [27: $0] } ?? [:] }

        init(from decoder: Decoder) {
            // One that a later version writes in another way must not take the others along.
            struct Place: Decodable {
                var at: Int?
                init(from decoder: Decoder) { at = try? decoder.singleValueContainer().decode(Int.self) }
            }
            all = ((try? [Int: Place](from: decoder)) ?? [:]).compactMapValues(\.at)
        }
    }

    enum CodingKeys: String, CodingKey {
        case device, simulated, problem, released, epoch, preset, edited, backups, settings, firmware, responses
        case readOnly = "read_only"
    }

    /// The pedal shows `000` in place of `01A`.
    var isNumbered: Bool { settings?.presetNumbering == 1 }
}

/// The app's own connection to the Pi, without a page. It keeps to the same rules as Firewalker's page. `OfflineLink` is in
/// its place without the Pi.
@MainActor
class PiLink: ObservableObject {
    /// Without news for this long, the Pi may not hear the app either. It says something every second.
    nonisolated static let quiet: TimeInterval = 2
    /// After this long the connection is given up, and made anew.
    nonisolated static let silence: TimeInterval = 10

    /// Whether an idea is being recorded.
    struct Recorder: Decodable, Equatable {
        var isOn: Bool
        /// `nil` until something is heard.
        var seconds: Int?
        var isKept: Bool?
        var problem: String?
    }

    struct Api: Decodable, Equatable {
        var version: Int
        /// The oldest version that still works as it did.
        var oldest: Int
    }

    enum SignIn: Equatable {
        case right, wrong, busy, silent

        init(status: Int) {
            self = switch status {
            case 200..<300: .right
            case 401: .wrong
            case 429: .busy
            default: .silent
            }
        }
    }

    @Published private(set) var state: PedalState?
    /// What plays. Apart from `state`, as it is another one with each turn of a knob.
    let playing = CurrentValueSubject<Playing?, Never>(nil)
    @Published private(set) var presets: [PresetEntry] = []
    /// `nil` if the Pi cannot record.
    @Published private(set) var recorder: Recorder?
    /// `nil` if the Pi has no tracks.
    @Published private(set) var tracks: AllTracks?
    @Published private(set) var ideas: [Idea] = []
    @Published private(set) var player: Player?
    @Published private(set) var setlists: [Setlist] = []
    /// When the Pi said where the player is.
    private(set) var playerSince = Date.now
    /// What somebody kept with its knobs.
    @Published private(set) var keptBlocks: [KeptBlock] = []
    /// What somebody wrote down, by slot.
    @Published private(set) var notes: [Int: String] = [:]
    /// The slots with a star.
    @Published private(set) var favorites: Set<Int> = []
    @Published private(set) var isOnline = false
    /// What is sent now could be carried out much later.
    @Published private(set) var isLate = false
    @Published private(set) var needsPasscode = false
    @Published private(set) var build = ""
    /// How many seconds the Pi has been on, if it knows.
    @Published private(set) var uptime: Int?
    /// What the Pi refused, or could not be told. It goes away after a few seconds.
    @Published private(set) var message = ""
    /// The Pi has no list of amps and effects, and so nothing of what the app needs.
    var onNeedsFiles: () -> Void = {}
    /// What somebody should know after a command, which is no problem.
    var onNews: (String) -> Void = { _ in }

    /// The phone pretends to be the pedal.
    var isOffline: Bool { false }
    /// What plays could not be read from the backup.
    var isDamaged: Bool { false }
    /// Whether the pedal may be too weak for what plays, where nobody can know.
    var powerInWords: String { "" }

    /// The longest time between two tries to connect, in seconds.
    var longestWait: TimeInterval = 5

    private let address: PiAddress
    private let session: URLSession
    /// For what the Pi needs longer for.
    private let patient: URLSession
    private lazy var links = LiveLinks(address: address) { [weak self] id, news in self?.hear(id, news) }
    private var link = 0
    /// The preset load whose unsaved changes somebody let go of, and how many the Pi had kept by then.
    private var dropping: (epoch: Int, count: Int)?
    private var isOpen = false
    /// The commands that have no answer yet.
    private var requests: [Int: CheckedContinuation<Outcome, Never>] = [:]
    private var lastRequest = 0
    /// Which API the Pi has. One without it refuses commands with a number.
    private(set) var api: Api?
    private var lastHeard = Date.now
    private var tries = 0
    private var again: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var hushing: Task<Void, Never>?
    private var isFinished = false

    init(address: PiAddress) {
        self.address = address
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.timeoutIntervalForRequest = 10
        session = URLSession(configuration: settings)
        settings.timeoutIntervalForRequest = Sender.buildPatience
        patient = URLSession(configuration: settings)
    }

    var isPedalThere: Bool { isOnline && state != nil && state?.problem == nil }

    func start() {
        connect()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.lookAtTheClock()
            }
        }
    }

    /// Let go of the Pi for good.
    func finish() {
        isFinished = true
        forgetRequests()
        again?.cancel()
        watch?.cancel()
        hushing?.cancel()
        links.finish()
        session.invalidateAndCancel()
        patient.invalidateAndCancel()
    }

    /// iOS stops the app while it is out of sight, and a connection rarely survives that. The time away does not count.
    func wakeUp() {
        guard !isFinished, !needsPasscode else { return }
        if isOpen, Date.now.timeIntervalSince(lastHeard) <= Self.silence { return lastHeard = .now }
        tries = 0
        isOnline = false
        connect()
    }

    // MARK: Commands

    /// Pass a command on. Says whether it could. One that could not is not kept for later, as nobody would expect it then.
    @discardableResult
    func send(_ type: String, _ values: [String: Any] = [:]) -> Bool {
        guard isOpen, isOnline, !isLate,
              let data = try? JSONSerialization.data(withJSONObject: values.merging(["type": type]) { $1 })
        else {
            say(isLate ? "Your Pi is not answering right now, so this was not done. Try again."
                : "There is no connection right now, so nothing was changed. Try again.")
            return false
        }
        if values["discard"] as? Bool == true, let state, state.edited, let backups = state.backups {
            dropping = (state.epoch, backups.dropped)
        }
        links.send(link, String(decoding: data, as: UTF8.self))
        return true
    }

    /// Show this in place of what a Pi says.
    func pretend(_ state: PedalState, _ playing: Playing, _ presets: [PresetEntry]) {
        if self.presets != presets { self.presets = presets }
        take(state)
        if playing != self.playing.value { self.playing.send(playing) }
    }

    func pretend(favorites: Set<Int>, notes: [Int: String]) { (self.favorites, self.notes) = (favorites, notes) }

    /// Links beside this one, such as for the tuner. Whoever asks for them has to finish them.
    func moreLinks(_ tell: @escaping (Int, LiveLinks.News) -> Void) -> LiveLinks { LiveLinks(address: address, tell: tell) }

    func setConnected(_ isConnected: Bool) { send("set_connected", ["connected": isConnected]) }

    /// What became of a command.
    enum Outcome: Equatable {
        case accepted
        case refused(String)
        /// There was no connection, or it was lost before the answer. Then nobody knows, so it is never sent again.
        case unknown
    }

    /// Send a command and wait for its answer. A Pi up to 1.3.0 does not number them, and then it counts as accepted: what it
    /// refuses shows as a message.
    func run(_ type: String, _ values: [String: Any] = [:]) async -> Outcome {
        guard api != nil else { return send(type, values) ? .accepted : .unknown }
        lastRequest += 1
        let request = lastRequest
        return await withCheckedContinuation { waiting in
            requests[request] = waiting
            if !send(type, values.merging(["request": request]) { $1 }) { answer(request, .unknown) }
        }
    }

    private func answer(_ request: Int, _ outcome: Outcome) { requests.removeValue(forKey: request)?.resume(returning: outcome) }

    private func forgetRequests() { for request in Array(requests.keys) { answer(request, .unknown) } }

    /// Show what went wrong, for a few seconds.
    func say(_ words: String) {
        message = words
        hushing?.cancel()
        hushing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.message = "" }
        }
    }

    /// What was said is over.
    func hush() {
        hushing?.cancel()
        message = ""
    }

    /// Show the Pi its passcode. It gives a key for it, which the app keeps in place of the passcode.
    func signIn(_ passcode: String) async -> SignIn {
        guard let (_, response) = await ask("/passcode", passcode) else { return .silent }
        let answer = SignIn(status: response.statusCode)
        guard answer == .right else { return answer }
        if let key = Keys.key(in: response.value(forHTTPHeaderField: "Set-Cookie")) { Keys.keep(key, for: address) }
        needsPasscode = false
        tries = 0
        connect()
        return .right
    }

    // MARK: The connection

    private func connect() {
        guard !isFinished else { return }
        again?.cancel()
        links.close(link)
        link += 1
        isOpen = false
        dropping = nil // what was not answered by now never will be
        forgetRequests()
        api = nil // it may have been updated
        lastHeard = .now
        links.open(link, "/live")
    }

    private func hear(_ id: Int, _ news: LiveLinks.News) {
        guard id == link, !isFinished else { return }
        switch news {
        case .open:
            isOpen = true
            lookAround()
        case let .message(text):
            lastHeard = .now
            if isLate { isLate = false }
            take(text)
        case .closed:
            isOpen = false
            isOnline = false
            forgetRequests()
            askWhy()
            let wait = Self.wait(afterTries: tries, atMost: longestWait)
            tries += 1
            again = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                if !Task.isCancelled, self?.needsPasscode == false { self?.connect() }
            }
        }
    }

    /// Of all that it says, only what the app's own pages show.
    func take(_ text: String) {
        struct Kind: Decodable {
            var type: String
            var message: String?
            var request: Int?
        }
        let (data, reader) = (Data(text.utf8), JSONDecoder())
        let kind = try? reader.decode(Kind.self, from: data)
        // Only whoever sent the command hears this.
        switch kind?.type {
        case "error":
            dropping = nil
            let words = kind?.message ?? "That did not work."
            // Whoever waits for it says it where it belongs.
            if let request = kind?.request, requests[request] != nil { answer(request, .refused(words)) } else { say(words) }
        case "accepted": if let request = kind?.request { answer(request, .accepted) }
        case "presets":
            struct All: Decodable { var presets: [PresetEntry] }
            if let all = try? reader.decode(All.self, from: data).presets, all != presets { presets = all }
        case "favorites":
            struct All: Decodable { var presets: Set<Int> }
            if let all = try? reader.decode(All.self, from: data).presets, all != favorites { favorites = all }
        case "notes":
            struct All: Decodable { var notes: [Int: String] }
            if let all = try? reader.decode(All.self, from: data).notes, all != notes { notes = all }
        case "kept_blocks":
            struct All: Decodable { var blocks: [KeptBlock] }
            if let all = try? reader.decode(All.self, from: data).blocks, all != keptBlocks { keptBlocks = all }
        case "recorder":
            reader.keyDecodingStrategy = .convertFromSnakeCase
            if let now = try? reader.decode(Recorder.self, from: data), now != recorder { recorder = now }
        case "tracks":
            reader.keyDecodingStrategy = .convertFromSnakeCase
            if let now = try? reader.decode(AllTracks.self, from: data), now != tracks { tracks = now }
        case "ideas":
            struct All: Decodable { var ideas: [Idea] }
            if let all = try? reader.decode(All.self, from: data).ideas, all != ideas { ideas = all }
        case "setlists":
            struct All: Decodable { var setlists: [Setlist] }
            if let all = try? reader.decode(All.self, from: data).setlists, all != setlists { setlists = all }
        case "player":
            guard let now = try? reader.decode(Player.self, from: data) else { break }
            playerSince = .now
            player = now // also the same again, as the time is another one
        case "state":
            if let now = try? reader.decode(PedalState.self, from: data) { take(now) }
            if let now = Playing.read(data), now != playing.value { playing.send(now) }
        default: break
        }
    }

    private func take(_ now: PedalState) {
        tries = 0
        if needsPasscode { needsPasscode = false }
        // It comes with each turn of a knob, and most of that is nothing new here.
        if state != now { state = now }
        if !isOnline { isOnline = true }
        tellDropped(now)
    }

    /// Say so if the Pi could not keep what was let go of. Whoever did that was told otherwise.
    private func tellDropped(_ now: PedalState) {
        guard let before = dropping, now.epoch != before.epoch || !now.edited || now.problem != nil else { return }
        dropping = nil
        if now.problem == nil, now.backups?.dropped == before.count {
            say("Your unsaved changes could not be kept. Your Pi's disk may be full.")
        }
    }

    private func lookAtTheClock() {
        // Nothing is heard while the app is out of sight.
        guard isOpen, UIApplication.shared.applicationState != .background else { return }
        let silent = Date.now.timeIntervalSince(lastHeard)
        if silent > Self.silence {
            isOnline = false
            connect()
        }
        let late = isOnline && silent > Self.quiet
        if isLate != late { isLate = late }
    }

    /// How long to wait before the next try, in seconds. The Pi may be starting, and a phone should not wear itself out.
    nonisolated static func wait(afterTries tries: Int, atMost longest: TimeInterval = 5) -> TimeInterval {
        min(0.5 * pow(2, Double(min(tries, 10))), longest)
    }

    /// A refusal looks the same as a Pi that is out of reach.
    private func askWhy() {
        Task {
            guard let (_, response) = await ask("/models") else { return }
            switch response.statusCode {
            case 401: needsPasscode = true
            default: break
            }
        }
    }

    private func lookAround() {
        Task {
            let asked = link
            if let (data, response) = await ask("/api"), response.statusCode == 200, asked == link {
                api = try? JSONDecoder().decode(Api.self, from: data)
            }
            if let (data, response) = await ask("/build"), response.statusCode == 200 {
                build = String(decoding: data.prefix(40), as: UTF8.self)
            }
            if let (data, response) = await ask("/uptime"), response.statusCode == 200 {
                uptime = try? JSONDecoder().decode(Int?.self, from: data)
            }
        }
    }

    private func ask(_ path: String, _ body: String) async -> (Data, HTTPURLResponse)? {
        await ask(path, sending: Data(body.utf8), as: nil, patience: 0)
    }

    /// What the Pi says at this address, or to this JSON. `nil` if it says nothing.
    func ask(_ path: String, json: Data? = nil, patience: TimeInterval = 0) async -> (Data, HTTPURLResponse)? {
        await ask(path, sending: json, as: "application/json", patience: patience)
    }

    /// Send a part of a file.
    func give(_ path: String, _ part: Data, query: [URLQueryItem] = []) async -> (Data, HTTPURLResponse)? {
        await ask(path, query, sending: part, as: nil, patience: 1)
    }

    private func ask(
        _ path: String, _ query: [URLQueryItem] = [], sending body: Data?, as kind: String?, patience: TimeInterval
    ) async -> (Data, HTTPURLResponse)? {
        guard !isFinished else { return nil }
        let url = address.url.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        if patience > 0 { request.timeoutInterval = max(patience, Sender.patience) }
        if body != nil, let kind { request.setValue(kind, forHTTPHeaderField: "Content-Type") }
        request.setValue("1", forHTTPHeaderField: "X-Firewalker") // or it takes this for another website's
        Keys.add(to: &request, for: address)
        guard let (data, response) = try? await (patience > 0 ? patient : session).answer(to: request) else { return nil }
        // Without its list of amps and effects there is nothing that the app could show.
        if path == "/models", (response as? HTTPURLResponse)?.statusCode == 404 { onNeedsFiles() }
        return (response as? HTTPURLResponse).map { (data, $0) }
    }

    // MARK: In words

    /// How the pedal is, as Firewalker's page says it.
    static func inWords(_ state: PedalState?, isOnline: Bool) -> String {
        guard isOnline, let state else { return state == nil ? "Connecting to your Pi…" : "Lost your Pi. Reconnecting…" }
        return state.problem ?? (state.simulated ? "Simulated pedal. No USB needed." : "Connected to the \(state.device).")
    }

    /// Such as `3 days, 4 hours`: the two largest units that say something.
    nonisolated static func lengthInWords(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let hours = minutes / 60
        let parts = [("day", hours / 24), ("hour", hours % 24), ("minute", minutes % 60)]
        guard let first = parts.firstIndex(where: { $0.1 > 0 }) else { return "less than a minute" }
        return parts[first...].prefix(2).filter { $0.1 > 0 }.map { "\($1) \($0)\($1 == 1 ? "" : "s")" }.joined(separator: ", ")
    }
}

import Foundation
import UIKit

/// What only the Pi keeps about the presets, as it was the last time. Offline shows it, and cannot change it.
struct Marks: Codable, Equatable {
    static let home = URL.applicationSupportDirectory.appending(path: "marks.json")

    var address: URL
    var favorites: Set<Int> = []
    var notes: [Int: String] = [:]
    /// What the slots had then, as a star belongs to what was in there.
    var names: [Int: String] = [:]
    /// The pedal shows `000` in place of `01A`.
    var isNumbered = false
    var asLine6 = false

    static func kept(for address: URL, in file: URL = home) -> Marks {
        let marks = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Marks.self, from: $0) }
        return marks.flatMap { $0.address == address ? $0 : nil } ?? Marks(address: address)
    }

    /// As the copy of the presets, it stays out of the phone's backups.
    func keep(in file: URL = home) {
        var (file, values) = (file, URLResourceValues())
        values.isExcludedFromBackup = true
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
        try? file.setResourceValues(values)
    }

    /// Those of the presets that are still where they were.
    func still(in presets: [PresetEntry]) -> Marks {
        let there = Set(presets.filter { names[$0.index] == $0.name }.map(\.index))
        var marks = self
        marks.favorites.formIntersection(there)
        marks.notes = notes.filter { there.contains($0.key) }
        return marks
    }
}

/// The phone in place of the Pi: what is done here is done to the copy, and waits until somebody sends it.
@MainActor
final class OfflineLink: PiLink {
    /// How often a knob that is being turned is kept.
    private static let keepEvery: Duration = .milliseconds(500)
    private static let turned = ["set_param", "set_travel", "set_tempo"]

    private(set) var pedal: OfflinePedal
    let copy: OfflineCopy
    private let edits: OfflineEdits
    private let marks: Marks
    private var keeping: Task<Void, Never>?
    private var leaving: NSObjectProtocol?

    override var isOffline: Bool { true }
    override var isDamaged: Bool { pedal.isDamaged }
    override var powerInWords: String { pedal.powerInWords }

    init?(address: PiAddress, copy: OfflineCopy, edits: OfflineEdits, marks: Marks? = nil) {
        edits.forgetSent(in: copy)
        let new = NewBlocks(copy.file("/new-blocks")?.data)
        let own = copy.about.backedUp == nil ? nil : copy.file("/own-presets")?.data
        guard let pedal = OfflinePedal(own: own, examples: copy.file("/placeholder")?.data, new: new, edits: edits.kept()) else { return nil }
        (self.pedal, self.copy, self.edits) = (pedal, copy, edits)
        self.marks = (marks ?? .kept(for: copy.about.address)).still(in: pedal.presets)
        super.init(address: address)
    }

    override func start() {
        show()
        pretend(favorites: pedal.isOwn ? marks.favorites : [], notes: pedal.isOwn ? marks.notes : [:])
        if pedal.isOwn, pedal.isKeptByNewer {
            say("The changes on this \(UIDevice.current.model) were made with a newer version of Firewalker, so they do not show here. They are "
                + "still kept, but what you change now is not.")
        } else if !pedal.isOwn, edits.count > 0 {
            say("Your changes are still on this \(UIDevice.current.model), but the presets they belong to are not. Connect to your Pi once to see them.")
        }
        leaving = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.keepNow() } }
    }

    override func finish() {
        keepNow()
        if let leaving { NotificationCenter.default.removeObserver(leaving) }
        super.finish()
    }

    override func wakeUp() {}

    override func send(_ type: String, _ values: [String: Any] = [:]) -> Bool {
        if let problem = carryOut(type, values) {
            say(problem)
            return false
        }
        return true
    }

    override func run(_ type: String, _ values: [String: Any] = [:]) async -> Outcome {
        carryOut(type, values).map { .refused($0) } ?? .accepted
    }

    /// Only from the copy. Nothing here asks the Pi.
    override func ask(_ path: String, json: Data? = nil, patience: TimeInterval = 0) async -> (Data, HTTPURLResponse)? {
        let found = path == "/saved" ? pedal.saved : copy.file(path)?.data
        guard json == nil, let url = URL(string: "offline:/"),
              let response = HTTPURLResponse(url: url, statusCode: found == nil ? 404 : 200, httpVersion: nil, headerFields: nil)
        else { return nil }
        return (found ?? Data(), response)
    }

    private func carryOut(_ type: String, _ values: [String: Any]) -> String? {
        if let problem = pedal.run(type, values) { return problem }
        show()
        if !pedal.news.isEmpty { onNews(pedal.news) }
        if !pedal.keeps { return nil }
        if Self.turned.contains(type) { keepSoon() } else { keepNow(always: true) }
        return nil
    }

    private func show() {
        guard let playing = pedal.state else { return }
        var state = PedalState(
            device: "HX Stomp XL", simulated: !pedal.isOwn, released: false, readOnly: false, epoch: playing.epoch, preset: playing.preset,
            edited: playing.edited
        )
        state.settings = .init(presetNumbering: marks.isNumbered ? 1 : 0)
        pretend(state, playing, pedal.presets)
    }

    // MARK: Keeping

    private func keepSoon() {
        guard keeping == nil else { return }
        keeping = Task { [weak self] in
            try? await Task.sleep(for: Self.keepEvery)
            if !Task.isCancelled { self?.keepNow() }
        }
    }

    /// What waits, or all of it. After a mistake the next change brings it again.
    private func keepNow(always: Bool = false) {
        guard always || keeping != nil else { return }
        keeping?.cancel()
        keeping = nil
        do {
            try edits.keep(String(decoding: JSONSerialization.data(withJSONObject: pedal.edits), as: UTF8.self))
        } catch {
            say("Your \(UIDevice.current.model) could not keep this change. It tries again with your next one. If you close the app before that, "
                + "the change is lost.")
        }
    }
}

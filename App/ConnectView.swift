import SwiftUI

/// Looks for the Pi, and asks for its address if it is not where it usually is.
@MainActor
final class Connecting: ObservableObject {
    /// How the search goes: in a few words, and what somebody can look at.
    struct News: Equatable {
        var title: String
        var points: [String] = []
    }

    static let looking = News(title: "Looking for your Pi…")
    static let needsFiles = News(title: "Your Pi needs Line 6's files", points: [
        "Open its address in a browser on the computer that has HX Edit.", "This goes on by itself after that.",
    ])
    static let silent = {
        let device = UIDevice.current.model // iPhone or iPad
        return News(title: "Your Pi does not answer", points: [
            "Is it switched on?", "Is this \(device) on the same Wi-Fi?",
            "Is Local Network on? Look in Settings, under Apps, Firewalker.",
        ])
    }()

    @Published var typed: String
    @Published var news = Connecting.looking
    @Published var isLooking = true
    /// Firewalker answers there, but nobody chose that address. Anybody in the same network could answer.
    @Published var offer: PiAddress?
    /// What can be looked at without the Pi.
    let copy: OfflineCopy?
    /// How many of its presets were changed here.
    private var changed: Int { OfflineEdits().count }
    var onOffline: (OfflineCopy) -> Void = { _ in }
    private let places: [PiAddress]
    private let last: PiAddress?
    /// Where somebody said no.
    private var declined: Set<PiAddress> = []
    private let found: (PiAddress) -> Void
    private var search: Task<Void, Never>?

    nonisolated static var usual: [PiAddress] {
        #if DEBUG
            // Tests have their own Pi, and leave those in the network alone.
            if ProcessInfo.processInfo.environment["FIREWALKER_ADDRESS"] != nil { return [] }
        #endif
        return Finder.usual
    }

    /// With `byHand`, nothing is looked for until somebody says where.
    init(last: PiAddress?, byHand: Bool, copy: OfflineCopy?, usual: [PiAddress] = Connecting.usual, found: @escaping (PiAddress) -> Void) {
        self.last = last
        typed = last?.shown ?? "firewalker.local"
        places = ([last].compactMap { $0 } + usual).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        self.found = found
        self.copy = copy
        if byHand {
            isLooking = false
            news = News(title: "Type the address you open Firewalker at.")
        } else {
            look(in: places) { address in last.map { address.isSame(as: $0) && !address.isLessSafe(than: $0) } ?? false }
        }
    }

    /// Look at the address that was typed.
    func connect() {
        guard let address = PiAddress(typed) else {
            news = News(title: "That is not an address", points: ["It looks like firewalker.local or 192.168.1.20."])
            return
        }
        declined = []
        // Somebody who types a name may not know that it was safer the last time.
        look(in: [address]) { [last] in $0.url.host() != last?.url.host() || !$0.isLessSafe(than: last) }
    }

    /// What somebody has to know to say whether it is their Pi.
    var offerInWords: String {
        guard let offer else { return "" }
        var words = ["Firewalker answers at \(offer.shown)."]
        if let last, last.url.host() != offer.url.host() { words.append("Your last Pi, \(last.shown), does not answer.") }
        if offer.isLessSafe(than: last) { words.append("The connection was encrypted the last time. This one is not.") }
        return words.joined(separator: " ")
    }

    func answer(_ isMine: Bool) {
        guard let offer else { return }
        self.offer = nil
        guard isMine else { return _ = declined.insert(offer) }
        stop()
        found(offer)
    }

    func stop() { search?.cancel() }

    func openCopy() {
        guard let copy else { return }
        stop()
        onOffline(copy)
    }

    /// What is in the copy.
    var copyInWords: String? {
        guard let copy else { return nil }
        let more = switch changed {
        case 0: ""
        case 1: " You changed 1 preset on this \(UIDevice.current.model)."
        default: " You changed \(changed) presets on this \(UIDevice.current.model)."
        }
        return Self.inWords(copy) + (copy.about.backedUp == nil ? "" : more)
    }

    private static func inWords(_ copy: OfflineCopy) -> String {
        guard let day = copy.about.backedUp else { return "Example presets, as your Pi had none of yours to give yet." }
        return "Your presets, as backed up on \(day.formatted(date: .abbreviated, time: .omitted))."
    }

    /// Goes on until it is found, as the phone may still be joining the Wi-Fi, or asking whether the app may look.
    /// Only a place that somebody chose opens without a question.
    private func look(in places: [PiAddress], isChosen: @escaping (PiAddress) -> Bool) {
        search?.cancel()
        offer = nil
        isLooking = true
        news = Self.looking
        search = Task {
            var tries = 0
            while !Task.isCancelled {
                let answer = await Finder.first(of: places)
                if Task.isCancelled { return }
                switch answer {
                case let (address, .ready)? where isChosen(address): return found(address)
                case let (address, .ready)? where !declined.contains(address):
                    // The last one may only be slow.
                    if last == nil || tries > 0 || places.count == 1 { offer = address }
                    tries += 1
                case (_, .needsFiles)?:
                    news = Self.needsFiles
                default:
                    tries += 1
                    if tries > 1 { news = Self.silent }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

struct ConnectView: View {
    @ObservedObject var connecting: Connecting
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var isAboutOpen = false

    /// Without the Pi, the copy is the way to go on.
    private var isCopyFirst: Bool { connecting.copy != nil && connecting.news == Connecting.silent }

    var body: some View {
        let isLarge = textSize.isAccessibilitySize
        Column {
            Brand()
            if !isLarge { news(hasRoom: true) }
        } content: {
            Text("Type its address").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            TextField("Address of your Pi", text: $connecting.typed, prompt: Text("Address of your Pi").foregroundStyle(Look.muted))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(connecting.connect)
                .field()
            // Only the colors change, so that no button moves away from a finger.
            Button("Connect", action: connecting.connect).buttonStyle(BigButton(kind: isCopyFirst ? .second : .main))
            if let words = connecting.copyInWords {
                Button("Open offline copy", action: connecting.openCopy)
                    .buttonStyle(BigButton(kind: isCopyFirst ? .main : .second))
                Text(words).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Look.muted)
            }
            // Very large, it would push the buttons off the screen. Below them it can grow without moving them.
            if isLarge { news(hasRoom: false) }
            if let validity = Validity.inWords(Validity.end) {
                Text(validity.words).font(.subheadline).foregroundStyle(validity.isUrgent ? Look.text : Look.muted)
            }
            Button("Settings and privacy") { isAboutOpen = true }.font(.subheadline).frame(minHeight: 44)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $isAboutOpen, onDismiss: connecting.objectWillChange.send) { AboutView(bringsBack: true) }
        .alert("Is this your Pi?", isPresented: .constant(connecting.offer != nil)) {
            Button("No", role: .cancel) { connecting.answer(false) }
            Button("Connect") { connecting.answer(true) }
        } message: { Text(connecting.offerInWords) }
        .page()
    }

    /// How the search goes. With `hasRoom` there is room for the longest from the start, as the buttons below must not
    /// move away from a finger.
    private func news(hasRoom: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if hasRoom { ForEach([Connecting.needsFiles, Connecting.silent], id: \.title) { words($0).hidden() } }
            words(connecting.news)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func words(_ news: Connecting.News) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(news.title).font(.title3.weight(.semibold))
                Spacer(minLength: 0)
                if connecting.isLooking { ProgressView() }
            }
            ForEach(news.points, id: \.self) { Text($0).foregroundStyle(Look.muted) }
        }
    }
}

import Combine
import SwiftUI

/// Which page is on, and what they all share.
@MainActor
final class PagesModel: ObservableObject {
    /// Whether Live opens without a tap once the pedal is there: once each time the app is opened, and never after somebody
    /// did something on the start page. Tests stay there, unless they say so.
    static var goesOnByItself = {
        #if DEBUG
            if let told = ProcessInfo.processInfo.environment["FIREWALKER_STAY"] { return told != "yes" }
        #endif
        return true
    }()

    /// What was changed offline, and the list of it while that is open.
    @Published var unsent = Sender.Shown()
    /// The copy on this phone, if there is one yet.
    @Published var copy: OfflineCopy.About?
    @Published private(set) var place = Bar.Place.start
    /// What is open inside of each place. Each keeps its own.
    @Published var paths: [Bar.Place: [MorePage]] = [:]
    @Published private(set) var needsPasscode = false
    let address: String
    /// Without `https`, others in the network can read along.
    let isEncrypted: Bool
    let live: LiveModel
    let songs: SongsModel
    let set: SetModel
    let photos = Photos()
    let remote: RemoteModel
    let updates: UpdateModel
    let trouble: Trouble
    /// The app's own connection.
    let link: PiLink
    let validity = Validity.inWords(Validity.end)
    /// The answer to the question on the start page.
    var onAnswer: (Int) -> Void = { _ in }
    var onOpenSending: () -> Void = {}
    var onSending: (SendingView.Action) -> Void = { _ in }
    var onChoose: () -> Void = {}
    var onOffline: () -> Void = {}
    /// Have a file of the Pi handed over, under this name.
    var onDownload: (String, String) -> Void = { _, _ in }
    private var following: [AnyCancellable] = []

    init(address: PiAddress, link: PiLink) {
        (self.address, isEncrypted, self.link) = (address.shown, address.url.scheme == "https", link)
        live = LiveModel(link: link)
        songs = SongsModel(live: live)
        set = SetModel(live: live)
        remote = RemoteModel(link: link)
        updates = UpdateModel(link: link)
        trouble = Trouble(link: link, remote: remote)
        following = [
            link.$needsPasscode.removeDuplicates().sink { [weak self] in
                guard let self, needsPasscode != $0 else { return }
                needsPasscode = $0
                if $0 { place = .start }
            },
            // Somebody has let go of the pedal, so there is nothing to play. Other pages need no pedal, or say how to go on without.
            link.$state.map { $0?.released == true }.removeDuplicates().sink { [weak self] in
                if $0, let self, [.live, .presets, .tuner].contains(place) { place = .start }
            },
        ]
    }

    /// What is on screen.
    enum Shown: Equatable { case sending, passcode, page(Bar.Place) }

    var shown: Shown { unsent.list != nil ? .sending : needsPasscode ? .passcode : .page(place) }

    /// The page that somebody looks at, as one of those under More.
    private var open: MorePage? {
        if let last = paths[place]?.last { return last }
        return [.ideas: .ideas, .tracks: .tracks][place]
    }

    var showsPlayer: Bool { open == .ideas || open == .tracks }
    var showsRecorder: Bool { place == .live || open == .ideas }
    /// The pages for both hands on the guitar.
    var isPlayedOn: Bool { place == .live || place == .tuner || open == .tracks }

    /// A tap on the place that is on leads back to its first page.
    func go(_ place: Bar.Place) {
        if place == self.place { paths[place] = nil } else { self.place = place }
    }

    func toStart() { place = .start }

    func open(setlist id: Int) {
        paths[.more] = [.setlists, .setlist(id)]
        place = .more
    }

    var facts: [(what: String, value: String)] {
        [("Firewalker", updates.now?.version ?? ""), ("Build", link.build), ("On for", link.uptime.map(PiLink.lengthInWords) ?? "")]
            .filter { !$0.1.isEmpty }.map { (what: $0.0, value: $0.1) }
    }
}

struct PagesView: View {
    @ObservedObject var model: PagesModel
    /// In Play, the song is between the large buttons.
    @AppStorage("isEditing") private var isEditing = false

    var body: some View {
        let (link, live) = (model.link, model.live)
        switch model.shown {
        case .sending: if let list = model.unsent.list { SendingView(state: list, onAction: model.onSending) }
        case .passcode: PasscodeView(link: link, address: model.address, onSignedIn: {}, onChoose: model.onChoose)
        case .page(.start): StartView(model: model, link: link, updates: model.updates)
        case let .page(place):
            WithTrouble(trouble: model.trouble) { hasProblem in Barred(now: place, hasProblem: hasProblem, onTap: model.go) {
                switch place {
                case .live: LiveView(model: live, set: model.set) { $0 == .presets ? model.go(.presets) : model.toStart() }
                case .presets:
                    LivePresetsView(link: link) { slot in
                        live.choose(slot)
                        model.go(.live)
                    }
                case .tuner: TunerView(pedal: link) { live.record() }.onAppear { model.songs.keepForAfterTuning() }
                case .tracks: RootPage(model: model, page: .tracks, place: place)
                case .ideas: RootPage(model: model, page: .ideas, place: place)
                case .setlists: RootPage(model: model, page: .setlists, place: place)
                case .gear: RootPage(model: model, page: .gear, place: place)
                case .settings, .more, .start: MoreView(model: model, place: place)
                }
            } above: {
                Strips(onOpen: { model.open(setlist: $0) }, songs: model.songs, set: model.set, link: link, hasPlayer: !model.showsPlayer, hasRecorder: !model.showsRecorder, hasSong: place == .live && isEditing)
            } }
            .modifier(Notices(link: link, live: live, isOn: place != .live && place != .presets))
            .page()
        }
    }
}

/// Draws its content again when there is trouble or none any more.
private struct WithTrouble<Content: View>: View {
    @ObservedObject var trouble: Trouble
    @ViewBuilder let content: (Bool) -> Content

    var body: some View { content(trouble.isAny) }
}

/// What the Pi refused. Live and the presets have a place of their own for it.
private struct Notices: ViewModifier {
    @ObservedObject var link: PiLink
    @ObservedObject var live: LiveModel
    let isOn: Bool

    func body(content: Content) -> some View {
        content.notice(!isOn ? "" : link.message.isEmpty ? live.news : link.message, above: Bar.height, isWarning: !link.message.isEmpty)
            // On every page, as a recording also ends by itself, such as when the tuner opens.
            .onChange(of: link.recorder) { old, new in
                guard old?.isOn == true, let new, !new.isOn else { return }
                if let problem = new.problem { link.say(problem) } else if new.isKept == true { live.say("Kept under Ideas.") }
                else if new.isKept == false { link.say("Nothing was heard, so nothing was kept.") }
            }
    }
}

/// The start page: whether the pedal is there, and where to go from here.
struct StartView: View {
    @ObservedObject var model: PagesModel
    @ObservedObject var link: PiLink
    /// For the version.
    @ObservedObject var updates: UpdateModel
    @State private var isAboutOpen = false

    /// Whether Live can open by itself: nothing here needs a look.
    private var canGoOn: Bool {
        link.isPedalThere && model.unsent.count == 0 && model.unsent.question == nil && link.message.isEmpty && model.validity?.isUrgent != true
            && WayBack.now == nil
    }

    var body: some View {
        Column(hasHalvesOnPhone: true) {
            Brand(isSmall: true)
        } content: {
            if let validity = model.validity, validity.isUrgent { Text(validity.words).multilineTextAlignment(.center) }
            if model.unsent.count > 0 { unsent }
            pedal
            Button("Play") { act { model.go(.live) } }.buttonStyle(BigButton(kind: .main)).disabled(!link.isPedalThere)
            Button("Work offline") { act(model.onOffline) }.buttonStyle(BigButton()).disabled(model.copy == nil)
            small(copyInWords)
            footer
        }
        .notice(link.message)
        .page()
        .sheet(isPresented: $isAboutOpen) { AboutView(pi: model.facts) }
        .asking(model.unsent.question, model.onAnswer)
        .onChange(of: canGoOn, initial: true) { _, canGoOn in
            if canGoOn, PagesModel.goesOnByItself { act { model.go(.live) } }
        }
        .task(id: link.isOnline) { if link.isOnline { await updates.look() } }
    }

    private var copyInWords: String {
        guard let copy = model.copy else { return "Your presets are being copied to this \(Look.device)." }
        guard let day = copy.backedUp else { return "Offline has example presets, to look around without the pedal." }
        return "Offline has your presets from \(day.formatted(date: .abbreviated, time: .omitted))."
    }

    /// Somebody who did something here wants to stay, or to come back here. So Live opens by itself only before that.
    private func act(_ work: () -> Void) {
        PagesModel.goesOnByItself = false
        work()
    }

    /// At the top, as it is easy to forget.
    private var unsent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You have changes that are not on the pedal yet.").frame(maxWidth: .infinity, alignment: .leading)
            Button("Send changes to the pedal…") {
                PagesModel.goesOnByItself = false
                model.onOpenSending()
            }
            .buttonStyle(BigButton()).disabled(!model.unsent.canSend)
        }
        .card()
    }

    private var pedal: some View {
        let canSwitch = link.isOnline && !link.isLate
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(link.isPedalThere ? Look.good : Look.danger).frame(width: 12, height: 12).accessibilityHidden(true)
                // After a change of the Wi-Fi, how to get back.
                Text(link.isOnline ? PiLink.inWords(link.state, isOnline: true) : WayBack.now ?? PiLink.inWords(link.state, isOnline: false))
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Rare, so it is small.
                if link.isPedalThere {
                    Button("Disconnect") { switchUSB(false) }
                        .font(.subheadline).foregroundStyle(Look.muted).frame(minHeight: 44).disabled(!canSwitch)
                }
            }
            // The one thing to do then.
            if !link.isPedalThere {
                Button("Reconnect") { switchUSB(true) }.buttonStyle(BigButton(kind: .main)).disabled(!canSwitch)
            }
        }
        .card()
    }

    private func switchUSB(_ isOn: Bool) {
        PagesModel.goesOnByItself = false
        link.setConnected(isOn)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            if let validity = model.validity, !validity.isUrgent { small(validity.words) }
            Button("\(model.address) · Change") { model.onChoose() }.font(.subheadline).frame(minHeight: 44)
                .accessibilityLabel("Connected to \(model.address). Change")
            Button("Settings and privacy") {
                PagesModel.goesOnByItself = false
                isAboutOpen = true
            }
            .font(.subheadline).frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private func small(_ words: String) -> some View {
        if !words.isEmpty { Text(words).font(.subheadline).foregroundStyle(Look.muted).multilineTextAlignment(.center) }
    }
}

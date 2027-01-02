import SwiftUI

/// What the page behind the start page says. `followPages` in `Web/bridge.js` puts it together.
struct StartState: Codable, Equatable {
    var isShown = false
    /// The page has its form for the passcode in this place.
    var wantsPasscode = false
    /// What the page says without the Pi. After a change of the Wi-Fi, that is how to get back.
    var usb = ""
    var canContinue = false
    var canGoOffline = false
    var offline = ""
    var version = ""
    /// What the page says for a few seconds.
    var message = ""
    /// Somebody chose Line 6's names for gear.
    var asLine6 = false
}

extension Decodable {
    /// As the page sent it. `nil` if it is something else.
    static func fromPage(_ sent: Any?) -> Self? {
        guard let sent, JSONSerialization.isValidJSONObject(sent),
              let data = try? JSONSerialization.data(withJSONObject: sent)
        else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// Which of the page's own pages is on, once somebody is past the start page. `insideNow` in `Web/bridge.js` says it.
struct InsideState: Codable, Equatable {
    var page: String
    var isMenuOpen: Bool
    /// The page plays its own pretend pedal.
    var isOffline: Bool
}

/// What the app shows over the page.
@MainActor
final class PagesModel: ObservableObject {
    /// What the page's own start page can do. `firewalkerStart` in `Web/bridge.js` knows the same names.
    enum Action: String, CaseIterable {
        case goOn = "continue", goOffline = "offline"
    }

    /// Whether Live opens without a tap once the pedal is there: once each time the app is opened, and never after somebody
    /// did something on the start page. Tests stay there, unless they say so.
    static var goesOnByItself = {
        #if DEBUG
            if let told = ProcessInfo.processInfo.environment["FIREWALKER_STAY"] { return told != "yes" }
        #endif
        return true
    }()

    @Published var state = StartState()
    /// What was changed offline, and the list of it while that is open.
    @Published var unsent = Sender.Shown()
    /// The list of presets, while that page is open.
    @Published var presets: PresetsState?
    @Published var inside: InsideState?
    /// Somebody wants what only the page's own Live page can do.
    @Published var showsTools = false
    /// Live or the list of presets stays while the connection is gone, though the page goes back to its start page.
    @Published var staysAt: Bar.Place?
    let address: String
    let live: LiveModel?
    /// The app's own connection. `nil` with the offline copy.
    let link: PiLink?
    let validity = Validity.inWords(Validity.end)
    var onAction: (Action) -> Void = { _ in }
    /// The answer to the question on the start page.
    var onAnswer: (Int) -> Void = { _ in }
    var onOpenSending: () -> Void = {}
    var onSending: (SendingView.Action) -> Void = { _ in }
    var onPresets: (PresetsView.Action, Int, String) -> Void = { _, _, _ in }
    /// Somebody gave the right passcode.
    var onSignedIn: () -> Void = {}
    var onChoose: () -> Void = {}

    /// To one of the page's own pages, as `firewalkerOpen` in `Web/bridge.js` calls them.
    var onOpen: (String) -> Void = { _ in }

    init(address: String, link: PiLink? = nil) {
        (self.address, self.link) = (address, link)
        live = link.map { LiveModel(link: $0) }
    }

    /// What is on screen.
    enum Shown: Equatable {
        case sending, passcode, start, live, presets
        /// The offline copy's list, which has the page's own bar.
        case offlinePresets
        /// One of the page's own, with the app's bar below it.
        case page(Bar.Place)
        /// The page alone.
        case nothing
    }

    var shown: Shown {
        if unsent.list != nil { return .sending }
        if state.wantsPasscode { return link == nil ? .nothing : .passcode }
        if let inside, !inside.isOffline, link != nil {
            if inside.isMenuOpen { return .page(.more) }
            switch inside.page {
            case "sound": return showsTools ? .page(.live) : .live
            case "presets": return .presets
            case "tuner": return .page(.tuner)
            case "ideas": return .page(.ideas)
            default: return .page(.more)
            }
        }
        if presets != nil { return .offlinePresets }
        if state.isShown, let staysAt { return staysAt == .live ? .live : .presets }
        return state.isShown ? .start : .nothing
    }

    func go(_ place: Bar.Place) {
        if place == .start { return toStart() }
        showsTools = false
        // Without the page behind them, both are still there.
        if staysAt != nil, inside == nil, place == .live || place == .presets { return staysAt = place }
        onOpen(place == .live ? "sound" : place == .more ? "menu" : place.rawValue)
    }

    func toStart() {
        staysAt = nil
        showsTools = false
        onOpen("start")
    }
}

struct PagesView: View {
    @ObservedObject var model: PagesModel

    var body: some View {
        let shown = model.shown
        if shown == .sending, let list = model.unsent.list {
            SendingView(state: list, onAction: model.onSending)
        } else if shown == .offlinePresets, let presets = model.presets {
            PresetsView(state: presets, onAction: model.onPresets)
        } else if let link = model.link, let live = model.live {
            switch shown {
            case .passcode: PasscodeView(link: link, address: model.address, onSignedIn: model.onSignedIn, onChoose: model.onChoose)
            case .live: Barred(now: .live, onTap: model.go) { LiveView(model: live, onGo: go) }.page()
            case .presets:
                Barred(now: .presets, onTap: model.go) {
                    LivePresetsView(link: link) { slot in
                        live.choose(slot)
                        model.go(.live)
                    }
                }.page()
            case let .page(place): onlyBar(place)
            default: StartView(model: model, link: link)
            }
        }
    }

    private func go(_ way: LiveView.Way) {
        switch way {
        case .presets: model.go(.presets)
        case .start: model.toStart()
        case .tools:
            model.showsTools = true
            model.onOpen("tools")
        }
    }

    /// The page shows beside it, so there is nothing else here.
    private func onlyBar(_ place: Bar.Place) -> some View { OnlyBar(now: place, onTap: model.go).page() }
}

private struct OnlyBar: View {
    let now: Bar.Place
    let onTap: (Bar.Place) -> Void
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        Bar(now: now, isUpright: height == .compact, onTap: onTap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height == .compact ? .leading : .top)
    }
}

/// The start page: whether the pedal is there, and where to go from here.
struct StartView: View {
    @ObservedObject var model: PagesModel
    @ObservedObject var link: PiLink
    @State private var isAboutOpen = false
    private var state: StartState { model.state }

    /// Whether Live can open by itself: nothing here needs a look.
    private var canGoOn: Bool {
        state.isShown && state.canContinue && link.isPedalThere && model.unsent.count == 0 && model.unsent.question == nil
            && state.message.isEmpty && model.validity?.isUrgent != true
    }

    var body: some View {
        Column(hasHalvesOnPhone: true) {
            Brand(isSmall: true)
        } content: {
            if let validity = model.validity, validity.isUrgent { Text(validity.words).multilineTextAlignment(.center) }
            if model.unsent.count > 0 { unsent }
            pedal
            Button("Play") { act(.goOn) }.buttonStyle(BigButton(kind: .main)).disabled(!state.canContinue || !link.isPedalThere)
            Button("Work offline") { act(.goOffline) }.buttonStyle(BigButton()).disabled(!state.canGoOffline)
            small(state.offline)
            footer
        }
        .notice(link.message.isEmpty ? state.message : link.message) // first what somebody tapped here
        .page()
        .sheet(isPresented: $isAboutOpen) { AboutView(pi: facts) }
        .asking(model.unsent.question, model.onAnswer)
        .onChange(of: canGoOn, initial: true) { _, canGoOn in
            if canGoOn, PagesModel.goesOnByItself { act(.goOn) }
        }
    }

    /// Somebody who did something here wants to stay, or to come back here. So Live opens by itself only before that.
    private func act(_ action: PagesModel.Action) {
        PagesModel.goesOnByItself = false
        model.onAction(action)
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
                Text(link.isOnline || state.usb.isEmpty ? PiLink.inWords(link.state, isOnline: link.isOnline) : state.usb)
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

    private var facts: [(what: String, value: String)] {
        [("Firewalker", state.version), ("Build", link.build), ("On for", link.uptime.map(PiLink.lengthInWords) ?? "")]
            .filter { !$0.1.isEmpty }.map { (what: $0.0, value: $0.1) }
    }

    @ViewBuilder
    private func small(_ words: String) -> some View {
        if !words.isEmpty { Text(words).font(.subheadline).foregroundStyle(Look.muted).multilineTextAlignment(.center) }
    }
}

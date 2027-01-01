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
    /// What the button to send offline changes says. Empty if there is nothing to send.
    var sending = ""
    var canSend = false
    var version = ""
    /// What the page says for a few seconds.
    var message = ""
    /// Whether to look at what was changed offline, once the pedal is there.
    var question: Question?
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

/// What the app shows over the page.
@MainActor
final class PagesModel: ObservableObject {
    /// What the page's own start page can do. `firewalkerStart` in `Web/bridge.js` knows the same names.
    enum Action: String, CaseIterable {
        case goOn = "continue", goOffline = "offline", send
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
    /// The list of offline changes, while it is open.
    @Published var sending: SendingState?
    /// The list of presets, while that page is open.
    @Published var presets: PresetsState?
    let address: String
    /// The app's own connection. `nil` with the offline copy.
    let link: PiLink?
    let validity = Validity.inWords(Validity.end)
    var onAction: (Action) -> Void = { _ in }
    var onAnswer: (Int) -> Void = { _ in }
    /// With the number of the list, and the row and the answer in it.
    var onSending: (Int, SendingView.Action, String, Int) -> Void = { _, _, _, _ in }
    var onPresets: (PresetsView.Action, Int, String) -> Void = { _, _, _ in }
    /// Somebody gave the right passcode.
    var onSignedIn: () -> Void = {}
    var onChoose: () -> Void = {}

    init(address: String, link: PiLink? = nil) { (self.address, self.link) = (address, link) }
}

struct PagesView: View {
    @ObservedObject var model: PagesModel

    var body: some View {
        if let sending = model.sending {
            SendingView(state: sending) { model.onSending(sending.number, $0, $1, $2) }
        } else if let presets = model.presets {
            if let link = model.link {
                LivePresetsView(link: link) { model.onPresets($0, $1, $2) }
            } else {
                PresetsView(state: presets, onAction: model.onPresets)
            }
        } else if let link = model.link {
            if model.state.wantsPasscode {
                PasscodeView(link: link, address: model.address, onSignedIn: model.onSignedIn, onChoose: model.onChoose)
            } else {
                StartView(model: model, link: link)
            }
        }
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
        state.isShown && state.canContinue && link.isPedalThere && state.sending.isEmpty && state.question == nil
            && state.message.isEmpty && model.validity?.isUrgent != true
    }

    var body: some View {
        Column(hasHalvesOnPhone: true) {
            Brand(isSmall: true)
        } content: {
            if let validity = model.validity, validity.isUrgent { Text(validity.words).multilineTextAlignment(.center) }
            if !state.sending.isEmpty { unsent }
            pedal
            Button("Play") { act(.goOn) }.buttonStyle(BigButton(kind: .main)).disabled(!state.canContinue || !link.isPedalThere)
            Button("Work offline") { act(.goOffline) }.buttonStyle(BigButton()).disabled(!state.canGoOffline)
            small(state.offline)
            footer
        }
        .notice(link.message.isEmpty ? state.message : link.message) // first what somebody tapped here
        .page()
        .sheet(isPresented: $isAboutOpen) { AboutView(pi: facts) }
        .asking(state.question, model.onAnswer)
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
            Button(state.sending) { act(.send) }.buttonStyle(BigButton()).disabled(!state.canSend)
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

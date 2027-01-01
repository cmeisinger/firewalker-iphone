import SwiftUI

/// What the page behind the start page says. `followPages` in `Web/bridge.js` puts it together.
struct StartState: Codable, Equatable {
    var isShown = false
    var isPedalThere = false
    var usb = ""
    var switchWords = ""
    var canSwitch = false
    var canContinue = false
    var canGoOffline = false
    var offline = ""
    /// What the button to send offline changes says. Empty if there is nothing to send.
    var sending = ""
    var canSend = false
    var version = ""
    var build = ""
    var uptime = ""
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
        case goOn = "continue", switchUSB = "switch", goOffline = "offline", send
    }

    @Published var state = StartState()
    /// The list of offline changes, while it is open.
    @Published var sending: SendingState?
    /// The list of presets, while that page is open.
    @Published var presets: PresetsState?
    /// While the Pi wants to have its passcode.
    @Published var passcode: PasscodeState?
    let address: String
    let validity = Validity.inWords(Validity.end)
    var onAction: (Action) -> Void = { _ in }
    var onAnswer: (Int) -> Void = { _ in }
    /// With the number of the list, and the row and the answer in it.
    var onSending: (Int, SendingView.Action, String, Int) -> Void = { _, _, _, _ in }
    var onPresets: (PresetsView.Action, Int, String) -> Void = { _, _, _ in }
    var onPasscode: (String) -> Void = { _ in }
    var onChoose: () -> Void = {}

    init(address: String) { self.address = address }
}

struct PagesView: View {
    @ObservedObject var model: PagesModel

    var body: some View {
        if let sending = model.sending {
            SendingView(state: sending) { model.onSending(sending.number, $0, $1, $2) }
        } else if let presets = model.presets {
            PresetsView(state: presets, onAction: model.onPresets)
        } else if let passcode = model.passcode {
            PasscodeView(state: passcode, address: model.address, onConnect: model.onPasscode, onChoose: model.onChoose)
        } else {
            StartView(model: model)
        }
    }
}

/// The start page: whether the pedal is there, and where to go from here.
struct StartView: View {
    @ObservedObject var model: PagesModel
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var isAboutOpen = false
    private var state: StartState { model.state }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                title
                if let validity = model.validity, validity.isUrgent { Text(validity.words).multilineTextAlignment(.center) }
                if !state.sending.isEmpty { unsent }
                pedal
                big("Continue", isMain: true, isOn: state.canContinue) { model.onAction(.goOn) }
                big("Offline", isMain: false, isOn: state.canGoOffline) { model.onAction(.goOffline) }
                small(state.offline)
                footer
            }
            .padding(20)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) { message }
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $isAboutOpen) { AboutView() }
        .asking(state.question, model.onAnswer)
    }

    private var title: some View {
        VStack(spacing: 8) {
            if !textSize.isAccessibilitySize {
                Image("Flame").resizable().scaledToFit().frame(width: 96, height: 96).clipShape(.rect(cornerRadius: 18))
                    .accessibilityHidden(true)
            }
            Text("Firewalker").font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Button("\(model.address) · Change") { model.onChoose() }
                .font(.subheadline).frame(minHeight: 44)
                .accessibilityLabel("Connected to \(model.address). Change")
        }
    }

    /// At the top, as it is easy to forget.
    private var unsent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You have changes that are not on the pedal yet.").frame(maxWidth: .infinity, alignment: .leading)
            Button { model.onAction(.send) } label: {
                Text(state.sending).bold().frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .disabled(!state.canSend)
        }
        .padding()
        .background(.quaternary, in: .rect(cornerRadius: 16))
    }

    private var pedal: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(state.isPedalThere ? .green : .orange).frame(width: 12, height: 12).accessibilityHidden(true)
                Text(state.usb).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { model.onAction(.switchUSB) } label: {
                Text(state.switchWords).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(.primary)
            .disabled(!state.canSwitch)
        }
        .padding()
        .background(.quaternary, in: .rect(cornerRadius: 16))
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let validity = model.validity, !validity.isUrgent { small(validity.words) }
            small("Version \(state.version) on the Pi, build \(state.build)")
            small(state.uptime)
            Button("Settings and privacy") { isAboutOpen = true }.font(.subheadline).frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private var message: some View {
        if !state.message.isEmpty {
            Text(state.message).padding().background(.thickMaterial, in: .rect(cornerRadius: 12)).padding()
        }
    }

    @ViewBuilder
    private func small(_ words: String) -> some View {
        if !words.isEmpty { Text(words).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
    }

    @ViewBuilder
    private func big(_ words: String, isMain: Bool, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Text(words).bold().foregroundStyle(isMain && isOn ? Color("Ground") : .primary)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
        .disabled(!isOn)
        if isMain { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered).tint(.primary) }
    }
}

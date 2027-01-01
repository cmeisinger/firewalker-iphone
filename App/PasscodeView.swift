import SwiftUI

/// The page's form for the passcode. `passcodeNow` in `Web/bridge.js` reads it.
struct PasscodeState: Codable, Equatable {
    /// Where to find the passcode.
    var text: String
    /// Why the last try failed.
    var problem: String
    var isBusy: Bool
}

/// Asks for the Pi's passcode. The page behind it sends what is typed, and the app keeps the key that comes back.
struct PasscodeView: View {
    let state: PasscodeState
    let address: String
    let onConnect: (String) -> Void
    /// Somebody at the wrong Pi, or without the code, has to get out too.
    let onChoose: () -> Void
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var canConnect: Bool { !typed.isEmpty && !state.isBusy }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Passcode").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(state.text).multilineTextAlignment(.center)
                TextField("Passcode", text: $typed)
                    .keyboardType(.numberPad)
                    .autocorrectionDisabled()
                    .focused($isTyping)
                    .onSubmit(connect)
                    .padding(.horizontal)
                    .frame(minHeight: 48)
                    .background(.quaternary, in: .rect(cornerRadius: 12))
                if !state.problem.isEmpty { Text(state.problem).bold() }
                Button(action: connect) {
                    Text("Connect").bold().foregroundStyle(canConnect ? Color("Ground") : .primary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canConnect)
                Button("\(address) · Go back", action: onChoose).font(.subheadline).frame(minHeight: 44)
                    .accessibilityLabel("This is \(address). Go back")
            }
            .padding(20)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
        .onChange(of: state.problem) { _, problem in
            if !problem.isEmpty { UIAccessibility.post(notification: .announcement, argument: problem) }
        }
    }

    private func connect() {
        guard canConnect else { return }
        isTyping = false
        onConnect(typed)
    }
}

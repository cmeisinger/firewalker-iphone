import SwiftUI

/// Asks for the Pi's passcode. The app keeps the key that comes back, and not what was typed.
struct PasscodeView: View {
    let link: PiLink
    let address: String
    let onSignedIn: () -> Void
    /// Somebody at the wrong Pi, or without the code, has to get out too.
    let onChoose: () -> Void
    @State private var typed = ""
    /// Why the last try failed.
    @State private var problem = ""
    @State private var isBusy = false
    @FocusState private var isTyping: Bool

    private var canConnect: Bool { !typed.isEmpty && !isBusy }

    var body: some View {
        Column {
            Brand(isSmall: true)
            Text("Passcode").font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text("It is in the file passcode.txt on your Pi.").foregroundStyle(Look.muted).multilineTextAlignment(.center)
        } content: {
            TextField("Passcode", text: $typed, prompt: Text("Passcode").foregroundStyle(Look.muted))
                .keyboardType(.numberPad)
                .autocorrectionDisabled()
                .focused($isTyping)
                .onSubmit(connect)
                .field()
            // It has its place from the start, so that the button does not move.
            Label(problem.isEmpty ? " " : problem, systemImage: "exclamationmark.circle.fill").bold()
                .foregroundStyle(Look.danger).frame(maxWidth: .infinity, alignment: .leading)
                .opacity(problem.isEmpty ? 0 : 1).accessibilityHidden(problem.isEmpty)
            Button("Connect", action: connect).buttonStyle(BigButton(kind: .main)).disabled(!canConnect)
            Button("\(address) · Go back", action: onChoose).font(.subheadline).frame(minHeight: 44)
                .accessibilityLabel("This is \(address). Go back")
        }
        .scrollDismissesKeyboard(.interactively)
        .page()
        .sensoryFeedback(.error, trigger: problem) { !$1.isEmpty }
        .onChange(of: problem) { _, problem in
            if !problem.isEmpty { UIAccessibility.post(notification: .announcement, argument: problem) }
        }
    }

    private func connect() {
        guard canConnect else { return }
        isTyping = false
        isBusy = true
        problem = ""
        Task {
            switch await link.signIn(typed) {
            case .right: return onSignedIn()
            case .wrong: problem = "That is not the passcode."
            case .busy: problem = "There were too many tries. Wait a moment."
            case .silent: problem = "Your Pi did not answer. Try again."
            }
            isBusy = false
        }
    }
}

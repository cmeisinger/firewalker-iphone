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
        ScrollView {
            VStack(spacing: 20) {
                Text("Passcode").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("It is in the file passcode.txt on your Pi.").multilineTextAlignment(.center)
                TextField("Passcode", text: $typed)
                    .keyboardType(.numberPad)
                    .autocorrectionDisabled()
                    .focused($isTyping)
                    .onSubmit(connect)
                    .padding(.horizontal)
                    .frame(minHeight: 48)
                    .background(.quaternary, in: .rect(cornerRadius: 12))
                if !problem.isEmpty { Text(problem).bold() }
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
            case .silent: problem = "The Pi did not answer. Try again."
            }
            isBusy = false
        }
    }
}

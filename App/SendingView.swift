import SwiftUI

/// The page's list of offline changes, part by part. `sendingNow` in `Web/bridge.js` reads it.
struct SendingState: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        /// The slot, or a name of its own for what was sent.
        var id: String
        var title: String
        /// What the edit is, if it is more than changes.
        var what: String
        var isTicked: Bool
        var canTick: Bool
        var isSent: Bool
        var parts: [Part]
    }

    /// One thing in a row, in the page's order. It has only one of these.
    struct Part: Codable, Equatable {
        var note: String?
        var changes: [Change]?
        /// The button that shows the rest of a long list.
        var more: String?
        var answers: [Answer]?
    }

    struct Change: Codable, Equatable {
        var what: String
        var how: [String]
    }

    struct Answer: Codable, Equatable {
        var words: String
        var canTap: Bool
    }

    /// Counts what the page has shown. A tap goes along with it, and does nothing if the page has moved on.
    var number: Int
    var text: String
    var rows: [Row]
    var sendWords: String
    var canSend: Bool
    var canClose: Bool
}

/// What was changed offline, and what becomes of it. The page behind it checks and sends.
struct SendingView: View {
    /// What somebody can tap. `firewalkerSending` in `Web/bridge.js` knows the same names.
    enum Action: String, CaseIterable {
        case close, sendAll, tick, more, answer
    }

    let state: SendingState
    let onAction: (Action, _ row: String, _ answer: Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(state.rows) { row($0) }
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            Button { onAction(.sendAll, "", 0) } label: {
                Text(state.sendWords).bold().foregroundStyle(state.canSend ? Color("Ground") : .primary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.canSend)
            .frame(maxWidth: 600)
            .padding(20)
        }
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
        .onChange(of: state.text) { _, text in UIAccessibility.post(notification: .announcement, argument: text) }
    }

    private var header: some View {
        HStack {
            Text("Your offline changes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Close") { onAction(.close, "", 0) }.frame(minWidth: 44, minHeight: 44).disabled(!state.canClose)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: 640)
    }

    private func row(_ row: SendingState.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if row.isSent {
                Label(row.title, systemImage: "checkmark.circle.fill").font(.headline)
            } else {
                // The page has the last word on whether it is ticked.
                Toggle(isOn: Binding(get: { row.isTicked }, set: { _ in onAction(.tick, row.id, 0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.headline)
                        if !row.what.isEmpty { Text(row.what).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                .toggleStyle(Tick())
                .disabled(!row.canTick)
                .accessibilityLabel("Send \(row.title)")
                .accessibilityHint(row.what)
            }
            ForEach(Array(row.parts.enumerated()), id: \.offset) { _, part in self.part(part, of: row) }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func part(_ part: SendingState.Part, of row: SendingState.Row) -> some View {
        if let note = part.note { Text(note) }
        if let changes = part.changes {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.what).bold()
                        ForEach(Array(change.how.enumerated()), id: \.offset) { Text($1).monospacedDigit() }
                    }
                }
            }
            .font(.subheadline)
        }
        if let more = part.more { Button(more) { onAction(.more, row.id, 0) }.font(.subheadline).frame(minHeight: 44) }
        if let answers = part.answers {
            ForEach(Array(answers.enumerated()), id: \.offset) { at, answer in
                Button { onAction(.answer, row.id, at) } label: {
                    Text(answer.words).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .disabled(!answer.canTap)
            }
        }
    }
}

/// A box to tick. Unlike with a switch, a tap on the words counts too.
private struct Tick: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square").font(.title2).foregroundStyle(.tint)
                configuration.label.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

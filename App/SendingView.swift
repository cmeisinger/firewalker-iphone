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
        /// It waits for an answer.
        var isOpen: Bool { parts.contains { $0.answers != nil } }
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
        var isDeletion: Bool { words.hasPrefix("Delete") }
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

    /// Somebody tapped Done while the page was still busy with the end.
    @State private var isClosing = false

    private var open: Int { state.rows.filter(\.isOpen).count }
    private var sent: Int { state.rows.filter(\.isSent).count }
    private var isDone: Bool { sent > 0 && sent == state.rows.count }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(state.text).foregroundStyle(Look.muted).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(state.rows) { row($0) }
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            bottom.buttonStyle(BigButton(kind: .main)).frame(maxWidth: 608).padding(16)
        }
        .page()
        .onChange(of: state.text) { _, text in UIAccessibility.post(notification: .announcement, argument: text) }
        .onChange(of: state.canClose) { _, canClose in
            if canClose, isClosing, isDone { onAction(.close, "", 0) }
            isClosing = false
        }
        .sensoryFeedback(.success, trigger: sent) { $1 > $0 }
        .sensoryFeedback(.warning, trigger: open) { $1 > $0 }
    }

    @ViewBuilder
    private var bottom: some View {
        if isDone {
            Button("Done") { if state.canClose { onAction(.close, "", 0) } else { isClosing = true } }
        } else {
            // While it sends, the page says so on the button.
            let isWaiting = open > 0 && !state.canSend && state.canClose
            Button(isWaiting ? "Answer \(open) question\(open == 1 ? "" : "s") first" : state.sendWords) {
                onAction(.sendAll, "", 0)
            }
            .disabled(!state.canSend)
        }
    }

    private var header: some View {
        HStack {
            Text("Your offline changes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            if !isDone {
                Button("Close") { onAction(.close, "", 0) }.frame(minWidth: 44, minHeight: 44).disabled(!state.canClose)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: 640)
    }

    private func row(_ row: SendingState.Row) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if row.isSent {
                Label { Text(row.title) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Look.good) }
                    .font(.headline)
            } else if row.isOpen {
                title(of: row) // it is sent with an answer, and not with a tick
            } else {
                // The page has the last word on whether it is ticked.
                Toggle(isOn: Binding(get: { row.isTicked }, set: { _ in onAction(.tick, row.id, 0) })) { title(of: row) }
                    .toggleStyle(Tick())
                    .disabled(!row.canTick)
                    .accessibilityLabel("Send \(row.title)")
                    .accessibilityHint(row.what)
            }
            // The page has the answers before the changes. Here somebody sees first what it is about.
            let parts = row.parts.filter { $0.answers == nil } + row.parts.filter { $0.answers != nil }
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                self.part(part, of: row).foregroundStyle(row.isSent ? Look.muted : Look.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(outline: row.isOpen ? Look.accent : nil)
    }

    private func title(of row: SendingState.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title).font(.headline)
            if !row.what.isEmpty { Text(row.what).font(.subheadline).foregroundStyle(Look.muted) }
        }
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
        if let answers = part.answers { self.answers(answers, of: row) }
    }

    /// The page begins with the way out, which is the last here. If there are two ways to send, the one that replaces
    /// nothing comes last on the page, and is the main one here.
    private func answers(_ answers: [SendingState.Answer], of row: SendingState.Row) -> some View {
        let main = answers.indices.last.flatMap { $0 > 0 && !answers[$0].isDeletion ? $0 : nil }
        return VStack(spacing: 8) {
            ForEach(answers.indices.dropFirst().sorted { one, _ in one == main }, id: \.self) { at in
                Button(answers[at].words) { onAction(.answer, row.id, at) }
                    .buttonStyle(BigButton(kind: answers[at].isDeletion ? .danger : at == main ? .main : .second))
                    .disabled(!answers[at].canTap)
            }
            if let first = answers.first {
                Button(first.words) { onAction(.answer, row.id, 0) }
                    .frame(maxWidth: .infinity, minHeight: 44).disabled(!first.canTap)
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

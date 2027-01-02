import SwiftUI

/// The list of offline changes as it shows. `SendingBook` puts it together.
struct SendingState: Equatable {
    /// In the order of the page.
    enum Group: CaseIterable {
        case asks, ready, stays, done

        var heading: String {
            switch self {
            case .asks: "Needs an answer"
            case .ready: "Ready to send"
            case .stays: "Stays on this phone"
            case .done: "Done"
            }
        }
    }

    struct Section: Equatable, Identifiable {
        var group: Group
        var rows: [Row]
        var id: Group { group }
    }

    /// One preset. Its state decides how it looks, and what can be tapped.
    struct Row: Equatable, Identifiable {
        enum State: Equatable {
            case asks, stays, sending, done
            case ready(isTicked: Bool, canTick: Bool)
        }

        /// The slot that it was changed in.
        var slot: Int
        var title: String
        var state: State
        /// What it is, if it is more than changes.
        var what = ""
        var note = ""
        /// The question, why it cannot be sent, or what became of it.
        var words = ""
        /// It went wrong, or may not have arrived.
        var isWrong = false
        /// The pedal has something else than what the changes are compared with.
        var isOlder = false
        var changes: [Change] = []
        /// How many more there are.
        var more = 0
        /// The way out comes last, and is not among them.
        var answers: [Answer] = []
        var canAnswer = false
        var id: Int { slot }
    }

    /// What is different in one block, or in the preset.
    struct Change: Equatable {
        var what: String
        var how: [How]
    }

    /// Of a knob, what it was and is now. Without what it was, only words.
    struct How: Equatable {
        var name = ""
        var old: String?
        var new: String

        var spoken: String {
            [name, old.map { "from \($0) to" } ?? "", new].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    struct Answer: Equatable, Hashable {
        var words: String
        var kind: BigButton.Kind
    }

    /// What is below the list.
    struct Bottom: Equatable {
        enum Kind: Equatable {
            case send(isOnlyGone: Bool, canTap: Bool)
            /// How many are through, from 0 to 1.
            case progress(Double)
            case done
        }

        var line: String
        var words: String
        var kind: Kind
    }

    var sections: [Section]
    var bottom: Bottom
    var isSending: Bool
    /// Goes up when the list is put in another order.
    var settledTimes: Int
    /// What ends a run of several early, while that is possible.
    var stop: String?
    /// What to know before the pedal builds presets.
    var question: Question?
}

/// What was changed offline, and what becomes of it. The designer's layout is in `docs/design.md`.
struct SendingView: View {
    enum Action: Equatable {
        case close, stop, sendAll, tick(Int), unfold(Int), answer(Int, SendingState.Answer), putOff(Int), build(Int)
    }

    let state: SendingState
    let onAction: (Action) -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @AccessibilityFocusState private var spoken: Int?

    private var rows: [SendingState.Row] { state.sections.flatMap(\.rows) }
    private var asking: [Int] { rows.filter { $0.state == .asks }.map(\.slot) }
    private var isDone: Bool { state.bottom.kind == .done }

    var body: some View {
        GeometryReader { space in
            // On its side there is no room below the list, but beside it.
            let isPhone = UIDevice.current.userInterfaceIdiom == .phone
            // Very large words do not fit there.
            if !textSize.isAccessibilitySize, space.size.height < 500 || space.size.width >= 1000 {
                HStack(alignment: .top, spacing: 16) {
                    list.frame(maxWidth: 640)
                    VStack(spacing: 16) { header; Spacer(minLength: 0); bottom(hasLine: true) }
                        .frame(width: isPhone ? 260 : 320).padding(.vertical, 16)
                }
                .padding(.trailing, 16)
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 0) {
                    header.padding(.horizontal, 16).padding(.top, 8).frame(maxWidth: 640)
                    list.overlay(alignment: .bottom) {
                        LinearGradient(colors: [Look.ground.opacity(0), Look.ground], startPoint: .top, endPoint: .bottom)
                            .frame(height: 24).allowsHitTesting(false)
                    }
                    // Very large, the line would cover half of the page, so it is on top of the list.
                    bottom(hasLine: !textSize.isAccessibilitySize).frame(maxWidth: 608).padding(16)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .page()
        .interactiveDismissDisabled(state.isSending)
        .asking(state.question) { onAction(.build($0)) }
        .onChange(of: state.bottom) { old, now in tell(old, now) }
        .onChange(of: asking) { before, now in if before.isEmpty, let first = now.first { spoken = first } }
        .sensoryFeedback(.success, trigger: isDone) { !$0 && $1 }
        .sensoryFeedback(.warning, trigger: asking.count) { $1 > $0 }
    }

    /// Once for each preset, and not when it takes long.
    private func tell(_ old: SendingState.Bottom, _ now: SendingState.Bottom) {
        if case let .progress(before) = old.kind, case let .progress(after) = now.kind, before == after { return }
        if old.line != now.line { UIAccessibility.post(notification: .announcement, argument: now.line) }
    }

    private var header: some View {
        HStack {
            Text("Your offline changes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let stop = state.stop {
                Button { onAction(.stop) } label: {
                    ViewThatFits(in: .horizontal) { Text(stop); Text("Stop") }.lineLimit(1).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Stop after this preset")
            }
            if !state.isSending, !isDone { Button("Close") { onAction(.close) }.frame(minWidth: 44, minHeight: 44).lineLimit(1) }
        }
        .frame(minHeight: 44)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if textSize.isAccessibilitySize { Text(state.bottom.line).foregroundStyle(Look.muted) }
                    ForEach(state.sections) { section in
                        if state.sections.count > 1 || section.group != .ready { heading(section.group) }
                        ForEach(section.rows) { card($0).id($0.slot) }
                    }
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .id("top")
            }
            .onChange(of: state.settledTimes) {
                if asking.isEmpty { return }
                withAnimation(isCalm ? nil : .easeInOut(duration: 0.3)) { scroll.scrollTo("top", anchor: .top) }
            }
        }
    }

    private func heading(_ group: SendingState.Group) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(group.heading).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if group == .asks { Text("An answer sends that preset at once.").font(.subheadline) }
        }
        .foregroundStyle(Look.muted).padding(.top, 8)
    }

    // MARK: One preset

    private func card(_ row: SendingState.Row) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Without a second line, the place to tap is higher than its words.
            title(row).padding(.vertical, row.what.isEmpty && !textSize.isAccessibilitySize ? -8 : 0)
            if !row.note.isEmpty { Text(row.note).font(.subheadline) }
            if !row.words.isEmpty { words(row) }
            if !row.changes.isEmpty { changes(row) }
            if row.more > 0 {
                Button("Show \(row.more) more changes") { onAction(.unfold(row.slot)) }.font(.subheadline).frame(minHeight: 44)
            }
            if row.state == .asks { answers(row) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(outline: row.state == .asks ? Look.accent : nil)
    }

    @ViewBuilder
    private func title(_ row: SendingState.Row) -> some View {
        if case let .ready(isTicked, canTick) = row.state {
            Button { onAction(.tick(row.slot)) } label: {
                line(row, isTicked ? "checkmark.square.fill" : "square", Look.accent).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!canTick)
            .accessibilityLabel([row.title, row.what].filter { !$0.isEmpty }.joined(separator: ". "))
            .accessibilityValue(isTicked ? "Ticked" : "Not ticked")
            .accessibilityAddTraits(isTicked ? .isSelected : [])
        } else {
            let (image, color) = switch row.state {
            case .asks: ("questionmark.circle.fill", Look.accent)
            case .stays: ("iphone", Look.muted)
            case .done: ("checkmark.circle.fill", Look.good)
            default: ("", Look.muted)
            }
            line(row, image, color).accessibilityElement(children: .combine).accessibilityFocused($spoken, equals: row.slot)
        }
    }

    /// Without an image, it is being sent.
    private func line(_ row: SendingState.Row, _ image: String, _ color: Color) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Group {
                if image.isEmpty { ProgressView().accessibilityLabel("Sending") } else {
                    Image(systemName: image).font(.title2).foregroundStyle(color).accessibilityHidden(true)
                }
            }
            .frame(minWidth: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.headline)
                if !row.what.isEmpty { Text(row.what).font(.subheadline).foregroundStyle(Look.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func words(_ row: SendingState.Row) -> some View {
        if row.isWrong {
            Label(row.words, systemImage: "exclamationmark.circle.fill").foregroundStyle(Look.danger)
        } else {
            Text(row.words).font(row.state == .asks ? .body : .subheadline)
                .foregroundStyle(row.state == .asks ? Look.text : Look.muted)
        }
    }

    private func changes(_ row: SendingState.Row) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if row.isOlder { Text("Compared with the version you started from:").foregroundStyle(Look.muted) }
            ChangesList(changes: row.changes)
        }
        .font(.subheadline)
    }

    private func answers(_ row: SendingState.Row) -> some View {
        VStack(spacing: 8) {
            ForEach(row.answers, id: \.self) { answer in
                Button(answer.words) { onAction(.answer(row.slot, answer)) }.buttonStyle(BigButton(kind: answer.kind))
            }
            Button("Not now") { onAction(.putOff(row.slot)) }.frame(maxWidth: .infinity, minHeight: 44)
        }
        .disabled(!row.canAnswer)
    }

    // MARK: Below the list

    private func bottom(hasLine: Bool) -> some View {
        VStack(spacing: 12) {
            // It has room for two lines, so that the list does not move.
            if hasLine {
                ZStack {
                    Text(verbatim: " \n ").hidden().accessibilityHidden(true)
                    Text(state.bottom.line)
                }
                .font(.subheadline).foregroundStyle(Look.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            switch state.bottom.kind {
            case .done: Button(state.bottom.words) { onAction(.close) }.buttonStyle(BigButton(kind: .main))
            case let .send(isOnlyGone, canTap):
                Button(state.bottom.words) { onAction(.sendAll) }
                    .buttonStyle(BigButton(kind: isOnlyGone ? .danger : .main)).disabled(!canTap)
            case let .progress(part): progress(part)
            }
        }
    }

    private func progress(_ part: Double) -> some View {
        // Very large, the line is on top of the list, where it can be out of sight.
        HStack(spacing: 12) {
            ProgressView()
            Text(textSize.isAccessibilitySize ? state.bottom.line : state.bottom.words).font(.body.weight(.semibold))
        }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 52)
            .background(alignment: .leading) {
                GeometryReader { space in Look.accent.opacity(0.25).frame(width: space.size.width * part) }
            }
            .background(Look.raised).clipShape(.rect(cornerRadius: 12))
            .accessibilityElement(children: .ignore).accessibilityLabel(state.bottom.words)
            .accessibilityValue("\(Int(part * 100)) percent")
    }
}

/// What is different, one block after the other.
struct ChangesList: View {
    let changes: [SendingState.Change]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                VStack(alignment: .leading, spacing: 2) {
                    // One word, such as `removed`, is beside the name if there is room.
                    if change.how.count == 1, change.how[0].name.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) { Text(change.what).fontWeight(.semibold); Spacer(minLength: 16); how(change.how[0]) }.lineLimit(1)
                            VStack(alignment: .leading, spacing: 2) { Text(change.what).fontWeight(.semibold); how(change.how[0]) }
                        }
                    } else {
                        Text(change.what).fontWeight(.semibold)
                        ForEach(Array(change.how.enumerated()), id: \.offset) { how($1) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(change.what). \(change.how.map { "\($0.spoken)." }.joined(separator: " "))")
            }
        }
        .font(.subheadline)
    }

    /// The knob at the left and its values at the right, or below if there is no room.
    @ViewBuilder
    private func how(_ how: SendingState.How) -> some View {
        let values = (Text(how.old.map { "\($0) → " } ?? "").foregroundStyle(Look.muted) + Text(how.new)).monospacedDigit()
        if how.name.isEmpty { values } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { Text(how.name); Spacer(minLength: 16); values }.lineLimit(1)
                VStack(alignment: .leading) { Text(how.name); values }
            }
        }
    }
}

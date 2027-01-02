import SwiftUI

/// One of the versions that a slot had before, as in Firewalker's `/versions/{index}`.
struct EarlierVersion: Decodable, Equatable, Identifiable, Hashable {
    var id: String
    var taken: Int
    var name: String
    /// Kept by the Pi when somebody let go of changes, or as a try.
    var unsaved: Bool

    var date: Date { Date(timeIntervalSince1970: TimeInterval(taken)) }
    var when: String { date.formatted(date: .abbreviated, time: .shortened) }
}

/// What is saved, and the version or the try that it is compared with.
struct Comparison: Decodable {
    var now: SavedVersion
    var then: SavedVersion

    static func read(_ data: Data) -> Comparison? {
        let reader = JSONDecoder()
        reader.keyDecodingStrategy = .convertFromSnakeCase
        return try? reader.decode(Comparison.self, from: data)
    }

    /// What would change if the other one was put in place of what is saved.
    func changes(asLine6: Bool) -> [SendingState.Change] {
        let changes = now.changes(to: then.playing, asLine6: asLine6)
        // The same ones are not listed, so there is something, such as a knob that snapshots change.
        return changes.isEmpty ? [.init(what: "Changes that cannot be shown here", how: [])] : changes
    }

    /// The first of these, as a row has no room for all.
    static func inShort(_ changes: [SendingState.Change]) -> String {
        let first = changes.prefix(2).map { change in
            let how = change.how.map { how in
                (how.name.isEmpty ? "" : "\(how.name) ") + (how.old.map { "\($0) → " } ?? "") + how.new
            }.joined(separator: ", ")
            return how.isEmpty ? change.what : "\(change.what): \(how)"
        }.joined(separator: "; ")
        return changes.count > 2 ? "\(first); and \(changes.count - 2) more" : first
    }
}

/// How this preset was before. A tap shows all that is different, to hear it or to put it back.
struct VersionsView: View {
    @ObservedObject var model: LiveModel
    let preset: PresetEntry
    @State private var versions: [EarlierVersion]?
    @State private var hasFailed = false
    @State private var found: [String: [SendingState.Change]] = [:]
    @Environment(\.dismiss) private var dismiss

    private var backups: PedalState.Backups? { model.link.state?.backups }

    var body: some View {
        NavigationStack {
            List {
                if let versions {
                    Section {
                        ForEach(versions) { version in NavigationLink(value: version) { row(version) } }
                    } footer: {
                        Text((versions.isEmpty ? "There are none yet. " : "Each is how the preset was just before that time. ")
                            + "Your Pi keeps one when you save here, make a backup or let go of unsaved changes, but not when you save on the pedal itself.")
                    }
                    .listRowBackground(Look.raised)
                } else {
                    Text(hasFailed ? "They could not be loaded. Close this and try again." : "Looking for them…").foregroundStyle(Look.muted)
                        .listRowBackground(Look.ground)
                }
            }
            .plainPage("Earlier versions of \(model.label(preset))")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: EarlierVersion.self) { version in
                VersionPage(model: model, preset: preset, version: version, changes: found[version.id]) { dismiss() }
                    .task { await compare(version) }
            }
        }
        .notice(model.link.message)
        .page()
        .presentationBackground(Look.ground)
        // Whoever saves here or on another phone adds one, and changes what the others are compared with.
        .task(id: [backups?.version, model.now?.edited == true ? 1 : 0]) { await load() }
        .onChange(of: model.now?.preset) { if $1 != preset.index { dismiss() } }
    }

    private func row(_ version: EarlierVersion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(version.when)
                if version.id == model.now?.version { Text("Playing now").font(.footnote.weight(.semibold)).foregroundStyle(Look.accent) }
                if version.unsaved {
                    Text("Never saved").font(.footnote).padding(.horizontal, 8).padding(.vertical, 2).background(Look.lifted, in: .capsule)
                }
            }
            if version.name != preset.name { Text(version.name).font(.subheadline) }
            Text(found[version.id].map(Comparison.inShort) ?? " ").font(.subheadline).foregroundStyle(Look.muted).lineLimit(2)
        }
        .frame(minHeight: 52, alignment: .leading)
        // Only for rows in sight, as the Pi asks the pedal for each.
        .task { await compare(version) }
    }

    private func load() async {
        guard let (data, response) = await model.link.ask("/versions/\(preset.index)"), response.statusCode == 200,
              let all = try? JSONDecoder().decode([EarlierVersion].self, from: data)
        else {
            if !Task.isCancelled { hasFailed = true }
            return
        }
        guard !Task.isCancelled else { return }
        (versions, found) = (all, [:])
    }

    private func compare(_ version: EarlierVersion) async {
        guard found[version.id] == nil,
              let (data, response) = await model.link.ask("/versions/\(preset.index)/\(version.id)"), response.statusCode == 200,
              let both = Comparison.read(data), !Task.isCancelled
        else { return }
        found[version.id] = both.changes(asLine6: model.asLine6)
    }
}

private struct VersionPage: View {
    @ObservedObject var model: LiveModel
    let preset: PresetEntry
    let version: EarlierVersion
    let changes: [SendingState.Change]?
    let onDone: () -> Void

    var body: some View {
        let label = model.label(preset)
        let loses = model.now?.edited == true
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text((version.name == preset.name ? "“Put back” saves this version in \(label). "
                        : "“Put back” saves “\(version.name)” in \(label), in place of “\(preset.name)”. ")
                        + "What is replaced is copied to your Pi first, so you can put it back from here."
                        + (loses ? " Your unsaved changes will only be kept under Earlier versions." : ""))
                        .foregroundStyle(Look.muted)
                    if let changes { ChangesList(changes: changes) } else {
                        Text("Looking for what would change…").font(.subheadline).foregroundStyle(Look.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            VStack(spacing: 8) {
                Button("Put back") { if model.putBack(version, in: preset, discard: loses) { onDone() } }.buttonStyle(BigButton(kind: .main))
                Button("Hear it") { if model.hear(version) { onDone() } }.buttonStyle(BigButton())
                Text("“Hear it” plays it now and saves nothing.").font(.subheadline).foregroundStyle(Look.muted)
            }
            .disabled(!model.canEdit).padding(16)
        }
        .frame(maxWidth: 640).frame(maxWidth: .infinity).background(Look.ground)
        .navigationTitle(version.when).navigationBarTitleDisplayMode(.inline).toolbarBackground(Look.ground, for: .navigationBar)
    }
}

/// The tries of a sound, each with what is different from what is saved.
struct TriesView: View {
    @ObservedObject var model: LiveModel
    @State private var found: [Int: [SendingState.Change]] = [:]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.now?.tries ?? [], id: \.self) { number in
                        let isPlaying = model.now?.trying == number
                        Button { if !isPlaying { model.hear(try: number) } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Try \(number)").foregroundStyle(Look.text)
                                    Spacer()
                                    if isPlaying { Text("Playing now").font(.footnote.weight(.semibold)).foregroundStyle(Look.accent) }
                                }
                                Text(found[number].map(Comparison.inShort) ?? " ").font(.subheadline).foregroundStyle(Look.muted).lineLimit(3)
                            }
                            .frame(minHeight: 52, alignment: .leading).contentShape(.rect)
                        }
                        .disabled(!model.canEdit)
                        .accessibilityAddTraits(isPlaying ? .isSelected : [])
                        .swipeActions { Button("Delete", role: .destructive) { model.drop(try: number) } }
                        .task(id: model.now?.epoch) { await compare(number) }
                    }
                } footer: {
                    Text("Below each is what is different from the saved preset. Tap one to hear it, or swipe it to the left to delete it. They last until another preset is loaded.")
                }
                .listRowBackground(Look.raised)
            }
            .plainPage("Tries")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .notice(model.link.message)
        .page()
        .presentationDetents([.medium, .large])
        .presentationBackground(Look.ground)
        .onChange(of: model.now?.tries.isEmpty ?? true) { if $1 { dismiss() } }
    }

    private func compare(_ number: Int) async {
        guard let (data, response) = await model.link.ask("/tries/\(number)"), response.statusCode == 200, let both = Comparison.read(data)
        else { return }
        let changes = both.now.changes(to: both.then.playing, asLine6: model.asLine6)
        found[number] = changes.isEmpty ? [.init(what: "No difference found", how: [])] : changes
    }
}

/// Which unused slot gets a copy of what is saved.
struct CopyView: View {
    @ObservedObject var model: LiveModel
    let preset: PresetEntry
    @State private var slot: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let blank = model.blank
        let chosen = blank.first { $0.index == slot } ?? blank.first
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Copy \(model.label(preset)) \(preset.name)").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(blank.isEmpty ? "Every slot has a preset. Delete one that you do not need first."
                        : "It stays here as well. Only slots that nobody uses are listed, and nothing is replaced."
                        + (model.now?.edited == true ? " Your unsaved changes do not go along: it is copied as it was last saved." : ""))
                        .foregroundStyle(Look.muted)
                    if let chosen {
                        MenuRow(name: "Slot", choices: blank.map { ($0.index, model.label($0)) },
                                value: Binding(get: { chosen.index }, set: { slot = $0 }))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 8) {
                if let chosen {
                    Button("Copy to \(model.label(chosen))") {
                        model.copy(preset, to: chosen)
                        dismiss()
                    }
                    .buttonStyle(BigButton(kind: .main)).disabled(!model.isThere)
                }
                Button("Cancel") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(16)
        }
        .frame(maxWidth: 560)
        .page()
        .presentationDetents([.medium, .large])
        .presentationBackground(Look.ground)
    }
}

/// What somebody writes down about a preset. It stays open until the Pi has it, so that nothing typed is lost.
struct NoteView: View {
    @ObservedObject var model: LiveModel
    let preset: PresetEntry
    @State private var words: String
    @State private var isSending = false
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss
    /// The note as it was when the page was opened.
    @State private var first: String
    private static let longest = 200

    init(model: LiveModel, preset: PresetEntry) {
        (self.model, self.preset) = (model, preset)
        let first = model.link.notes[preset.index] ?? ""
        (_first, _words) = (State(initialValue: first), State(initialValue: first))
    }

    private var new: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Note", text: $words, prompt: Text("Such as which song it is for").foregroundStyle(Look.muted), axis: .vertical)
                    .lineLimit(3...8).focused($isWriting).padding(12).background(Look.raised, in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
                Text(new.count >= 160 ? "\(new.count) of \(Self.longest)" : " ").font(.subheadline)
                    .foregroundStyle(new.count > Self.longest ? Look.danger : Look.muted)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 640).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.ground)
            .navigationTitle("Note for \(model.label(preset))").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Look.ground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep") { keep() }.disabled(isSending || !model.isThere || new.count > Self.longest)
                }
            }
        }
        .notice(model.link.message)
        .page()
        .presentationDetents([.medium, .large])
        .presentationBackground(Look.ground)
        .interactiveDismissDisabled(new != first)
        .onAppear { isWriting = true }
    }

    private func keep() {
        if new == first { return dismiss() }
        isSending = true
        Task {
            if await model.note(new, about: preset, insteadOf: first) { dismiss() }
            isSending = false
        }
    }
}

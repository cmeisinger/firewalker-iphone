import SwiftUI

/// What is not saved, and what to do with it: before it is saved, and before another preset plays.
struct SaveSheet: View {
    @ObservedObject var model: LiveModel
    /// For the list of what changed.
    @ObservedObject private var knobs: LiveModel.Knobs
    let asked: LiveModel.Asked
    @State private var isNew = false
    @State private var name = ""
    @State private var slot: Int?
    @State private var showsChanges = false
    @FocusState private var isNaming: Bool

    init(model: LiveModel, asked: LiveModel.Asked) { (self.model, knobs, self.asked) = (model, model.knobs, asked) }

    private var target: PresetEntry? {
        guard case let .leave(to) = asked.what else { return nil }
        return model.link.presets.first { $0.index == to }
    }

    private var label: String { model.label(model.preset) }
    private var changes: [SendingState.Change] {
        guard let saved = model.saved, let now = model.now else { return [] }
        return saved.changes(to: now, asLine6: model.asLine6)
    }

    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: isShort ? 8 : 16) {
                    if isNew { naming } else if let target { leaving(target) } else { saving }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Always in the same place, however long the list is.
            // On an iPhone on its side, the keyboard leaves room for one row of them.
            let layout = isShort ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            layout { if isNew { newButtons } else if let target { leaveButtons(target) } else { saveButtons } }
                .padding(.horizontal, 16).padding(.vertical, isShort ? 8 : 16)
        }
        .frame(maxWidth: 560)
        .page()
        .presentationDetents([.medium, .large])
        .presentationBackground(Look.ground)
    }

    private func title(_ words: String) -> some View { Text(words).font(.title2.bold()).accessibilityAddTraits(.isHeader) }

    // MARK: Saving

    @ViewBuilder
    private var saving: some View {
        title("Save your changes?")
        Text(model.isOffline ? "They stay on this \(Look.device), in \(label), until you send them to the pedal."
            : "Saving to \(label) replaces the stored “\(model.preset?.name ?? "")”."
            + (model.link.state?.simulated == true ? "" : " The old version is copied to your Pi first."))
            .foregroundStyle(Look.muted)
        if !model.link.powerInWords.isEmpty { Text(model.link.powerInWords).foregroundStyle(Look.muted) }
        list
    }

    @ViewBuilder
    private var list: some View {
        if let saved = model.saved, let now = model.now {
            ChangesList(changes: changes)
            let note = saved.note(for: now, isEmpty: changes.isEmpty)
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Look.muted) }
        } else if model.isLooking { Text("Looking…").font(.subheadline).foregroundStyle(Look.muted) } else {
            Text("What changed cannot be shown right now. You can still save.").font(.subheadline).foregroundStyle(Look.muted)
        }
    }

    @ViewBuilder
    private var saveButtons: some View {
        Button(model.isOffline ? "Save on this \(Look.device)" : "Save to \(label)") { model.save() }.buttonStyle(BigButton(kind: .main)).disabled(!model.canEdit)
        Button("Save as new…") {
            let old = model.preset?.name.trimmingCharacters(in: .whitespaces) ?? ""
            (isNew, name, slot) = (true, old == "New Preset" ? "" : old, blank.first?.index)
            isNaming = true
        }
        .buttonStyle(BigButton()).disabled(!model.canEdit)
        Button("Cancel") { model.stay() }.frame(maxWidth: .infinity, minHeight: 44)
    }

    // MARK: Going to another preset

    @ViewBuilder
    private func leaving(_ target: PresetEntry) -> some View {
        title("Save your changes first?")
        Text("If you load \(model.label(target)) without saving, "
            + (model.link.state?.backups == nil ? "they are lost." : "they are only kept under Earlier versions."))
            .foregroundStyle(Look.muted)
        DisclosureGroup("Show what changed", isExpanded: $showsChanges) { list.padding(.top, 12) }.frame(minHeight: 44)
    }

    @ViewBuilder
    private func leaveButtons(_ target: PresetEntry) -> some View {
        let to = model.label(target)
        Button("Save, then load \(to)") { model.save() }.buttonStyle(BigButton(kind: .main)).disabled(!model.canEdit)
        Button("Load \(to) without saving") { model.leaveUnsaved() }.buttonStyle(BigButton(kind: .danger)).disabled(!model.isThere)
        Button("Stay here") { model.stay() }.frame(maxWidth: .infinity, minHeight: 44)
    }

    // MARK: Saving as a new one

    /// On an iPhone on its side, the keyboard leaves room for the name and what is wrong with it, and for nothing else.
    private var isShort: Bool { isNew && height == .compact && !blank.isEmpty }

    private var blank: [PresetEntry] { model.blank }

    private var chosen: PresetEntry? { blank.first { $0.index == slot } ?? blank.first }
    private var newName: String { name.trimmingCharacters(in: .whitespaces) }

    @ViewBuilder
    private var naming: some View {
        if !isShort { title("Save as new") }
        if blank.isEmpty { Text("Every slot has a preset. Delete one that you do not need first.") } else {
            let what = Text("Your changes go to a slot that nobody uses. \(label) stays as it was last saved.").foregroundStyle(Look.muted)
            if !isShort { what }
            TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(Look.muted)).focused($isNaming)
                .autocorrectionDisabled().submitLabel(.done).field().accessibilityLabel("Name of the new preset")
            let problem = PedalName.problem(newName, longest: 16)
            Text(problem ?? (newName.count >= 12 ? "\(newName.count) of 16" : " ")).font(.subheadline).foregroundStyle(Look.muted)
            HStack {
                Text("Slot")
                Spacer()
                Picker("Slot", selection: Binding(get: { chosen?.index ?? 0 }, set: { slot = $0 })) {
                    ForEach(blank, id: \.index) { Text(model.label($0)).tag($0.index) }
                }
            }
            .frame(minHeight: 44)
            if isShort { what }
        }
    }

    @ViewBuilder
    private var newButtons: some View {
        if let chosen {
            Button("Save to \(model.label(chosen))") { model.saveAs(newName, in: chosen) }.buttonStyle(BigButton(kind: .main))
                .disabled(!model.canEdit || newName.isEmpty || newName == "New Preset" || PedalName.problem(newName, longest: 16) != nil)
        }
        Button("Back") { isNew = false }.frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// What the pedal can show in a name.
enum PedalName {
    static func problem(_ name: String, longest: Int) -> String? {
        if !name.unicodeScalars.allSatisfy({ (" "..."~").contains($0) }) { return "The pedal can only show plain letters, numbers and signs." }
        return name.count > longest ? "That is too long. The pedal shows \(longest) letters." : nil
    }
}

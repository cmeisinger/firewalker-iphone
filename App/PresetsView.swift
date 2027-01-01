import SwiftUI

/// The list of presets. `PresetBook` makes it, or offline the page, where `presetsNow` in `Web/bridge.js` reads it.
struct PresetsState: Codable, Equatable {
    /// What a tap on a preset does.
    enum Mode: String, Codable { case play, move, delete }

    struct Preset: Codable, Equatable, Identifiable {
        var id: Int
        var label: String
        var name: String
        /// What the page calls the button, as it does something else while moving or deleting.
        var spoken: String
        var canTap: Bool
        var isPlaying: Bool
        /// The one that is to be moved.
        var isPicked: Bool
        var isChangedHere: Bool
        var isStarred: Bool
        var canStar: Bool
    }

    var mode: Mode
    var banks: [[Preset]]
    /// What to tap next, and how a move went.
    var notes: [String]
    var find: String
    var isOnlyFavorites: Bool
    var canMove: Bool
    var canDelete: Bool
    /// What it says if there is nothing to list.
    var empty: String
    /// The button that shows or hides the slots that nobody uses.
    var unused: String
    /// What the bar at the bottom says while the page is offline.
    var offline: String
    /// Before it moves or deletes.
    var question: Question?
}

/// The list with the Pi there. The page behind it only says when it is open, and plays what somebody taps.
struct LivePresetsView: View {
    @ObservedObject var link: PiLink
    /// What the page has to do.
    let onPage: (PresetsView.Action, _ at: Int, _ words: String) -> Void
    @State private var book = PresetBook()
    @AppStorage("showsUnusedPresets") private var showsUnused = false
    @AppStorage("onlyFavorites") private var isOnlyFavorites = false

    private var now: PresetBook {
        var now = book
        (now.presets, now.favorites, now.pedal) = (link.presets, link.favorites, link.state)
        (now.showsUnused, now.isOnlyFavorites) = (showsUnused, isOnlyFavorites)
        now.refresh()
        return now
    }

    var body: some View {
        let now = now
        PresetsView(state: now.state, message: link.message) { action, at, words in
            if action == .toStart || action == .menu { return onPage(action, at, words) }
            if action == .preset, now.mode == .play, let preset = now.presets.first(where: { $0.index == at }) {
                return onPage(.preset, at, preset.name)
            }
            var next = self.now
            let command = next.tap(action, at, words)
            (book, showsUnused, isOnlyFavorites) = (next, next.showsUnused, next.isOnlyFavorites)
            if let command { link.send(command.type, command.values) }
        }
    }
}

/// All presets by bank: to play one, to find, star, move and delete.
struct PresetsView: View {
    /// What somebody can tap. Offline, `firewalkerPresets` in `Web/bridge.js` knows the same names.
    enum Action: String, CaseIterable {
        case preset, star, find, showAll, showFavorites, move, delete, unused, answer, toStart, menu
    }

    let state: PresetsState
    /// What went wrong, for a few seconds.
    var message = ""
    /// With the slot or the number of the answer, and the words that were on what somebody tapped, or that they typed.
    let onAction: (Action, _ at: Int, _ words: String) -> Void
    @State private var find = ""
    @FocusState private var isFinding: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { reader in
                List {
                    ForEach(state.banks, id: \.first?.id) { bank in
                        Section { ForEach(bank) { row($0).id($0.id) } }
                    }
                    if !state.empty.isEmpty { Text(state.empty).foregroundStyle(.secondary) }
                    if !state.unused.isEmpty { Button(state.unused) { onAction(.unused, 0, "") } }
                }
                .listSectionSpacing(.compact)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.immediately)
                .frame(maxWidth: 680)
                .onAppear {
                    guard let playing = state.banks.joined().first(where: \.isPlaying) else { return }
                    reader.scrollTo(playing.id, anchor: .center)
                }
            }
            bottom
        }
        .overlay(alignment: .bottom) {
            if !message.isEmpty {
                Text(message).padding().background(.thickMaterial, in: .rect(cornerRadius: 12)).padding().padding(.bottom, 56)
            }
        }
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
        .onAppear { find = state.find }
        .onChange(of: find) { _, words in if words != state.find { onAction(.find, 0, words) } }
        .asking(state.question) { onAction(.answer, $0, state.question?.title ?? "") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Presets").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if state.canMove { mode(.move, "Move…") }
                if state.canDelete { mode(.delete, "Delete…") }
            }
            ForEach(state.notes, id: \.self) { Text($0).font(.subheadline) }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Name or slot", text: $find).focused($isFinding).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityLabel("Find a preset")
                if !find.isEmpty {
                    Button { find = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .frame(minWidth: 44).accessibilityLabel("Clear")
                }
            }
            .padding(.leading, 12)
            .frame(minHeight: 44)
            .background(.quaternary, in: .rect(cornerRadius: 12))
            Picker("Presets to show", selection: Binding(
                get: { state.isOnlyFavorites }, set: { onAction($0 ? .showFavorites : .showAll, 0, "") }
            )) {
                Text("All").tag(false)
                Text("Favorites").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: 640)
    }

    private func mode(_ mode: PresetsState.Mode, _ words: String) -> some View {
        Button(state.mode == mode ? "Done" : words) { onAction(mode == .move ? .move : .delete, 0, "") }
            .frame(minWidth: 44, minHeight: 44)
    }

    private func row(_ preset: PresetsState.Preset) -> some View {
        HStack {
            Button { onAction(.preset, preset.id, preset.spoken) } label: {
                HStack(spacing: 12) {
                    Text(preset.label).monospacedDigit().foregroundStyle(preset.isPlaying ? Color("Flames") : .secondary)
                    VStack(alignment: .leading) {
                        Text(preset.name).bold(preset.isPlaying)
                            .foregroundStyle(state.mode == .delete ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        if preset.isChangedHere { Text("Changed here").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if preset.isPicked { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
                .frame(minHeight: 36)
                .contentShape(.rect)
            }
            .disabled(!preset.canTap)
            .accessibilityLabel(preset.spoken)
            .accessibilityValue(preset.isChangedHere ? "Changed here" : "")
            .accessibilityAddTraits(preset.isPlaying || preset.isPicked ? .isSelected : [])
            if state.mode == .play {
                Button { onAction(.star, preset.id, preset.spoken) } label: {
                    Image(systemName: preset.isStarred ? "star.fill" : "star").frame(minWidth: 44, minHeight: 36)
                }
                .disabled(!preset.canStar)
                .accessibilityLabel("Favorite \(preset.spoken)")
                .accessibilityAddTraits(preset.isStarred ? .isSelected : [])
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
    }

    /// In the places of the page's own bar.
    private var bottom: some View {
        HStack {
            Button { onAction(.toStart, 0, "") } label: {
                Image("Flame").resizable().scaledToFit().frame(width: 32, height: 32).clipShape(.rect(cornerRadius: 8))
                    .frame(width: 56, height: 56)
            }
            .accessibilityLabel("Start page")
            Spacer()
            if !state.offline.isEmpty { Text(state.offline).font(.footnote).multilineTextAlignment(.center) }
            Spacer()
            Button { onAction(.menu, 0, "") } label: {
                Image(systemName: "line.3.horizontal").font(.title2).frame(width: 56, height: 56)
            }
            .accessibilityLabel("Menu")
        }
        .tint(.primary)
        .background(.quaternary)
    }
}

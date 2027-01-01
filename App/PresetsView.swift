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
        // So that it stays known when the Pi has counted on.
        .onChange(of: link.state?.backups?.version) { book = self.now }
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
    @State private var taps = 0
    @FocusState private var isFinding: Bool
    /// An iPhone on its side.
    @Environment(\.verticalSizeClass) private var height
    private var isLow: Bool { height == .compact }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                let margin: CGFloat = space.size.width < 600 ? 16 : 24
                // On an iPad on its side, a bank is a line.
                let columns = space.size.width < 600 ? 1 : space.size.width < 1000 ? 2 : 4
                VStack(spacing: 0) {
                    Group { if isLow { lowHeader } else { header } }
                        .padding(.horizontal, margin).frame(maxWidth: 1100 + 2 * margin)
                    list(columns).contentMargins(.horizontal, margin, for: .scrollContent)
                }
                .frame(maxWidth: .infinity)
            }
            bottom
        }
        .notice(message, above: isLow ? 44 : 64)
        .page()
        .onAppear { find = state.find }
        .onChange(of: find) { _, words in if words != state.find { onAction(.find, 0, words) } }
        .asking(state.question) { onAction(.answer, $0, state.question?.title ?? "") }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                edit
            }
            ForEach(state.notes, id: \.self) { note in
                Text(note).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(Look.raised, in: .rect(cornerRadius: 12))
            }
            search.field()
            which
        }
        .padding(.vertical, 8)
    }

    /// All in one line, so that there is room for the presets.
    private var lowHeader: some View {
        HStack(spacing: 12) {
            if state.notes.isEmpty {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            } else {
                Text(state.notes.joined(separator: " ")).font(.subheadline).lineLimit(2).minimumScaleFactor(0.7)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            search.padding(.horizontal, 12).frame(height: 44).background(Look.raised, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
            which.frame(width: 168)
            edit
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var edit: some View {
        if state.mode != .play {
            Button("Done") { onAction(state.mode == .move ? .move : .delete, 0, "") }
                .bold().frame(minWidth: 44, minHeight: 44)
        } else if state.canMove || state.canDelete {
            Menu("Edit") {
                if state.canMove { Button("Move presets", systemImage: "arrow.up.arrow.down") { onAction(.move, 0, "") } }
                if state.canDelete {
                    Button("Delete presets…", systemImage: "trash", role: .destructive) { onAction(.delete, 0, "") }
                }
            }
            .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var search: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Look.muted).accessibilityHidden(true)
            TextField("Find by name or slot", text: $find, prompt: Text("Find by name or slot").foregroundStyle(Look.muted))
                .focused($isFinding).submitLabel(.search)
                .autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityLabel("Find a preset")
            if !find.isEmpty {
                Button { find = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .frame(minWidth: 44, minHeight: 44).accessibilityLabel("Clear")
            }
        }
    }

    private var which: some View {
        Picker("Presets to show", selection: Binding(
            get: { state.isOnlyFavorites }, set: { onAction($0 ? .showFavorites : .showAll, 0, "") }
        )) {
            Text("All").tag(false)
            Text("Favorites").tag(true)
        }
        .pickerStyle(.segmented)
    }

    private var title: String {
        switch state.mode {
        case .play: "Presets"
        case .move: "Move a preset"
        case .delete: "Delete a preset"
        }
    }

    private func list(_ columns: Int) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 20) {
                    ForEach(state.banks, id: \.first?.id) { bank in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                            ForEach(bank) { tile($0).id($0.id) }
                        }
                    }
                    if !state.empty.isEmpty { Text(state.empty).foregroundStyle(Look.muted).padding(.vertical, 20) }
                    if !state.unused.isEmpty { Button(state.unused) { onAction(.unused, 0, "") }.buttonStyle(BigButton()) }
                }
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.immediately)
            .onAppear {
                guard let playing = state.banks.joined().first(where: \.isPlaying) else { return }
                reader.scrollTo(playing.id, anchor: .center)
            }
        }
    }

    private func tile(_ preset: PresetsState.Preset) -> some View {
        HStack(spacing: 0) {
            Button {
                taps += 1
                onAction(.preset, preset.id, preset.spoken)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.label).font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(preset.isPlaying ? AnyShapeStyle(Look.accent) : AnyShapeStyle(Look.muted))
                        Text(preset.name).font(.title3.weight(.semibold)).multilineTextAlignment(.leading)
                            .foregroundStyle(Look.text)
                        if preset.isChangedHere { Text("Changed here").font(.caption).foregroundStyle(Look.muted) }
                    }
                    Spacer(minLength: 0)
                    if preset.isPlaying { Text("Playing").font(.footnote.weight(.semibold)).foregroundStyle(Look.accent) }
                    if preset.isPicked { Image(systemName: "checkmark").foregroundStyle(Look.accent) }
                    if state.mode == .delete, preset.canTap { Image(systemName: "trash").foregroundStyle(Look.danger) }
                }
                .padding(.leading, 16).padding(.vertical, 8).padding(.trailing, state.mode == .play ? 4 : 16)
                .frame(maxWidth: .infinity, minHeight: 64)
                .contentShape(.rect)
            }
            .disabled(!preset.canTap)
            .accessibilityLabel(preset.spoken)
            .accessibilityValue([preset.isPlaying ? "Playing" : "", preset.isChangedHere ? "Changed here" : ""]
                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(preset.isPlaying || preset.isPicked ? .isSelected : [])
            if state.mode == .play {
                Button {
                    taps += 1
                    onAction(.star, preset.id, preset.spoken)
                } label: {
                    Image(systemName: preset.isStarred ? "star.fill" : "star").font(.title3)
                        .foregroundStyle(preset.isStarred ? Look.accent : Look.muted).frame(width: 48, height: 48)
                        .contentShape(.rect)
                }
                .disabled(!preset.canStar)
                .accessibilityLabel("Favorite \(preset.spoken)")
                .accessibilityAddTraits(preset.isStarred ? .isSelected : [])
                .padding(.trailing, 8)
            }
        }
        .buttonStyle(Pressed())
        .opacity(preset.canTap ? 1 : 0.5)
        .background(Look.raised, in: .rect(cornerRadius: 12))
        .overlay {
            // While moving, only the one that was picked.
            if state.mode == .move ? preset.isPicked : preset.isPlaying {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Look.accent, lineWidth: 2)
            }
        }
    }

    /// In the places of the page's own bar. Once the Live page is the app's own, all its pages get one with Live, Presets,
    /// Tuner and More.
    private var bottom: some View {
        HStack {
            place("Start", icon: "house") { onAction(.toStart, 0, "") }.accessibilityLabel("Start page")
            Spacer()
            if !state.offline.isEmpty { Text(state.offline).font(.footnote).multilineTextAlignment(.center) }
            Spacer()
            place("Menu", icon: "line.3.horizontal") { onAction(.menu, 0, "") }
        }
        .padding(.horizontal, 16)
        .background(Look.raised, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Look.line.frame(height: 1) }
    }

    private func place(_ words: String, icon: String, _ action: @escaping () -> Void) -> some View {
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 2))
        return Button(action: action) {
            layout {
                Image(systemName: icon).font(.title3).frame(height: 24)
                Text(words).font(.caption)
            }
            .foregroundStyle(Look.text)
            .frame(minWidth: 64, minHeight: isLow ? 44 : 56)
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
    }
}

/// Only shows that it is pressed.
private struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}

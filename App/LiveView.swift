import SwiftUI

/// What plays. Play is for the stage and has nothing that can lose work, and Edit has the blocks with their knobs. The
/// designer's layout is in `docs/design.md`.
struct LiveView: View {
    /// Other pages.
    enum Way { case presets, start }

    @ObservedObject var model: LiveModel
    @ObservedObject var set: SetModel
    let onGo: (Way) -> Void

    @AppStorage("isEditing") private var wantsToEdit = false
    @State private var typed: Typed?
    @State private var deleting: Deleting?
    @State private var isPuttingBack = false
    @State private var words = ""
    /// Whether the knobs are in a sheet now.
    @State private var hasSheet = true
    @State private var detent = PresentationDetent.medium
    @State private var page: Page?
    /// Until it is gone from the screen, the knobs have to wait.
    @State private var hasPage = false
    /// The last one, which still shows while the sheet slides away.
    @State private var inSheet: Playing.Block?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var isCalm

    private enum Page: Identifiable {
        case add(Playing.Place?)
        case change(Playing.Block)
        case paths(Paths, epoch: Int)
        case tries
        case versions(PresetEntry)
        case copy(PresetEntry)
        case note(PresetEntry)

        var id: String {
            switch self {
            case .add: "add"
            case .change: "change"
            case .paths: "paths"
            case .tries: "tries"
            case .versions: "versions"
            case .copy: "copy"
            case .note: "note"
            }
        }
    }

    /// A name that somebody types.
    private enum Typed: Equatable {
        case preset
        case snapshot(Int)

        var longest: Int { self == .preset ? 16 : 10 }
    }

    /// What somebody is asked about, as it was then.
    private struct Deleting: Equatable {
        var preset: PresetEntry
        var loses: Bool
    }

    private var link: PiLink { model.link }
    /// Without the pedal nothing sounds, so there is no Play.
    private var isEditing: Bool { wantsToEdit || model.isOffline }
    private var isLow: Bool { height == .compact }

    var body: some View {
        GeometryReader { space in
            let isWide = space.size.width >= 700 && !isLow
            Group {
                if let now = model.now, model.preset != nil {
                    VStack(spacing: 0) {
                        top(now, isWide: isWide).padding(.horizontal, 16)
                        if isEditing { edit(now, space.size, isWide: isWide) } else { play(now, isWide: isWide) }
                    }
                } else {
                    VStack(spacing: 16) {
                        Text(PiLink.inWords(link.state, isOnline: link.isOnline)).multilineTextAlignment(.center)
                        Button("Start page") { onGo(.start) }.buttonStyle(BigButton())
                    }
                    .frame(maxWidth: 400).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .notice(
                link.message.isEmpty ? model.news : link.message, above: buttonsBelow(isWide: isWide), isWarning: !link.message.isEmpty
            ) { if !model.removed.isEmpty { removed(isWide: isWide) } }
            .onChange(of: model.removed) { if !$1.isEmpty { AccessibilityNotification.Announcement($1).post() } }
            .onChange(of: isWide || isLow, initial: true) { hasSheet = !$1 }
            .onChange(of: openBlock, initial: true) { old, new in
                if old == nil || new == nil { detent = textSize.isAccessibilitySize ? .large : .medium }
                if let new { inSheet = new }
            }
            .sheet(isPresented: showsSheet(isWide: isWide)) {
                VStack(spacing: 0) {
                    ScrollView {
                        if let block = openBlock ?? inSheet { KnobPanel(model: model, block: block).padding(16) }
                    }
                    .id((openBlock ?? inSheet)?.id) // each block starts at the top
                    // Undo and A/B are what somebody wants after each turn of a knob.
                    if let now = model.now, !model.isReadOnly {
                        steps(now).padding(.horizontal, 16).padding(.vertical, 8).overlay(alignment: .top) { Look.line.frame(height: 1) }
                    }
                }
                    .notice(link.message)
                    .page()
                    // It stays as high as it is while somebody goes from block to block.
                    .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.medium, .large], selection: $detent)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Look.ground)
                    // The snapshots above it still work, so that somebody can compare.
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        .page()
        .sheet(item: Binding(get: { model.asked }, set: { if $0 == nil { model.stay() } })) { SaveSheet(model: model, asked: $0) }
        .sheet(item: $page, onDismiss: { hasPage = false }) { page in
            switch page {
            case let .add(place): GearList(model: model, purpose: .add(place))
            case let .change(block): GearList(model: model, purpose: .change(block))
            case let .paths(paths, epoch): PathsView(model: model, paths: paths, epoch: epoch)
            case .tries: TriesView(model: model)
            case let .versions(preset): VersionsView(model: model, preset: preset)
            case let .copy(preset): CopyView(model: model, preset: preset)
            case let .note(preset): NoteView(model: model, preset: preset)
            }
        }
        .task(id: link.isOnline) { await model.loadGear() }
        .alert(typed == .preset ? "Rename the preset" : "Rename the snapshot", isPresented: Binding(
            get: { typed != nil }, set: { if !$0 { typed = nil } }
        )) {
            TextField("Name", text: $words).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        } message: {
            Text(typed == .preset ? "Only the name changes. Your other edits still have to be saved." : "Up to 10 letters.")
        }
        .asking(deleting.map(question)) { at in
            if at == 1, let deleting { model.delete(deleting.preset, discard: deleting.loses) }
            deleting = nil
        }
        .asking(isPuttingBack ? model.aboutPuttingBack : nil) { at in
            isPuttingBack = false
            if at == 1 { model.putBack() }
        }
        .onChange(of: isEditing) { if !isEditing { (model.open, model.moving) = (nil, nil) } }
        .sensoryFeedback(.selection, trigger: model.now?.snapshot)
        .sensoryFeedback(.success, trigger: model.news) { $0 != $1 && !$1.isEmpty }
    }

    private func question(_ asked: Deleting) -> Question {
        let hasBackups = link.state?.backups != nil
        return Question(
            title: "Delete \(model.label(asked.preset)) \(asked.preset.name)?",
            text: (model.isOffline ? "The slot will be empty on this \(Look.device). Your pedal keeps its preset until you send your changes."
                : hasBackups ? "This empties the slot on the pedal. A copy is kept on your Pi first, so you can put it back from Backups."
                : "The pretend pedal has it again when your Pi restarts.")
                + (!asked.loses ? "" : hasBackups ? " Your unsaved changes will only be kept under Earlier versions." : " Your unsaved changes will be lost."),
            answers: [.init(words: "Keep it", isDangerous: false), .init(words: "Delete", isDangerous: true)]
        )
    }

    private func removed(isWide: Bool) -> some View {
        HStack(spacing: 16) {
            Text(model.removed)
            if !isWide { Spacer(minLength: 8) }
            Button("Undo") { model.undo() }.fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).disabled(model.now?.canUndo != true)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52).background(Look.lifted, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }

    /// How high the buttons at the bottom are, which a message must not cover.
    private func buttonsBelow(isWide: Bool) -> CGFloat {
        if model.now == nil || model.isReadOnly { return 0 }
        if isEditing { return isWide ? 0 : 68 }
        return isLow ? 0 : isWide ? 112 : 88
    }

    private func rename() {
        let name = words.trimmingCharacters(in: .whitespaces)
        guard let typed, !name.isEmpty else { return }
        if let problem = PedalName.problem(name, longest: typed.longest) { return link.say(problem) }
        switch typed {
        case .preset: model.rename(name)
        case let .snapshot(at): model.rename(snapshot: at, name)
        }
    }

    private func ask(_ what: Typed, _ name: String) { (words, typed) = (name, what) }

    private func show(_ page: Page) { (hasPage, self.page) = (true, page) }

    /// On an iPad the knobs are on the page, and on an iPhone on its side they are beside the blocks.
    private func showsSheet(isWide: Bool) -> Binding<Bool> {
        // The sheet also goes when the phone is turned on its side, and then the knobs show there.
        Binding(get: { isEditing && !isWide && !isLow && !hasPage && model.asked == nil && deleting == nil && !isPuttingBack && openBlock != nil }, set: { if !$0, hasSheet { model.open = nil } })
    }

    private var openBlock: Playing.Block? { model.now?.wholeBlocks.first { $0.id == model.open } }

    // MARK: The top

    private func top(_ now: Playing, isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isOffline { HStack(alignment: .top, spacing: 8) { name(now, isWide ? 44 : isLow ? 24 : 34); Spacer(minLength: 0); menu(now) } } else {
            HStack(spacing: 8) {
                Picker("View", selection: $wantsToEdit) { Text("Play").tag(false); Text("Edit").tag(true) }
                    .pickerStyle(.segmented).controlSize(.large).frame(width: 140)
                if isLow { name(now, 24).lineLimit(1) }
                Spacer(minLength: 0)
                recording
                Button { model.tapTempo() } label: {
                    VStack(spacing: 0) {
                        Text("\(Int(near: now.tempo.rounded()))").font(.headline).monospacedDigit()
                        Text("tap").font(.caption2).foregroundStyle(Look.muted)
                    }
                    .frame(minWidth: 52, minHeight: 44)
                        .background(Look.lifted, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain).disabled(!model.canEdit)
                .accessibilityLabel("Tempo \(Int(near: now.tempo.rounded())). Tap in time for another.")
                menu(now)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
            if let unsaved = now.unsaved { bringBack(unsaved, now) }
            if let heard = model.heard, heard.id == now.version, now.edited {
                HStack(spacing: 16) {
                    Text("This is \(model.label(model.preset)) from \(heard.when). Save keeps it.").frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") { model.undo() }.frame(minWidth: 44, minHeight: 44).disabled(!now.canUndo || model.isStepping)
                }
                .padding(.horizontal, 12).padding(.vertical, 4).background(Look.raised, in: .rect(cornerRadius: 12))
                .overlay(alignment: .leading) { Look.accent.frame(width: 3).padding(.vertical, 12) }
            }
            if !isLow {
                HStack(spacing: 16) {
                    if !model.isOffline { name(now, isWide ? 44 : 34) }
                    Spacer(minLength: 0)
                    // Across the whole width of an iPad they would be huge, and cost the knobs a row.
                    if isWide, isEditing, !model.isReadOnly { steps(now).frame(width: 420) }
                }
                if let preset = model.preset, let note = link.notes[preset.index] {
                    Button { show(.note(preset)) } label: {
                        Text(note).font(.subheadline).foregroundStyle(Look.muted).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(model.isReadOnly || model.isOffline).accessibilityLabel("Note: \(note)").accessibilityHint("Changes it")
                }
            }
        }
        .padding(.top, 8)
    }

    /// Slot and name. Without a connection, that is where it says so.
    private func name(_ now: Playing, _ size: CGFloat) -> some View {
        Button { onGo(.presets) } label: {
            let layout = isLow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            layout {
                HStack(spacing: 6) {
                    if !model.isThere { ProgressView().controlSize(.small) }
                    Text(status(now)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(!model.isThere ? Look.text : model.isChangedHere && !now.edited ? Look.here : Look.accent)
                }
                Text(model.preset?.name ?? "").font(.system(size: size * scale, weight: .bold))
                    .lineLimit(isLow ? 1 : 2).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(status(now)), \(model.preset?.name ?? "")").accessibilityHint("Opens the presets")
    }

    private var scale: CGFloat { textSize.isAccessibilitySize ? 1.25 : 1 }

    private func status(_ now: Playing) -> String {
        if !link.isOnline { return "Reconnecting…" }
        if link.isLate { return "Waiting for your Pi…" }
        if let problem = link.state?.problem { return problem }
        return model.label(model.preset) + (now.comparing ? " · Saved version" : now.edited ? " · Edited" : model.isChangedHere ? " · Changed here" : "")
            + (model.isReadOnly ? " · Viewing only" : "")
    }

    @ViewBuilder
    private var recording: some View {
        if let recorder = link.recorder {
            Button { model.record() } label: {
                HStack(spacing: 6) {
                    Image(systemName: recorder.isOn ? "stop.fill" : "circle.fill").foregroundStyle(Color(hex: 0xFF5A4A))
                    if recorder.isOn { Text(recorder.seconds.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "…").monospacedDigit().fixedSize() }
                }
                .font(.headline).padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44).background(Look.lifted, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain).disabled(!model.isThere)
            .accessibilityLabel(recorder.isOn ? "Stop recording" : "Record an idea")
        }
    }

    private func menu(_ now: Playing) -> some View {
        Menu {
            if model.canEdit {
                Button("Rename…", systemImage: "pencil") { ask(.preset, model.preset?.name ?? "") }
                Menu("Snapshots", systemImage: "square.grid.2x2") {
                    ForEach(now.snapshots.indices, id: \.self) { at in
                        Button("Rename \(snapshotName(at, now))…") { ask(.snapshot(at), now.snapshots[at]) }
                    }
                    Section("Copy \(snapshotName(now.snapshot, now)) over") { copies(now) }
                }
                if !now.wholeBlocks.isEmpty, !model.isOffline {
                    Button("Two paths…", systemImage: "arrow.triangle.branch") { show(.paths(Paths(now), epoch: now.epoch)) }
                }
                if now.tries.isEmpty, !model.isOffline { Button("Keep as a try", systemImage: "plus.square.on.square") { model.keepTry() }.disabled(!model.canKeepTry) }
                if !model.gear.isEmpty, !model.isOffline { Button("Surprise me", systemImage: "dice") { model.surpriseMe() }.disabled(model.isStepping) }
                if let preset = model.preset {
                    Section {
                        if !model.isOffline { Button(link.notes[preset.index] == nil ? "Add a note…" : "Change the note…", systemImage: "note.text") { show(.note(preset)) } }
                        if link.state?.backups != nil {
                            Button("Earlier versions…", systemImage: "clock.arrow.circlepath") { show(.versions(preset)) }
                        }
                        if model.isChangedHere { Button("Put back…", systemImage: "arrow.uturn.backward.circle") { isPuttingBack = true } }
                        Button("Copy to another slot…", systemImage: "doc.on.doc") { show(.copy(preset)) }
                        if !preset.unused {
                            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = Deleting(preset: preset, loses: now.edited) }
                        }
                    }
                }
            }
            if model.isOffline { Section { Button("More with the pedal connected") {}.disabled(true) } } else {
                Button("Start page", systemImage: "house") { onGo(.start) }
            }
        } label: {
            Image(systemName: "ellipsis").font(.headline).foregroundStyle(Look.text).frame(width: 44, height: 44)
                .background(Look.lifted, in: .rect(cornerRadius: 12))
        }
        .accessibilityLabel("More for this preset")
    }

    /// Changes from before the pedal was switched off.
    private func bringBack(_ unsaved: Playing.Unsaved, _ now: Playing) -> some View {
        let isHere = unsaved.index == now.preset
        let taken = Date(timeIntervalSince1970: TimeInterval(unsaved.taken)).formatted(date: .abbreviated, time: .shortened)
        let what = isHere ? "Unsaved changes" : "\(model.label(link.presets.first { $0.index == unsaved.index })) \(unsaved.name) has unsaved changes"
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(what) from \(taken)." + (now.edited ? " To bring them back, first \(isHere ? "undo" : "save or undo") what you just changed."
                : isHere ? "" : " Bringing them back loads \(model.label(link.presets.first { $0.index == unsaved.index })).")
                + " If you leave them, they are kept under Earlier versions.")
            HStack(spacing: 16) {
                Button("Bring back") { model.bringBack(true) }.disabled(now.edited || !model.isThere).frame(minHeight: 44)
                Button("Leave them") { model.bringBack(false) }.disabled(!model.isThere).frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Look.raised, in: .rect(cornerRadius: 12))
        .overlay(alignment: .leading) { Look.accent.frame(width: 3).padding(.vertical, 12) }
    }

    // MARK: Snapshots

    private func snapshot(_ at: Int, _ now: Playing, _ size: CGFloat, isSmall: Bool, isWide: Bool = false) -> some View {
        let (own, isOn) = (now.ownName(ofSnapshot: at), at == now.snapshot)
        // In Play, they are read from as far as a foot is from the eyes.
        let large = Font.system(size: (isWide ? 48 : 30) * scale, weight: .bold)
        let number = own.isEmpty ? isSmall ? .title2.weight(.bold) : large
            : isSmall ? .subheadline.weight(.semibold) : .system(size: (isWide ? 24 : 17) * scale, weight: .semibold)
        return Button { model.play(snapshot: at) } label: {
            VStack(spacing: isSmall ? 0 : 4) {
                Text("S\(at + 1)").font(number)
                    .opacity(own.isEmpty ? 1 : 0.75)
                if !own.isEmpty { Text(own).font(isSmall ? .subheadline.weight(.semibold) : large).lineLimit(1).minimumScaleFactor(0.5) }
            }
            .padding(4)
            .dynamicTypeSize(...(isSmall ? DynamicTypeSize.xLarge : .accessibility5)) // its height is fixed
            .frame(maxWidth: .infinity, minHeight: size, maxHeight: isSmall ? size : .infinity)
            .foregroundStyle(isOn ? Look.ground : Look.text)
            .background(isOn ? Look.text : Look.lifted, in: .rect(cornerRadius: isSmall ? 12 : 16))
        }
        .buttonStyle(Pressable())
        .disabled(!model.canEdit)
        .accessibilityLabel("Snapshot \(at + 1)\(own.isEmpty ? "" : ", \(own)")").accessibilityAddTraits(isOn ? .isSelected : [])
        .contextMenu {
            if isEditing, model.canEdit {
                Button("Rename…", systemImage: "pencil") { ask(.snapshot(at), now.snapshots[at]) }
                if isOn { Menu("Copy over", systemImage: "doc.on.doc") { copies(now) } }
            }
        }
    }

    private func snapshotName(_ at: Int, _ now: Playing) -> String {
        "S\(at + 1) \(now.ownName(ofSnapshot: at))".trimmingCharacters(in: .whitespaces)
    }

    /// Only the one that is on can be copied.
    private func copies(_ now: Playing) -> some View {
        ForEach(now.snapshots.indices.filter { $0 != now.snapshot }, id: \.self) { other in
            Button(snapshotName(other, now)) { model.copy(snapshot: now.snapshot, to: other) }
        }
    }

    // MARK: Play

    private func play(_ now: Playing, isWide: Bool) -> some View {
        VStack(spacing: 12) {
            if isLow {
                HStack(spacing: 12) { ForEach(now.snapshots.indices, id: \.self) { snapshot($0, now, 96, isSmall: false) } }.opacity(now.comparing ? 0.5 : 1)
                // In a row of their own: beside the snapshots, a tap a little too far would load another preset.
                if !model.isReadOnly {
                    Group {
                        if now.comparing { steps(now) } else {
                            HStack(spacing: 12) {
                                neighbor(-1)
                                if let on { Text(songInWords(on, now, isShort: true)).font(.subheadline).foregroundStyle(Look.muted).lineLimit(1).minimumScaleFactor(0.8) }
                                neighbor(1)
                            }
                        }
                    }
                    .frame(height: 56).padding(.top, 4)
                }
            } else {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    ForEach(Array(stride(from: 0, to: now.snapshots.count, by: 2)), id: \.self) { first in
                        GridRow {
                            ForEach(first..<min(first + 2, now.snapshots.count), id: \.self) { snapshot($0, now, 96, isSmall: false, isWide: isWide) }
                        }
                    }
                }
                .opacity(now.comparing ? 0.5 : 1)
                if let on { Text(songInWords(on, now, isShort: false)).font(.subheadline).foregroundStyle(Look.muted).lineLimit(1) }
                if !model.isReadOnly {
                    // Nothing else works while the saved version plays, so the way back is here.
                    Group { if now.comparing { steps(now) } else { HStack(spacing: 12) { neighbor(-1, isWide: isWide); neighbor(1, isWide: isWide) } } }
                        .frame(height: isWide ? 96 : 72)
                }
            }
        }
        .padding(16)
        .opacity(model.isThere ? 1 : 0.5)
    }

    private func songInWords(_ on: (list: Setlist, at: Int), _ now: Playing, isShort: Bool) -> String {
        let song = on.list.songs[on.at]
        let where_ = "Song \(on.at + 1) of \(on.list.songs.count)"
        // Somebody went elsewhere with their feet, or on another page.
        if song.preset != now.preset, model.steps.to == nil, let preset = link.presets.first(where: { $0.index == song.preset }) {
            return "\(where_) is on \(model.label(preset))"
        }
        // The preset's name is already on top.
        if !song.name.isEmpty, song.name != model.preset?.name { return "\(where_) · \(song.name)" }
        return isShort ? where_ : "\(where_) · \(on.list.name)"
    }

    /// The song that is on. On stage, the two large buttons go to the songs beside it.
    private var on: (list: Setlist, at: Int)? { self.set.place(of: self.set.now) }

    @ViewBuilder
    private func neighbor(_ by: Int, isWide: Bool = false) -> some View {
        if !model.isReadOnly {
            let on = on
            let song = on.flatMap { on in on.list.songs.indices.contains(on.at + by) ? on.list.songs[on.at + by] : nil }
            let preset = on == nil ? model.neighbor(by) : link.presets.first { $0.index == song?.preset }
            let name = on == nil ? preset?.unused == true ? "Empty slot" : preset?.name ?? "" : song.map(set.name) ?? (by < 0 ? "No song before" : "No song after")
            let isMuted = on == nil ? preset?.unused == true : song == nil
            Button { if on == nil { model.step(by) } else { set.step(by) } } label: {
                HStack(spacing: 8) {
                    if by < 0, on == nil || song != nil { Image(systemName: "chevron.left") }
                    // On its side there is only room for one line.
                    let layout = isLow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: by < 0 ? .leading : .trailing, spacing: 2))
                    layout {
                        Text(model.label(preset)).font(isWide ? .headline : .footnote.weight(.semibold)).foregroundStyle(Look.muted)
                        Text(name).foregroundStyle(isMuted ? Look.muted : Look.text)
                            .font(isWide ? .title2.weight(.semibold) : .headline).lineLimit(isLow ? 1 : 2).minimumScaleFactor(0.7)
                            .multilineTextAlignment(by < 0 ? .leading : .trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: by < 0 ? .leading : .trailing)
                    if by > 0, on == nil || song != nil { Image(systemName: "chevron.right") }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge) // their height is fixed
                .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Look.raised, in: .rect(cornerRadius: 16)).contentShape(.rect)
            }
            .buttonStyle(Pressable())
            .disabled(!model.isThere || now(\.comparing) || on != nil && song == nil)
            .accessibilityLabel(on != nil ? by < 0 ? "Previous song" : "Next song" : "\(by < 0 ? "Previous" : "Next"): \(model.label(preset)) \(preset?.name ?? "")")
            .accessibilityValue(on == nil ? "" : name)
        }
    }

    private func now(_ what: KeyPath<Playing, Bool>) -> Bool { model.now?[keyPath: what] == true }

    // MARK: Edit

    private func edit(_ now: Playing, _ size: CGSize, isWide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { ForEach(now.snapshots.indices, id: \.self) { snapshot($0, now, isWide ? 88 : isLow ? 44 : 56, isSmall: true) } }
                .padding(.horizontal, 16).padding(.vertical, 12)
            if !now.tries.isEmpty, !model.isReadOnly { tries(now).padding(.horizontal, 16).padding(.bottom, 12) }
            if isLow {
                HStack(spacing: 0) {
                    scrolling { blocks(now).padding(.horizontal, 16) }
                    if let block = openBlock, model.moving == nil {
                        ScrollView { KnobPanel(model: model, block: block).padding(.horizontal, 16) }
                            .frame(width: size.width * 0.55).background(Look.ground)
                    }
                }
            } else if isWide {
                moving(now).padding(.horizontal, 16).padding(.bottom, 12)
                scrolling {
                    VStack(alignment: .leading, spacing: 24) {
                        cards(now)
                        if let block = openBlock ?? now.wholeBlocks.first, model.moving == nil {
                            KnobPanel(model: model, block: block, columns: size.width >= 900 ? 3 : 2).card()
                        }
                        if model.moving == nil, !link.isDamaged { TempoRow(model: model, tempo: now.tempo).card() }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 16)
                }
            } else {
                // Room for the last ones to go above the sheet.
                scrolling { blocks(now).padding(.horizontal, 16).padding(.bottom, openBlock == nil ? 16 : size.height / 2) }
            }
            if !isWide, !model.isReadOnly {
                // While something is moved, the way out is here, and nothing below it jumps.
                Group {
                    if model.moving != nil { moving(now) }
                    else if hasSheet, openBlock != nil { Color.clear.frame(height: 52) } // the sheet over them has the same
                    else { steps(now) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .opacity(model.isThere ? 1 : 0.5)
    }

    /// The sounds that somebody keeps to compare, until another preset is loaded.
    private func tries(_ now: Playing) -> some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Text("Tries").font(.subheadline).foregroundStyle(Look.muted)
                    ForEach(now.tries, id: \.self) { number in
                        let isOn = number == now.trying && !now.comparing
                        Button { if !isOn { model.hear(try: number) } } label: {
                            Text("\(number)").font(.headline).monospacedDigit().foregroundStyle(isOn ? Look.ground : Look.text)
                                .frame(width: 44, height: 44).background(isOn ? Look.text : Look.lifted, in: .rect(cornerRadius: 12))
                        }
                        .accessibilityLabel("Try \(number)").accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    Button { model.keepTry() } label: {
                        Image(systemName: "plus").font(.headline).foregroundStyle(Look.text).frame(width: 44, height: 44)
                            .background(Look.lifted, in: .rect(cornerRadius: 12))
                    }
                    .opacity(model.canKeepTry ? 1 : 0.4).disabled(!model.canKeepTry).accessibilityLabel("Keep as a try")
                }
                .buttonStyle(.plain)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            Button("Compare") { show(.tries) }.frame(minHeight: 44)
        }
        .disabled(!model.canEdit || model.isStepping)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// A list that goes to the block that somebody opens or moves.
    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        let content = content()
        return ScrollViewReader { list in
            ScrollView { content }
                // On an iPad, a tap moves nothing away from under the finger.
                .onChange(of: model.open) { if let open = $1, hasSheet { go(list, to: open, .top) } }
                .onChange(of: model.moving) { if let moving = $1 { go(list, to: moving, .center) } }
        }
    }

    /// After what changes around it is there.
    private func go(_ list: ScrollViewProxy, to id: Int, _ anchor: UnitPoint) {
        Task { withAnimation(isCalm ? nil : .default) { list.scrollTo(id, anchor: anchor) } }
    }

    private func blocks(_ now: Playing) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            let all = now.wholeBlocks
            let targets = targets(now)
            if now.usedFork != nil {
                let parts = now.parts
                rows(parts.before, targets)
                VStack(alignment: .leading, spacing: 8) {
                    path("Path 1", parts.first, targets)
                    path("Path 2", parts.second, targets)
                    heres(targets.filter { $0.before == nil && $0.lane > 0 })
                }
                rows(parts.after, targets)
            } else { rows(all, targets) }
            heres(targets.filter { $0.before == nil && $0.lane == 0 })
            if all.isEmpty { Text(link.isDamaged ? "The copy of this preset in the backup cannot be read, so it cannot be changed here. Your pedal may still have it."
                : "This preset has no blocks yet.").foregroundStyle(Look.muted).padding(.vertical, 16) }
            if model.moving != nil {} else if model.canEdit, !now.spots.isEmpty {
                Button("Add a block…", systemImage: "plus") { show(.add(nil)) }.frame(minHeight: 52).disabled(model.gear.isEmpty)
            } else if !all.isEmpty, model.canEdit {
                Text("All 8 places are in use. Remove a block to add another.").font(.subheadline).foregroundStyle(Look.muted)
            }
            if model.moving == nil, !link.isDamaged { TempoRow(model: model, tempo: now.tempo) }
        }
    }

    // MARK: Moving, and the two paths

    private func targets(_ now: Playing) -> [Playing.Target] {
        model.moving.map { now.targets(for: $0, asLine6: model.asLine6) } ?? []
    }

    @ViewBuilder
    private func moving(_ now: Playing) -> some View {
        if let block = now.wholeBlocks.first(where: { $0.id == model.moving }) {
            HStack {
                Text("Tap where \(block.title(asLine6: model.asLine6)) should go").lineLimit(2).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Button("Cancel") { model.moving = nil }.frame(minHeight: 44)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 16).frame(minHeight: 52).background(Look.raised, in: .rect(cornerRadius: 12))
            .overlay(alignment: .leading) { Look.accent.frame(width: 3).padding(.vertical, 12) }
        }
    }

    private func here(_ target: Playing.Target) -> some View {
        Button { model.move(to: target) } label: {
            Text("Here").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.accent, style: .init(lineWidth: 2, dash: [6])) }
                .contentShape(.rect)
        }
        .accessibilityLabel("Move here: \(target.words)")
    }

    private func heres(_ targets: [Playing.Target]) -> some View { ForEach(targets, id: \.self) { here($0) } }

    private func rows(_ blocks: [Playing.Block], _ targets: [Playing.Target]) -> some View {
        ForEach(blocks) { block in
            heres(targets.filter { $0.before == block.id })
            row(block)
        }
    }

    private func path(_ name: String, _ blocks: [Playing.Block], _ targets: [Playing.Target]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(Look.muted).accessibilityAddTraits(.isHeader)
            rows(blocks, targets)
            if blocks.isEmpty { Text("Nothing, the sound goes on as it is").font(.subheadline).foregroundStyle(Look.muted).frame(minHeight: 44) }
        }
        .padding(.leading, 12).overlay(alignment: .leading) { Look.line.frame(width: 3) }
    }

    /// What a long press on a block offers. The same is in its knobs, for whoever does not find this.
    @ViewBuilder
    private func ways(_ block: Playing.Block) -> some View {
        if model.canEdit, let now = model.now {
            let places = now.places(asLine6: model.asLine6)
            if !model.others(like: block).isEmpty { Button("Change…", systemImage: "arrow.triangle.2.circlepath") { show(.change(block)) } }
            if let at = places.firstIndex(where: { $0.before == block.id }) {
                Button("Add before…", systemImage: "plus") { show(.add(places[at])) }
                if places.indices.contains(at + 1) { Button("Add after…", systemImage: "plus") { show(.add(places[at + 1])) } }
            }
            if !now.targets(for: block.id, asLine6: model.asLine6).isEmpty {
                Button("Move…", systemImage: "arrow.up.arrow.down") { (model.moving, model.open) = (block.id, nil) }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { model.remove(block) }
        }
    }

    /// The one that is moved, or else the one whose knobs show.
    private func isMarked(_ block: Playing.Block, isWide: Bool) -> Bool {
        (model.moving ?? openBlock?.id ?? (isWide ? model.now?.wholeBlocks.first?.id : nil)) == block.id
    }

    private func row(_ block: Playing.Block, isWide: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button { model.open = model.open == block.id && !isWide ? nil : block.id } label: {
                HStack(spacing: 12) {
                    PiPicture(link: link, name: block.picture ?? block.drawing, category: block.category).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.title(asLine6: model.asLine6)).font(isLow ? .headline : .title3.weight(.semibold))
                            .lineLimit(textSize.isAccessibilitySize ? 3 : 2).multilineTextAlignment(.leading)
                        if let cab = model.now?.cab(of: block) {
                            Text(cab.title(asLine6: model.asLine6)).font(.footnote).foregroundStyle(Look.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .opacity(block.enabled ? 1 : 0.6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(block.title(asLine6: model.asLine6)), \(block.enabled ? "on" : "off")").accessibilityHint("Shows its knobs")
            .contextMenu { ways(block) }
            // While one is moved, the others cannot be switched, and faded gold would look like a place for it.
            BlockSwitch(model: model, block: block).opacity(model.moving == nil || model.moving == block.id ? 1 : 0)
        }
        .padding(.horizontal, 12).frame(minHeight: 72).background(Look.raised, in: .rect(cornerRadius: 16))
        .marked(isMarked(block, isWide: isWide), isMoving: model.moving != nil)
    }

    @ViewBuilder
    private func cards(_ now: Playing) -> some View {
        let targets = targets(now)
        let atEnd = targets.filter { $0.before == nil && $0.lane == 0 }
        if now.usedFork != nil {
            let parts = now.parts
            // Rows, as cards would push the knobs off the screen.
            if !parts.before.isEmpty { shortGrid(parts.before, targets) }
            HStack(alignment: .top, spacing: 16) {
                shortPath("Path 1", parts.first, targets)
                shortPath("Path 2", parts.second, targets, targets.filter { $0.before == nil && $0.lane > 0 })
            }
            shortGrid(parts.after, targets, atEnd, isLast: true)
        } else { grid(now.wholeBlocks, targets, atEnd, isLast: true) }
    }

    private func shortRows(_ blocks: [Playing.Block], _ targets: [Playing.Target], _ atEnd: [Playing.Target]) -> some View {
        Group {
            ForEach(blocks) { block in
                heres(targets.filter { $0.before == block.id })
                row(block, isWide: true)
            }
            heres(atEnd)
        }
    }

    private func shortGrid(_ blocks: [Playing.Block], _ targets: [Playing.Target], _ atEnd: [Playing.Target] = [], isLast: Bool = false)
        -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
            shortRows(blocks, targets, atEnd)
            if isLast { adding(height: 72) }
        }
    }

    private func shortPath(_ name: String, _ blocks: [Playing.Block], _ targets: [Playing.Target], _ atEnd: [Playing.Target] = [])
        -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(Look.muted).accessibilityAddTraits(.isHeader)
            shortRows(blocks, targets, atEnd)
            if blocks.isEmpty { Text("Nothing, the sound goes on as it is").font(.subheadline).foregroundStyle(Look.muted).frame(minHeight: 44) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12).overlay(alignment: .leading) { Look.line.frame(width: 3) }
    }

    @ViewBuilder
    private func adding(height: CGFloat) -> some View {
        if model.canEdit, model.moving == nil, model.now?.spots.isEmpty == false {
            let layout = height > 100 ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            Button { show(.add(nil)) } label: {
                layout {
                    Image(systemName: "plus")
                    Text("Add a block…")
                }
                .padding(8).frame(maxWidth: .infinity, minHeight: height)
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Look.line, style: .init(lineWidth: 2, dash: [6])) }
                .contentShape(.rect)
            }
            .disabled(model.gear.isEmpty)
        }
    }

    /// Cards beside each other, in as many lines as they need. Something can be added after the last ones.
    private func grid(_ blocks: [Playing.Block], _ targets: [Playing.Target], _ atEnd: [Playing.Target] = [], isLast: Bool = false)
        -> some View {
        let (least, most): (CGFloat, CGFloat) = textSize.isAccessibilitySize ? (240, 400) : (148, 200)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: least, maximum: most), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                heres(targets.filter { $0.before == block.id })
                card(block)
            }
            heres(atEnd)
            if isLast { adding(height: 196) }
        }
    }

    private func card(_ block: Playing.Block) -> some View {
        let isChosen = isMarked(block, isWide: true)
        let title = block.title(asLine6: model.asLine6)
        return VStack(spacing: 8) {
            Button { model.open = block.id } label: {
                VStack(spacing: 6) {
                    PiPicture(link: link, name: block.picture ?? block.drawing, category: block.category).frame(height: 72)
                    Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                        .lineLimit(textSize.isAccessibilitySize ? 3 : 2, reservesSpace: true).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity).opacity(block.enabled ? 1 : 0.6).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(block.enabled ? "on" : "off")")
            .contextMenu { ways(block) }
            .accessibilityHint("Shows its knobs").accessibilityAddTraits(isChosen ? .isSelected : [])
            BlockSwitch(model: model, block: block).opacity(model.moving == nil || model.moving == block.id ? 1 : 0)
        }
        .padding(12).background(Look.raised, in: .rect(cornerRadius: 16))
        .marked(isChosen, isMoving: model.moving != nil)
    }

    /// Its place is always there, so that nothing moves with the first change.
    @ViewBuilder
    private func steps(_ now: Playing) -> some View {
        let canStep = model.isThere && !model.isStepping && !model.isSaving
        if now.comparing {
            Button("Back to your changes") { model.compare(false) }.buttonStyle(BigButton(kind: .main)).disabled(!canStep)
        } else {
            HStack(spacing: 8) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }.accessibilityLabel("Undo")
                    .disabled(!canStep || !now.canUndo).frame(width: 52)
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }.accessibilityLabel("Redo")
                    .disabled(!canStep || !now.canRedo).frame(width: 52)
                Button("A/B") { model.compare(true) }.accessibilityLabel("Play the saved version").disabled(!canStep || !now.edited).frame(width: 68)
                Button(model.isSaving ? "Saving…" : model.isOffline ? "Save here…" : "Save…") { model.ask(.save) }.buttonStyle(BigButton(kind: .main))
                    .disabled(!canStep || !now.edited)
            }
            .buttonStyle(BigButton())
            .dynamicTypeSize(...DynamicTypeSize.xLarge) // all four have to fit beside each other
        }
    }
}

/// The tempo of the preset, for whoever does not tap it. It goes out once the finger is off.
private struct TempoRow: View {
    @ObservedObject var model: LiveModel
    let tempo: Double
    @State private var turning: Double?
    @State private var isHeld = false
    @State private var fine: Int?

    var body: some View {
        let knob = Knob(id: 0, name: "Tempo", value: tempo, min: 40, max: 240, step: 1, unit: "", options: [], text: nil)
        KnobRow(
            knob: knob, value: turning ?? tempo, color: Look.muted, canTurn: model.canEdit, fine: $fine,
            onTurn: { new in
                turning = new
                if !isHeld { model.set(tempo: new) }
            },
            onHold: { held in
                isHeld = held
                if !held, let turning { model.set(tempo: turning) }
            }
        )
        .onChange(of: tempo) { if !isHeld { turning = nil } }
    }
}

private extension View {
    /// The block that is meant. While one is moved, a tap beside the places for it must not change another.
    func marked(_ isMarked: Bool, isMoving: Bool) -> some View {
        overlay { if isMarked { RoundedRectangle(cornerRadius: 16).strokeBorder(Look.accent, lineWidth: 2) } }
            .opacity(isMoving && !isMarked ? 0.6 : 1).allowsHitTesting(!isMoving)
    }
}

/// Shows at once that it is pressed. It becomes solid once the pedal says so.
private struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1).scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

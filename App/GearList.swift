import SwiftUI

/// Choosing an amp or effect, for a free place or instead of a block. The designer's layout is in `docs/design.md`.
struct GearList: View {
    enum Purpose: Equatable {
        /// `nil` begins with the end.
        case add(Playing.Place?)
        case change(Playing.Block)
    }

    @ObservedObject var model: LiveModel
    let purpose: Purpose

    @State private var find = ""
    /// The only category that shows, or `kept`.
    @State private var category: String?
    /// Guitar or bass, as the pedal divides the amps.
    @State private var shelf: String?
    @State private var place: Playing.Place?
    /// The one that was tapped, and what the Pi said against it.
    @State private var tapped: String?
    @State private var problem = ""
    @State private var toForget: KeptBlock?
    /// What somebody prefers where there are several ways, such as `Stereo`.
    @AppStorage("gearWays") private var preferred = "With cab,Stereo"
    @AppStorage("keepsKnobs") private var keepsKnobs = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var isFinding: Bool

    /// Then what is fixed at the bottom would take most of the page, and goes into the list.
    private var isLarge: Bool { textSize.isAccessibilitySize && height != .compact }
    private static let kept = "Kept"
    private static let widest: CGFloat = 640
    private var block: Playing.Block? { if case let .change(block) = purpose { block } else { nil } }
    private var offered: [Gear] { block.map(model.others) ?? model.gear.filter { !$0.choices.isEmpty } }
    private var places: [Playing.Place] { model.now?.places(asLine6: model.asLine6) ?? [] }
    private var ways: [String] { preferred.components(separatedBy: ",") }

    var body: some View {
        let onShelf = shelf.map { shelf in offered.filter { $0.subtypes.contains(shelf) } } ?? offered
        let groups = category == Self.kept ? [] : GearBook.groups(onShelf, category: category, find: find, asLine6: model.asLine6)
        let head = VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(block.map { "Change \($0.title(asLine6: model.asLine6))" } ?? "Add a block").font(.title2.bold()).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Cancel") { dismiss() }.frame(minHeight: 44)
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Look.muted)
                    TextField("Find by name", text: $find, prompt: Text("Find by name").foregroundStyle(Look.muted)).autocorrectionDisabled()
                        .submitLabel(.search).focused($isFinding)
                    if !find.isEmpty {
                        Button { find = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                            .foregroundStyle(Look.muted).accessibilityLabel("Clear")
                    }
                }
                .field()
            }
            .padding(.horizontal, 16).padding(.top, 16)
        Group {
            if height == .compact {
                // On an iPhone on its side, the list would have no room between them.
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        head
                        ScrollView { choices(groups.flatMap(\.gear), isBar: false) }.scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(maxWidth: 340)
                    VStack(spacing: 0) {
                        chips()
                        list(groups)
                    }
                }
            } else {
                // The ground of the bar has the whole width of a wide sheet, and the kinds run out of it at the right.
                VStack(spacing: 0) {
                    head.frame(maxWidth: Self.widest)
                    GeometryReader { space in chips(from: max(0, (space.size.width - Self.widest) / 2)) }.frame(height: 68)
                    list(groups).frame(maxWidth: Self.widest)
                    // With the keyboard, there would be one row left. Scrolling closes it.
                    if !isLarge, !(isFinding && width == .compact) { choices(groups.flatMap(\.gear), isBar: true) }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .page()
        .presentationBackground(Look.ground)
        .largeSheet()
        .interactiveDismissDisabled(tapped != nil)
        .onAppear {
            if let block { shelf = model.gear(of: block)?.subtypes.first { _ in shelves.count > 1 } }
            if let block, block.isAmp { prefer(model.now?.cab(of: block) == nil ? "Amp only" : "With cab", over: ["With cab", "Amp only"]) }
            if case let .add(wanted) = purpose { place = wanted ?? model.now?.usualPlace(asLine6: model.asLine6) }
        }
        // Somebody else may have changed the blocks meanwhile, and then this is about other ones.
        .onChange(of: model.now?.epoch) { if tapped == nil { dismiss() } }
        .alert("Delete \(toForget?.name ?? "")?", isPresented: Binding(get: { toForget != nil }, set: { if !$0 { toForget = nil } })) {
            Button("Keep it", role: .cancel) {}
            Button("Delete", role: .destructive) { if let toForget { model.forget(toForget) } }
        } message: { Text("It goes from this list only. Presets that have it stay as they are.") }
    }

    // MARK: Which ones

    private var shelves: [String] {
        guard block?.isAmp == true else { return [] }
        return offered.flatMap(\.subtypes).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private var fittingKept: [KeptBlock] {
        guard category == nil || category == Self.kept else { return [] }
        return model.link.keptBlocks.filter { kept in
            (block == nil || kept.category == block?.category)
                && GearBook.has("\(kept.name) \(kept.gear) \(gear(of: kept)?.basedOn ?? "")", find)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func gear(of kept: KeptBlock) -> Gear? { model.gear.first { $0.name == kept.gear && $0.kind == kept.category } }

    @ViewBuilder
    private func chips(from left: CGFloat = 0) -> some View {
        let hasKept = model.link.keptBlocks.contains { block == nil || $0.category == block?.category }
        let all = block == nil ? GearBook.groups(offered, asLine6: false).map { ($0.category, Look.color(of: $0.gear[0].kind)) } : []
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if block == nil || hasKept || shelves.count > 1 {
                    if hasKept { chip(Self.kept, Look.accent, isOn: category == Self.kept) { category = category == Self.kept ? nil : Self.kept } }
                }
                ForEach(all, id: \.0) { name, color in
                    chip(name, color, isOn: category == name) { category = category == name ? nil : name }
                }
                if shelves.count > 1 {
                    ForEach(shelves, id: \.self) { name in
                        chip(name, Look.color(of: "amp"), isOn: shelf == name && category == nil) { (shelf, category) = (name, nil) }
                    }
                }
            }
            .padding(.leading, left + 16).padding(.trailing, 16).padding(.vertical, 12)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ name: String, _ color: Color, isOn: Bool, _ onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            Text(name).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 40)
                .foregroundStyle(isOn ? Look.ground : color).background(isOn ? color : Look.raised, in: .capsule)
                .overlay { Capsule().strokeBorder(color.opacity(isOn ? 0 : 0.5)) }
                .padding(.vertical, 2).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func list(_ groups: [GearBook.Group]) -> some View {
        ScrollViewReader { list in
            List {
                if isLarge {
                    choices(groups.flatMap(\.gear), isBar: false).listRowInsets(EdgeInsets()).listRowBackground(Look.ground)
                        .listRowSeparator(.hidden)
                }
                if !fittingKept.isEmpty {
                    Section { ForEach(fittingKept, id: \.name) { row($0) } } header: { header("Kept blocks") }
                }
                ForEach(groups) { group in
                    Section { ForEach(group.gear) { row($0) } } header: { header("\(group.category) (\(group.gear.count))") }
                }
                if groups.isEmpty, fittingKept.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.gear.isEmpty ? "Getting the list from your Pi…" : "Nothing matches\(category.map { " in \($0)" } ?? "").")
                            .foregroundStyle(Look.muted)
                        if category != nil { Button("Look in all kinds") { category = nil }.frame(minHeight: 44) }
                    }
                    .listRowBackground(Look.ground).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain).contentMargins(.top, 0, for: .scrollContent).listSectionSpacing(0).scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately)
            .onAppear {
                guard let block, let now = model.gear(of: block) else { return }
                // The list has to be there first.
                Task { list.scrollTo(now.id, anchor: .center) }
            }
        }
    }

    private func header(_ words: String) -> some View {
        Text(words).font(.subheadline.weight(.semibold)).foregroundStyle(Look.muted).textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).padding(.horizontal, 16)
            .background(Look.ground).listRowInsets(EdgeInsets())
    }

    private func row(_ gear: Gear) -> some View {
        let isNow = block?.name == gear.name
        // The same one again would only lose its settings, unless there is another version of it.
        return line(gear.id, gear.title(asLine6: model.asLine6), model.asLine6 || gear.basedOn == nil ? "" : "Helix: \(gear.name)",
                    gear, isNow: isNow, canChoose: !isNow || gear.choices.count > 1) {
            if let choice = gear.choice(ways) { choose(gear.id, choice, gear, nil) }
        }
    }

    private func row(_ kept: KeptBlock) -> some View {
        let gear = gear(of: kept)
        // An amp comes back with its cab or without, as it was.
        let choice = gear?.isAmp == true ? gear?.choices.first { ($0.cab != nil) == (kept.cab != nil) } ?? gear?.choices.first : gear?.choice(ways)
        return line("kept \(kept.name)", kept.name, gear?.title(asLine6: model.asLine6) ?? "\(kept.gear) is not on this pedal", gear,
                    isNow: false, canChoose: choice != nil) {
            if let gear, let choice { choose("kept \(kept.name)", choice, gear, kept) }
        }
        .swipeActions { Button("Delete", role: .destructive) { toForget = kept } }
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { toForget = kept } }
    }

    private func line(_ id: String, _ name: String, _ below: String, _ gear: Gear?, isNow: Bool, canChoose: Bool,
                      _ onTap: @escaping () -> Void) -> some View {
        // The one in use stays at full strength, as it is the one to find.
        Button { if canChoose { onTap() } } label: {
            HStack(spacing: 12) {
                PiPicture(link: model.link, name: gear?.picture ?? gear?.drawing, category: gear?.kind ?? "").frame(width: 56, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                    if !below.isEmpty { Text(below).font(.footnote).foregroundStyle(Look.muted) }
                    if isNow { Text("In use now").font(.footnote.weight(.semibold)).foregroundStyle(Look.accent) }
                    if let only = gear?.choices.first, gear?.choices.count == 1, ["Mono", "Stereo"].contains(only.label) {
                        Text("\(only.label) only").font(.footnote).foregroundStyle(Look.muted)
                    }
                    if tapped == id, !problem.isEmpty { Text(problem).font(.subheadline).foregroundStyle(Look.danger) }
                }
                Spacer(minLength: 0)
                if tapped == id, problem.isEmpty { ProgressView() }
            }
            .frame(minHeight: 72).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!canChoose && !isNow || tapped != nil && problem.isEmpty || !model.canEdit)
        .id(id)
        .listRowBackground(Look.ground).listRowSeparatorTint(Look.line)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    private func choose(_ id: String, _ choice: Gear.Choice, _ gear: Gear, _ kept: KeptBlock?) {
        (tapped, problem) = (id, "")
        Task {
            let problem = if let block {
                await model.change(block, to: gear, choice, keep: block.isAmp && keepsKnobs, kept: kept)
            } else if let place { await model.add(choice, at: place, kept: kept) } else { "There is no free place any more." as String? }
            if let problem { self.problem = problem } else { dismiss() }
        }
    }

    // MARK: How it goes in

    private func prefer(_ way: String, over all: [String]) {
        preferred = (ways.filter { !all.contains($0) } + [way]).joined(separator: ",")
    }

    @ViewBuilder
    private func choices(_ shown: [Gear], isBar: Bool) -> some View {
        let all = GearBook.ways(shown)
        VStack(spacing: 8) {
            if block == nil, places.count > 1 {
                MenuRow(name: "Place", choices: places.map { (Optional($0), $0.words) }, value: $place)
            }
            ForEach(all, id: \.self) { ways in
                Picker(ways.joined(separator: " or "), selection: Binding(
                    get: { ways.first { self.ways.contains($0) } ?? ways[0] }, set: { prefer($0, over: ways) }
                )) { ForEach(ways, id: \.self) { Text($0).tag($0) } }
                    .pickerStyle(.segmented)
            }
            if block?.isAmp == true { Toggle("Keep my knob settings", isOn: $keepsKnobs).frame(minHeight: 44) }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        .frame(maxWidth: Self.widest).frame(maxWidth: .infinity)
        .background(isBar ? Look.raised : Look.ground, ignoresSafeAreaEdges: .bottom)
    }
}

/// Dividing a preset over two paths. Nothing is sent before Done.
struct PathsView: View {
    @ObservedObject var model: LiveModel
    @State private var paths: Paths
    /// What the blocks were numbered for.
    let epoch: Int
    /// As the pedal has it.
    let first: Paths
    @Environment(\.dismiss) private var dismiss

    init(model: LiveModel, paths: Paths, epoch: Int) {
        (self.model, self.epoch, first) = (model, epoch, paths)
        _paths = State(initialValue: paths)
    }

    private func name(_ block: Playing.Block) -> String { block.title(asLine6: model.asLine6) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(paths.blocks) { block in
                        HStack {
                            Text(name(block)).font(.headline)
                            Spacer()
                            HStack(spacing: 4) {
                                choice(block, 1)
                                choice(block, 2)
                            }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 56).background(Look.raised, in: .rect(cornerRadius: 12))
                    }
                    if !paths.second.isEmpty {
                        VStack(spacing: 0) {
                            end("Splits", paths.split, from: 0) { paths.setSplit($0) }
                            Look.line.frame(height: 1)
                            end("Joins", paths.join, from: paths.count(to: paths.split)) { paths.setJoin($0) }
                        }
                        .padding(.vertical, 8)
                    }
                    Text(inWords).foregroundStyle(Look.muted).padding(.vertical, 8)
                }
                .padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .background(Look.ground).navigationTitle("Two paths").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if paths != first { model.divide(paths) }
                        dismiss()
                    }
                    .disabled(!model.canEdit)
                }
            }
        }
        .page()
        .presentationBackground(Look.ground)
        .largeSheet()
        .onChange(of: model.now?.epoch) { if $1 != epoch { dismiss() } }
    }

    private func choice(_ block: Playing.Block, _ path: Int) -> some View {
        let isOn = paths.second.contains(block.id) == (path == 2)
        return Button { if !isOn { paths.change(block.id) } } label: {
            Text("\(path)").font(.headline).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 52, height: 44)
                .foregroundStyle(isOn ? Look.ground : Look.text).background(isOn ? Look.text : Look.lifted, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain).accessibilityLabel("\(name(block)) on path \(path)").accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func end(_ words: String, _ now: Int?, from: Int, _ set: @escaping (Int?) -> Void) -> some View {
        let start: [(Int?, String)] = from == 0 ? [(nil, "At the start")] : []
        let others = paths.first.dropFirst(max(from - 1, 0)).map { (Optional($0.id), "After \(name($0))") }
        return MenuRow(name: words, choices: start + others, value: Binding(get: { now }, set: set))
    }

    private var inWords: String {
        if paths.second.isEmpty { return "Everything is on one path." }
        let beside = paths.beside.map(name).joined(separator: ", ")
        let others = paths.blocks.filter { paths.second.contains($0.id) }.map(name).joined(separator: ", ")
        return "Side by side: \(beside.isEmpty ? "Nothing, so the sound goes on as it is" : beside), and on path 2: \(others)."
    }
}

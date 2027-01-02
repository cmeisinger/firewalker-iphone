import SwiftUI

/// The knobs of a block, and those of the cab that shares it. In a sheet on an iPhone, and below the blocks on an iPad.
struct KnobPanel: View {
    @ObservedObject var model: LiveModel
    @ObservedObject private var knobs: LiveModel.Knobs
    /// As it was when the page around this was drawn. That is not drawn again with each step of a knob.
    private let given: Playing.Block
    private let columns: Int
    @State private var showsCab = false
    @State private var fine: Int?
    @State private var isChanging = false
    @State private var isKeeping = false
    @State private var isAssigning = false
    @State private var name = ""
    @AppStorage("keepsKnobs") private var keepsKnobs = true
    @AppStorage("showsSeldomKnobs") private var showsSeldom = false
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: LiveModel, block: Playing.Block, columns: Int = 1) {
        (self.model, knobs, given, self.columns) = (model, model.knobs, block, columns)
    }

    private var block: Playing.Block { model.now?.blocks.first { $0.id == given.id && $0.name == given.name } ?? given }

    /// What an amp has that few people turn. The names are the same in all of them.
    private static let seldom = ["Sag", "Hum", "Ripple", "Bias", "Bias X"]

    private var cab: Playing.Block? { model.now?.cab(of: block) }
    private var shown: Playing.Block { showsCab ? cab ?? block : block }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            stepper
            if cab != nil {
                Picker("Part", selection: $showsCab) { Text("Amp").tag(false); Text("Cab").tag(true) }.pickerStyle(.segmented)
            }
            let hidden = shown.isAmp ? shown.params.filter { Self.seldom.contains($0.name) } : []
            let isShort = hidden.count >= 2
            let locked = shown.params.filter { model.isLocked(shown.id, $0.id) }.count
            if locked > 0 {
                Label(locked == 1 ? "Snapshots change one of these knobs, so that one needs the pedal."
                    : "Snapshots change \(locked) of these knobs, so those need the pedal.", systemImage: "lock.fill")
                    .font(.subheadline).foregroundStyle(Look.muted)
            }
            knobs(shown.params.filter { knob in !isShort || !hidden.contains { $0.id == knob.id } })
            if isShort {
                Button { showsSeldom.toggle() } label: {
                    HStack {
                        Text(showsSeldom ? "Fewer knobs" : "\(hidden.count) more knobs")
                        Spacer()
                        Image(systemName: showsSeldom ? "chevron.up" : "chevron.down")
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                if showsSeldom { knobs(hidden) }
            }
            if !model.isReadOnly { more.disabled(!model.canEdit || model.isBuilding) }
        }
        .sheet(isPresented: $isChanging) { GearList(model: model, purpose: .change(block)) }
        .sheet(isPresented: $isAssigning) { AssignView(model: model, block: block, epoch: model.now?.epoch ?? 0) }
        .alert("Keep this block?", isPresented: $isKeeping) {
            TextField("Name", text: $name).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Keep") {
                let name = name.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.keep(block, as: String(name.prefix(40))) }
            }
        } message: { Text("You can then put it in any preset, with its knobs as they are now.") }
        .onChange(of: block.id) { (showsCab, fine) = (false, nil) }
        .onChange(of: showsCab) { fine = nil }
    }

    /// What else can be done with the block. On an iPad it is one line.
    @ViewBuilder
    private var more: some View {
        let canChange = !model.others(like: block).isEmpty
        let canMove = model.now?.targets(for: block.id, asLine6: model.asLine6).isEmpty == false
        if columns > 1, !textSize.isAccessibilitySize {
            HStack(spacing: 8) {
                if canChange { Button("Change") { isChanging = true } }
                Button("Footswitches") { isAssigning = true }
                if canChange, !model.isOffline { Button("Keep") { askToKeep() } }
                if canMove { Button("Move") { model.moving = block.id } }
                Button("Remove") { model.remove(block) }.buttonStyle(BigButton(kind: .danger))
            }
            .buttonStyle(BigButton())
        } else {
            VStack(spacing: 0) {
                if canChange { way("Change to another") { isChanging = true } }
                way("Footswitches and pedals") { isAssigning = true }
                if canChange, !model.isOffline { way("Keep for other presets…") { askToKeep() } }
            }
            HStack(spacing: 8) {
                if canMove {
                    Button("Move") {
                        model.moving = block.id
                        model.open = nil
                    }
                }
                Button("Remove") { model.remove(block) }.buttonStyle(BigButton(kind: .danger))
            }
            .buttonStyle(BigButton())
        }
    }

    private func askToKeep() {
        name = block.title(asLine6: model.asLine6)
        isKeeping = true
    }

    private func way(_ words: String, _ onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack {
                Text(words)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.muted)
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .foregroundStyle(Look.text)
        .overlay(alignment: .top) { Look.line.frame(height: 1) }
    }

    /// To hear one amp after another without opening the list.
    @ViewBuilder
    private var stepper: some View {
        let amps = model.amps(like: block)
        if amps.count > 1, !model.isReadOnly, !model.link.isDamaged, let at = amps.firstIndex(where: { $0.name == block.name }) {
            HStack(spacing: 8) {
                arrow(-1, "chevron.left", "Previous amp")
                Button { isChanging = true } label: {
                    Text(model.isBuilding ? "Changing…" : "Choose an amp…  \(at + 1)/\(amps.count)").monospacedDigit()
                }
                .buttonStyle(BigButton())
                arrow(1, "chevron.right", "Next amp")
            }
            // It keeps its place, or the knobs would jump from under a finger.
            .disabled(model.isBuilding || !model.canEdit)
        }
    }

    private func arrow(_ by: Int, _ icon: String, _ words: String) -> some View {
        Button { model.stepAmp(block, by, keep: keepsKnobs) } label: { Image(systemName: icon) }.buttonStyle(BigButton()).frame(width: 64)
            .accessibilityLabel("\(words): \(model.amp(after: block, by)?.title(asLine6: model.asLine6) ?? "")")
    }

    private var header: some View {
        HStack(spacing: 12) {
            PiPicture(link: model.link, name: block.picture ?? block.drawing, category: block.category).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(block.title(asLine6: model.asLine6)).font(.headline).accessibilityAddTraits(.isHeader)
                if !model.asLine6, block.basedOn != nil {
                    Text("Helix: \(block.name)").font(.footnote).foregroundStyle(Look.muted)
                }
            }
            Spacer(minLength: 8)
            BlockSwitch(model: model, block: block)
        }
    }

    /// All that a row shows or does.
    private struct RowKey: Equatable {
        var block: Int
        var knob: Knob
        var value: Double
        var color: Color
        var movers: [Playing.Controller]
        var (canEdit, isLocked, isFine): (Bool, Bool, Bool)
    }

    private func knobs(_ knobs: [Knob]) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: textSize.isAccessibilitySize ? 1 : columns),
            alignment: .leading, spacing: 0
        ) {
            ForEach(knobs) { knob in
                let id = shown.id
                let key = RowKey(
                    block: id, knob: knob, value: model.value(id, knob), color: Look.color(of: shown.category),
                    movers: model.now?.movers(of: id, knob.id) ?? [], canEdit: model.canEdit, isLocked: model.isLocked(id, knob.id), isFine: fine == knob.id
                )
                // While one is turned, the others need not be drawn again.
                Still(key: key) {
                    KnobRow(
                        knob: knob, value: key.value, color: key.color, movers: key.movers, canTurn: key.canEdit && !key.isLocked, isLocked: key.isLocked,
                        fine: $fine, onTurn: { model.turn(id, knob, to: $0) }, onHold: { model.hold(id, knob.id, $0) }
                    )
                }
                .equatable()
            }
        }
    }
}

/// On or off: gold or red, and in words, as not everybody can tell the two apart. Without the right to change it, only the word.
struct BlockSwitch: View {
    @ObservedObject var model: LiveModel
    let block: Playing.Block

    var body: some View {
        let words = block.enabled ? "On" : "Off"
        if model.isReadOnly { Text(words).foregroundStyle(Look.muted).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 64, height: 48) } else {
            Button { model.turn(on: !block.enabled, block) } label: {
                Text(words).font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 64, height: 48)
                    .foregroundStyle(block.enabled ? Look.onAccent : .white)
                    .background(block.enabled ? Look.accent : Look.off, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain).disabled(!model.canEdit)
            .accessibilityLabel("Switch \(block.title(asLine6: model.asLine6))").accessibilityValue(words)
            .accessibilityAddTraits(.isToggle)
        }
    }
}

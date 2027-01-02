import SwiftUI

/// The knobs of a block, and those of the cab that shares it. In a sheet on an iPhone, and below the blocks on an iPad.
struct KnobPanel: View {
    @ObservedObject var model: LiveModel
    let block: Playing.Block
    var columns = 1
    /// For what the app cannot do itself yet.
    let onTools: () -> Void
    @State private var showsCab = false
    @State private var fine: Int?
    @AppStorage("showsSeldomKnobs") private var showsSeldom = false
    @Environment(\.dynamicTypeSize) private var textSize

    /// What an amp has that few people turn. The names are the same in all of them.
    private static let seldom = ["Sag", "Hum", "Ripple", "Bias", "Bias X"]

    private var cab: Playing.Block? { model.now?.cab(of: block) }
    private var shown: Playing.Block { showsCab ? cab ?? block : block }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if cab != nil {
                Picker("Part", selection: $showsCab) { Text("Amp").tag(false); Text("Cab").tag(true) }.pickerStyle(.segmented)
            }
            let hidden = shown.isAmp ? shown.params.filter { Self.seldom.contains($0.name) } : []
            let isShort = hidden.count >= 2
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
            Button { onTools() } label: {
                HStack {
                    Text("Change, move, footswitches…")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Look.muted)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .disabled(!model.canEdit)
        }
        .onChange(of: block.id) { (showsCab, fine) = (false, nil) }
        .onChange(of: showsCab) { fine = nil }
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

    private func knobs(_ knobs: [Knob]) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: textSize.isAccessibilitySize ? 1 : columns),
            alignment: .leading, spacing: 0
        ) {
            ForEach(knobs) { knob in
                let id = shown.id
                KnobRow(
                    knob: knob, value: model.value(id, knob), color: Look.color(of: shown.category),
                    movers: model.now?.movers(of: id, knob.id) ?? [], canTurn: model.canEdit, fine: $fine,
                    onTurn: { model.turn(id, knob, to: $0) }, onHold: { model.hold(id, knob.id, $0) }
                )
            }
        }
    }
}

/// On or off, in words. Without the right to change it, only the word.
struct BlockSwitch: View {
    @ObservedObject var model: LiveModel
    let block: Playing.Block

    var body: some View {
        let words = block.enabled ? "On" : "Off"
        if model.isReadOnly { Text(words).foregroundStyle(Look.muted).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 64, height: 48) } else {
            Button { model.turn(on: !block.enabled, block) } label: {
                Text(words).font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 64, height: 48)
                    .foregroundStyle(block.enabled ? Look.ground : Look.muted)
                    .background(block.enabled ? Look.color(of: block.category) : Look.raised, in: .rect(cornerRadius: 12))
                    .overlay { if !block.enabled { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line, lineWidth: 2) } }
            }
            .buttonStyle(.plain).disabled(!model.canEdit)
            .accessibilityLabel("Switch \(block.title(asLine6: model.asLine6))").accessibilityValue(words)
            .accessibilityAddTraits(.isToggle)
        }
    }
}

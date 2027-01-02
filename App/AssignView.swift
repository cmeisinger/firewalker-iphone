import SwiftUI

/// What footswitches, pedals and MIDI do to a block. All of it counts at once, so there is nothing to confirm here.
struct AssignView: View {
    @ObservedObject var model: LiveModel
    let block: Playing.Block
    /// What the blocks were numbered for.
    let epoch: Int
    @Environment(\.dismiss) private var dismiss

    /// Together with the cab that shares the block, as there is no other way to that.
    private var parts: [Playing.Block] {
        guard let now = model.now else { return [] }
        return [now.blocks.first { $0.id == block.id }, now.cab(of: block)].compactMap { $0 }
    }

    private func switching(_ kind: String) -> Int? { model.now?.movers(of: block.id, nil).first { $0.kind == kind }?.number }

    /// The footswitches that do something to this block.
    private var footswitches: [Playing.Footswitch] {
        guard let now = model.now else { return [] }
        let used = now.assignments.filter { a in parts.contains { $0.id == a.block } && a.controller.kind == "footswitch" }
            .compactMap(\.controller.number)
        return now.footswitches.filter { used.contains($0.number) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    menu("Footswitch", switching("footswitch"), 1...8, { "Footswitch \($0)" }) { model.assign(block, switch: $0) }
                    menu("MIDI", switching("midi"), 1...127, { "CC \($0)" }) { model.assign(block, midi: $0) }
                } header: { Text("On and off") } footer: {
                    if let pedal = switching("pedal") { Text("Expression pedal \(pedal) switches it too. Change that on the pedal itself.") }
                }
                .listRowBackground(Look.raised)
                ForEach(footswitches, id: \.number) { FootswitchRows(model: model, footswitch: $0).id($0.number) }
                ForEach(parts) { part in
                    Section(part.id == block.id ? "Knobs" : "Knobs of the cab") {
                        ForEach(part.params) { knob in
                            NavigationLink(value: LiveModel.KnobKey(block: part.id, param: knob.id)) {
                                LabeledContent(knob.name) {
                                    let movers = model.now?.movers(of: part.id, knob.id) ?? []
                                    Text(movers.isEmpty ? "None" : movers.map(\.inShort).joined(separator: ", "))
                                        .foregroundStyle(movers.isEmpty ? Look.muted : Look.accent)
                                }
                            }
                        }
                    }
                    .listRowBackground(Look.raised)
                }
            }
            .plainPage(block.title(asLine6: model.asLine6))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .top) {
                Text(model.isOffline ? "A preset with changes here cannot be sent to the pedal yet." : "Save the preset to keep this.").font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Look.muted).frame(maxWidth: .infinity)
                    .padding(.bottom, 4).background(Look.ground)
            }
            .navigationDestination(for: LiveModel.KnobKey.self) { KnobMover(model: model, block: $0.block, param: $0.param) }
        }
        .disabled(!model.canEdit)
        .notice(model.link.message)
        .page()
        .presentationBackground(Look.ground)
        .onChange(of: model.now?.epoch) { if $1 != epoch { dismiss() } }
    }

    private func menu(_ name: String, _ now: Int?, _ all: ClosedRange<Int>, _ words: @escaping (Int) -> String,
                      _ set: @escaping (Int?) -> Void) -> some View {
        Picker(name, selection: Binding(get: { now }, set: { if $0 != now { set($0) } })) {
            Text("None").tag(Int?.none)
            ForEach(all, id: \.self) { Text(words($0)).tag(Optional($0)) }
        }
    }
}

/// How a footswitch behaves: its name, its light, and whether it has to be held.
private struct FootswitchRows: View {
    @ObservedObject var model: LiveModel
    let footswitch: Playing.Footswitch
    @State private var name = ""
    @FocusState private var isNaming: Bool

    /// HX Edit's colors, in its order. The first is that of what it does.
    private static let lights: [(name: String, color: Color?)] = [
        ("Same as block", nil), ("White", Color(hex: 0xFFFFFF)), ("Red", Color(hex: 0xE5392F)), ("Dark orange", Color(hex: 0xE8641B)),
        ("Light orange", Color(hex: 0xF59A33)), ("Yellow", Color(hex: 0xF5DC3C)), ("Green", Color(hex: 0x3EBB4B)),
        ("Turquoise", Color(hex: 0x36C9BE)), ("Blue", Color(hex: 0x3B6FE0)), ("Violet", Color(hex: 0x8A4FDB)),
        ("Pink", Color(hex: 0xE65BB0)), ("Off", Color(hex: 0x3B444E)),
    ]

    private func set(_ change: (inout Playing.Footswitch) -> Void) {
        var new = footswitch
        change(&new)
        if new != footswitch { model.set(new) }
    }

    var body: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name of footswitch \(footswitch.number)", text: $name, prompt: Text("Same as block").foregroundStyle(Look.muted))
                    .multilineTextAlignment(.trailing).autocorrectionDisabled().submitLabel(.done).focused($isNaming)
            }
            Picker("Light", selection: Binding(get: { footswitch.color }, set: { color in set { $0.color = color } })) {
                ForEach(Self.lights.indices, id: \.self) { at in
                    HStack {
                        if let color = Self.lights[at].color { Image(systemName: "circle.fill").foregroundStyle(color, color) }
                        Text(Self.lights[at].name)
                    }
                    .tag(at)
                }
            }
            .pickerStyle(.navigationLink)
            Picker("When pressed", selection: Binding(get: { footswitch.momentary }, set: { isHeld in set { $0.momentary = isHeld } })) {
                Text("Switches").tag(false)
                Text("Works while held").tag(true)
            }
            .pickerStyle(.segmented)
        } header: { Text("Footswitch \(footswitch.number)") } footer: { Text("This goes for everything that footswitch does in this preset.") }
        .listRowBackground(Look.raised)
        .onChange(of: footswitch.name, initial: true) { if !isNaming { name = $1 ?? "" } }
        .onChange(of: isNaming) { if !isNaming { keepName() } }
    }

    private func keepName() {
        let new = name.trimmingCharacters(in: .whitespaces)
        if let problem = PedalName.problem(new, longest: 16) {
            name = footswitch.name ?? ""
            return model.link.say(problem)
        }
        set { $0.name = new.isEmpty ? nil : new }
    }
}

/// What moves one knob, and from where to where.
private struct KnobMover: View {
    @ObservedObject var model: LiveModel
    let block: Int
    let param: Int
    /// Where an end is while somebody turns it. The pedal gets it once the finger is off, as it can be heard only then.
    @State private var turning: [String: Double] = [:]
    @State private var held: String?
    @State private var fine: Int?

    private static let movers: [Playing.Controller] = (1...2).map { .init(kind: "pedal", number: $0) }
        + (1...8).map { .init(kind: "footswitch", number: $0) } + [.init(kind: "midi", number: 4), .init(kind: "snapshots")]

    private var part: Playing.Block? { model.now?.blocks.first { $0.id == block } }
    private var knob: Knob? { part?.params.first { $0.id == param } }
    private var assignment: Playing.Assignment? { model.now?.assignments.first { $0.block == block && $0.param == param } }

    private func name(_ mover: Playing.Controller) -> String {
        switch mover.kind {
        case "pedal": "Expression pedal \(mover.number ?? 0)"
        case "footswitch": "Footswitch \(mover.number ?? 0)"
        case "midi": "MIDI"
        default: "Snapshots"
        }
    }

    var body: some View {
        List {
            Section("What moves it") {
                if model.isLocked(block, param) { Text("Snapshots change this knob, so it needs the pedal.").foregroundStyle(Look.muted) }
                row("Nothing", assignment == nil) { model.assign(block, param, to: nil) }
                ForEach(Self.movers.filter { !model.isOffline || $0.kind != "snapshots" }, id: \.inShort) { mover in
                    let now = assignment?.controller
                    // All MIDI numbers are one choice.
                    let isNow = now?.kind == mover.kind && (mover.kind == "midi" || now?.number == mover.number)
                    row(name(mover), isNow) { model.assign(block, param, to: mover) }
                }
            }
            .listRowBackground(Look.raised).disabled(model.isLocked(block, param))
            if let now = assignment?.controller, now.kind == "midi" {
                Section {
                    Picker("MIDI number", selection: Binding(get: { now.number ?? 4 }, set: { number in
                        model.assign(block, param, to: .init(kind: "midi", number: number))
                    })) { ForEach(1...127, id: \.self) { Text("CC \($0)").tag($0) } }
                } footer: {
                    Text("Each knob or switch on MIDI gear sends a number, called CC. Take the number of the one that should move this.")
                }
                .listRowBackground(Look.raised)
            }
            if let travel = assignment?.travel, let knob {
                Section("How far") {
                    end("min", "From", travel.min, travel.minText, knob)
                    end("max", "To", travel.max, travel.maxText, knob)
                }
                .listRowBackground(Look.raised)
            }
        }
        .plainPage(knob?.name ?? "")
    }

    private func row(_ words: String, _ isNow: Bool, _ onTap: @escaping () -> Void) -> some View {
        Button { if !isNow { onTap() } } label: {
            HStack {
                Text(words)
                Spacer()
                if isNow { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Look.accent) }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(Look.text).accessibilityAddTraits(isNow ? .isSelected : [])
    }

    private func end(_ end: String, _ words: String, _ value: Double, _ text: String?, _ knob: Knob) -> some View {
        var own = knob
        (own.id, own.name, own.value, own.text) = (end == "min" ? 0 : 1, words, value, text)
        return KnobRow(
            knob: own, value: turning[end] ?? value, color: Look.color(of: part?.category ?? ""), fine: $fine,
            onTurn: { new in
                turning[end] = new
                if held != end { send(end) }
            },
            onHold: { isHeld in
                held = isHeld ? end : nil
                if !isHeld { send(end) }
            }
        )
        .onChange(of: value) { if held != end { turning[end] = nil } }
    }

    private func send(_ end: String) { if let value = turning[end] { model.setTravel(block, param, end, to: value) } }
}

extension View {
    /// A plain list of settings, with its title in the middle.
    func plainPage(_ title: String) -> some View {
        listStyle(.insetGrouped).scrollContentBackground(.hidden).background(Look.ground)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbarBackground(Look.ground, for: .navigationBar)
    }
}

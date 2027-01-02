import SwiftUI
import UniformTypeIdentifiers

/// Songs to play along with.
struct TracksView: View {
    @ObservedObject var model: SongsModel
    @ObservedObject private var link: PiLink
    @ObservedObject private var live: LiveModel
    @State private var isChoosing = false
    @State private var changing: Track?
    @State private var deleting: Track?

    init(model: SongsModel) { (self.model, link, live) = (model, model.link, model.live) }

    private var tracks: [Track] { (link.tracks?.tracks ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    private var now: Track? { tracks.first { $0.id == link.player?.id } }
    private var mayPlay: Bool { link.tracks?.mayPlay != false }

    var body: some View {
        WithPlayer(hasPlayer: now != nil) { if let now { PlayerCard(model: model, track: now) { choices(now) } } } list: {
            List {
                Section {
                    ForEach(tracks) { row($0) }
                    adding
                } footer: { if !words.isEmpty { Text(words).foregroundStyle(Look.muted) } }
                Section {
                    Toggle("In stereo", isOn: Binding(get: { link.tracks?.stereo == true }, set: { model.set(stereo: $0) }))
                        .disabled(link.tracks == nil || !link.isOnline).listRowBackground(Look.raised)
                } footer: {
                    Text("For headphones or two speakers. Leave it off for one speaker, or you may miss half of the song.").foregroundStyle(Look.muted)
                }
            }
            .plainList()
        }
        .background(Look.ground).navigationTitle("Tracks").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { chosen in
            switch chosen {
            case let .success(files): model.add(files)
            case .failure: link.say("The files cannot be read.")
            }
        }
        .sheet(item: $changing) { ChangeTrack(model: model, track: $0) }
        .sheet(item: Binding(get: { live.asked }, set: { if $0 == nil { live.stay() } })) { SaveSheet(model: live, asked: $0) }
        .alert(
            "Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { track in
            Button("Keep it", role: .cancel) {}
            Button("Delete", role: .destructive) { model.delete(track) }
        } message: { _ in Text("It is deleted from your Pi. You can add the file again.") }
    }

    private var words: String {
        if link.tracks == nil { return "Your Pi has no tracks." }
        if !mayPlay { return "Your Pi only looks at the pedal now, so it does not play tracks." }
        if !tracks.isEmpty || model.adding != nil { return model.added }
        return "Add songs from this \(Look.device) and play along. They come out of the pedal together with your guitar, and go on when you change "
            + "presets or lock your \(Look.device). Songs from streaming apps are locked, so those cannot be added."
    }

    private func row(_ track: Track) -> some View {
        SongRow(
            name: track.name, about: clock(track.seconds) + (model.sound(of: track).map { " · Loads \(live.label($0)) \($0.name)" } ?? ""),
            isOn: track.id == link.player?.id, isPlaying: link.player?.playing == true, canPlay: mayPlay && live.isThere
        ) { model.toggle(track.id, with: model.sound(of: track)?.index) } ways: {
            Button("Name and preset…", systemImage: "pencil") { changing = track }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = track }
        }
    }

    @ViewBuilder
    private var adding: some View {
        if let adding = model.adding {
            VStack(alignment: .leading, spacing: 8) {
                Text(adding.words).font(.subheadline)
                ProgressView(value: min(max(adding.part, 0), 1)).tint(Look.accent)
            }
            .frame(minHeight: 52).listRowBackground(Look.raised).accessibilityElement(children: .combine)
        } else {
            Button("Add songs…", systemImage: "plus") { isChoosing = true }.frame(minHeight: 44).disabled(link.tracks == nil || !link.isOnline)
                .listRowBackground(Look.raised)
        }
    }

    // MARK: How it plays

    @ViewBuilder
    private func choices(_ track: Track) -> some View {
        SongKnob(name: "Volume", value: track.volume, min: 0, max: 100, step: 1) { model.set(volume: $0, of: track) }.id("\(track.id) volume")
        SongKnob(name: "Tempo", value: track.tempo, min: 50, max: 120, step: 5) { model.set(tempo: $0, of: track) }.id("\(track.id) tempo")
        if track.part != nil {
            Toggle("Speed trainer", isOn: Binding(get: { track.trainer != nil }, set: { model.train(track, $0 ? SongsModel.trainer : nil) })).frame(minHeight: 44)
            if let trainer = track.trainer {
                MenuRow(name: "Begins at", choices: stride(from: 50, through: 115, by: 5).map { ($0, "\($0)%") }, value: Binding(
                    get: { trainer.from }, set: { model.train(track, .init(from: $0, step: trainer.step)) }
                ))
                MenuRow(name: "Each time", choices: (1...10).map { ($0, "+\($0)%") }, value: Binding(
                    get: { trainer.step }, set: { model.train(track, .init(from: trainer.from, step: $0)) }
                ))
                Text(SongsModel.inWords(trainer, tempo: track.tempo, now: link.player?.tempo)).font(.subheadline).foregroundStyle(Look.muted)
            }
        }
    }
}

/// A knob row for a track. It goes out once the finger is off, as nobody hears each step.
private struct SongKnob: View {
    let name: String
    let value: Int
    let min: Double
    let max: Double
    let step: Double
    let onKeep: (Int) -> Void
    @State private var turning: Double?
    @State private var isHeld = false
    @State private var fine: Int?

    var body: some View {
        KnobRow(
            knob: Knob(id: 0, name: name, value: Double(value), min: min, max: max, step: step, unit: "%", options: [], text: nil),
            value: turning ?? Double(value), color: Look.accent, fine: $fine,
            onTurn: {
                turning = $0
                if !isHeld { onKeep(Int($0)) }
            },
            onHold: { held in
                isHeld = held
                if !held, let turning { onKeep(Int(turning)) }
            }
        )
        .onChange(of: value) { if !isHeld { turning = nil } }
    }
}

/// What a track is called, and the preset that is loaded for it.
private struct ChangeTrack: View {
    @ObservedObject var model: SongsModel
    let track: Track
    @State private var name: String
    @State private var preset: Int?
    @Environment(\.dismiss) private var dismiss

    init(model: SongsModel, track: Track) {
        (self.model, self.track) = (model, track)
        _name = State(initialValue: track.name)
        _preset = State(initialValue: model.sound(of: track)?.index)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name).autocorrectionDisabled().listRowBackground(Look.raised) }
                Section {
                    Picker("Preset", selection: $preset) {
                        Text("Whatever is on").tag(Int?.none)
                        ForEach(model.link.presets.filter { !$0.unused }, id: \.index) { Text("\(model.live.label($0)) \($0.name)").tag(Int?.some($0.index)) }
                    }
                    .pickerStyle(.navigationLink).listRowBackground(Look.raised)
                } footer: { Text("It is loaded when you play the track here.").foregroundStyle(Look.muted) }
            }
            .plainList().navigationTitle("Track")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep") {
                        let new = name.trimmingCharacters(in: .whitespaces)
                        if !new.isEmpty { model.rename(track, String(new.prefix(100))) }
                        if preset != model.sound(of: track)?.index { model.set(preset: preset, of: track) }
                        dismiss()
                    }
                }
            }
        }
        .page().presentationBackground(Look.ground)
    }
}

import SwiftUI

/// What somebody played and recorded, by day.
struct IdeasView: View {
    @ObservedObject var model: SongsModel
    @ObservedObject private var link: PiLink
    /// Have the phone keep a file of the Pi.
    let onDownload: (String, String) -> Void
    @State private var naming: Idea?
    @State private var name = ""
    @State private var deleting: Idea?

    init(model: SongsModel, onDownload: @escaping (String, String) -> Void) { (self.model, link, self.onDownload) = (model, model.link, onDownload) }

    private var now: Idea? { link.ideas.first { $0.id == link.player?.id } }
    private var mayPlay: Bool { link.tracks?.mayPlay != false }

    var body: some View {
        NavigationStack {
            WithPlayer(hasPlayer: now != nil) { if let now { PlayerCard(model: model, idea: now) } } list: {
                List {
                    Section { top.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden) }
                    ForEach(SongsModel.days(link.ideas), id: \.day) { day, ideas in
                        Section(day.formatted(date: .complete, time: .omitted)) { ForEach(ideas) { row($0) } }
                    }
                }
                .plainList()
            }
            .background(Look.ground).navigationTitle("Ideas").navigationBarTitleDisplayMode(.inline)
        }
        .notice(link.message)
        .page()
        .alert("Name this idea", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { idea in
            TextField(idea.inFull, text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Keep") {
                let new = name.trimmingCharacters(in: .whitespaces)
                if !new.isEmpty { model.rename(idea, String(new.prefix(100))) }
            }
        }
        .alert(
            "Delete \(deleting?.inFull ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { idea in
            Button("Keep it", role: .cancel) {}
            Button("Delete", role: .destructive) { model.delete(idea) }
        } message: { _ in Text("It is deleted from your Pi, and cannot be brought back.") }
        .onChange(of: link.recorder) { old, new in
            guard old?.isOn == true, let new, !new.isOn else { return }
            if let problem = new.problem { link.say(problem) } else if new.isKept == false { link.say("Nothing was heard, so nothing was kept.") }
        }
    }

    @ViewBuilder
    private var top: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let recorder = link.recorder {
                if recorder.isOn {
                    Text(recorder.seconds.map { clock(Double($0)) } ?? "Starting…").font(.system(size: 44, weight: .semibold)).monospacedDigit()
                        .frame(maxWidth: .infinity).accessibilityLabel(recorder.seconds.map { "Recording, \(clock(Double($0)))" } ?? "Starting")
                }
                Button { model.live.record() } label: {
                    Label {
                        Text(recorder.isOn ? "Stop" : "Record")
                    } icon: {
                        Image(systemName: recorder.isOn ? "stop.fill" : "circle.fill").foregroundStyle(recorder.isOn ? Look.onAccent : Color(hex: 0xB3261E))
                    }
                }
                .buttonStyle(BigButton(kind: .main)).disabled(!model.live.isThere)
                .accessibilityLabel(recorder.isOn ? "Stop recording" : "Record an idea")
            }
            Text(words).font(.subheadline).foregroundStyle(Look.muted)
        }
        .padding(.bottom, 4)
    }

    private var words: String {
        if !mayPlay { return "Your Pi only looks at the pedal now, so it does not play ideas. You can still record and share them." }
        if !link.ideas.isEmpty { return "Ideas are only on your Pi, with no other copy. Share the ones you want to keep." }
        return "Nothing is recorded yet. Tap Record and play. Your Pi keeps what you hear, and also the guitar only, without any amp or effects."
    }

    private func row(_ idea: Idea) -> some View {
        SongRow(
            name: idea.title, about: [clock(idea.seconds), idea.name == nil ? "" : idea.time, idea.preset].filter { !$0.isEmpty }.joined(separator: " · "),
            isOn: idea.id == link.player?.id, isPlaying: link.player?.playing == true, canPlay: mayPlay && model.live.isThere
        ) { model.toggle(idea.id) } ways: {
            Button("Name…", systemImage: "pencil") { (name, naming) = (idea.name ?? "", idea) }
            Button("Share the sound", systemImage: "square.and.arrow.up") { onDownload("/ideas/\(idea.id)/sound", SongsModel.file(idea, "sound")) }
            Button("Share the guitar only", systemImage: "guitars") { onDownload("/ideas/\(idea.id)/guitar", SongsModel.file(idea, "guitar only")) }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = idea }
        }
    }
}

import SwiftUI

/// What somebody played and recorded, by day.
struct IdeasView: View {
    @ObservedObject var model: SongsModel
    @ObservedObject private var link: PiLink
    /// Have the phone keep a file of the Pi.
    let onDownload: (String, String) -> Void
    @State private var naming: Idea?
    @State private var name = ""
    @StateObject private var copies: IdeaCopies
    /// Shows what is on S3 in place of what is on the Pi.
    @State private var isOnS3 = false

    init(model: SongsModel, onDownload: @escaping (String, String) -> Void) {
        (self.model, link, self.onDownload) = (model, model.link, onDownload)
        _copies = StateObject(wrappedValue: IdeaCopies(link: model.link))
    }

    private var now: Idea? { link.ideas.first { $0.id == link.player?.id } }
    private var mayPlay: Bool { link.tracks?.mayPlay != false }

    var body: some View {
        WithPlayer(hasPlayer: now != nil) { if let now { PlayerCard(model: model, idea: now) } } list: {
            List {
                if copies.canLook {
                    Picker("Where", selection: $isOnS3) { Text("On your Pi").tag(false); Text("On S3").tag(true) }.pickerStyle(.segmented)
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }
                if isOnS3, copies.canLook { CopiesList(copies: copies) } else { mine }
            }
            .plainList()
        }
        .background(Look.ground).navigationTitle("Ideas").navigationBarTitleDisplayMode(.inline)
        .task { await copies.follow() }
        .alert("Name this idea", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { idea in
            TextField(idea.inFull, text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Keep") {
                let new = name.trimmingCharacters(in: .whitespaces)
                if !new.isEmpty { model.rename(idea, String(new.prefix(100))) }
            }
        }
        .alert(
            "Delete \(copies.leaving?.idea.inFull ?? "")?",
            isPresented: Binding(get: { copies.leaving != nil }, set: { if !$0 { copies.leaving = nil } }), presenting: copies.leaving
        ) { leaving in
            Button("Keep it", role: .cancel) {}
            Button(leaving.there?.isThere == true ? "Delete only from your Pi" : "Delete", role: .destructive) { model.delete(leaving.idea) }
            if leaving.there?.isThere == true {
                Button("Delete from both", role: .destructive) { Task { await copies.deleteBoth(leaving.idea, model.delete) } }
            }
        } message: { Text($0.words) }
        .onChange(of: link.recorder) { old, new in
            guard old?.isOn == true, let new, !new.isOn else { return }
            if let problem = new.problem { link.say(problem) } else if new.isKept == false { link.say("Nothing was heard, so nothing was kept.") }
        }
    }

    @ViewBuilder
    private var mine: some View {
        Section { top.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden) }
        ForEach(SongsModel.days(link.ideas), id: \.day) { day, ideas in
            Section(day.formatted(date: .complete, time: .omitted)) { ForEach(ideas) { row($0) } }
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
        if !link.ideas.isEmpty { return IdeaCopies.inWords(link.ideas.map(\.id), copies.known) }
        return "Nothing is recorded yet. Tap Record and play. Your Pi keeps what you hear, and also the guitar only, without any amp or effects."
    }

    private func row(_ idea: Idea) -> some View {
        SongRow(
            name: idea.title, about: [clock(idea.seconds), idea.name == nil ? "" : idea.time, idea.preset].filter { !$0.isEmpty }.joined(separator: " · "),
            isOn: idea.id == link.player?.id, isPlaying: link.player?.playing == true, canPlay: mayPlay && model.live.isThere,
            isCopied: copies.isCopied(idea)
        ) { model.toggle(idea.id) } ways: {
            Button("Name…", systemImage: "pencil") { (name, naming) = (idea.name ?? "", idea) }
            Button("Share the sound", systemImage: "square.and.arrow.up") { onDownload("/ideas/\(idea.id)/sound", SongsModel.file(idea, "sound")) }
            Button("Share the guitar only", systemImage: "guitars") { onDownload("/ideas/\(idea.id)/guitar", SongsModel.file(idea, "guitar only")) }
            Button("Delete…", systemImage: "trash", role: .destructive) { Task { await copies.ask(toDelete: idea) } }
        }
    }
}

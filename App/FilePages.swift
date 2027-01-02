import SwiftUI
import UniformTypeIdentifiers

/// What the Pi found in a file with presets.
struct FoundFile: Decodable, Equatable {
    struct Preset: Decodable, Equatable {
        struct Block: Decodable, Equatable {
            var name: String
            var basedOn: String?
        }

        var name: String
        var isEmpty: Bool
        /// It comes in as it was. Otherwise it is built anew.
        var isExact: Bool
        var notes: [String]
        var blocks: [Block]
    }

    var id: Int
    var name: String
    var isSetlist: Bool
    var presets: [Preset]

    /// What comes along from it.
    var inWords: String {
        presets.allSatisfy(\.isExact) ? "Everything comes back as it was exported."
            : "This file was not made by Firewalker, so the blocks, their settings and the tempo come in, but not snapshots, footswitches or "
            + "anything else assigned. Listen to each preset before you rely on it."
    }

    /// Whether importing loses unsaved changes. A preset that has to be put together is played for that.
    func loses(_ at: Int?, into slot: Int?, playing: Int, isEdited: Bool) -> Bool {
        let coming = at.map { [presets[$0]] } ?? presets
        let isReplaced = at == nil ? playing < coming.count : slot == playing
        return isEdited && (isReplaced || coming.contains { !$0.isExact })
    }
}

/// Presets and setlists from and to files.
struct FilesPage: View {
    /// As much as the Pi takes.
    static let largest = 4 << 20
    @ObservedObject var link: PiLink
    let live: LiveModel
    let onDownload: (String, String) -> Void
    @State private var slot: Int?
    @State private var isChoosing = false
    @State private var isReading = false
    @State private var found: FoundFile?

    private var isBusy: Bool { link.work != nil || isReading }
    private var hasPedal: Bool { link.state?.backups != nil }

    var body: some View {
        let chosen = link.presets.first { $0.index == slot ?? link.state?.preset } ?? link.presets.first
        List {
            if let words = link.workInWords {
                Loose {
                    StatusLine(words: words, isProblem: link.state?.backups?.problem != nil)
                    if let part = link.work { ProgressView(value: part).tint(Look.accent) }
                }
            }
            if hasPedal {
                Section {
                    Picker("Preset", selection: Binding(get: { chosen?.index }, set: { slot = $0 })) {
                        ForEach(link.presets.filter { !$0.unused }, id: \.index) { Text("\(live.label($0)) \($0.name)").tag(Optional($0.index)) }
                    }
                    .pickerStyle(.navigationLink)
                    if let chosen {
                        Button("Share this preset", systemImage: "square.and.arrow.up") {
                            onDownload("/presets/\(chosen.index)", Self.file("\(live.label(chosen)) \(chosen.name)") + ".hlx")
                        }
                        .disabled(chosen.unused)
                    }
                    Button("Share all presets", systemImage: "square.and.arrow.up.on.square") { onDownload("/setlist", "HX Stomp XL setlist.hls") }
                } header: { Text("Export") } footer: {
                    Text("A file has what is saved on the pedal, without unsaved edits. Firewalker reads it back exactly. Other programs may only take the "
                        + "blocks from it. Impulse responses are not in it: a preset only says which slot it uses.").foregroundStyle(Look.muted)
                }
                .disabled(isBusy || !link.isOnline).listRowBackground(Look.raised)
                Section {
                    Button(isReading ? "Reading the file…" : "Choose a file…", systemImage: "folder") { isChoosing = true }
                        .disabled(isBusy || !link.isPedalThere || link.state?.readOnly == true)
                } header: { Text("Import") } footer: {
                    Text("Takes presets (.hlx) and setlists (.hls), from Firewalker or from HX Edit. You see what is in the file before anything changes on the pedal.")
                        .foregroundStyle(Look.muted)
                }
                .listRowBackground(Look.raised)
            } else { Loose { StatusLine(words: "Files need a real pedal.") } }
        }
        .plainList().navigationTitle("Import and export")
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [UTType(filenameExtension: "hlx"), UTType(filenameExtension: "hls"), .json, .data].compactMap { $0 }) {
            if case let .success(file) = $0 { read(file) }
        }
        .navigationDestination(item: $found) { ImportPage(link: link, live: live, found: $0) }
    }

    /// Some signs in a preset's name cannot be in a file's.
    static func file(_ name: String) -> String { name.replacing(/[^\w '&()+\-]/, with: "_") }

    private func read(_ file: URL) {
        isReading = true
        Task {
            defer { isReading = false }
            guard let data = Self.data(of: file) else { return link.say("The file is too large, or cannot be read.") }
            switch PiLink.told(await link.give("/files", data)) {
            case let .done(answer):
                guard var now = PiLink.read(FoundFile.self, answer) else { return link.say(PiLink.Told.lost) }
                now.name = file.lastPathComponent
                found = now
            case let other: link.say(other.problem ?? "")
            }
        }
    }

    /// Not more of it than the Pi takes.
    static func data(of file: URL) -> Data? {
        let isOurs = file.startAccessingSecurityScopedResource()
        defer { if isOurs { file.stopAccessingSecurityScopedResource() } }
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largest else { return nil }
        return try? Data(contentsOf: file)
    }
}

extension FoundFile: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What is in a file, and where it goes.
private struct ImportPage: View {
    @ObservedObject var link: PiLink
    let live: LiveModel
    let found: FoundFile
    /// The place in the file, and the slot. Without them it is all of it.
    private struct Wanted: Equatable {
        var at: Int?
        var slot: Int?
        var loses: Bool
        /// Whose changes those are. It is another number once another preset was loaded.
        var epoch: Int?
        var question: Question
    }

    @State private var wanted: Wanted?
    @State private var slot: Int?
    @Environment(\.dismiss) private var dismiss

    private var free: Int? { link.presets.first(where: \.unused)?.index ?? link.state?.preset }

    var body: some View {
        List {
            Section { Text(found.inWords) }.listRowBackground(Look.raised)
            if found.isSetlist {
                Loose { Button("Import all \(found.presets.count)…") { wanted = ask(nil, slot ?? free) }.buttonStyle(BigButton(kind: .danger)) }
            }
            Section {
                MenuRow(name: "Goes to", choices: link.presets.map { (Optional($0.index), "\(live.label($0)) \($0.unused ? "(empty)" : $0.name)") },
                        value: Binding(get: { slot ?? free }, set: { slot = $0 }))
            }
            .rows()
            Section("In the file") {
                ForEach(Array(found.presets.enumerated()).filter { !$0.element.isEmpty }, id: \.offset) { at, preset in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.name).fontWeight(.semibold)
                            let chain = preset.blocks.map { live.asLine6 ? $0.name : $0.basedOn ?? $0.name }.joined(separator: ", ")
                            ForEach([chain.isEmpty ? "No blocks" : chain] + preset.notes, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Look.muted) }
                        }
                        Spacer(minLength: 0)
                        Button("Import") { wanted = ask(at, slot ?? free) }.buttonStyle(.borderless).frame(minHeight: 44)
                            .accessibilityLabel("Import \(preset.name)")
                    }
                }
            }
            .listRowBackground(Look.raised)
        }
        .plainList().navigationTitle(found.name).disabled(!link.isPedalThere || link.work != nil)
        .asking(wanted?.question) { at in
            let asked = wanted
            wanted = nil
            guard at == 1, let asked else { return }
            // Another phone, or the pedal itself, may have changed what is there.
            guard ask(asked.at, asked.slot) == asked else { return link.say("Something has changed in the meantime, so nothing was imported. Try again.") }
            bring(asked)
        }
    }

    /// The question, with all that it is about. The slot stays the one that was shown.
    private func ask(_ at: Int?, _ slot: Int?) -> Wanted {
        .init(at: at, slot: slot, loses: loses(at, slot), epoch: loses(at, slot) ? link.state?.epoch : nil, question: .init(
            title: at.map { "Import \(found.presets[$0].name)?" } ?? "Replace your presets with this setlist?",
            text: consequences(at, slot), no: "Cancel", yes: "Import"
        ))
    }

    private func loses(_ at: Int?, _ slot: Int?) -> Bool {
        found.loses(at, into: slot, playing: link.state?.preset ?? 0, isEdited: link.state?.edited == true)
    }

    private func consequences(_ at: Int?, _ slot: Int?) -> String {
        let target = link.presets.first { $0.index == slot }
        let last = link.presets.indices.contains(found.presets.count - 1) ? link.presets[found.presets.count - 1] : link.presets.last
        return (at == nil ? "Every slot from \(live.label(link.presets.first)) to \(live.label(last)) becomes as in the file. Slots that are empty there are emptied."
            : target?.unused == true ? "It goes in \(live.label(target)), which is empty." : "This replaces “\(target?.name ?? "")” in \(live.label(target)).")
            + " What is replaced is copied to your Pi first, so you can put it back from Backups."
            + (loses(at, slot) ? " Your unsaved changes will only be kept under Earlier versions." : "")
    }

    private func bring(_ wanted: Wanted) {
        link.order("import", [
            "file": found.id, "preset": wanted.at as Any? ?? NSNull(), "slot": (wanted.at == nil ? nil : wanted.slot) as Any? ?? NSNull(), "discard": wanted.loses,
        ])
        dismiss() // the page before shows how it goes
    }
}

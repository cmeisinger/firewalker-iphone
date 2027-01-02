import SwiftUI
import UniformTypeIdentifiers

/// One of the pedal's own settings, as `/settings` has it.
struct DeviceSetting: Decodable, Equatable, Identifiable {
    var id: Int
    /// `settings` or `preferences`.
    var page: String
    var name: String
    var note: String
    var choices: [String]
}

struct DevicePage: View {
    @ObservedObject var link: PiLink
    @State private var all: [DeviceSetting]?
    @State private var hasFailed = false

    private var now: [Int: Int] { link.state?.settings?.all ?? [:] }

    var body: some View {
        List {
            Loose { StatusLine(words: words, isProblem: hasFailed) }
            rows("", "settings")
            rows("Presets and IRs", "preferences")
        }
        .plainList().navigationTitle("Device settings")
        .task(id: link.isOnline) {
            guard link.isOnline else { return }
            // Somebody may have used the pedal's own menu meanwhile.
            link.send("read_settings")
            if let now = await link.read([DeviceSetting].self, at: "/settings") { all = now }
            hasFailed = all == nil
        }
    }

    private var words: String {
        if hasFailed { return "The settings could not be loaded. Open this page again." }
        if link.state?.readOnly == true { return "Your Pi only looks at the pedal, so nothing can be changed here." }
        if all != nil, now.isEmpty { return "The pedal did not say how it is set up. Open this page again." }
        return "These belong to the pedal, not to a preset. A change counts at once, for every preset."
    }

    /// Those that the pedal does not have are left out.
    @ViewBuilder
    private func rows(_ title: String, _ page: String) -> some View {
        let shown = (all ?? []).filter { $0.page == page && now[$0.id] != nil }
        if !shown.isEmpty {
            Section(title) {
                ForEach(shown) { setting in
                    ChoiceWithNote(name: setting.name, note: setting.note, choices: setting.choices.enumerated().map { ($0.offset, $0.element) }, value: Binding(
                        get: { now[setting.id] ?? 0 }, set: { link.order("set_setting", ["setting": setting.id, "value": $0]) }
                    ))
                    .disabled(link.state?.readOnly == true || link.work != nil || !link.isPedalThere)
                }
            }
            .rows()
        }
    }
}

private struct ChoiceWithNote<Value: Hashable>: View {
    let name: String
    let note: String
    let choices: [(value: Value, words: String)]
    @Binding var value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(name: name, choices: choices, value: $value)
            Text(note).font(.subheadline).foregroundStyle(Look.muted).padding(.bottom, 8)
        }
    }
}

/// The sounds of speaker cabinets that the pedal has.
struct ResponsesPage: View {
    static let slots = 128
    private static let longest = 35

    /// A file that the Pi has made ready, and where it goes.
    struct Coming: Identifiable, Equatable {
        var id: Int
        var isStereo: Bool
        var name: String
        var slot: Int
    }

    @ObservedObject var link: PiLink
    @AppStorage(Chosen.stereoSide) private var side = "left"
    @State private var coming: [Coming] = []
    /// The slot that the file being chosen is for.
    @State private var goal: Int?
    @State private var isChoosing = false
    @State private var isReading = false
    @State private var isPlacing = false
    @State private var renaming: PedalState.Response?
    @State private var name = ""
    @State private var deleting: PedalState.Response?

    private var all: [PedalState.Response] { (link.state?.responses ?? []).sorted { $0.slot < $1.slot } }
    private var canChange: Bool { link.isPedalThere && !link.isLate && link.work == nil && link.state?.readOnly == false && !isReading }

    var body: some View {
        List {
            Loose {
                StatusLine(words: [link.workInWords, "\(all.count) of \(Self.slots) slots are used."].compactMap { $0 }.joined(separator: " "),
                           isProblem: link.state?.backups?.problem != nil)
                if let part = link.work { ProgressView(value: part).tint(Look.accent) }
                Button(isReading ? "Reading…" : "Add impulse responses…") { choose(nil) }.buttonStyle(BigButton(kind: .main)).disabled(!canChange)
            }
            Section {
                ForEach(all) { response in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(response.name)
                            Text("IR \(response.slot + 1)").font(.subheadline).foregroundStyle(Look.muted)
                        }
                        .frame(minHeight: 56)
                        Spacer(minLength: 0)
                        Menu {
                            Button("Rename…", systemImage: "pencil") { (name, renaming) = (response.name, response) }
                            Button("Replace with a file…", systemImage: "folder") { choose(response.slot) }
                            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = response }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                            .disabled(!canChange).accessibilityLabel("More for \(response.name)")
                    }
                }
            } footer: { Text("An impulse response is the recorded sound of a speaker cabinet, for an IR block.").foregroundStyle(Look.muted) }
                .rows()
            // This phone keeps it, as it only matters when a file is read.
            Section {
                ChoiceWithNote(name: "Stereo files", note: "The pedal keeps one side of an impulse response. This is what it gets of a stereo file.", choices: [
                    ("mix", "Mix both channels"), ("left", "Left channel"), ("right", "Right channel"),
                ], value: $side)
            }
            .rows()
        }
        .plainList().navigationTitle("Impulse responses")
        .task(id: link.isOnline) { if link.isOnline { link.send("read_responses") } }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.wav], allowsMultipleSelection: goal == nil) {
            if case let .success(files) = $0 { read(files) }
        }
        .sheet(isPresented: $isPlacing) { PlaceResponses(link: link, coming: $coming, side: side) }
        .alert("Rename IR \((renaming?.slot ?? 0) + 1)", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { old in
            TextField("Name", text: $name).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let new = name.trimmingCharacters(in: .whitespaces)
                if let problem = PedalName.problem(new, longest: Self.longest) { return link.say(problem) }
                if !new.isEmpty, new != old.name { link.order("rename_response", ["slot": old.slot, "was": old.name, "name": new]) }
            }
        }
        .alert("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { old in
            Button("Keep it", role: .cancel) {}
            Button("Delete", role: .destructive) { link.order("delete_response", ["slot": old.slot, "name": old.name]) }
        } message: { _ in Text("Presets that use it lose the sound of their cabinet. It is copied to your Pi first, so you can put it back from Backups.") }
    }

    private func choose(_ slot: Int?) { (goal, isChoosing) = (slot, true) }

    /// The pedal only shows plain letters.
    static func name(from file: String) -> String {
        let plain = (file as NSString).deletingPathExtension.filter { $0.isASCII && !$0.isNewline && $0 >= " " && $0 <= "~" }
        let short = plain.trimmingCharacters(in: .whitespaces).prefix(longest).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? "IR" : short
    }

    private func read(_ files: [URL]) {
        struct Ready: Decodable {
            var id: Int
            var isStereo: Bool
        }
        isReading = true
        let goal = goal
        Task {
            var ready: [Coming] = []
            var free = (0..<Self.slots).filter { slot in !all.contains { $0.slot == slot } }
            for file in files.prefix(Self.slots) {
                guard let data = FilesPage.data(of: file) else {
                    link.say("\(file.lastPathComponent) is too large, or cannot be read.")
                    continue
                }
                switch PiLink.told(await link.give("/responses", data, query: [URLQueryItem(name: "side", value: side)])) {
                case let .done(answer):
                    guard let one = PiLink.read(Ready.self, answer) else { continue }
                    ready.append(Coming(id: one.id, isStereo: one.isStereo, name: Self.name(from: file.lastPathComponent),
                                        slot: goal ?? (free.isEmpty ? ready.count : free.removeFirst())))
                case let other: link.say("\(file.lastPathComponent): \(other.problem ?? "")")
                }
            }
            (coming, isReading) = (ready, false)
            isPlacing = !ready.isEmpty
        }
    }
}

/// Names and slots for the files, before anything is written.
private struct PlaceResponses: View {
    @ObservedObject var link: PiLink
    @Binding var coming: [ResponsesPage.Coming]
    let side: String
    @State private var isSending = false
    @Environment(\.dismiss) private var dismiss

    private func there(_ slot: Int) -> PedalState.Response? { link.state?.responses?.first { $0.slot == slot } }
    private var isTwice: Bool { Set(coming.map(\.slot)).count < coming.count }
    private var problem: String? {
        isTwice ? "Two files cannot go in the same slot." : coming.lazy.compactMap { PedalName.problem($0.name, longest: 35) }.first
    }

    var body: some View {
        let replaced = coming.compactMap { there($0.slot)?.name }
        NavigationStack {
            Form {
                ForEach($coming) { $file in
                    Section {
                        TextField("Name", text: $file.name).autocorrectionDisabled()
                        Picker("Slot", selection: $file.slot) {
                            ForEach(0..<ResponsesPage.slots, id: \.self) { slot in Text("IR \(slot + 1) \(there(slot)?.name ?? "(free)")").tag(slot) }
                        }
                        .pickerStyle(.navigationLink)
                    } footer: {
                        if file.isStereo {
                            Text("This file is stereo. \(["left": "The left channel is", "right": "The right channel is"][side] ?? "A mix of both channels is") used, "
                                + "as chosen below the list.").foregroundStyle(Look.muted)
                        }
                    }
                    .listRowBackground(Look.raised)
                }
                StatusLine(words: problem ?? (replaced.isEmpty ? "Nothing on the pedal is replaced."
                    : "This replaces \(replaced.joined(separator: ", ")), also in presets that use it. It is copied to your Pi first, so you can put it back from Backups."),
                    isProblem: problem != nil)
            }
            .plainList().navigationTitle("Put on the pedal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Install") { install() }.disabled(problem != nil || isSending || !link.isPedalThere) }
            }
        }
        .notice(link.message).page().presentationBackground(Look.ground).interactiveDismissDisabled()
    }

    private func install() {
        isSending = true
        Task {
            let files = coming.map { ["file": $0.id, "slot": $0.slot, "name": $0.name.trimmingCharacters(in: .whitespaces)] as [String: Any] }
            if let problem = await link.does("install_responses", ["files": files]) { link.say(problem) } else { dismiss() }
            isSending = false
        }
    }
}

struct FirmwarePage: View {
    struct Newest: Decodable, Equatable {
        var version: String
        var released: String?
    }

    private struct Answer: Decodable {
        var version: String?
        var released: String?
        var problem: String?
    }

    @ObservedObject var link: PiLink
    @State private var newest: Newest?
    @State private var problem = ""
    @State private var isLooking = false

    private var firmware: String? { link.state?.firmware }
    private var isBehind: Bool { newest.map { Self.isLater($0.version, than: firmware ?? "") } == true && firmware != nil }

    /// By the numbers that both have: 3.80 and 3.80.0 are the same.
    nonisolated static func isLater(_ one: String, than other: String) -> Bool {
        let (ours, theirs) = (one.split(separator: ".").map { Int($0) ?? 0 }, other.split(separator: ".").map { Int($0) ?? 0 })
        return zip(ours, theirs).first { $0 != $1 }.map { $0 > $1 } ?? false
    }

    var body: some View {
        List {
            Loose {
                StatusLine(words: words, isProblem: !problem.isEmpty)
                Button(isLooking ? "Looking on Line 6's website…" : "Check for updates") { look() }.buttonStyle(BigButton())
                    .disabled(isLooking || !link.isOnline)
            }
            if isBehind {
                Section {
                    step(1, "Make a full system backup.")
                    NavigationLink("Backups", value: MorePage.backups)
                    step(2, "Disconnect the pedal here, so that HX Edit can use it.")
                    Button(link.state?.released == true ? "Disconnected" : "Disconnect") { link.setConnected(false) }.disabled(link.state?.released == true || !link.isOnline)
                    step(3, "If the pedal is plugged into a Raspberry Pi, move the USB cable to the computer with HX Edit.")
                    step(4, "Open HX Edit there. Update HX Edit first if it asks.")
                    step(5, "Follow its steps, and leave the pedal alone until it has started again.")
                    step(6, "Close HX Edit, move the cable back if you moved it, and tap Reconnect on the start page here.")
                    step(7, "If HX Edit was updated too, copy Line 6's files again. Otherwise new amps and effects have no name here. The manual says how.")
                } header: { Text("How to update") } footer: {
                    Text("Line 6's HX Edit installs it. This app cannot, as an update that goes wrong can leave the pedal unable to start.").foregroundStyle(Look.muted)
                }
                .listRowBackground(Look.raised)
            }
        }
        .plainList().navigationTitle("Firmware")
    }

    private var words: String {
        let now = firmware.map { "Your pedal has version \($0)." } ?? "The pedal did not say which version it has."
        if !problem.isEmpty { return "\(now) \(problem)" }
        guard let newest else { return now }
        let day = newest.released.flatMap(BackupsPage.day).map { ", released \($0)" } ?? ""
        return "\(now) " + (firmware == nil ? "The newest is" : isBehind ? "There is a newer one:" : "That is up to date. The newest is") + " \(newest.version)\(day)."
    }

    private func step(_ number: Int, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").monospacedDigit().foregroundStyle(Look.muted)
            Text(words)
        }
        .accessibilityElement(children: .combine)
    }

    private func look() {
        (isLooking, problem) = (true, "")
        Task {
            let answer = await link.read(Answer.self, at: "/firmware", patience: 1)
            if let version = answer?.version { newest = Newest(version: version, released: answer?.released) }
            problem = answer?.problem ?? (answer == nil ? PiLink.Told.lost : "")
            isLooking = false
        }
    }
}

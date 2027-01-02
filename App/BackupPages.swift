import SwiftUI

/// A backup in the list, as `/backups` has it.
struct Backup: Decodable, Hashable, Identifiable {
    var id: String
    var taken: Int
    /// It only has what was about to be replaced or deleted.
    var replaced: Bool
    var full: Bool
    /// The Pi made it by itself.
    var automatic: Bool
    var presets: Int
    var slots: [String]
    var settings: Int
    var responses: [String]
    var favorites: [String]

    var date: Date { Date(timeIntervalSince1970: TimeInterval(taken)) }
    var when: String { date.formatted(date: .abbreviated, time: .shortened) }

    static func count(_ number: Int, _ thing: String) -> String { "\(number) \(thing)\(number == 1 ? "" : "s")" }

    private var extras: [String] {
        (settings > 0 ? [Self.count(settings, "global setting")] : [])
            + (responses.isEmpty ? [] : [Self.count(responses.count, "impulse response")])
            + (favorites.isEmpty ? [] : [Self.count(favorites.count, "favorite block")])
    }

    /// What is in it, for the list.
    var inWords: String {
        if !replaced, slots.isEmpty { return "Impulse responses (\(responses.count))" }
        if full { return "\(automatic ? "Automatic" : "Full system"): \(([Self.count(presets, "preset")] + extras).joined(separator: ", "))" }
        if !replaced { return "All presets (\(presets))" }
        return (slots.count > 6 ? [Self.count(slots.count, "slot")] : slots).joined(separator: ", ")
            + (extras.isEmpty ? "" : (slots.isEmpty ? "" : ", ") + extras.joined(separator: ", "))
    }
}

/// A preset in a backup.
struct StoredSlot: Decodable, Equatable, Identifiable {
    var index: Int
    var label: String
    var name: String
    /// `nil` for a slot that nobody had used.
    var file: String?
    var hasSound: Bool
    var id: Int { index }
}

/// What can be put back, and what to say before.
struct Restoring: Equatable, Identifiable {
    var title: String
    var text: String
    var parts = ["presets"]
    var index: Int?
    /// What is in that slot now, and whether unsaved changes go. Both as they were when it was asked.
    var now: String?
    var discards = false
    /// Whose changes those are. It is another number once another preset was loaded.
    var epoch: Int?
    var id: String { title + text }

    private static let kept = "Ones added since then stay."

    /// Each part of a backup that has something in it.
    static func parts(of backup: Backup, _ stored: [StoredSlot]) -> [(name: String, names: [String], restoring: Restoring)] {
        let empty = stored.filter { $0.file == nil }.count
        var all: [(name: String, names: [String], restoring: Restoring)] = []
        let add = { (count: Int, thing: String, names: [String], part: String, title: String?, text: String) in
            guard count > 0 else { return }
            let name = Backup.count(count, thing)
            all.append((name, names, Restoring(title: title ?? "Restore \(name)?", text: text, parts: [part])))
        }
        add(stored.count, "preset slot", [], "presets", backup.replaced ? "Put back \(Backup.count(stored.count, "preset"))?" : "Restore every preset?",
            "This puts \(Backup.count(stored.count, "slot")) back as in the backup from \(backup.when)."
                + (empty > 0 ? " Slots that were empty then are emptied: \(Backup.count(empty, "slot"))." : "")
                + " Slots that are already the same are left alone. Each one that is not takes about a second.")
        add(backup.settings, "global setting", [], "settings", nil,
            "This puts the pedal's global settings back as they were, such as what its jacks and footswitches do.")
        add(backup.responses.count, "impulse response", backup.responses, "responses", nil, "This puts each impulse response back in the slot it was in. \(kept)")
        add(backup.favorites.count, "favorite block", backup.favorites, "favorites", nil, "This adds favorite blocks that are missing or changed. \(kept)")
        return all
    }

    static func all(_ parts: [Restoring]) -> Restoring? {
        guard let first = parts.first else { return nil }
        return parts.count == 1 ? first
            : Restoring(title: "Restore all of it?", text: parts.map(\.text).joined(separator: " "), parts: parts.flatMap(\.parts))
    }

    /// With what is there now. Asked again at the yes, it has to be the same, as another phone may have changed something.
    func fixed(_ state: PedalState?, _ presets: [PresetEntry]) -> Restoring {
        var wanted = self
        wanted.now = index.flatMap { index in presets.first { $0.index == index }?.name }
        wanted.discards = loses(state)
        wanted.epoch = wanted.discards ? state?.epoch : nil
        return wanted
    }

    func loses(_ state: PedalState?) -> Bool {
        state?.edited == true && parts.contains("presets") && (index == nil || index == state?.preset)
    }
}

/// While the pedal is written to, nothing else is on the page.
struct WorkView: View {
    @ObservedObject var link: PiLink

    var body: some View {
        VStack(spacing: 16) {
            ProgressView(value: link.work ?? 0).tint(Look.accent)
            Text(link.workInWords ?? "").multilineTextAlignment(.center).monospacedDigit()
        }
        .frame(maxWidth: 400).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.ground)
        .accessibilityElement(children: .combine)
    }
}

/// The line below a title that says how things are.
struct StatusLine: View {
    let words: String
    var isProblem = false

    var body: some View {
        if !words.isEmpty {
            Text(words).font(.subheadline).foregroundStyle(isProblem ? Look.danger : Look.muted).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BackupsPage: View {
    private struct Most: Decodable { var most: Int? }
    private struct Going: Decodable {
        var going: Int
        var until: String?
    }

    private struct Fewer: Identifiable {
        var most: Int
        var going: Int
        var text: String
        var id: Int { most }
    }

    @ObservedObject var link: PiLink
    @State private var all: [Backup]?
    @State private var hasFailed = false
    @State private var showsReplaced = false
    @State private var most: Int?
    @State private var canChooseMost = false
    @State private var fewer: Fewer?
    @State private var mayNotDelete = false

    private var backups: PedalState.Backups? { link.state?.backups }

    var body: some View {
        Group {
            if link.state?.backups?.restoring != nil { WorkView(link: link) } else { list }
        }
        .background(Look.ground).navigationTitle("Backups").navigationBarTitleDisplayMode(.inline)
        .task(id: [backups?.version ?? -1, link.isOnline ? 1 : 0]) { await look() }
        .asking(fewer.map { .init(title: "Keep only \($0.most) backups?", text: $0.text, no: "Cancel", yes: $0.going > 0 ? "Delete \($0.going)" : "Keep \($0.most)") }) { at in
            if at == 1, let fewer { keep(fewer.most) }
            fewer = nil
        }
    }

    private var status: (words: String, isProblem: Bool) {
        guard let backups else { return ("Backups need a real pedal.", false) }
        let when = { (at: Int) in Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .shortened) }
        let last = backups.latest.map { "Last backed up \(when($0))." } ?? "Nothing has been backed up yet."
        let same = backups.checked.flatMap { $0 > backups.latest ?? 0 ? "Nothing was new \(when($0))." : nil }
        let why = backups.stopped.map { "There has been no new one for days. \($0) Tap Full system backup to make one now." }
        return ([backups.problem, backups.restored, last, same, why].compactMap { $0 }.map(link.asOnPedal).joined(separator: " "),
                backups.problem != nil || backups.stopped != nil)
    }

    private var list: some View {
        List {
            Loose {
                StatusLine(words: status.words, isProblem: status.isProblem)
                if backups != nil {
                    VStack(spacing: 12) {
                        if let part = link.work {
                            ProgressView(value: part).tint(Look.accent)
                            Text(link.workInWords ?? "").font(.subheadline).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button("Full system backup") { link.order("back_up", ["full": true]) }.buttonStyle(BigButton(kind: .main))
                        Button("Back up presets") { link.order("back_up") }.buttonStyle(BigButton())
                    }
                    .disabled(link.work != nil || !link.isPedalThere)
                }
            }
            if canChooseMost, backups != nil {
                Section {
                    MenuRow(name: "Keep at most", choices: choices, value: Binding(get: { most }, set: { choose($0) })).rows()
                } footer: {
                    Text(mayNotDelete ? "The old ones stay on S3, because your Pi's key may not delete there. It needs permission to delete (s3:DeleteObject)."
                        : "When there are more, old ones go, also those you made yourself. The newest full one always stays.").foregroundStyle(Look.muted)
                }
            }
            if let all {
                let (replaced, own) = (all.filter(\.replaced), all.filter { !$0.replaced })
                ForEach(days(own), id: \.0) { day, backups in
                    Section { ForEach(backups) { row($0) } } header: { Text(day.formatted(date: .complete, time: .omitted)).padding(.top, 16) }.rows()
                }
                if !replaced.isEmpty {
                    Section {
                        DisclosureGroup("Replaced or deleted (\(replaced.count))", isExpanded: $showsReplaced) { ForEach(replaced) { row($0, withDay: true) } }
                    } footer: { Text("What a slot had before something else came in its place.").foregroundStyle(Look.muted) }
                        .rows()
                }
            } else if hasFailed { Loose { StatusLine(words: "The list could not be loaded. Open this page again.", isProblem: true) } }
            if backups != nil {
                Section {} footer: {
                    Text("Your Pi also makes one by itself each day, soon after the pedal is switched on and while nobody touches it. It keeps that one "
                        + "only if something is new, and for about a month. A full one adds the pedal's global settings, impulse responses and favorite blocks.")
                        .foregroundStyle(Look.muted)
                }
            }
        }
        .plainList().refreshable { await look() }
    }

    private func days(_ backups: [Backup]) -> [(Date, [Backup])] {
        Dictionary(grouping: backups) { Calendar.current.startOfDay(for: $0.date) }.map { ($0.key, $0.value) }.sorted { $0.0 > $1.0 }
    }

    private func row(_ backup: Backup, withDay: Bool = false) -> some View {
        NavigationLink(value: MorePage.backup(backup)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(withDay ? backup.when : backup.date.formatted(date: .omitted, time: .shortened))
                Text(link.asOnPedal(backup.inWords)).font(.subheadline).foregroundStyle(Look.muted)
            }
            .frame(minHeight: 52)
        }
    }

    private func look() async {
        guard link.isOnline else { return }
        struct Remote: Decodable { var mayNotDelete: Bool }
        async let (list, kept, remote) = (
            link.read([Backup].self, at: "/backups"), link.read(Most.self, at: "/most-backups"), link.read(Remote.self, at: "/remote")
        )
        let now = await (list, kept, remote)
        if let list = now.0 { all = list }
        hasFailed = now.0 == nil && link.state?.backups != nil
        (canChooseMost, most) = (now.1 != nil, now.1?.most)
        mayNotDelete = now.2?.mayNotDelete == true
    }

    private var choices: [(value: Int?, words: String)] {
        let usual: [Int?] = [nil, 5, 10, 20, 50]
        return (usual + (usual.contains(most) ? [] : [most])).map { ($0, $0.map { "\($0) backups" } ?? "All of them") }
    }

    /// Ask before old ones go, as nobody can bring them back.
    private func choose(_ wanted: Int?) {
        guard let wanted else { return keep(nil) }
        struct Remote: Decodable { var enabled: Bool }
        Task {
            // Another phone can have chosen something else since this page was opened.
            async let (kept, count, remote) = (
                link.read(Most.self, at: "/most-backups"), link.read(Going.self, at: "/most-backups/\(wanted)"), link.read(Remote.self, at: "/remote")
            )
            guard case let (now?, going?, s3?) = await (kept, count, remote) else { return link.say(PiLink.Told.lost) }
            let isMore = now.most.map { wanted >= $0 } ?? false
            if going.going == 0, !s3.enabled || isMore { return keep(wanted) }
            let day = going.until.flatMap(Self.day).map { ", up to \($0)" } ?? ""
            fewer = Fewer(most: wanted, going: going.going, text: [
                going.going > 0 ? "This deletes \(going.going == 1 ? "an old backup" : "\(going.going) old backups") from your Pi\(day)." : "Nothing is deleted from your Pi now.",
                s3.enabled ? "On S3 only \(wanted) stay, too." : nil,
                "From then on, each new backup pushes out an old one, also one you made yourself. Earlier versions of a preset that were only in it go too. This cannot be undone.",
            ].compactMap { $0 }.joined(separator: " "))
        }
    }

    /// The Pi's own day, as its folder has it. It comes without a time zone.
    static func day(_ written: String) -> String? {
        let parts = written.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))?
            .formatted(date: .abbreviated, time: .omitted)
    }

    private func keep(_ wanted: Int?) {
        Task {
            if let problem = await link.tell("/most-backups", ["most": wanted as Any? ?? NSNull()]).problem { link.say(problem) }
            await look()
        }
    }
}

/// What is in one backup, to put back some or all of it.
struct BackupPage: View {
    @ObservedObject var link: PiLink
    let backup: Backup
    @State private var stored: [StoredSlot]?
    @State private var hasFailed = false
    @State private var asked: Restoring?
    @Environment(\.dismiss) private var dismiss

    private var isLocked: Bool { link.state?.readOnly == true }

    var body: some View {
        List {
            if let stored { whole(stored) } else { Loose { StatusLine(words: hasFailed ? "It could not be loaded. Open it again." : "Loading…", isProblem: hasFailed) } }
        }
        .plainList().navigationTitle(backup.when)
        .task {
            stored = await link.read([StoredSlot].self, at: "/backups/\(backup.id)")
            hasFailed = stored == nil
        }
        .restoring($asked) { wanted in
            // Another phone, or the pedal itself, may have changed what is there.
            guard fixed(wanted) == wanted else { return link.say("Something has changed in the meantime, so nothing was restored. Try again.") }
            link.order("restore", [
                "backup": backup.id, "parts": wanted.parts, "index": wanted.index as Any? ?? NSNull(), "discard": wanted.discards,
            ])
            dismiss() // the page before shows how it goes
        }
    }

    private func fixed(_ wanted: Restoring) -> Restoring { wanted.fixed(link.state, link.presets) }

    @ViewBuilder
    private func whole(_ stored: [StoredSlot]) -> some View {
        let parts = Restoring.parts(of: backup, stored)
        // Unused slots that still are would only get in the way.
        let listed = stored.filter { slot in
            backup.replaced || !(slot.file == nil || !slot.hasSound && link.presets.first { $0.index == slot.index }?.unused == true)
        }
        if !isLocked, let all = Restoring.all(parts.map(\.restoring)) {
            Loose {
                Button(parts.count > 1 || stored.count == 1 ? "Restore all of it…" : "Restore all \(stored.count)…") { asked = fixed(all) }
                    .buttonStyle(BigButton(kind: .danger)).disabled(!canRestore)
            }
        }
        if parts.contains(where: { $0.restoring.parts != ["presets"] }) {
            Section("What is in it") {
                ForEach(parts, id: \.name) { part in
                    row(part.name, part.names.joined(separator: ", ")) { asked = fixed(part.restoring) }
                }
            }
            .rows()
        }
        if !listed.isEmpty {
            Section {
                ForEach(listed) { slot in
                    let now = link.presets.first { $0.index == slot.index }?.name
                    let (label, name) = (link.asOnPedal(slot.label), slot.file == nil ? "Empty" : slot.name)
                    row("\(label) \(name)", now.map { $0 == slot.name ? "" : "Now: \($0)" } ?? "") {
                        asked = fixed(Restoring(title: "Restore \(label)?", text: slot.file == nil ? "This empties \(label), which now has “\(now ?? "")”."
                            : "This puts “\(name)” in \(label), in place of “\(now ?? "")”.", index: slot.index))
                    }
                }
            } header: { Text("Presets") } footer: {
                if listed.count < stored.count {
                    Text("Not listed: \(Backup.count(stored.count - listed.count, "unused slot")). Restoring everything includes them.").foregroundStyle(Look.muted)
                }
            }
            .rows()
        }
    }

    private var canRestore: Bool { link.isPedalThere && !link.isLate && link.work == nil }

    private func row(_ name: String, _ below: String, _ onTap: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if !below.isEmpty { Text(below).font(.subheadline).foregroundStyle(Look.muted) }
            }
            .padding(.vertical, 4)
            Spacer(minLength: 0)
            if !isLocked { Button("Restore", action: onTap).buttonStyle(.borderless).frame(minHeight: 44).disabled(!canRestore).accessibilityLabel("Restore \(name)") }
        }
        .frame(minHeight: 44)
    }
}

extension View {
    /// Ask before something is put back.
    func restoring(_ asked: Binding<Restoring?>, _ onYes: @escaping (Restoring) -> Void) -> some View {
        asking(asked.wrappedValue.map { wanted in
            .init(title: wanted.title, text: "\(wanted.text) What is replaced is copied to your Pi first, so you can put it back from here."
                + (wanted.discards ? " Your unsaved changes will only be kept under Earlier versions." : ""), no: "Cancel", yes: "Restore")
        }) { at in
            let wanted = asked.wrappedValue
            asked.wrappedValue = nil
            if at == 1, let wanted { onYes(wanted) }
        }
    }
}

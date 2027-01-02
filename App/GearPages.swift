import SwiftUI

/// Every amp and effect that the pedal has, with what it imitates.
struct GearPage: View {
    @ObservedObject var model: LiveModel
    @AppStorage(Chosen.line6Names) private var asLine6 = false
    @State private var find = ""
    @State private var category: String?
    @State private var subtype: String?

    var body: some View {
        let all = GearBook.groups(model.gear, asLine6: asLine6)
        let inside = category.map { category in model.gear.filter { $0.category == category } } ?? model.gear
        let subtypes = category == nil ? [] : inside.flatMap(\.subtypes).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let groups = GearBook.groups(subtype.map { type in inside.filter { $0.subtypes.contains(type) } } ?? inside, find: find, asLine6: asLine6)
        List {
            Section {
                MenuRow(name: "Kind", choices: [(nil, "All")] + all.map { (Optional($0.category), "\($0.category) (\($0.gear.count))") }, value: Binding(
                    get: { category }, set: { (category, subtype) = ($0, nil) }
                ))
                if subtypes.count > 1 {
                    MenuRow(name: "Type", choices: [(nil, "All")] + subtypes.map { (Optional($0), $0) }, value: $subtype)
                }
            }
            .rows()
            ForEach(groups) { group in
                Section("\(group.category) (\(group.gear.count))") {
                    ForEach(group.gear) { gear in NavigationLink(value: MorePage.oneGear(gear.id)) { GearLine(link: model.link, gear: gear, asLine6: asLine6) } }
                }
                .rows()
            }
            if groups.isEmpty {
                Text(model.gear.isEmpty ? model.isOffline ? "The copy on this \(Look.device) has no list of the gear." : "Getting the list from your Pi…" : "Nothing matches.").foregroundStyle(Look.muted).listRowBackground(Color.clear)
            }
        }
        .plainList().navigationTitle("Gear")
        .searchable(text: $find, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find by name")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Names", selection: $asLine6) { Text("Names of the real gear").tag(false); Text("Line 6 names").tag(true) }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Which names")
            }
        }
        .task(id: model.link.isOnline) { await model.loadGear() }
    }
}

private struct GearLine: View {
    let link: PiLink
    let gear: Gear
    let asLine6: Bool

    var body: some View {
        HStack(spacing: 12) {
            PiPicture(link: link, name: gear.picture ?? gear.drawing, category: gear.kind).frame(width: 56, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(gear.title(asLine6: asLine6)).fontWeight(.semibold)
                if !asLine6, gear.basedOn != nil { Text("Helix: \(gear.name)").font(.footnote).foregroundStyle(Look.muted) }
            }
        }
        .frame(minHeight: 56).accessibilityElement(children: .combine)
    }
}

/// One of them: the real one, the presets that have it, and its knobs.
struct OneGearPage: View {
    struct About: Decodable, Equatable {
        struct Story: Decodable, Equatable {
            var about: String
            var users: [String]?
            var videos: [String]?
        }

        struct Option: Decodable, Equatable {
            var name: String
            var note: String?
            var `default`: String
            var range: [String]?
            var choices: [String]
        }

        var about: Story?
        var options: [Option]
    }

    struct Used: Decodable, Equatable {
        var slots: [Int]
        /// How many the Pi has not read yet.
        var unknown: Int
    }

    private static let microphone = "Microphone"
    @ObservedObject var model: LiveModel
    @ObservedObject var photos: Photos
    let id: String
    /// Somebody wants to play this slot.
    let onPlay: (Int) -> Void
    @AppStorage(Chosen.line6Names) private var asLine6 = false
    @State private var about: About?
    @State private var used: Used?
    @State private var hasFailed = false

    private var gear: Gear? { model.gear.first { $0.id == id } }
    private var isMicrophone: Bool { gear?.category == Self.microphone }

    var body: some View {
        List {
            if let gear { whole(gear) } else { Text("This is no longer in the list.").foregroundStyle(Look.muted).listRowBackground(Color.clear) }
        }
        .plainList().navigationTitle(gear?.title(asLine6: asLine6) ?? "Gear")
        .task(id: model.link.isOnline) { await look() }
    }

    @ViewBuilder
    private func whole(_ gear: Gear) -> some View {
        let photo = photos.all.first { $0.file == gear.picture }
        Section {
            VStack(alignment: .leading, spacing: 8) {
                PiPicture(link: model.link, name: gear.picture ?? gear.drawing, category: gear.kind).frame(maxWidth: .infinity).frame(height: 200)
                if let photo, !asLine6 {
                    Text([photo.shows.map { "Shown: \($0)." }, photo.credit].compactMap { $0 }.joined(separator: " ")).font(.footnote).foregroundStyle(Look.muted)
                }
                Text(gear.title(asLine6: asLine6)).font(.title.bold())
                Text([gear.category, gear.subtypes.joined(separator: ", "), asLine6 || gear.basedOn == nil ? "" : "Helix: \(gear.name)"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Look.muted)
                if let cab = asLine6 ? gear.cabName : gear.cab { Text("Matching cab: \(cab)").font(.subheadline) }
            }
            .padding(.vertical, 8)
        }
        .listRowBackground(Look.raised)
        if isMicrophone {
            Text("To use it, open a cab on the Live page and choose it under Mic.").listRowBackground(Look.raised)
        } else {
            Section("In your presets") { inPresets }.listRowBackground(Look.raised)
        }
        // It is about the real one, so it does not go with Line 6's names.
        if let story = about?.about, !asLine6 {
            Section("The real one") {
                Text(story.about)
                if let users = story.users, !users.isEmpty { Text("**Notable users:** \(users.joined(separator: ", "))") }
                ForEach(story.videos ?? [], id: \.self) { video in
                    if let url = Self.video(video) { Link("Watch a video on YouTube", destination: url) }
                }
            }
            .listRowBackground(Look.raised)
        }
        if let about, !isMicrophone, !about.options.isEmpty {
            Section {
                ForEach(about.options, id: \.name) { option in
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(option.name, value: option.default)
                        if let note = option.note, !asLine6 { Text(note).font(.subheadline).foregroundStyle(Look.muted) }
                        Text(option.range.map { $0.joined(separator: " to ") } ?? option.choices.joined(separator: ", ")).font(.footnote).foregroundStyle(Look.muted)
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("Knobs") } footer: { Text("The value on the right is where each one starts.").foregroundStyle(Look.muted) }
                .listRowBackground(Look.raised)
        }
        if hasFailed { Text("Not all of it could be loaded. Open this page again.").foregroundStyle(Look.danger).listRowBackground(Color.clear) }
    }

    /// Only what can be the name of a video, as it goes into an address.
    static func video(_ id: String) -> URL? {
        id.wholeMatch(of: /[\w\-]{1,20}/) == nil ? nil : URL(string: "https://www.youtube.com/watch?v=\(id)")
    }

    @ViewBuilder
    private var inPresets: some View {
        let slots = model.link.presets.filter { used?.slots.contains($0.index) == true }
        ForEach(slots, id: \.index) { preset in
            Button { onPlay(preset.index) } label: {
                LabeledContent { Text("Play").foregroundStyle(Look.accent) } label: { Text("\(model.label(preset)) \(preset.name)").foregroundStyle(Look.text) }
            }
            .disabled(!model.isThere || model.isReadOnly)
        }
        if let used {
            if used.unknown > 0 { Text("Still looking through \(used.unknown) \(used.unknown == 1 ? "preset" : "presets")…").foregroundStyle(Look.muted) }
            else if slots.isEmpty { Text("None of them has it as it is saved.").foregroundStyle(Look.muted) }
        } else { Text(model.isOffline ? "With your pedal connected, this says which of them have it." : "Looking…").foregroundStyle(Look.muted) }
    }

    private func look() async {
        guard model.link.isOnline else { return }
        async let story = model.link.read(About.self, at: "/models/\(id)")
        if !isMicrophone, !model.isOffline {
            repeat {
                guard let found = await model.link.read(Used.self, at: "/models/\(id)/presets") else { break }
                used = found
                if found.unknown > 0 { try? await Task.sleep(for: .milliseconds(1500)) }
            } while used?.unknown ?? 0 > 0 && !Task.isCancelled
        }
        about = await story ?? about
        hasFailed = about == nil || used == nil && !isMicrophone && !model.isOffline
    }
}

/// Who took the photos. An app that shows them has to say so.
struct Photo: Decodable, Equatable, Identifiable {
    var file: String
    var gear: [String]
    var title: String
    var author: String
    var license: String
    var licenseUrl: String?
    var source: String
    var changes: String
    /// What is in it, if that is not quite the real one.
    var shows: String?
    var id: String { file }
    var credit: String { "Photo: \(author), \(license)." }

    /// Only an address of a website is opened.
    static func link(_ address: String?) -> URL? { address.flatMap(URL.init(string:)).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }
}

@MainActor
final class Photos: ObservableObject {
    @Published private(set) var all: [Photo] = []

    func load(_ link: PiLink) async {
        guard all.isEmpty, link.isOnline, let now = await link.read([Photo].self, at: "/photos") else { return }
        all = now
    }
}

struct CreditsPage: View {
    @ObservedObject var photos: Photos
    @ObservedObject var link: PiLink

    var body: some View {
        List(photos.all) { photo in
            VStack(alignment: .leading, spacing: 4) {
                Text(photo.gear.joined(separator: ", ")).fontWeight(.semibold)
                Text("“\(photo.title)” by \(photo.author). \(photo.changes.prefix(1).uppercased() + photo.changes.dropFirst()).").font(.subheadline).foregroundStyle(Look.muted)
                HStack(spacing: 24) {
                    if let url = Photo.link(photo.source) { Link("Source", destination: url).frame(minHeight: 44) }
                    if let url = Photo.link(photo.licenseUrl) { Link(photo.license, destination: url).frame(minHeight: 44) } else { Text(photo.license) }
                }
                .font(.subheadline).buttonStyle(.borderless)
            }
            .listRowBackground(Look.raised)
        }
        .plainList().navigationTitle("Photo credits")
        .overlay { if photos.all.isEmpty { Text("There are no photos.").foregroundStyle(Look.muted) } }
        .task(id: link.isOnline) { await photos.load(link) }
    }
}

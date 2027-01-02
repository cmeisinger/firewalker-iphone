import SwiftUI

/// The pages under More. They can open one another.
enum MorePage: Hashable {
    case ideas, tracks, setlists, setlist(Int), gear, oneGear(String), credits
    case backups, backup(Backup), files, device, responses, firmware
    case wifi, remote, updates, usage, look, bar, about
}

/// Everything that is not in the bar by itself. On an iPad the list stays at the left.
struct MoreView: View {
    @ObservedObject var model: PagesModel
    let place: Bar.Place
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height

    private var path: Binding<[MorePage]> { Binding(get: { model.paths[place] ?? [] }, set: { model.paths[place] = $0 }) }
    private var hasPlay: Bool { place == .more }

    var body: some View {
        if width == .regular, height == .regular {
            let first: MorePage = hasPlay ? .ideas : .look
            let chosen = path.wrappedValue.first ?? first
            HStack(spacing: 0) {
                NavigationStack {
                    MoreList(model: model, hasPlay: hasPlay, chosen: chosen) { path.wrappedValue = [$0] }.navigationTitle(place.words).environment(\.isFirstPage, true)
                }
                .frame(width: 320)
                Look.line.frame(width: 1).ignoresSafeArea()
                NavigationStack(path: Binding(get: { Array(path.wrappedValue.dropFirst()) }, set: { path.wrappedValue = [chosen] + $0 })) {
                    OneMorePage(model: model, page: chosen, place: place).navigationDestination(for: MorePage.self) { OneMorePage(model: model, page: $0, place: place) }
                }
                .id(chosen)
            }
        } else {
            NavigationStack(path: path) {
                MoreList(model: model, hasPlay: hasPlay, chosen: nil) { path.wrappedValue = [$0] }.navigationTitle(place.words).environment(\.isFirstPage, true)
                    .navigationDestination(for: MorePage.self) { OneMorePage(model: model, page: $0, place: place) }
            }
        }
    }
}

/// A page with a place of its own in the bar, and what it opens.
struct RootPage: View {
    @ObservedObject var model: PagesModel
    let page: MorePage
    let place: Bar.Place

    var body: some View {
        NavigationStack(path: Binding(get: { model.paths[place] ?? [] }, set: { model.paths[place] = $0 })) {
            OneMorePage(model: model, page: page, place: place).environment(\.isFirstPage, true).navigationDestination(for: MorePage.self) { OneMorePage(model: model, page: $0, place: place) }
        }
    }
}

struct OneMorePage: View {
    @ObservedObject var model: PagesModel
    let page: MorePage
    let place: Bar.Place

    var body: some View {
        let (link, live) = (model.link, model.live)
        Group {
            switch page {
            case .ideas: IdeasView(model: model.songs, onDownload: model.onDownload)
            case .tracks: TracksView(model: model.songs)
            case .setlists: SetlistsView(link: link, set: model.set) { model.paths[place, default: []].append(.setlist($0)) }
            case let .setlist(id): SetlistView(link: link, set: model.set, live: live, id: id) { model.go(.live) }
            case .gear: GearPage(model: live)
            case let .oneGear(id): OneGearPage(model: live, photos: model.photos, id: id) { slot in
                live.choose(slot)
                model.go(.live)
            }
            case .credits: CreditsPage(photos: model.photos, link: link)
            case .backups: BackupsPage(link: link)
            case let .backup(backup): BackupPage(link: link, backup: backup)
            case .files: FilesPage(link: link, live: live, onDownload: model.onDownload)
            case .device: DevicePage(link: link)
            case .responses: ResponsesPage(link: link)
            case .firmware: FirmwarePage(link: link)
            case .wifi: WifiPage(link: link)
            case .remote: RemotePage(model: model.remote, isEncrypted: model.isEncrypted)
            case .updates: UpdatesPage(model: model.updates)
            case .usage: UsagePage(link: link)
            case .look: LookPage()
            case .bar: BarPage()
            case .about: AboutView(pi: model.facts, isSheet: false)
            }
        }
        // The question about unsaved changes, where a preset can be loaded from.
        .asksToSave(live, page)
    }
}

private extension View {
    @ViewBuilder
    func asksToSave(_ live: LiveModel, _ page: MorePage) -> some View {
        switch page {
        case .oneGear, .setlist: modifier(AsksToSave(live: live))
        default: self
        }
    }
}

private struct AsksToSave: ViewModifier {
    @ObservedObject var live: LiveModel

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { live.asked }, set: { if $0 == nil { live.stay() } })) { SaveSheet(model: live, asked: $0) }
    }
}

// MARK: The list

private struct MoreList: View {
    @ObservedObject var model: PagesModel
    @ObservedObject private var link: PiLink
    @ObservedObject private var updates: UpdateModel
    @ObservedObject private var remote: RemoteModel
    let hasPlay: Bool
    /// The one that is open beside the list.
    let chosen: MorePage?
    let onOpen: (MorePage) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: PagesModel, hasPlay: Bool, chosen: MorePage?, onOpen: @escaping (MorePage) -> Void) {
        (self.model, link, updates, remote, self.hasPlay, self.chosen, self.onOpen) = (model, model.link, model.updates, model.remote, hasPlay, chosen, onOpen)
    }

    var body: some View {
        List {
            Section {
                Button { model.toStart() } label: {
                    HStack(spacing: 10) {
                        Circle().fill(link.isPedalThere ? Look.good : Look.danger).frame(width: 12, height: 12).accessibilityHidden(true)
                        Text(PiLink.inWords(link.state, isOnline: link.isOnline)).foregroundStyle(Look.text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        chevron
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint("Opens the start page")
            }
            .rows()
            TroubleCard(trouble: model.trouble, isReadOnly: link.state?.readOnly == true) { onOpen(.remote) }
            if hasPlay {
                Loose {
                    Text("Play").font(.headline).foregroundStyle(Look.muted).padding(.leading, 20)
                    tiles
                }
            }
            group("Sounds") {
                row("Gear", "guitars", .gear)
                row("Backups", "clock.arrow.circlepath", .backups, backups.words, isProblem: backups.isProblem)
                row("Import and export", "square.and.arrow.up.on.square", .files)
            }
            group("Pedal") {
                row("Device settings", "dial.medium", .device)
                row("Impulse responses", "waveform", .responses, link.state?.responses.map { "\($0.count)" } ?? "")
                row("Firmware", "cpu", .firmware, link.state?.firmware ?? "")
            }
            group("Your Pi") {
                row("Wi-Fi", "wifi", .wifi)
                row("Copies on S3", "cloud", .remote, copies.words, isProblem: copies.isProblem)
                row("Updates", "arrow.down.circle", .updates, updates.now?.version ?? "", isNews: updates.now?.newest?.isNewer == true)
                row("Processor and memory", "chart.xyaxis.line", .usage)
            }
            group("This \(Look.device == "iPad" ? "iPad" : "iPhone")") {
                row("Look and screen", "textformat", .look)
                row("Lower bar", "dock.rectangle", .bar)
                row("Settings and privacy", "hand.raised", .about)
            }
        }
        .plainList()
        .task(id: link.isOnline) {
            guard link.isOnline else { return }
            await updates.look()
            await remote.look()
        }
    }

    private var chevron: some View { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.muted).accessibilityHidden(true) }

    private var backups: (words: String, isProblem: Bool) {
        guard let now = link.state?.backups else { return ("", false) }
        if now.stopped != nil { return ("Stopped", true) }
        let latest = now.latest.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        return (latest.map { Self.short($0) } ?? "None yet", false)
    }

    /// Short enough for one line beside the name.
    static func short(_ then: Date, now: Date = .now) -> String {
        now.timeIntervalSince(then) < 60 ? "Just now" : RelativeDateTimeFormatter.short.localizedString(for: then, relativeTo: now)
    }

    private var copies: (words: String, isProblem: Bool) {
        guard let now = remote.now, now.canCopy else { return ("", false) }
        return now.isStopped ? ("Stopped", true) : (now.enabled ? "On" : "Off", false)
    }

    private func group(_ name: String, @ViewBuilder _ rows: () -> some View) -> some View { Section { rows() } header: { Text(name).foregroundStyle(Look.muted) }.rows() }

    private func row(_ name: String, _ icon: String, _ page: MorePage, _ value: String = "", isProblem: Bool = false, isNews: Bool = false) -> some View {
        let isChosen = chosen == page
        return Button { onOpen(page) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(isChosen ? Look.accent : Look.muted).frame(width: 28).accessibilityHidden(true)
                Text(name).foregroundStyle(isChosen ? Look.accent : Look.text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !value.isEmpty { Text(value).lineLimit(textSize.isAccessibilitySize ? nil : 1).foregroundStyle(isProblem ? Look.danger : Look.muted).multilineTextAlignment(.trailing) }
                if isNews { Circle().fill(Look.accent).frame(width: 8, height: 8).accessibilityLabel("A newer version is there") }
                if chosen == nil { chevron }
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .listRowBackground(isChosen ? Look.lifted : Look.raised)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var tiles: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            ForEach([(MorePage.ideas, Bar.Place.ideas), (.tracks, .tracks), (.setlists, .setlists)], id: \.0) { page, place in
                Button { onOpen(page) } label: {
                    VStack(spacing: 8) {
                        Image(systemName: place.icon).font(.system(size: 28)).frame(height: 32)
                        Text(place.words).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(chosen == page ? Look.accent : Look.text).frame(maxWidth: .infinity, minHeight: 88).contentShape(.rect)
                    .background(chosen == page ? Look.lifted : Look.raised, in: .rect(cornerRadius: 16))
                }
                .accessibilityAddTraits(chosen == page ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
    }
}

private extension RelativeDateTimeFormatter {
    static let short = {
        let words = RelativeDateTimeFormatter()
        (words.unitsStyle, words.dateTimeStyle) = (.short, .named)
        return words
    }()
}

// MARK: This phone

/// How gear is called, and whether the screen stays on.
struct LookPage: View {
    @AppStorage(Chosen.line6Names) private var isLine6 = false
    @AppStorage(Chosen.staysAwake) private var staysAwake = true

    var body: some View {
        List {
            Section {
                Picker("Names of amps and effects", selection: $isLine6) {
                    Text("Names of the real gear").tag(false)
                    Text("Line 6 names").tag(true)
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Names of amps and effects") } footer: {
                Text(isLine6 ? "As on the pedal's own screen, with Line 6's drawings." : "What each model is based on, with photos of the real gear.").foregroundStyle(Look.muted)
            }
            .listRowBackground(Look.raised)
            Section {
                Toggle("Keep the screen on", isOn: $staysAwake)
            } footer: { Text("On Live, Tracks and Tuner, while the pedal is there.").foregroundStyle(Look.muted) }
                .listRowBackground(Look.raised)
            Section { NavigationLink("Photo credits", value: MorePage.credits) }.listRowBackground(Look.raised)
        }
        .plainList().navigationTitle("Look and screen")
    }
}

/// Which pages the bar at the bottom has.
struct BarPage: View {
    @AppStorage(Chosen.bar) private var kept: String?
    @State private var problem = ""

    var body: some View {
        let places = Shortcuts.read(kept)
        let isFull = places.count >= Shortcuts.most
        List {
            Section {
                ForEach(Shortcuts.all, id: \.self) { place in
                    let isOn = places.contains(place)
                    // With four on, a tap on another one says why it does not go on.
                    Toggle(isOn: Binding(get: { isOn }, set: { _ in change(places, place) })) {
                        Label { Text(place.words) } icon: { Image(systemName: place.icon).foregroundStyle(isOn ? Look.accent : Look.muted) }
                    }
                    .foregroundStyle(isOn || !isFull ? Look.text : Look.muted).frame(minHeight: 44)
                    .accessibilityHint(isOn || !isFull ? "" : Shortcuts.isFull)
                }
            } header: {
                Text("Choose up to four pages to open with one tap. With four on, switch one off to choose another. All pages stay under More.")
                    .textCase(nil).font(.subheadline).foregroundStyle(Look.muted).padding(.bottom, 8)
            } footer: { Text("This is for this \(Look.device) only.").foregroundStyle(Look.muted) }
                .rows()
        }
        .plainList().navigationTitle("Lower bar").notice(problem)
        .task(id: problem) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { problem = "" }
        }
    }

    private func change(_ places: [Bar.Place], _ place: Bar.Place) {
        guard let now = Shortcuts.changed(places, place) else { return problem = Shortcuts.isFull }
        problem = ""
        kept = Shortcuts.written(now)
    }
}

// MARK: Above the bar

/// What plays, what is recorded, and the song of a set list: on every page that does not show it itself.
struct Strips: View {
    /// Open the set list that is on.
    let onOpen: (Int) -> Void
    @ObservedObject var songs: SongsModel
    @ObservedObject var set: SetModel
    @ObservedObject var link: PiLink
    /// Ideas and Tracks have a player of their own, and Ideas and Live a button for recording.
    let hasPlayer: Bool
    let hasRecorder: Bool
    let hasSong: Bool

    var body: some View {
        VStack(spacing: 0) {
            if hasSong, let now = set.place(of: set.now) { song(now.list, now.at) }
            if hasRecorder, let recorder = link.recorder, recorder.isOn {
                strip {
                    Image(systemName: "circle.fill").font(.footnote).foregroundStyle(Look.danger).accessibilityHidden(true)
                    Text(recorder.seconds.map { "Recording \(clock(Double($0)))" } ?? "Recording").monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                    Button("Stop") { songs.live.record() }.fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).accessibilityLabel("Stop recording")
                }
            }
            if hasPlayer, let player = link.player, let id = player.id, player.playing || id == songs.paused, let name = name(of: id) {
                strip {
                    Image(systemName: "music.note").foregroundStyle(player.playing ? Look.accent : Look.muted).accessibilityHidden(true)
                    Text(name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if !player.playing {
                        Button { songs.forgetPaused() } label: { Image(systemName: "xmark").foregroundStyle(Look.muted).frame(width: 44, height: 44).contentShape(.rect) }
                            .accessibilityLabel("Hide \(name)")
                    }
                    // It goes on with the preset that plays, whichever that is now.
                    Button { player.playing ? songs.pause(id) : songs.toggle(id) } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("\(player.playing ? "Pause" : "Play") \(name)")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func name(of id: String) -> String? {
        link.tracks?.tracks.first { $0.id == id }?.name ?? link.ideas.first { $0.id == id }?.inFull
    }

    private func song(_ list: Setlist, _ at: Int) -> some View {
        let next = list.songs.indices.contains(at + 1) ? list.songs[at + 1] : nil
        return strip {
            Button { set.step(-1) } label: { Image(systemName: "chevron.left").frame(width: 56, height: 44).contentShape(.rect) }
                .disabled(at == 0).accessibilityLabel("Previous song")
            Button { onOpen(list.id) } label: { VStack(alignment: .leading, spacing: 0) {
                Text(set.name(of: list.songs[at])).fontWeight(.semibold).lineLimit(1)
                Text("\(at + 1) of \(list.songs.count)" + (next.map { " · Next: \(set.name(of: $0))" } ?? " · The last one")).font(.footnote).foregroundStyle(Look.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityHint("Opens the set list")
            Button { set.step(1) } label: { Image(systemName: "chevron.right").frame(width: 56, height: 44).contentShape(.rect) }
                .disabled(next == nil).accessibilityLabel("Next song")
        }
    }

    private func strip(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) { content() }.padding(.horizontal, 16).frame(minHeight: 48).frame(maxWidth: 720).frame(maxWidth: .infinity)
            .background(Look.lifted, ignoresSafeAreaEdges: .horizontal).overlay(alignment: .top) { Look.line.frame(height: 1) }
    }
}

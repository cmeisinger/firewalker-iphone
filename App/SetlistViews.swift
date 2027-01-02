import SwiftUI

/// Every set list, by name.
struct SetlistsView: View {
    @ObservedObject var link: PiLink
    @ObservedObject var set: SetModel
    let onOpen: (Int) -> Void
    @State private var isNaming = false
    @State private var name = ""
    /// The list that was asked for, to open it once it is there.
    @State private var awaited: String?

    private var lists: [Setlist] { link.setlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }

    var body: some View {
        List {
            Section {
                Button("New set list…") { (name, isNaming) = ("", true) }.buttonStyle(BigButton(kind: .main))
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(!link.isOnline)
            }
            Section {
                ForEach(lists) { list in
                    let isOn = set.place(of: set.now)?.list.id == list.id
                    NavigationLink(value: MorePage.setlist(list.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(list.name).fontWeight(.semibold)
                            Text((isOn ? "Playing · " : "") + (list.songs.count == 1 ? "1 song" : "\(list.songs.count) songs"))
                                .font(.subheadline).foregroundStyle(isOn ? Look.accent : Look.muted)
                        }
                        .frame(minHeight: 52)
                    }
                    .listRowBackground(Look.raised)
                }
            } footer: {
                if lists.isEmpty {
                    Text("No set lists yet. Make one, and add songs in the order you play them, each with its preset.").foregroundStyle(Look.muted)
                }
            }
        }
        .plainList().navigationTitle("Set lists")
        .alert("New set list", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { add() }
        }
        .onChange(of: link.setlists) { _, all in
            guard let awaited, let new = all.first(where: { $0.name == awaited }) else { return }
            self.awaited = nil
            onOpen(new.id)
        }
    }

    private func add() {
        let name = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        guard !name.isEmpty else { return }
        awaited = name
        Task {
            if let problem = await link.does("add_setlist", ["name": name]) {
                awaited = nil
                link.say(problem)
            }
        }
    }
}

extension PiLink {
    /// Send a command, and get what was wrong with it in words.
    func does(_ type: String, _ values: [String: Any] = [:]) async -> String? {
        switch await run(type, values) {
        case .accepted: nil
        case let .refused(words): words
        case .unknown: "The connection was lost, so nobody knows whether this was done. Have a look first."
        }
    }

    /// The same where nobody waits for it.
    func order(_ type: String, _ values: [String: Any] = [:]) {
        Task { if let problem = await does(type, values) { say(problem) } }
    }
}

/// The songs of one list. A tap plays from there.
struct SetlistView: View {
    @ObservedObject var link: PiLink
    @ObservedObject var set: SetModel
    @ObservedObject var live: LiveModel
    let id: Int
    /// The Live page should show what plays now.
    let onPlay: () -> Void
    @State private var editing = EditMode.inactive
    @State private var isAdding = false
    @State private var isNaming = false
    @State private var name = ""
    @State private var changing: Setlist.Song?
    @State private var removing: Setlist.Song?
    @State private var isDeleting = false
    /// The order that somebody has just made, until the Pi says the same.
    @State private var order: [Int]?
    @Environment(\.dismiss) private var dismiss

    private var list: Setlist? { link.setlists.first { $0.id == id } }
    private func songs(_ list: Setlist) -> [Setlist.Song] {
        guard let order, Set(order) == Set(list.songs.map(\.id)) else { return list.songs }
        return order.compactMap { id in list.songs.first { $0.id == id } }
    }

    var body: some View {
        Group {
            if let list { page(list) } else {
                Text("This set list is no longer there.").foregroundStyle(Look.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Look.ground)
        .onChange(of: link.setlists) { order = nil }
    }

    private func page(_ list: Setlist) -> some View {
        let on = set.place(of: set.now).flatMap { $0.list.id == id ? $0.at : nil }
        return List {
            Section {
                VStack(spacing: 12) {
                    Button("Add songs…") { isAdding = true }.buttonStyle(BigButton(kind: list.songs.isEmpty ? .main : .second))
                    if on != nil { Button("Stop playing this set list") { set.stop() }.buttonStyle(BigButton()) }
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                ForEach(Array(songs(list).enumerated()), id: \.element.id) { at, song in row(song, at, isOn: on.map { list.songs[$0].id } == song.id, list) }
                    .onMove { from, to in move(list, from, to) }
                    .onDelete { at in removing = at.first.map { songs(list)[$0] } }
            } footer: {
                Text(list.songs.isEmpty ? "No songs yet. Add the first ones." : "Tap a song to play from there.").foregroundStyle(Look.muted)
            }
        }
        .plainList().navigationTitle(list.name).environment(\.editMode, $editing)
        .toolbar {
            if !list.songs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editing.isEditing ? "Done" : "Edit") { withAnimation { editing = editing.isEditing ? .inactive : .active } }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename…", systemImage: "pencil") { (name, isNaming) = (list.name, true) }
                    Button("Delete set list…", systemImage: "trash", role: .destructive) { isDeleting = true }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More for this set list")
            }
        }
        .sheet(isPresented: $isAdding) { AddSongs(link: link, live: live, list: list) }
        .sheet(item: $changing) { ChangeSong(link: link, live: live, list: id, song: $0) }
        .alert("Rename \(list.name)", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let new = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
                if !new.isEmpty, new != list.name { link.order("rename_setlist", ["id": id, "name": new]) }
            }
        }
        .alert("Delete \(list.name)?", isPresented: $isDeleting) {
            Button("Keep it", role: .cancel) {}
            Button("Delete", role: .destructive) {
                link.order("delete_setlist", ["id": id])
                dismiss()
            }
        } message: { Text("This deletes it on every phone. The presets in it stay as they are.") }
        .alert("Remove \(removing.map(set.name) ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { song in
            Button("Keep it", role: .cancel) {}
            Button("Remove", role: .destructive) { link.order("remove_song", ["setlist": id, "song": song.id]) }
        } message: { _ in Text("This removes it from \(list.name) on every phone. Its preset stays as it is.") }
    }

    private func row(_ song: Setlist.Song, _ at: Int, isOn: Bool, _ list: Setlist) -> some View {
        Button {
            set.play(song, of: list)
            onPlay()
        } label: {
            HStack(spacing: 16) {
                Text("\(at + 1)").font(.title2).monospacedDigit().foregroundStyle(Look.muted).frame(minWidth: 32, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(set.name(of: song)).fontWeight(.semibold)
                    if let preset = link.presets.first(where: { $0.index == song.preset }) {
                        Text("\(live.label(preset)) \(preset.name)").font(.subheadline).foregroundStyle(Look.muted)
                    }
                }
                Spacer(minLength: 0)
                if isOn { Text("Now").font(.subheadline.weight(.semibold)).foregroundStyle(Look.accent) }
            }
            .frame(minHeight: 64).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(editing.isEditing || !live.isThere || live.isReadOnly)
        .listRowBackground(Look.raised.overlay(alignment: .leading) { if isOn { Look.accent.frame(width: 3) } })
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .contextMenu {
            Button("Change…", systemImage: "pencil") { changing = song }
            Button("Remove…", systemImage: "trash", role: .destructive) { removing = song }
        }
    }

    private func move(_ list: Setlist, _ from: IndexSet, _ to: Int) {
        guard let first = from.first else { return }
        var all = songs(list).map(\.id)
        let song = all[first]
        all.move(fromOffsets: from, toOffset: to)
        order = all
        Task {
            if let problem = await link.does("move_song", ["setlist": id, "song": song, "to": all.firstIndex(of: song) ?? 0]) {
                order = nil
                link.say(problem)
            }
        }
    }
}

/// The presets with a tick for each tap, in the order of the taps.
private struct AddSongs: View {
    @ObservedObject var link: PiLink
    let live: LiveModel
    let list: Setlist
    @State private var chosen: [Int] = []
    @State private var find = ""
    @State private var isSending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(link.presets.filter { !$0.unused && GearBook.has("\(live.label($0)) \($0.name)", find) }, id: \.index) { preset in
                let at = chosen.firstIndex(of: preset.index)
                Button {
                    if let at { chosen.remove(at: at) } else { chosen.append(preset.index) }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(live.label(preset)).font(.subheadline.weight(.semibold)).foregroundStyle(Look.muted)
                            Text(preset.name).fontWeight(.semibold)
                        }
                        Spacer(minLength: 0)
                        if let at {
                            Text("\(at + 1)").font(.subheadline.bold()).monospacedDigit().foregroundStyle(Look.onAccent).frame(minWidth: 28, minHeight: 28)
                                .background(Look.accent, in: .circle)
                        } else { Circle().strokeBorder(Look.line, lineWidth: 2).frame(width: 28, height: 28) }
                    }
                    .frame(minHeight: 52).contentShape(.rect)
                }
                .buttonStyle(.plain).listRowBackground(Look.raised)
                .accessibilityLabel("\(live.label(preset)) \(preset.name)").accessibilityValue(at.map { "Number \($0 + 1)" } ?? "")
                .accessibilityAddTraits(at == nil ? [] : .isSelected)
            }
            .plainList().searchable(text: $find, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find by name or slot")
            .navigationTitle("Add songs")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(chosen.isEmpty ? "Tap the presets in order" : chosen.count == 1 ? "Add 1 song" : "Add \(chosen.count) songs") { add() }
                    .buttonStyle(BigButton(kind: .main)).disabled(chosen.isEmpty || isSending).padding(16).frame(maxWidth: 640)
                    .frame(maxWidth: .infinity).background(Look.ground)
            }
        }
        .notice(link.message).page().presentationBackground(Look.ground).interactiveDismissDisabled(!chosen.isEmpty)
    }

    /// One after another, as they have to come in this order.
    private func add() {
        isSending = true
        Task {
            while let preset = chosen.first {
                if let problem = await link.does("add_song", ["setlist": list.id, "name": "", "preset": preset]) {
                    link.say(problem)
                    isSending = false
                    return
                }
                chosen.removeFirst()
            }
            dismiss()
        }
    }
}

/// What a song is called, and its preset.
private struct ChangeSong: View {
    @ObservedObject var link: PiLink
    let live: LiveModel
    let list: Int
    let song: Setlist.Song
    @State private var name: String
    @State private var preset: Int
    @Environment(\.dismiss) private var dismiss

    init(link: PiLink, live: LiveModel, list: Int, song: Setlist.Song) {
        (self.link, self.live, self.list, self.song) = (link, live, list, song)
        _name = State(initialValue: song.name)
        _preset = State(initialValue: song.preset)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text(link.presets.first { $0.index == preset }?.name ?? "")).autocorrectionDisabled()
                        .listRowBackground(Look.raised)
                } header: { Text("Name") } footer: { Text("Without one, it is called what its preset is called.").foregroundStyle(Look.muted) }
                Section {
                    Picker("Preset", selection: $preset) {
                        ForEach(link.presets.filter { !$0.unused || $0.index == song.preset }, id: \.index) { Text("\(live.label($0)) \($0.name)").tag($0.index) }
                    }
                    .pickerStyle(.navigationLink).listRowBackground(Look.raised)
                }
            }
            .plainList().navigationTitle("Song")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Keep") { keep() } }
            }
        }
        .page().presentationBackground(Look.ground)
    }

    private func keep() {
        let name = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        // What was not changed here may be another by now, such as after moving the preset.
        let now = link.setlists.first { $0.id == list }?.songs.first { $0.id == song.id } ?? song
        let wish = (name: name == song.name ? now.name : name, preset: preset == song.preset ? now.preset : preset)
        if wish.name != now.name || wish.preset != now.preset {
            link.order("change_song", ["setlist": list, "song": song.id, "name": wish.name, "preset": wish.preset])
        }
        dismiss()
    }
}

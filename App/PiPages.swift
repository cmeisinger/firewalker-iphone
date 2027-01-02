import Charts
import SwiftUI

// MARK: Wi-Fi

struct Wifi: Decodable, Equatable {
    struct Near: Decodable, Equatable, Identifiable {
        var name: String
        /// From 0 to 100.
        var signal: Int
        /// `open`, `password`, or `other` for one that the Pi cannot join.
        var lock: String
        var id: String { name }
        var inWords: String {
            "\(signal >= 60 ? "Strong" : signal >= 35 ? "Fair" : "Weak"), "
                + (["open": "open", "password": "needs a password"][lock] ?? "needs more than a password")
        }
    }

    /// `home` or `own`.
    var now: String?
    var home: String?
    /// `nil` if this Pi cannot change its Wi-Fi.
    var own: String?
    var busy: Bool
    var noHome: Bool
    var joined: String?
    var address: String?
    var failed: String?
    var near: [Near]
}

struct WifiPage: View {
    private static let itself = "http://10.73.71.1"

    private struct Asked: Identifiable {
        var title: String
        var text: String
        var yes: String
        var wish: [String: Any]
        var words: String
        var back: String
        var id: String { title }
    }

    @ObservedObject var link: PiLink
    @State private var wifi: Wifi?
    @State private var said = ""
    @State private var asked: Asked?
    @State private var joining: Wifi.Near?
    @State private var password = ""
    /// The Pi needs some seconds for what it was asked.
    @State private var quietUntil = Date.distantPast

    var body: some View {
        List {
            if let back = WayBack.now {
                Section("How to get back") { Text(back) }.listRowBackground(Look.raised)
            }
            StatusLine(words: words)
            if let wifi, let own = wifi.own {
                let names = ["home": wifi.home ?? "Home network", "own": own]
                Section {
                    network("home", names, "Your home network.")
                    network("own", names, "The Pi's own, for playing somewhere else.")
                }
                .disabled(wifi.busy).listRowBackground(Look.raised)
                if wifi.now == "own" { near(wifi, own) }
                Section {
                    step(1, "Switch the Pi on and wait about two minutes. You do not have to change anything here first.")
                    step(2, "Join \(own) in the Settings of your \(Look.device). Not in the list? Wait a minute. If it says that there is no internet, stay on it.")
                    step(3, "Open this app. If it does not find the Pi, type \(Self.itself).")
                } header: { Text("Playing somewhere else") } footer: {
                    Text("Back home, switch the Pi off and on. It looks for your home network first.").foregroundStyle(Look.muted)
                }
                .listRowBackground(Look.raised)
            }
        }
        .plainList().navigationTitle("Wi-Fi")
        .task {
            while !Task.isCancelled {
                if Date.now > quietUntil { await look() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .alert(asked?.title ?? "", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { asked in
            Button("Cancel", role: .cancel) {}
            Button(asked.yes) { tell(asked.wish, asked.words, asked.back) }
        } message: { Text($0.text) }
        .alert("Join \(joining?.name ?? "")?", isPresented: Binding(get: { joining != nil }, set: { if !$0 { (joining, password) = (nil, "") } }), presenting: joining) { network in
            if network.lock != "open" { SecureField("Password", text: $password) }
            Button("Cancel", role: .cancel) {}
            Button("Join") { join(network) }
        } message: { _ in Text("Your Pi keeps the password, so that it can join again.") }
    }

    private var words: String {
        if !said.isEmpty { return said }
        guard let wifi else { return "Looking…" }
        guard let own = wifi.own else { return "This only works on a Raspberry Pi that has its own Wi-Fi. The manual says how." }
        if wifi.busy { return "Your Pi is changing its Wi-Fi…" }
        if let failed = wifi.failed { return "Your Pi could not join \(failed). Check the password, or go closer." }
        if let joined = wifi.joined { return "Your Pi has joined \(joined)." + (wifi.address.map { " On that network, its address is http://\($0)" } ?? "") }
        let now = wifi.now.map { "Your Pi is on \($0 == "own" ? own : wifi.home ?? "your home network")." } ?? "Your Pi is not on a Wi-Fi network now."
        return wifi.noHome ? "\(wifi.home ?? "Your home network") was not found. \(now)" : now
    }

    private func look() async {
        if let now = await link.read(Wifi.self, at: "/wifi") {
            if Date.now > quietUntil { (wifi, said) = (now, "") }
            if !now.busy, now.own != nil { WayBack.keep(nil) }
        } else if said.isEmpty { said = "Your Pi does not answer. Trying again…" }
    }

    private func network(_ which: String, _ names: [String: String], _ about: String) -> some View {
        Button { ask(which, names) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(names[which] ?? "").foregroundStyle(Look.text)
                    Text(about).font(.subheadline).foregroundStyle(Look.muted)
                }
                Spacer(minLength: 0)
                if wifi?.now == which { Image(systemName: "checkmark").foregroundStyle(Look.accent) }
            }
            .frame(minHeight: 44)
        }
        .accessibilityAddTraits(wifi?.now == which ? .isSelected : [])
    }

    /// Changing cuts this phone off, so it says first how to get back.
    private func ask(_ which: String, _ names: [String: String]) {
        guard which != wifi?.now, let name = names[which], let own = names["own"] else { return }
        let back = "Your Pi changes to \(name). Join it in the Settings of your \(Look.device), then open this app again."
            + (which == "home" ? " If the Pi does not find it, join \(own) again." : " If the app does not find the Pi, type \(Self.itself).")
        asked = Asked(
            title: "Switch to \(name)?", text: "This \(Look.device) loses your Pi. Join \(name) in Settings, then open the app again."
                + (which == "own" ? " It has no internet, so choose to stay on it if you are asked."
                    : " If the Pi does not find it, its own Wi-Fi comes back after about a minute."),
            yes: "Switch", wish: ["to": which], words: back, back: back
        )
    }

    @ViewBuilder
    private func near(_ wifi: Wifi, _ own: String) -> some View {
        Section {
            ForEach(wifi.near) { network in
                Button { joining = network } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(network.name).foregroundStyle(Look.text)
                            Text(network.name == wifi.joined ? "Joined" : network.inWords).font(.subheadline).foregroundStyle(Look.muted)
                        }
                        Spacer(minLength: 0)
                        if network.lock != "open" { Image(systemName: "lock.fill").foregroundStyle(Look.muted) }
                        Image(systemName: "wifi", variableValue: Double(network.signal) / 100).foregroundStyle(Look.text)
                    }
                    .frame(minHeight: 44)
                }
                .disabled(network.lock == "other" || network.name == wifi.joined || wifi.busy)
            }
            Button(wifi.near.isEmpty ? "No network was found. Look again" : "Look again") { tell(["to": "look"], "Your Pi is looking for networks…") }
            if let joined = wifi.joined {
                Button("Leave \(joined)…", role: .destructive) {
                    asked = Asked(title: "Leave \(joined)?", text: "Your Pi forgets its password. A phone on that network loses the app, and has to join \(own).",
                                  yes: "Leave", wish: ["to": "leave"], words: "Your Pi is leaving it…", back: "Your Pi left \(joined). Join \(own) instead.")
                }
            }
        } header: { Text("Internet for your Pi") } footer: {
            Text("You can play without this. Your Pi can also join a network nearby. A \(Look.device) on the Pi's own Wi-Fi then gets the internet through it.")
                .foregroundStyle(Look.muted)
        }
        .listRowBackground(Look.raised)
    }

    private func join(_ network: Wifi.Near) {
        var wish: [String: Any] = ["to": "join", "name": network.name]
        if network.lock != "open" { wish["password"] = password }
        password = ""
        tell(wish, "Your Pi is joining \(network.name). This can take a minute.",
             "Your Pi is joining \(network.name). If it does not come back in a minute, join \(wifi?.own ?? "its own Wi-Fi") in the Settings of your "
                 + "\(Look.device). If the app does not find the Pi then, type \(Self.itself).")
    }

    private func tell(_ wish: [String: Any], _ words: String, _ back: String? = nil) {
        // It can be gone right after this, so the way back is kept before.
        WayBack.keep(back)
        Task {
            if case let .refused(problem) = await link.tell("/wifi", wish) {
                WayBack.keep(nil)
                return link.say(problem)
            }
            (said, quietUntil) = (words, .now + 6)
        }
    }

    private func step(_ number: Int, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").monospacedDigit().foregroundStyle(Look.muted)
            Text(words)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Copies on S3

struct Remote: Decodable, Equatable {
    var enabled: Bool
    var bucket: String
    var region: String
    var folder: String
    var hasKeys: Bool
    var keyId: String?
    var endpoint: String?
    var canCopy: Bool
    var hasSetup: Bool
    var leftOut: [String]
    var unread: [String]
    var copying: Bool
    var waiting: Int
    var copied: Int
    var last: Int?
    var problem: String?
    var stopped: Bool
    var restoring: Bool
    var restored: Int?
    var restoreProblem: String?

    /// It should copy, and something is in the way.
    var isStopped: Bool { canCopy && enabled && problem != nil }

    var inWords: String {
        if !canCopy { return "Your Pi has a pretend pedal, so it has nothing to copy." }
        if restoring { return "Restoring." }
        if !enabled { return "Off." }
        if copying { return waiting > 0 ? "Copying. \(Backup.count(waiting, "file")) to go." : "Looking for new files…" }
        if let problem { return "\(problem) It tries again every few minutes." }
        guard copied > 0, let last else { return "On. There is nothing to copy yet." }
        return "Up to date. \(Backup.count(copied, "file")) copied, the last on \(Date(timeIntervalSince1970: TimeInterval(last)).formatted(date: .abbreviated, time: .shortened))."
    }

    var restoredInWords: String {
        if restoring { return waiting > 0 ? "\(Backup.count(waiting, "file")) to go." : "Looking for what is missing…" }
        if let restoreProblem { return "\(restoreProblem) What had arrived by then is here." }
        return restored.map { $0 == 0 ? "Nothing was missing here." : "Brought back \(Backup.count($0, "file")). The backups are under Backups." } ?? ""
    }

    var leftOutInWords: String {
        [leftOut.isEmpty ? nil : "Not copied, as there seems to be a password or a key in \(Backup.count(leftOut.count, "file")): \(leftOut.joined(separator: ", ")).",
         unread.isEmpty ? nil : "Not copied, as your Pi cannot read \(Backup.count(unread.count, "file")): \(unread.joined(separator: ", "))."]
            .compactMap { $0 }.joined(separator: " ")
    }
}

/// How copying goes, for the pages about it.
@MainActor
final class RemoteModel: ObservableObject {
    let link: PiLink
    @Published private(set) var now: Remote?
    @Published private(set) var isSaving = false

    init(link: PiLink) { self.link = link }

    func look() async { if let new = await link.read(Remote.self, at: "/remote"), new != now { now = new } }

    /// Says whether it was taken.
    func tell(_ path: String, _ values: [String: Any]? = nil) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        switch await link.tell(path, values) {
        case let .done(data):
            if let new = PiLink.read(Remote.self, data) { now = new }
            return true
        case let other:
            link.say(other.problem ?? "")
            return false
        }
    }
}

struct RemotePage: View {
    private struct Most: Decodable { var most: Int? }

    @ObservedObject var model: RemoteModel
    /// Without `https`, everybody in the network can read a key that is typed here.
    let isEncrypted: Bool
    @State private var bucket = ""
    @State private var region = ""
    @State private var folder = ""
    @State private var isFilled = false
    @State private var fewer: (most: Int, wish: [String: Any])?
    @State private var keyID = ""
    @State private var secret = ""
    @State private var isForgetting = false

    private var isChanged: Bool { model.now.map { bare(bucket) != $0.bucket || region != $0.region || folder != $0.folder } ?? false }
    private func bare(_ bucket: String) -> String { bucket.replacingOccurrences(of: "arn:aws:s3:::", with: "").trimmingCharacters(in: .whitespaces) }

    var body: some View {
        List {
            if let now = model.now { whole(now) } else { StatusLine(words: "Looking…") }
        }
        .plainList().navigationTitle("Copies on S3")
        .toolbar { if isChanged { ToolbarItem(placement: .confirmationAction) { Button("Save") { save(model.now?.enabled == true) }.disabled(model.isSaving) } } }
        .task {
            while !Task.isCancelled {
                await model.look()
                if !isFilled, let now = model.now { (bucket, region, folder, isFilled) = (now.bucket, now.region, now.folder, true) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onDisappear { secret = "" }
        .alert("Delete older copies?", isPresented: Binding(get: { fewer != nil }, set: { if !$0 { fewer = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Save", role: .destructive) { if let wish = fewer?.wish { tell("/remote", wish) } }
        } message: {
            Text("Under Backups you chose to keep at most \(fewer?.most ?? 0). If your Pi has more copies in this folder on S3, the oldest are deleted there soon "
                + "after you save. This cannot be undone.")
        }
        .alert("Remove the key?", isPresented: $isForgetting) {
            Button("Keep it", role: .cancel) {}
            Button("Remove", role: .destructive) { tell("/remote/keys", ["id": "", "secret": ""]) }
        } message: { Text("Your Pi forgets it, and copies nothing until it has another one.") }
    }

    @ViewBuilder
    private func whole(_ now: Remote) -> some View {
        Section {
            StatusLine(words: now.inWords, isProblem: now.problem != nil)
            Button("Copy now") { tell("/remote/copy") }.buttonStyle(BigButton()).disabled(!now.canCopy || !now.enabled || now.copying || now.restoring || model.isSaving)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        Section {
            Toggle("Copy to S3", isOn: Binding(get: { now.enabled }, set: { save($0) })).disabled(!now.canCopy || model.isSaving)
        } footer: {
            Text("The backups, which have all presets, settings, impulse responses and favorite blocks. Also starred presets, notes, kept blocks, set lists, "
                + "tracks and the Pi's own setup, without ideas, keys, passwords or certificates. Nothing is deleted there, except old backups if you chose how many to keep."
                + (now.leftOutInWords.isEmpty ? "" : " \(now.leftOutInWords) All other files are copied as usual.")).foregroundStyle(Look.muted)
        }
        .listRowBackground(Look.raised)
        Section {
            field("Bucket", "my-pedal", $bucket)
            field("Region", "us-east-1", $region)
            field("Folder", "Whole bucket", $folder)
        } header: { Text("Where to") } footer: {
            Text("A bucket can also be its ARN, which is under Properties in Amazon's console." + (now.endpoint.map { " Files go to \($0)." } ?? "")).foregroundStyle(Look.muted)
        }
        .listRowBackground(Look.raised)
        Section {
            if !isEncrypted {
                Label("The connection to your Pi is not encrypted, so type a key only on a network you trust.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Look.danger)
            }
            field("Access key ID", "AKIA…", $keyID)
            LabeledContent("Secret") { SecureField("Secret access key", text: $secret).multilineTextAlignment(.trailing) }
            Button("Save key") {
                let wish = ["id": keyID.trimmingCharacters(in: .whitespaces), "secret": secret.trimmingCharacters(in: .whitespaces)]
                Task { if await model.tell("/remote/keys", wish) { (keyID, secret) = ("", "") } } // it has no business staying on the phone
            }
            .disabled(keyID.isEmpty || secret.isEmpty || !now.canCopy || model.isSaving)
            if now.keyId != nil { Button("Remove key…", role: .destructive) { isForgetting = true } }
        } header: { Text("Key") } footer: {
            Text((now.keyId.map { "Access key ID: \($0)." } ?? (now.hasKeys ? "Your Pi found a key on its own computer. One typed here goes first." : "Your Pi has no key yet."))
                + " It is kept on your Pi, and its secret is never shown again.").foregroundStyle(Look.muted)
        }
        .listRowBackground(Look.raised)
        Section {
            Button("Restore from S3") { tell("/remote/restore") }.disabled(!now.canCopy || now.bucket.isEmpty || !now.hasKeys || now.restoring || model.isSaving)
            if !now.restoredInWords.isEmpty { Text(now.restoredInWords).foregroundStyle(now.restoreProblem == nil ? Look.text : Look.danger) }
        } header: { Text("Restore") } footer: {
            Text("Brings back the backups and tracks that are missing here, and adds the starred presets, notes, kept blocks and set lists. Nothing here is replaced, "
                + "and nothing on the pedal changes." + (now.hasSetup ? " It does not set up the Pi. On a new one, run the installer first." : "")).foregroundStyle(Look.muted)
        }
        .listRowBackground(Look.raised)
    }

    private func field(_ name: String, _ example: String, _ value: Binding<String>) -> some View {
        LabeledContent(name) {
            TextField(name, text: value, prompt: Text(example).foregroundStyle(Look.muted)).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func tell(_ path: String, _ values: [String: Any]? = nil) { Task { _ = await model.tell(path, values) } }

    private func save(_ isOn: Bool) {
        let wish: [String: Any] = ["enabled": isOn, "bucket": bucket.trimmingCharacters(in: .whitespaces), "region": region, "folder": folder]
        Task {
            guard isOn else { return tell("/remote", wish) }
            guard let kept = await model.link.read(Most.self, at: "/most-backups") else { return model.link.say(PiLink.Told.lost) }
            let isSamePlace = model.now.map { $0.enabled && $0.bucket == bare(bucket) && $0.folder == folder } ?? false
            // Copies from earlier can be there, and nobody can bring them back.
            if let most = kept.most, !isSamePlace { fewer = (most, wish) } else { tell("/remote", wish) }
        }
    }
}

// MARK: Updates

struct PiUpdate: Decodable, Equatable {
    struct Newest: Decodable, Equatable {
        var version: String
        var notes: String
        var page: String
        var isNewer: Bool
    }

    struct Work: Decodable, Equatable {
        var state: String
        var version: String?
        var at: Int?
        var words: String?
    }

    struct Check: Decodable, Equatable {
        var at: Int
        var version: String?
        var files: Int?
        var published: String?
        var changed: [String]?
        var missing: [String]?
        var unknown: [String]?
        var rights: [String]?

        var found: [String] {
            (changed ?? []).map { "Changed: \($0)" } + (missing ?? []).map { "Missing: \($0)" } + (unknown ?? []).map { "Not from Firewalker: \($0)" }
                + (rights ?? []).map { "Others could change it: \($0)" }
        }

        var inWords: String {
            guard version != nil else { return "There is no list of what was installed. Install Firewalker again, then check." }
            let list = [
                "same": " The list of checksums is the published one.", "none": " No list was published for this version to compare with.",
                "other": " The list of checksums is not the published one, as with a version built between releases.",
                "unknown": " The published list of checksums could not be looked up.",
            ][published ?? ""] ?? ""
            let when = Date(timeIntervalSince1970: TimeInterval(at)).formatted(date: .abbreviated, time: .shortened)
            let what = found.isEmpty ? "all \(files ?? 0) files are as they were installed" : "\(found.count == 1 ? "1 thing is" : "\(found.count) things are") not as installed"
            return "\(when): \(what).\(list)"
        }
    }

    var version: String
    var build: String
    var canCheck: Bool
    var canInstall: Bool
    var newest: Newest?
    var work: Work?
    var check: Check?

    /// Without the signs that make headings and links on GitHub.
    static func plain(_ notes: String) -> String {
        notes.replacing(#/(?m)^#+\s*/#, with: "").replacing(#/\*\*|`/#, with: "").replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.output.1) }
            .replacing(#/(?m)^[-*] /#, with: "• ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class UpdateModel: ObservableObject {
    /// The Pi begins within seconds.
    private static let tooLate: TimeInterval = 60
    let link: PiLink
    @Published private(set) var now: PiUpdate?
    /// The version that somebody just asked for, until the Pi says how it goes.
    @Published private(set) var installing: String?
    @Published private(set) var notBegun: String?
    @Published private(set) var isLooking = false
    /// When the last check was, while somebody waits for another one.
    @Published private(set) var checkedBefore: Int?
    private var since = Date.distantPast

    init(link: PiLink) { self.link = link }

    var isWorking: Bool { installing != nil || now?.work?.state == "working" }
    var isChecking: Bool { checkedBefore != nil }

    func look() async {
        guard let new = await link.read(PiUpdate.self, at: "/update") else { return }
        if new != now { now = new }
        if let work = new.work, work.version == installing || work.version == notBegun { (installing, notBegun) = (nil, nil) }
        if installing != nil, Date.now.timeIntervalSince(since) > Self.tooLate { (notBegun, installing) = (installing, nil) }
        if let before = checkedBefore, new.check?.at ?? 0 != before { checkedBefore = nil }
    }

    func lookNow() {
        isLooking = true
        Task {
            if let problem = await link.tell("/update", ["to": "look"]).problem { link.say(problem) } else { await look() }
            isLooking = false
        }
    }

    func check() {
        checkedBefore = now?.check?.at ?? 0
        Task {
            if let problem = await link.tell("/update", ["to": "check"]).problem {
                checkedBefore = nil
                link.say(problem)
            }
        }
    }

    func install(_ version: String) {
        Task {
            if let problem = await link.tell("/update", ["to": "install", "version": version]).problem { return link.say(problem) }
            (installing, since, notBegun) = (version, .now, nil)
        }
    }

    var inWords: String {
        guard let now else { return "Looking…" }
        if isLooking { return "Looking on GitHub…" }
        if let notBegun {
            return "Your Pi did not begin to install version \(notBegun). Updates from the app may be switched off on the Pi. Installing a version by hand switches them on again."
        }
        if let words = now.work?.words { return words }
        if now.newest?.isNewer == true { return "Version \(now.newest?.version ?? "") is available." }
        if now.work?.state == "done", now.work?.version == now.version { return "Version \(now.version) is installed." }
        return now.newest == nil ? "" : "That is the newest version."
    }
}

struct UpdatesPage: View {
    @ObservedObject var model: UpdateModel
    @ObservedObject private var link: PiLink
    @State private var wanted: String?

    init(model: UpdateModel) { (self.model, link) = (model, model.link) }

    var body: some View {
        Group {
            if model.isWorking {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large)
                    Text("Your Pi is installing \(model.installing ?? model.now?.work?.version ?? "the new version"). It is back in a minute or two.").multilineTextAlignment(.center)
                }
                .padding(24).frame(maxWidth: 400).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { list }
        }
        .background(Look.ground).navigationTitle("Firewalker on your Pi").navigationBarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                await model.look()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .alert(wanted == model.now?.version ? "Install version \(wanted ?? "") again?" : "Install version \(wanted ?? "")?", isPresented: Binding(
            get: { wanted != nil }, set: { if !$0 { wanted = nil } }
        ), presenting: wanted) { version in
            Button("Cancel", role: .cancel) {}
            Button("Install") { model.install(version) }
        } message: { version in
            let now = model.now?.version ?? ""
            Text("Your Pi is gone for a minute or two, for everybody who uses it. Your presets and settings stay. If it does not start, "
                + (version == now ? "it says so here." : "version \(now) comes back.")
                + (link.state?.edited == true ? " Your unsaved changes to the preset that is playing may be lost. Save them first." : ""))
        }
    }

    private var list: some View {
        let now = model.now
        let isNews = now?.newest?.isNewer == true
        // What was found before the last installation says nothing about these files.
        let check = now?.work?.state == "done" && now?.work?.at ?? 0 > now?.check?.at ?? 0 ? nil : now?.check
        return List {
            Section {
                StatusLine(words: [now.map { "Your Pi has version \($0.version), build \($0.build)." } ?? "", model.inWords].filter { !$0.isEmpty }.joined(separator: " "),
                           isProblem: model.notBegun != nil || now?.work?.state == "failed")
                if let newest = now?.newest, isNews, now?.canInstall == true {
                    Button("Install \(newest.version)…") { wanted = newest.version }.buttonStyle(BigButton(kind: .main)).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Button("Check for updates") { model.lookNow() }.buttonStyle(BigButton()).disabled(model.isLooking || !link.isOnline)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            } footer: { Text("This app itself is updated on its own.").foregroundStyle(Look.muted) }
            if let newest = now?.newest {
                Section(isNews ? "New in \(newest.version)" : "About \(newest.version)") {
                    if isNews { Text(PiUpdate.plain(newest.notes)) }
                    if let url = Photo.link(newest.page) { Link("Read about it on GitHub", destination: url) }
                }
                .listRowBackground(Look.raised)
            }
            if now?.canCheck == true {
                Section {
                    Button(model.isChecking ? "Checking…" : "Check the files") { model.check() }.disabled(model.isChecking || !link.isOnline)
                    if !model.isChecking {
                        Text(check?.inWords ?? "Not checked yet.")
                        ForEach(check?.found.prefix(20) ?? [], id: \.self) { Text($0).font(.footnote).foregroundStyle(Look.danger) }
                        if let count = check?.found.count, count > 20 { Text("And \(count - 20) more").font(.footnote) }
                        // One built between releases can be newer than the newest release, which then is no repair for it.
                        if check?.found.isEmpty == false, now?.canInstall == true, let newest = now?.newest, newest.isNewer || newest.version == now?.version {
                            Button(newest.isNewer ? "Repair by installing version \(newest.version)…" : "Install version \(newest.version) again…") { wanted = newest.version }
                        }
                    }
                } header: { Text("Check the files") } footer: {
                    Text("Compares every file of Firewalker with the checksum it came with. This finds damage and updates that were cut off. It cannot rule out that "
                        + "somebody took over the Pi, as this page could then be wrong too.").foregroundStyle(Look.muted)
                }
                .listRowBackground(Look.raised)
            }
        }
        .plainList()
    }
}

// MARK: Processor and memory

/// How busy the Pi was. Each sample is a row of numbers, as `docs/api-addresses.md` of Firewalker says.
struct Usage: Decodable, Equatable {
    enum Span: String, CaseIterable, Identifiable {
        case hour = "Hour", day = "Day", week = "Week", month = "Month"
        var id: String { rawValue }
        /// The last hour comes with its day.
        var from: String { self == .hour ? "day" : rawValue.lowercased() }
        var length: Double { [.hour: 3600, .day: 86400, .week: 604_800, .month: 2_592_000][self]! }
        var step: Double { [.hour: 60, .day: 60, .week: 600, .month: 3600][self]! }
        var each: String { [.week: "10 minutes", .month: "hour"][self] ?? "minute" }
        var long: String { [.hour: "hour", .day: "24 hours", .week: "7 days", .month: "30 days"][self]! }
    }

    struct Point: Equatable, Identifiable {
        var ago: Double
        var value: Double
        /// It goes up where the Pi was off in between, so that no line is drawn over that.
        var piece: Int
        var id: Double { ago }
    }

    var cores: Int
    var memory: Double
    var withHelpers: Bool
    var now: [Double?]?
    var samples: [[Double?]]?

    /// One line: `place` is where the value is in a row.
    func points(_ place: Int, _ span: Span) -> [Point] {
        var (points, piece): ([Point], Int) = ([], 0)
        for sample in samples ?? [] where sample.indices.contains(place) {
            guard let ago = sample[0], let value = sample[place], ago <= span.length else { continue }
            if let last = points.last, last.ago - ago > 2.5 * span.step { piece += 1 }
            points.append(Point(ago: ago, value: value, piece: piece))
        }
        return points
    }
}

struct Resources: Decodable, Equatable {
    struct Clock: Decodable, Equatable { var now, limit, highest: Double }
    struct Memory: Decodable, Equatable { var used, spare, free, swapUsed, swap: Double }
    struct Room: Decodable, Equatable { var used, free: Double }
    struct Flow: Decodable, Equatable {
        var into, out, allIn, allOut: Double
        enum CodingKeys: String, CodingKey { case into = "in", out, allIn, allOut }
    }

    var cores: [Double]
    var clock: Clock?
    var lacksPower: Bool?
    var memory: Memory
    var room: Room?
    var disk: Flow?
    var network: Flow?
    var up: Int?
    var appUp: Int

    static func bytes(_ value: Double) -> String { Int64(min(max(value, 0), 1e18)).formatted(.byteCount(style: .memory)) }
    static func percent(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 1 : 0)))))%" }
    static func megabytes(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0...(value < 100 ? 1 : 0))))) MB" }

    /// Only what the computer tells.
    var facts: [(what: String, value: String)] {
        let flow = { (now: Double, all: Double) in "\(Self.bytes(now)) a second, \(Self.bytes(all)) in all" }
        let all: [(String, String?)] = [
            ("Each core", cores.map(Self.percent).joined(separator: ", ")), ("Speed", clock.map { "\(Int($0.now)) MHz" }),
            ("Speed limit", clock.map { "\(Int($0.limit)) of \(Int($0.highest)) MHz" }), ("Power", lacksPower.map { $0 ? "Too little" : "Enough" }),
            ("Memory in use", Self.megabytes(memory.used)), ("Memory to spare", Self.megabytes(memory.spare)), ("Memory free", Self.megabytes(memory.free)),
            ("Swap", memory.swap > 0 ? "\(Self.megabytes(memory.swapUsed)) of \(Self.megabytes(memory.swap))" : nil),
            ("Disk in use", room.map { Self.bytes($0.used) }), ("Disk free", room.map { Self.bytes($0.free) }),
            ("Read", disk.map { flow($0.into, $0.allIn) }), ("Written", disk.map { flow($0.out, $0.allOut) }),
            ("Received", network.map { flow($0.into, $0.allIn) }), ("Sent", network.map { flow($0.out, $0.allOut) }),
            ("Computer on for", up.map(PiLink.lengthInWords)), ("Firewalker on for", PiLink.lengthInWords(appUp)),
        ]
        return all.compactMap { what, value in value.map { (what, $0) } }
    }
}

struct UsagePage: View {
    @ObservedObject var link: PiLink
    @State private var span = Usage.Span.hour
    @State private var usage: Usage?
    /// What the last answer was for.
    @State private var shown = Usage.Span.hour
    @State private var resources: Resources?
    @State private var showsAll = false
    @State private var isLost = false

    var body: some View {
        List {
            Section {
                Picker("How far back", selection: $span) { ForEach(Usage.Span.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                StatusLine(words: words, isProblem: isLost)
            }
            if let usage, usage.samples?.isEmpty == false {
                Section("Processor") { UsageChart(usage: usage, span: shown, places: (app: 1, all: 2), unit: Resources.percent, top: nil) }.listRowBackground(Look.raised)
                Section("Memory") { UsageChart(usage: usage, span: shown, places: (app: 3, all: 4), unit: Resources.megabytes, top: usage.memory) }.listRowBackground(Look.raised)
                if !usage.points(5, shown).isEmpty {
                    Section("Temperature") { UsageChart(usage: usage, span: shown, places: (app: nil, all: 5), unit: Self.degrees, top: nil) }.listRowBackground(Look.raised)
                }
                Section {
                    DisclosureGroup("Everything about the computer", isExpanded: $showsAll) {
                        ForEach(resources?.facts ?? [], id: \.what) { LabeledContent($0.what, value: $0.value) }
                    }
                } footer: {
                    Text("Each value is the average of \(shown.each == "10 minutes" ? "10 minutes" : "one \(shown.each)"). "
                        + (usage.cores > 1 ? "100% means that all \(usage.cores) cores were busy." : "100% means that it was busy all the time.")
                        + (usage.withHelpers ? " Firewalker includes the programs that it starts, such as the one that plays the tracks." : "")).foregroundStyle(Look.muted)
                }
                .listRowBackground(Look.raised)
            }
        }
        .plainList().navigationTitle("Processor and memory")
        .task(id: span) {
            while !Task.isCancelled {
                let wanted = span
                let now = await link.read(Usage.self, at: "/usage/\(wanted.from)")
                if Task.isCancelled { return }
                isLost = now == nil
                if let now { (usage, shown) = (now, wanted) }
                if let now, now.samples == nil { return } // it never will
                try? await Task.sleep(for: .seconds(now == nil ? 3 : max(3, 61 - ((now?.now?.first ?? nil) ?? 0))))
            }
        }
        .task(id: showsAll) {
            while showsAll, !Task.isCancelled {
                if let now = await link.read(Resources.self, at: "/resources") { resources = now }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    static func degrees(_ celsius: Double) -> String { Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0)))) }

    private var words: String {
        if isLost { return "Your Pi does not answer. Trying again…" }
        guard let usage else { return "Looking…" }
        guard let samples = usage.samples else { return "This only works on a Raspberry Pi or another computer with Linux." }
        return samples.contains { $0.first.flatMap { $0 } ?? .infinity <= shown.length } ? ""
            : "Nothing was measured in the last \(shown.long). Firewalker has just started. The first values come in a minute."
    }
}

/// Firewalker in gold, and the whole computer in gray. Where a finger is, it says the values.
private struct UsageChart: View {
    let usage: Usage
    let span: Usage.Span
    let places: (app: Int?, all: Int)
    let unit: (Double) -> String
    let top: Double?
    @State private var at: Double?

    var body: some View {
        let app = places.app.map { usage.points($0, span) } ?? []
        let all = usage.points(places.all, span)
        let nearest = { (points: [Usage.Point]) in at.flatMap { at in points.min { abs($0.ago + at) < abs($1.ago + at) } } ?? points.last }
        let highest = max(top ?? 0, all.map(\.value).max() ?? 0, app.map(\.value).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                if let now = nearest(app) { value("Firewalker", unit(now.value), Look.accent) }
                if let now = nearest(all) { value(places.app == nil ? "" : "Computer", unit(now.value), Look.text) }
                Spacer(minLength: 0)
                Text(at == nil ? "Now" : when(nearest(all)?.ago ?? 0)).font(.footnote).foregroundStyle(Look.muted)
            }
            Chart {
                ForEach(all) { LineMark(x: .value("Time", -$0.ago), y: .value("Computer", $0.value), series: .value("Line", "all \($0.piece)")).foregroundStyle(Look.muted) }
                ForEach(app) { LineMark(x: .value("Time", -$0.ago), y: .value("Firewalker", $0.value), series: .value("Line", "app \($0.piece)")).foregroundStyle(Look.accent) }
                if let at { RuleMark(x: .value("Time", at)).foregroundStyle(Look.line) }
            }
            .chartXScale(domain: -span.length...0).chartYScale(domain: 0...highest).chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [0, highest]) { mark in
                AxisGridLine().foregroundStyle(Look.line)
                AxisValueLabel { if let value = mark.as(Double.self) { Text(unit(value)).foregroundStyle(Look.muted) } }
            } }
            .chartXSelection(value: $at).frame(height: 120)
            Text("Last \(span.long) · highest \(unit(all.map(\.value).max() ?? 0))").font(.footnote).foregroundStyle(Look.muted)
        }
        .padding(.vertical, 8).accessibilityElement(children: .combine)
    }

    private func value(_ name: String, _ words: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            if !name.isEmpty { Text(name).font(.subheadline).foregroundStyle(Look.muted) }
            Text(words).font(.headline).monospacedDigit().foregroundStyle(color)
        }
    }

    private func when(_ ago: Double) -> String {
        Date.now.addingTimeInterval(-ago).formatted(date: span == .hour || span == .day ? .omitted : .abbreviated, time: .shortened)
    }
}

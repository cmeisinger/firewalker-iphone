import SwiftUI

/// What the Pi knows by itself about the ideas on S3. This does not ask S3, so it is quick.
struct KnownCopies: Decodable, Equatable {
    var canLook: Bool
    /// The ids of the ideas that were copied, of those with only a part there, and of those on their way back.
    var whole: [String]
    var partly: [String]
    var coming: [String]
    var problem: String?
    /// New ones go there by themselves. `nil` from a Pi that does not say so yet.
    var isCopying: Bool?
    /// Somebody deleted their copies, so they are not copied again.
    var notCopied: [String]?
}

/// An idea that is on S3.
struct CopiedIdea: Decodable, Equatable, Identifiable {
    var id: String
    /// `nil` if the file that says so is missing there.
    var about: Idea?
    var hasSound: Bool
    var bytes: Double

    var title: String { about?.inFull ?? "Unknown idea" }

    /// What else there is to say about it. `isHere` says whether the Pi has it too.
    func inWords(isHere: Bool) -> String {
        [
            about.map { clock($0.seconds) } ?? "its name is missing", about?.preset, hasSound ? nil : "without its sound",
            Resources.megabytes(bytes / 1e6), isHere ? "also on your Pi" : "only on S3",
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The copies of the ideas on S3: what is there, what comes back, and what is deleted. The rules are those of Firewalker's
/// `web/app/s3-ideas.js`.
@MainActor
final class IdeaCopies: ObservableObject {
    /// What S3 has of one idea.
    struct There: Decodable, Equatable {
        var isThere: Bool
        var isWhole: Bool
    }

    /// What to ask before an idea goes from the Pi.
    struct Leaving: Equatable {
        var idea: Idea
        /// `nil` if S3 did not say.
        var there: There?
        var canLook: Bool

        var words: String {
            guard canLook else { return "It is deleted from your Pi, and cannot be brought back." }
            guard let there else { return "S3 did not say whether it has a copy. This deletes the idea from your Pi, and cannot be undone." }
            if there.isWhole { return "If the copy on S3 stays, you can bring the idea back from there. If both go, this cannot be undone." }
            if there.isThere { return "Only a part of it is on S3. Without the one on your Pi, you cannot get all of it back." }
            return "S3 has no copy of it. Both the sound and the guitar are deleted from your Pi. This cannot be undone."
        }

        /// Whether the question says that it can come back from S3.
        var canComeBack: Bool { canLook && there?.isWhole == true }
    }

    /// A question about deleting a copy, with what it said. Ideas have no backup, so that has to hold at the yes.
    struct Dropping: Equatable {
        var idea: CopiedIdea
        /// The Pi had it too when it was asked.
        var staysOnPi: Bool

        var words: String {
            staysOnPi ? "It stays on your Pi, and is not copied to S3 again."
                : "Your Pi does not have it, so this may be the last copy. This cannot be undone."
        }

        /// Why nothing is deleted after all. Without the connection, or while the Pi is silent, nobody knows what it still has.
        func problem(isHere: Bool, isOnline: Bool) -> String? {
            guard staysOnPi else { return nil }
            if !isOnline { return "The connection to your Pi was lost, so nothing was deleted. Try again." }
            return isHere ? nil : "Somebody deleted this idea from your Pi meanwhile, so nothing was deleted. Look again."
        }
    }

    let link: PiLink
    /// `nil` with a Pi that is too old to say.
    @Published private(set) var known: KnownCopies?
    /// What S3 has, once it has said so.
    @Published private(set) var found: [CopiedIdea]?
    @Published private(set) var problem: String?
    /// How it goes with those that come back.
    @Published private(set) var status = ""
    @Published var leaving: Leaving?
    private var wanted: Set<String> = []
    private var question = 0

    init(link: PiLink) { self.link = link }

    var canLook: Bool { known?.canLook == true }
    func isCopied(_ idea: Idea) -> Bool { known?.whole.contains(idea.id) == true }
    func isHere(_ id: String) -> Bool { link.ideas.contains { $0.id == id } }

    /// Where the copies of the ideas are.
    nonisolated static func inWords(_ ideas: [String], _ known: KnownCopies?) -> String {
        let count = ideas.filter { known?.whole.contains($0) == true }.count
        if count < ideas.count, known?.isCopying == true {
            let isLeftOut = ideas.contains { known?.notCopied?.contains($0) == true }
            return "New ideas are copied to S3 within a few minutes." + (isLeftOut ? " One that you deleted from S3 is not copied again." : "")
        }
        if count == 0 { return "Ideas are only on your Pi, with no other copy. Share the ones you want to keep." }
        if count == ideas.count { return "All ideas here have a copy on S3." }
        return "Ideas with a cloud have a copy on S3. The others are only on your Pi. Share the ones you want to keep."
    }

    /// Keep the marks up to date for as long as the page shows.
    func follow() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: known?.coming.isEmpty == false || !wanted.isEmpty ? .seconds(2) : .seconds(10))
        }
    }

    private func look() async {
        guard let new = await link.read(KnownCopies.self, at: "/remote/ideas/known") else { return }
        if new != known { known = new }
        if !new.coming.isEmpty {
            wanted.formUnion(new.coming)
            let count = new.coming.count
            status = "Copying \(count) idea\(count == 1 ? "" : "s") back to your Pi. This waits while something plays or is recorded."
        } else if !wanted.isEmpty {
            let isBack = wanted.allSatisfy(isHere)
            wanted = []
            // The Pi forgets what was to come if it starts again.
            status = new.problem.map { "An idea did not come back. \($0)" } ?? (isBack ? "Done. You can play and share what came back." : "An idea did not come back. Try again.")
        }
    }

    /// Ask S3 what is there. That can take some seconds.
    func list() async {
        struct All: Decodable { var ideas: [CopiedIdea] }
        let told = PiLink.told(await link.ask("/remote/ideas", patience: 1))
        if Task.isCancelled { return }
        problem = told.problem
        if case let .done(data) = told { found = PiLink.read(All.self, data)?.ideas ?? [] }
    }

    func bringBack(_ id: String) async {
        if let problem = await link.tell("/remote/ideas/restore", ["id": id]).problem { return link.say(problem) }
        wanted.insert(id)
        status = "Copying 1 idea back to your Pi. This waits while something plays or is recorded."
        await look()
    }

    func deleteCopy(_ asked: Dropping) async {
        if let problem = asked.problem(isHere: isHere(asked.idea.id), isOnline: link.isOnline && !link.isLate) { return link.say(problem) }
        if let problem = await link.tell("/remote/ideas/delete", ["id": asked.idea.id]).problem { return link.say(problem) }
        link.say("Deleted from S3.")
        await list()
        await look()
    }

    /// Find out what would be lost, and ask. What the Pi knows is not enough, as somebody can have deleted the copy at Amazon.
    func ask(toDelete idea: Idea) async {
        question += 1
        let turn = question
        guard canLook else { return leaving = .init(idea: idea, there: nil, canLook: false) }
        link.say("Checking whether S3 has a copy…")
        let there = await link.read(There.self, at: "/remote/ideas/\(idea.id)")
        if turn == question, isHere(idea.id) { leaving = .init(idea: idea, there: there, canLook: true) }
    }

    /// If the question said that it can come back from S3, the copy has to be there still.
    func deleteHere(_ leaving: Leaving, _ delete: (Idea) -> Void) async {
        if leaving.canComeBack {
            link.say("Checking whether S3 still has the copy…")
            guard let there = await link.read(There.self, at: "/remote/ideas/\(leaving.idea.id)") else {
                return link.say("S3 did not say whether it still has the copy, so nothing was deleted. Try again.")
            }
            guard there.isWhole else { return link.say("The copy on S3 is gone or not whole any more, so nothing was deleted. Look again.") }
        }
        delete(leaving.idea)
    }

    /// There first. If that goes wrong, it can be tried again from here.
    func deleteBoth(_ idea: Idea, _ delete: (Idea) -> Void) async {
        if let problem = await link.tell("/remote/ideas/delete", ["id": idea.id]).problem {
            return link.say("\(problem) The idea is still on your Pi.")
        }
        delete(idea)
    }
}

/// What is on S3, as the other half of the Ideas page.
struct CopiesList: View {
    @ObservedObject var copies: IdeaCopies
    @ObservedObject private var link: PiLink
    @State private var deleting: IdeaCopies.Dropping?

    init(copies: IdeaCopies) { (self.copies, link) = (copies, copies.link) }

    var body: some View {
        Group {
            Loose {
                StatusLine(words: copies.status)
                if let problem = copies.problem { StatusLine(words: problem, isProblem: true) }
                if let found = copies.found {
                    StatusLine(words: found.isEmpty ? "There are no ideas on S3 yet. While copying is on, your Pi copies new ones within a few minutes."
                        : "Bring an idea back to your Pi to play or share it.")
                } else if copies.problem == nil { StatusLine(words: "Looking on S3…") }
            }
            if let found = copies.found { ForEach(found) { row($0) } }
        }
        .task { await copies.list() }
        .alert(
            "Delete \(deleting?.idea.title ?? "") from S3?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { asked in
            Button("Keep it", role: .cancel) {}
            Button("Delete from S3", role: .destructive) { Task { await copies.deleteCopy(asked) } }
        } message: { asked in
            Text(asked.words)
        }
    }

    private func row(_ idea: CopiedIdea) -> some View {
        let isHere = copies.isHere(idea.id)
        let isComing = copies.known?.coming.contains(idea.id) == true
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.title)
                Text(idea.inWords(isHere: isHere)).font(.subheadline).monospacedDigit().foregroundStyle(Look.muted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if isComing { ProgressView().accessibilityLabel("Coming back") } else if idea.hasSound, !isHere { // nobody could play one without its sound
                Button("Bring back") { Task { await copies.bringBack(idea.id) } }.foregroundStyle(Look.accent).frame(minHeight: 44)
                    .accessibilityLabel("Bring back \(idea.title)")
            }
            Menu {
                Button("Delete from S3…", systemImage: "trash", role: .destructive) { deleting = .init(idea: idea, staysOnPi: isHere) }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("More for \(idea.title)")
        }
        .frame(minHeight: 52).buttonStyle(.plain).rows()
    }
}

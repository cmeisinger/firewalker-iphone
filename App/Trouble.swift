import Combine
import SwiftUI

/// What is wrong with the Pi while everything seems to work: files that were damaged, and backups or copies that stopped.
/// More has a dot then, and says what it is.
@MainActor
final class Trouble: ObservableObject {
    /// Files of the Pi that it could not read when it started, until somebody has seen that.
    @Published private(set) var damaged: [String] = []
    @Published private(set) var isAny = false
    private let link: PiLink
    private let remote: RemoteModel
    private var following: [AnyCancellable] = []

    init(link: PiLink, remote: RemoteModel) {
        (self.link, self.remote) = (link, remote)
        following = [
            // The Pi looks only when it starts, so once for each connection is enough.
            link.$isOnline.removeDuplicates().filter { $0 }.sink { [weak self] _ in Task { await self?.look() } },
            link.$state.map { $0?.backups?.stopped != nil }.removeDuplicates().combineLatest(remote.$now, $damaged).sink { [weak self] stopped, remote, damaged in
                let now = stopped || remote?.isStopped == true || !damaged.isEmpty
                if self?.isAny != now { self?.isAny = now }
            },
        ]
    }

    private func look() async {
        damaged = await link.read([String].self, at: "/damaged") ?? []
        await remote.look()
    }

    func seen() async {
        switch await link.tell("/damaged") {
        case .done: damaged = []
        case let other: link.say(other.problem ?? "")
        }
    }

    nonisolated private static let keptIn = [
        "favorites.json": "your favorites", "notes.json": "your notes", "blocks.json": "your kept blocks", "setlists.json": "your set lists",
        "tracks.json": "the list of tracks", "ideas.json": "the list of ideas", "remote-storage.json": "the choices for copies on S3",
        "s3-keys.json": "the S3 key", "passcode.txt": "the passcode",
    ]

    /// What is missing since then, and what to do about it. The rules are those of Firewalker's `web/app/damaged.js`.
    nonisolated static func inWords(_ damaged: [String]) -> String {
        let what = damaged.map { keptIn[$0] ?? $0 }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let (isKey, isList) = (damaged.contains("s3-keys.json"), hasList(damaged))
        var words = ["Your Pi could not read \(what) when it started. A power cut can cause that."]
        if damaged.contains("remote-storage.json") {
            words.append("Nothing is copied to S3 until you set that up again, with \(isKey ? "the key and " : "")the same bucket and folder.")
        } else if isKey { words.append("Nothing is copied to S3 until you type in the key again.") }
        if isList {
            words.append(isAboutS3(damaged) ? "After that, Restore from S3 on the same page brings back what was copied."
                : "If you copy to S3, Restore from S3 brings back what was copied. Otherwise add what is missing again.")
        }
        if damaged.contains("ideas.json") { words.append("Your ideas are still there.") }
        if damaged.contains("passcode.txt") { words.append("There is a new passcode, which every phone has to enter once.") }
        return words.joined(separator: " ")
    }

    private nonisolated static func hasList(_ damaged: [String]) -> Bool {
        ["favorites.json", "notes.json", "blocks.json", "setlists.json", "tracks.json"].contains(where: damaged.contains)
    }

    private nonisolated static func isAboutS3(_ damaged: [String]) -> Bool { damaged.contains("s3-keys.json") || damaged.contains("remote-storage.json") }

    /// Whether the page about S3 helps.
    nonisolated static func needsS3(_ damaged: [String]) -> Bool { isAboutS3(damaged) || hasList(damaged) }
}

/// The same at the top of the list under More.
struct TroubleCard: View {
    @ObservedObject var trouble: Trouble
    let isReadOnly: Bool
    let onOpenS3: () -> Void

    var body: some View {
        if !trouble.damaged.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label { Text(Trouble.inWords(trouble.damaged)).foregroundStyle(Look.text) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Look.danger)
                    }
                    if Trouble.needsS3(trouble.damaged) { Button("Open Copies on S3", action: onOpenS3).buttonStyle(BigButton(kind: .main)) }
                    if !isReadOnly { Button("I have seen this") { Task { await trouble.seen() } }.buttonStyle(BigButton()) }
                }
                .padding(.vertical, 8)
            }
            .listRowBackground(Look.raised)
        }
    }
}

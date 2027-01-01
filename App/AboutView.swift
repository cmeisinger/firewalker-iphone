import SwiftUI

/// What the app is, what to take care of, and its privacy, license and contact. It also shows without a Pi.
struct AboutView: View {
    /// The texts are copies of the files with these names in the project's own folder. A test compares them.
    enum Text: String, CaseIterable {
        case privacy = "PRIVACY", notice = "NOTICE", license = "LICENSE"

        var title: String {
            switch self {
            case .privacy: "Privacy"
            case .notice: "Notices"
            case .license: "License"
            }
        }

        var words: String {
            Bundle.main.url(forResource: rawValue, withExtension: "txt")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
    }

    static let independence = "Not made, endorsed or supported by Line 6 or Yamaha Guitar Group. Names of products belong to "
        + "their owners, and only say what the app works with or what a model is based on."
    private static let project = URL(string: "https://github.com/cmeisinger/firewalker-iphone")!
    /// What the Pi says of itself, if it is there.
    var pi: [(what: String, value: String)] = []
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        LockSwitch()
                    } footer: {
                        SwiftUI.Text("Before the app opens, and after 5 minutes in another app.")
                    }
                    Section("Before you play") {
                        ForEach(NoticeView.points) { SwiftUI.Text($0.words) }
                    }
                    if !pi.isEmpty {
                        Section("Your Pi") { ForEach(pi, id: \.what) { LabeledContent($0.what, value: $0.value) } }
                    }
                    Section {
                        ForEach(Text.allCases, id: \.self) { text in
                            NavigationLink(text.title) { TextView(text: text) }
                        }
                        Link("Help and questions", destination: Self.project.appending(path: "issues"))
                        Link("Source code", destination: Self.project)
                    } footer: {
                        SwiftUI.Text("Who made the photos of the gear is in the menu of the screens, under Settings, Photo credits.")
                    }
                    Section {
                        LabeledContent("Version", value: version)
                        SwiftUI.Text(Self.independence).font(.footnote).foregroundStyle(Look.muted)
                    }
                }
                .listRowBackground(Look.raised)
                .listRowSeparatorTint(Look.line)
            }
            .scrollContentBackground(.hidden)
            .background(Look.ground)
            .navigationTitle("Settings and privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .tint(Look.accent)
        .preferredColorScheme(.dark)
    }
}

/// One of the longer texts.
private struct TextView: View {
    let text: AboutView.Text

    /// The marks of Markdown in a line mean something, but those of a whole paragraph do not show here.
    private static func inWords(_ paragraph: String) -> AttributedString {
        (try? AttributedString(markdown: paragraph)) ?? AttributedString(paragraph)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if text == .privacy {
                    ForEach(Array(Self.parts(of: text.words).enumerated()), id: \.offset) { _, part in
                        if part.hasPrefix("#") {
                            SwiftUI.Text(part.drop { "# ".contains($0) }).font(.headline).accessibilityAddTraits(.isHeader)
                        } else {
                            SwiftUI.Text(Self.inWords(part))
                        }
                    }
                } else {
                    SwiftUI.Text(text.words).font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .textSelection(.enabled)
        }
        .background(Look.ground)
        .navigationTitle(text.title)
    }

    /// Paragraphs, headings and the points of lists, each in one line. The file breaks them to fit its width.
    static func parts(of text: String) -> [String] {
        var parts: [String] = []
        var isNew = true
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.isEmpty { isNew = true; continue }
            let isPoint = words.hasPrefix("- ")
            if isNew || isPoint { parts.append(isPoint ? "• " + words.dropFirst(2) : words) } else { parts[parts.count - 1] += " " + words }
            isNew = false
        }
        return parts
    }
}

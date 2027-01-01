import SwiftUI

/// What everybody has to know before the app changes a real pedal. It shows once, before the first connection.
struct NoticeView: View {
    struct Point: Identifiable {
        let title: String
        let icon: String
        let words: String
        var id: String { title }
    }

    static let points = [
        Point(title: "It changes your real pedal", icon: "exclamationmark.triangle", words: "What you change here changes your "
            + "real pedal. A mistake in this app or in Firewalker can lose sounds, or lock the pedal up until its power is "
            + "pulled. Make a full backup with HX Edit first."),
        Point(title: "Turn the volume down first", icon: "speaker.wave.3", words: "The volume can jump when you change presets, "
            + "blocks or knobs. Turn down your amp, speakers or headphones first."),
        Point(title: "Have a plan B on stage", icon: "music.mic", words: "Do not count on it on stage without another way to go "
            + "on playing."),
        Point(title: "Others on the network may listen in", icon: "wifi", words: "If your Pi's address does not begin with "
            + "https, others in the same network may be able to read what is sent, also the passcode."),
        Point(title: "No warranty", icon: "doc.text", words: "It comes without a warranty, and you use it at your own risk."),
    ]
    private static let kept = "noticeRead"
    /// Goes up if the points say something new that everybody has to read.
    private static let version = 1

    static var wasRead: Bool {
        #if DEBUG
            if let told = ProcessInfo.processInfo.environment["FIREWALKER_NOTICE"] { return told != "show" }
        #endif
        return UserDefaults.standard.integer(forKey: kept) >= version
    }

    let onRead: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Before you play").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                ForEach(Self.points) { point in
                    HStack(alignment: .top, spacing: 16) {
                        Image(systemName: point.icon).font(.title2).foregroundStyle(Look.accent).frame(width: 32)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(point.title).font(.headline)
                            Text(point.words).font(.subheadline).foregroundStyle(Look.muted)
                        }
                    }
                }
                Text(AboutView.independence).font(.footnote).foregroundStyle(Look.muted)
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        // Always in sight, however large the text is.
        .safeAreaInset(edge: .bottom) {
            Button("I understand") {
                UserDefaults.standard.set(Self.version, forKey: Self.kept)
                onRead()
            }
            .buttonStyle(BigButton(kind: .main))
            .frame(maxWidth: 480)
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(Look.ground)
        }
        .page()
    }
}

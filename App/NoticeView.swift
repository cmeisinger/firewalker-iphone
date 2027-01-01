import SwiftUI

/// What everybody has to know before the app changes a real pedal. It shows once, before the first connection.
struct NoticeView: View {
    static let points = [
        "What you change here changes your real pedal. A mistake in this app or in Firewalker can lose sounds, or lock the "
            + "pedal up until its power is pulled. Make a full backup with HX Edit first.",
        "The volume can jump when you change presets, blocks or knobs. Turn down your amp, speakers or headphones first.",
        "Do not count on it on stage without another way to go on playing.",
        "If your Pi's address does not begin with https, others in the same network may be able to read what is sent, "
            + "also the passcode.",
        "It comes without a warranty, and you use it at your own risk.",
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
            VStack(alignment: .leading, spacing: 16) {
                Text("Before you play").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                ForEach(Self.points, id: \.self) { Text($0) }
                Text(AboutView.independence).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        // Always in sight, however large the text is.
        .safeAreaInset(edge: .bottom) {
            Button {
                UserDefaults.standard.set(Self.version, forKey: Self.kept)
                onRead()
            } label: {
                Text("I understand").bold().foregroundStyle(Color("Ground")).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: 480)
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(Color("Ground"))
        }
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
    }
}

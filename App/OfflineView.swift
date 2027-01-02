import Combine
import SwiftUI

/// Without the pedal: the same Live and the same list of presets, for the copy on this phone.
@MainActor
final class OfflineModel: ObservableObject {
    /// How long to wait before the Pi is looked for again, in seconds. Somebody can be here for hours.
    private static let rest: TimeInterval = 30

    let link: OfflineLink
    let live: LiveModel
    /// Only to say that the pedal is there again. Nothing goes to it from here.
    private let watch: PiLink
    @Published var place = Bar.Place.live
    @Published private(set) var isPedalThere = false
    private var following: AnyCancellable?

    init(link: OfflineLink, watch: PiLink, asLine6: Bool) {
        (self.link, self.watch) = (link, watch)
        live = LiveModel(link: link)
        live.asLine6 = asLine6
        watch.longestWait = Self.rest
        // It tells before it changes.
        following = watch.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isPedalThere != self.watch.isPedalThere else { return }
                self.isPedalThere = self.watch.isPedalThere
            }
        }
    }

    func start() {
        link.start()
        watch.start()
    }

    func finish() {
        following = nil
        link.finish()
        watch.finish()
    }
}

struct OfflineView: View {
    @ObservedObject var model: OfflineModel
    let onLeave: () -> Void
    /// An iPhone on its side.
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(spacing: 0) {
            strip
            Barred(now: model.place, onTap: go) {
                switch model.place {
                case .presets:
                    LivePresetsView(link: model.link) { slot in
                        model.live.choose(slot)
                        model.place = .live
                    }
                case .tuner: needsPedal("The tuner needs the pedal.", "tuningfork")
                case .ideas: needsPedal("Your ideas are on your Pi, and recording needs the pedal.", "lightbulb")
                case .more: needsPedal("Tracks, set lists, gear and settings are on your Pi.", "ellipsis.circle")
                case .live, .start: LiveView(model: model.live) { if $0 == .presets { model.place = .presets } else { onLeave() } }
                }
            }
        }
        .page()
    }

    private func go(_ place: Bar.Place) { if place == .start { onLeave() } else { model.place = place } }

    private var words: String {
        model.isPedalThere ? "Offline · your pedal is here" : model.link.pedal.keeps ? "Offline · changes stay on this \(Look.device)"
            : model.link.pedal.isOwn ? "Offline · changes are not kept" : "Offline · examples, changes are not kept"
    }

    /// It always shows, so that nobody thinks the pedal hears this.
    private var strip: some View {
        HStack(spacing: 8) {
            Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone").foregroundStyle(Look.here).accessibilityHidden(true)
            Text(words).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
            Button("Leave", action: onLeave).fontWeight(.semibold).frame(minWidth: 44, minHeight: height == .compact ? 32 : 44)
                .accessibilityLabel("Leave Offline")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16)
        .background(Look.lifted, ignoresSafeAreaEdges: [.top, .horizontal])
        .overlay(alignment: .bottom) { Look.here.frame(height: 2) }
        .accessibilityElement(children: .contain).accessibilitySortPriority(1)
    }

    private func needsPedal(_ words: String, _ icon: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(Look.muted).accessibilityHidden(true)
            Text(words).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: 400).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What the app shows in place of the Pi's pages.
final class OfflineController: DarkController<OfflineView>, Closing {
    private let model: OfflineModel

    /// `nil` if the copy cannot be read.
    init?(address: PiAddress, copy: OfflineCopy, edits: OfflineEdits = OfflineEdits(), onLeave: @escaping () -> Void) {
        let marks = Marks.kept(for: copy.about.address)
        guard let link = OfflineLink(address: address, copy: copy, edits: edits, marks: marks) else { return nil }
        model = OfflineModel(link: link, watch: PiLink(address: address), asLine6: marks.asLine6)
        super.init(rootView: OfflineView(model: model, onLeave: onLeave))
        overrideUserInterfaceStyle = .dark // its questions too
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.start()
    }

    func finish() { model.finish() }
}

/// What has to let go of something before it goes away.
@MainActor
protocol Closing { func finish() }

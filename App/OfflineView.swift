import Combine
import SwiftUI

/// Without the pedal: the same Live and the same list of presets, for the copy on this phone.
@MainActor
final class OfflineModel: ObservableObject {
    /// How long to wait before the Pi is looked for again, in seconds. Somebody can be here for hours.
    private static let rest: TimeInterval = 30

    let link: OfflineLink
    let live: LiveModel
    /// Empty, as set lists are on the Pi.
    let set: SetModel
    /// Only to say that the pedal is there again. Nothing goes to it from here.
    private let watch: PiLink
    let photos = Photos()
    @Published var place = Bar.Place.live
    @Published private(set) var isPedalThere = false
    private var following: AnyCancellable?

    init(link: OfflineLink, watch: PiLink, asLine6: Bool) {
        (self.link, self.watch) = (link, watch)
        live = LiveModel(link: link)
        set = SetModel(live: live)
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
        #if DEBUG
            // Tests can look at it with the pedal away, though their Pi is there.
            if ProcessInfo.processInfo.environment["FIREWALKER_ALONE"] != nil { return }
        #endif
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
                case .gear: gear
                case .more:
                    needsPedal("Tracks, set lists and settings are on your Pi.", model.place.icon) {
                        Button("Read about the gear") { model.place = .gear }.buttonStyle(BigButton()).frame(width: 240)
                    }
                case .tracks, .setlists, .settings: needsPedal("This is on your Pi.", model.place.icon)
                case .live, .start: LiveView(model: model.live, set: model.set) { if $0 == .presets { model.place = .presets } else { onLeave() } }
                }
            }
        }
        .page()
    }

    private func go(_ place: Bar.Place) { if place == .start { onLeave() } else { model.place = place } }

    private var words: String {
        model.link.pedal.keeps ? "Offline · only on this \(Look.device)" : model.link.pedal.isOwn ? "Offline · changes are not kept" : "Offline · examples, changes are not kept"
    }

    /// It always shows, so that nobody thinks the pedal hears this.
    private var strip: some View {
        HStack(spacing: 8) {
            Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone").foregroundStyle(Look.here).accessibilityHidden(true)
            Text(words).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
            // It stays as high when the pedal comes, so that nothing below it moves.
            Button(action: onLeave) {
                Text(model.isPedalThere ? "Go to pedal" : "Leave").fontWeight(.semibold)
                    .foregroundStyle(model.isPedalThere ? Look.onAccent : Look.accent)
                    .padding(.horizontal, model.isPedalThere ? 12 : 0).frame(minWidth: 44, minHeight: 32)
                    .background(model.isPedalThere ? Look.accent : .clear, in: .capsule)
                    .frame(minHeight: height == .compact ? 32 : 44).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(model.isPedalThere ? "Go to pedal, leaves Offline" : "Leave Offline")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16)
        .background(Look.lifted, ignoresSafeAreaEdges: [.top, .horizontal])
        .overlay(alignment: .bottom) { Look.here.frame(height: 2).ignoresSafeArea(edges: .horizontal) }
        .onChange(of: model.isPedalThere) { if $1 { AccessibilityNotification.Announcement("Your pedal is here.").post() } }
        .accessibilityElement(children: .contain).accessibilitySortPriority(1)
    }

    /// The same pages as with the pedal, from the copy.
    private var gear: some View {
        NavigationStack {
            GearPage(model: model.live)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { model.place = .more } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Back to More")
                    }
                }
                .navigationDestination(for: MorePage.self) { page in
                if case let .oneGear(id) = page { OneGearPage(model: model.live, photos: model.photos, id: id) { _ in } }
            }
        }
        .task { await model.photos.load(model.link) }
    }

    private func needsPedal(_ words: String, _ icon: String, @ViewBuilder _ more: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(Look.muted).accessibilityHidden(true)
            Text(words).multilineTextAlignment(.center)
            more()
            // Its place stays free, so that the sentence does not move.
            Button("Go to pedal", action: onLeave).buttonStyle(BigButton()).frame(width: 240).opacity(model.isPedalThere ? 1 : 0).disabled(!model.isPedalThere)
                .accessibilityHidden(!model.isPedalThere)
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

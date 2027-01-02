import SwiftUI

/// The places of the app that somebody needs most, between the flame for the start page and the rest. They are at the bottom of every page, and at the right of an iPhone on its side.
struct Bar: View {
    enum Place: String, CaseIterable {
        case start, live, presets, tracks, tuner, ideas, setlists, gear, settings, more

        var words: String { self == .setlists ? "Set lists" : rawValue.capitalized }
        var icon: String {
            switch self {
            case .start: "flame" // the app's own picture is there
            case .live: "slider.vertical.3"
            case .presets: "list.bullet"
            case .tracks: "music.note"
            case .tuner: "tuningfork"
            case .ideas: "lightbulb"
            case .setlists: "music.note.list"
            case .gear: "guitars"
            case .settings: "gearshape"
            case .more: "ellipsis"
            }
        }
    }

    static let height: CGFloat = 56
    static let width: CGFloat = 72

    let now: Place
    var isUpright = false
    /// Something under More needs a look.
    var hasProblem = false
    let onTap: (Place) -> Void
    /// What somebody chose to have here.
    @AppStorage(Chosen.bar) private var kept: String?

    private var places: [Place] { [.start] + Shortcuts.read(kept) + [.more] }
    /// More is where a page is that has no place here any more.
    private var marked: Place { places.contains(now) ? now : .more }

    var body: some View {
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(places, id: \.self) { place in
                Button { onTap(place) } label: {
                    VStack(spacing: 2) {
                        if place == .start {
                            Image("Flame").resizable().scaledToFit().frame(width: 32, height: 32).clipShape(.rect(cornerRadius: 7))
                        } else {
                            Image(systemName: place.icon).font(.title3).frame(height: 24).overlay(alignment: .topTrailing) {
                                if place == .more, hasProblem { Circle().fill(Look.danger).frame(width: 9, height: 9).offset(x: 6, y: -1) }
                            }
                            Text(place.words).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(place == marked ? Look.accent : Look.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place == .start ? "Start page" : place.words)
                .accessibilityAddTraits(place == marked ? .isSelected : [])
                .accessibilityValue(place == .more && hasProblem ? "Something needs a look" : "")
            }
        }
        // It has to fit, however large the words are elsewhere.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(maxWidth: isUpright ? nil : 720)
        .frame(width: isUpright ? Self.width : nil, height: isUpright ? nil : Self.height)
        .frame(maxWidth: isUpright ? nil : .infinity)
        .background(Look.raised, ignoresSafeAreaEdges: isUpright ? [.trailing, .vertical] : [.bottom, .horizontal])
        .overlay(alignment: isUpright ? .leading : .top) {
            Look.line.frame(width: isUpright ? 1 : nil, height: isUpright ? nil : 1).ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
    }
}

/// A page with the bar in its place.
struct Barred<Content: View, Above: View>: View {
    let now: Bar.Place
    var hasProblem = false
    let onTap: (Bar.Place) -> Void
    @ViewBuilder let content: Content
    /// What is between the page and the bar.
    @ViewBuilder let above: Above
    /// An iPhone on its side.
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        let isLow = height == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                above
            }
            Bar(now: now, isUpright: isLow, hasProblem: hasProblem, onTap: onTap)
        }
        .background(Look.ground)
    }
}

extension Barred where Above == EmptyView {
    init(now: Bar.Place, onTap: @escaping (Bar.Place) -> Void, @ViewBuilder content: () -> Content) {
        self.init(now: now, hasProblem: false, onTap: onTap, content: content) { EmptyView() }
    }
}

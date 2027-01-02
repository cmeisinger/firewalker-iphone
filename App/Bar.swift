import SwiftUI

/// The four places of the app, at the bottom of every page, and at the right of an iPhone on its side.
struct Bar: View {
    enum Place: String, CaseIterable {
        case live, presets, tuner, more

        var words: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .live: "slider.vertical.3"
            case .presets: "list.bullet"
            case .tuner: "tuningfork"
            case .more: "ellipsis"
            }
        }
    }

    static let height: CGFloat = 56
    static let width: CGFloat = 72

    let now: Place
    var isUpright = false
    let onTap: (Place) -> Void

    var body: some View {
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(Place.allCases, id: \.self) { place in
                Button { onTap(place) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: place.icon).font(.title3).frame(height: 24)
                        Text(place.words).font(.caption)
                    }
                    .foregroundStyle(place == now ? Look.accent : Look.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(place == now ? .isSelected : [])
            }
        }
        // It has to fit, however large the words are elsewhere.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(maxWidth: isUpright ? nil : 600)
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
struct Barred<Content: View>: View {
    let now: Bar.Place
    let onTap: (Bar.Place) -> Void
    @ViewBuilder let content: Content
    /// An iPhone on its side.
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        let isLow = height == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Bar(now: now, isUpright: isLow, onTap: onTap)
        }
        .background(Look.ground)
    }
}

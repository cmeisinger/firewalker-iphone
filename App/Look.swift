import SwiftUI

/// The colors and shapes of the app's own pages. They are those of Firewalker's page, so that going from one to the other
/// does not look like another app.
enum Look {
    static let ground = Color("Ground")
    static let raised = Color(hex: 0x20252B) // cards, fields, and the bar at the bottom
    static let lifted = Color(hex: 0x2C333B) // buttons, also on cards
    static let line = Color(hex: 0x3B444E)
    static let text = Color(hex: 0xF1F3F5)
    static let muted = Color(hex: 0xA5AFBA)
    static let accent = Color(hex: 0xF2B84B)
    static let onAccent = Color(hex: 0x1D1503)
    static let danger = Color(hex: 0xFF8A7A)
    static let good = Color(hex: 0x5FC9B2)
    /// A block that is off, whatever kind it is. One that is on has the accent. Firewalker's web page has the same two.
    static let off = Color(hex: 0xB3261E)
    /// What is only on this phone.
    static let here = Color(hex: 0x7FB2F0)

    /// What somebody holds.
    @MainActor static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "phone" }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// A button as wide as its place. Only one on a page is the main one.
struct BigButton: ButtonStyle {
    enum Kind { case main, second, danger }

    var kind = Kind.second
    @Environment(\.isEnabled) private var isEnabled

    private var colors: (words: Color, ground: Color) {
        switch kind {
        case .main: (Look.onAccent, Look.accent)
        case .second: (Look.text, Look.lifted)
        case .danger: (Look.danger, Look.lifted)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let (words, ground) = isEnabled ? colors : (Look.muted, Look.raised)
        configuration.label
            .font(.body.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(words)
            .padding(.horizontal, 12).padding(.vertical, 8)
            // All of one height, as some change their kind, and those below must not move then.
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(ground, in: .rect(cornerRadius: 12))
            .overlay { if !isEnabled { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) } }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}

/// Only drawn again when its key is another one. Whatever the content shows or does has to be in the key.
struct Still<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
    nonisolated static func == (one: Self, other: Self) -> Bool { one.key == other.key }
}

extension View {
    /// What all of the app's pages have in common.
    func page() -> some View {
        background(Look.ground).tint(Look.accent).environment(\.colorScheme, .dark)
    }

    func card(outline: Color? = nil) -> some View {
        padding(16)
            .background(Look.raised, in: .rect(cornerRadius: 16))
            .overlay { if let outline { RoundedRectangle(cornerRadius: 16).strokeBorder(outline, lineWidth: 2) } }
    }

    /// A place to type in.
    func field() -> some View {
        padding(.horizontal, 16).frame(minHeight: 52).background(Look.raised, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
    }

    /// What went wrong, or well, for a few seconds.
    func notice(_ words: String, above bottom: CGFloat = 0, isWarning: Bool = true) -> some View {
        notice(words, above: bottom, isWarning: isWarning) { EmptyView() }
    }

    /// The same, with something else to show there, above it.
    func notice(_ words: String, above bottom: CGFloat = 0, isWarning: Bool = true, @ViewBuilder with other: () -> some View) -> some View {
        let other = other()
        return overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                other
                if !words.isEmpty {
                    Text(words).padding(16).background(Look.lifted, in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }
                        .allowsHitTesting(false) // what it covers still works
                }
            }
            .padding(.horizontal, 16).padding(.bottom, bottom + 16)
        }
        .onChange(of: words) { if !words.isEmpty { AccessibilityNotification.Announcement(words).post() } }
        .sensoryFeedback(.warning, trigger: words) { isWarning && $1 != $0 && !$1.isEmpty }
    }
}

/// A choice in a row, with its value at the right. Long values have two lines.
struct MenuRow<Value: Hashable>: View {
    let name: String
    let choices: [(value: Value, words: String)]
    @Binding var value: Value
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Very large, the value has lines of its own below the name, as it would be cut off beside it.
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            Text(name)
            if !isLarge { Spacer(minLength: 0) }
            Menu {
                Picker(name, selection: $value) { ForEach(choices, id: \.value) { Text($0.words).tag($0.value) } }
            } label: {
                HStack(spacing: 6) {
                    Text(choices.first { $0.value == value }?.words ?? "").multilineTextAlignment(isLarge ? .leading : .trailing).lineLimit(isLarge ? nil : 2)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(name).accessibilityValue(choices.first { $0.value == value }?.words ?? "")
        }
        .padding(.vertical, 4).frame(maxWidth: isLarge ? .infinity : nil, minHeight: 52, alignment: .leading)
    }
}

extension View {
    /// A sheet as large as iOS has on an iPad. Before iOS 18 it has the usual size.
    @ViewBuilder
    func largeSheet() -> some View {
        if #available(iOS 18, *) { presentationSizing(.page) } else { self }
    }
}

/// A page with its title and one column. On an iPad it is in the middle, and on its side the title is at the left.
struct Column<Head: View, Content: View>: View {
    /// On an iPhone on its side, the title goes to the left too. Not where somebody types, because of the keyboard.
    var hasHalvesOnPhone = false
    /// In the middle of an iPhone too, if nothing on the page grows.
    var isCentered = false
    @ViewBuilder let head: Head
    @ViewBuilder let content: Content
    /// The size without a keyboard. If the page moved to another middle when that goes, a button would move from under a
    /// finger.
    @State private var full = CGSize.zero
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Very large, the words below the buttons can grow. Around a middle, that would move the buttons.
        let isAtTop = textSize.isAccessibilitySize && !isCentered
        GeometryReader { space in
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let isLow = !isPad && space.size.width > space.size.height
            let hasHalves = isPad ? space.size.width >= 1100 : isLow && hasHalvesOnPhone // on its side
            ScrollView {
                Group {
                    if hasHalves {
                        HStack(alignment: isAtTop ? .top : .center, spacing: isPad ? 48 : 32) {
                            VStack(spacing: 16) { head }.frame(width: isPad ? 400 : 240)
                            VStack(spacing: 16) { content }.frame(maxWidth: 400)
                        }
                    } else {
                        VStack(spacing: 16) { head; content }.frame(maxWidth: 480)
                    }
                }
                .padding(.horizontal, isPad ? 24 : 16)
                .padding(.vertical, isLow ? 8 : 20)
                // On a phone it starts at the top, so that nothing moves if it grows.
                .frame(
                    maxWidth: .infinity, minHeight: isPad || isCentered || hasHalves ? max(full.height, space.size.height) : nil,
                    alignment: isAtTop ? .top : .center
                )
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: space.size, initial: true) { _, now in
                if now.width != full.width || now.height > full.height { full = now }
            }
        }
    }
}

/// The flame and the name of the app.
struct Brand: View {
    /// In one line, where there is more to show below.
    var isSmall = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let size: CGFloat = textSize.isAccessibilitySize ? 56 : isPad ? 120 : isSmall ? 72 : 112
        let layout = isSmall && !isPad ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            Image("Flame").resizable().scaledToFit().frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.19)).accessibilityHidden(true)
            Text("Firewalker").font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

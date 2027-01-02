import SwiftUI

/// A knob as a row. The whole row is the handle, and a tap on the value opens big buttons for fine steps.
struct KnobRow: View {
    let knob: Knob
    /// Where it shows, which can be ahead of the pedal.
    let value: Double
    let color: Color
    var movers: [Playing.Controller] = []
    var canTurn = true
    /// Only the pedal can turn it.
    var isLocked = false
    @Binding var fine: Int?
    let onTurn: (Double) -> Void
    /// Whether a finger is on it.
    var onHold: (Bool) -> Void = { _ in }

    @State private var from: Double?
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize

    /// How far a finger goes from one end to the other, at least.
    private static let reach: CGFloat = 240
    private var isFine: Bool { fine == knob.id && canTurn }
    private var isAtEnd: Bool { from != nil && (value <= knob.min || value >= knob.max) }

    var body: some View {
        if knob.options.isEmpty { turning } else { choosing }
    }

    @ViewBuilder
    private var mover: some View {
        if isLocked { Image(systemName: "lock.fill").font(.footnote).foregroundStyle(Look.muted).accessibilityHidden(true) }
        ForEach(Array(movers.enumerated()), id: \.offset) { _, mover in
            Text(mover.inShort).font(.footnote).padding(.horizontal, 8).padding(.vertical, 2).background(Look.lifted, in: .capsule)
        }
    }

    private var spokenMovers: String { isLocked ? ", snapshots change it, so it needs the pedal" : movers.isEmpty ? "" : ", moved by \(movers.map(\.inShort).joined(separator: " and "))" }

    // MARK: Turning

    private var turning: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Group { Text(knob.name); mover }.allowsHitTesting(false)
                    if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                    if canTurn { Button { fine = isFine ? nil : knob.id } label: { valueToTap }.buttonStyle(.plain) } else { words }
                }
                .frame(minHeight: 32)
                bar.allowsHitTesting(false)
            }
            // Behind the value, so that a tap reaches that.
            .background { if canTurn { PanArea(onPan: pan).padding(.vertical, -8) } }
            .frame(minHeight: 48)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(knob.name + spokenMovers)
            .accessibilityIdentifier("knob")
            .accessibilityValue(knob.inWords(value))
            .accessibilityAdjustableAction { direction in
                if canTurn { onTurn(knob.value(direction == .increment ? 1 : -1, from: value)) }
            }
            .accessibilityAction(named: "Ten steps up") { if canTurn { onTurn(knob.value(10, from: value)) } }
            .accessibilityAction(named: "Ten steps down") { if canTurn { onTurn(knob.value(-10, from: value)) } }
            if isFine { steps }
        }
        .padding(.vertical, 8)
        .background { GeometryReader { space in Color.clear.onChange(of: space.size.width, initial: true) { width = $1 } } }
        .sensoryFeedback(.impact(weight: .light), trigger: isAtEnd) { !$0 && $1 }
    }

    private var words: some View { Text(knob.inWords(value)).fontWeight(.semibold).monospacedDigit() }

    /// It looks smaller than what a finger can hit.
    private var valueToTap: some View {
        words.padding(.horizontal, 10).frame(minWidth: 52, minHeight: 32).background(Look.lifted, in: .rect(cornerRadius: 8))
            .padding(.vertical, 6).contentShape(.rect).padding(.vertical, -6)
    }

    private var bar: some View {
        GeometryReader { space in
            Capsule().fill(Look.lifted)
            Capsule().fill(canTurn ? color : Look.muted).frame(width: max(12, space.size.width * knob.place(of: value)))
        }
        .frame(height: 12)
    }

    private var steps: some View {
        HStack(spacing: 16) {
            stepButton("minus", -1, "Less \(knob.name)")
            // Very large, the value is right above.
            if textSize.isAccessibilitySize { Spacer() } else {
                Text(knob.inWords(value)).font(.title2.weight(.semibold)).monospacedDigit().frame(maxWidth: .infinity)
            }
            stepButton("plus", 1, "More \(knob.name)")
        }
    }

    private func stepButton(_ icon: String, _ by: Int, _ name: String) -> some View {
        Button { onTurn(knob.value(by, from: value)) } label: {
            Image(systemName: icon).font(.title2.weight(.semibold)).frame(width: 64, height: 52)
                .background(Look.lifted, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(name)
    }

    /// It turns from where it is, and never jumps to the finger.
    private func pan(_ phase: PanArea.Phase) {
        switch phase {
        case .began:
            from = value
            onHold(true)
        case let .moved(across):
            guard let from else { return }
            onTurn(knob.value(at: knob.place(of: from) + across / max(width, Self.reach)))
        case let .ended(wasScrolling):
            if wasScrolling, let from { onTurn(from) }
            from = nil
            onHold(false)
        }
    }

    // MARK: Choosing

    @ViewBuilder
    private var choosing: some View {
        let isShort = knob.options.count <= 4 && knob.options.joined().count <= 28 && !textSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 8) {
            if isShort {
                HStack(spacing: 8) { Text(knob.name); mover }
                HStack(spacing: 8) {
                    ForEach(knob.choices, id: \.at) { choice in
                        Button { onTurn(Double(choice.at)) } label: {
                            Text(choice.words).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(Int(near: value) == choice.at ? Look.ground : Look.text)
                                .background(Int(near: value) == choice.at ? Look.text : Look.lifted, in: .rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(knob.name) \(choice.words)")
                        .accessibilityAddTraits(Int(near: value) == choice.at ? .isSelected : [])
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(knob.name)
                    mover
                    Spacer(minLength: 8)
                    Menu {
                        Picker(knob.name, selection: Binding(get: { Int(near: value) }, set: { onTurn(Double($0)) })) {
                            ForEach(knob.choices, id: \.at) { Text($0.words).tag($0.at) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(knob.inWords(value)).fontWeight(.semibold).multilineTextAlignment(.trailing)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityLabel(knob.name).accessibilityValue(knob.inWords(value))
                }
            }
        }
        .disabled(!canTurn).padding(.vertical, 8)
    }
}

/// Where a finger that goes sideways turns something, while one that goes up or down still scrolls the page.
private struct PanArea: UIViewRepresentable {
    enum Phase {
        case began
        case moved(CGFloat)
        /// iOS can take the finger away at the very start, as it was scrolling after all.
        case ended(wasScrolling: Bool)
    }

    let onPan: (Phase) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_: UIView, context: Context) { context.coordinator.onPan = onPan }
    func makeCoordinator() -> Coordinator { Coordinator(onPan) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// After this long, the finger was not scrolling.
        private static let meant: TimeInterval = 0.5
        var onPan: (Phase) -> Void
        private var since = Date.now

        init(_ onPan: @escaping (Phase) -> Void) { self.onPan = onPan }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                since = .now
                pan.setTranslation(.zero, in: pan.view)
                onPan(.began)
            case .changed: onPan(.moved(pan.translation(in: pan.view).x))
            case .ended: onPan(.ended(wasScrolling: false))
            case .cancelled, .failed: onPan(.ended(wasScrolling: Date.now.timeIntervalSince(since) < Self.meant))
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ pan: UIGestureRecognizer) -> Bool {
            guard let pan = pan as? UIPanGestureRecognizer else { return true }
            let way = pan.translation(in: pan.view)
            return abs(way.x) > abs(way.y)
        }
    }
}

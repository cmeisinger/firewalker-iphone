import SwiftUI

/// The tuner. The note is what somebody sees from where the guitar is, and everything else is small.
struct TunerView: View {
    /// How it shows what is off.
    enum Style: String, CaseIterable {
        case needle, strobe, pedal

        var words: String { self == .pedal ? "Like the pedal" : rawValue.capitalized }
    }

    @StateObject private var model: TunerModel
    @AppStorage("tunerLook") private var look = Style.needle
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize

    private let onStopRecording: () -> Void

    init(pedal: PiLink, onStopRecording: @escaping () -> Void) {
        self.onStopRecording = onStopRecording
        _model = StateObject(wrappedValue: TunerModel(pedal: pedal))
    }

    private var isRight: Bool { model.pitch?.isRight == true }

    var body: some View {
        GeometryReader { space in
            let isLow = height == .compact
            VStack(spacing: isLow ? 4 : 16) {
                HStack {
                    Text("Tuner").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Menu {
                        Picker("How it looks", selection: $look) { ForEach(Style.allCases, id: \.self) { Text($0.words).tag($0) } }
                    } label: {
                        HStack(spacing: 6) {
                            Text(look.words)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote)
                        }
                        .frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("How it looks").accessibilityValue(look.words)
                }
                Spacer(minLength: 0)
                face(space.size, isLow: isLow)
                Spacer(minLength: 0)
                mute(isLow: isLow)
            }
            .padding(.horizontal, 16).padding(.vertical, isLow ? 14 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                // Seen from the corner of an eye.
                if isRight { Rectangle().strokeBorder(Look.good, lineWidth: 10).ignoresSafeArea(edges: .top).allowsHitTesting(false) }
            }
        }
        .page()
        .sensoryFeedback(.success, trigger: isRight) { !$0 && $1 }
        // The app starts without SwiftUI, which therefore never says that it is active.
        .onAppear { if UIApplication.shared.applicationState != .background { model.start() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in model.start() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in model.stop() }
        .onReceive(model.pedal.$recorder.receive(on: DispatchQueue.main)) { // it tells before it changes
            if $0?.isOn != true { model.goOn() } }
        .onDisappear { model.stop() }
    }

    private func face(_ space: CGSize, isLow: Bool) -> some View {
        VStack(spacing: isLow ? 4 : 16) {
            note(min(space.width * 0.5, space.height * (isLow ? 0.28 : 0.36), 280))
            Text(model.words).font(isLow ? .title3 : .title2).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                .foregroundStyle(isRight ? Look.good : Look.text).frame(minHeight: isLow ? 24 : 56)
            if model.isHeldUp {
                Button("Stop and tune") { onStopRecording() }.buttonStyle(BigButton(kind: .main)).frame(maxWidth: 320)
            } else { Group {
                switch look {
                case .needle: needle
                case .strobe: strobe
                case .pedal: boxes
                }
            }
            .frame(maxWidth: 640).frame(height: isLow ? 48 : min(max(space.height * 0.12, 64), 120)) }
        }
        .accessibilityElement(children: model.isHeldUp ? .contain : .ignore)
        .accessibilityLabel(model.pitch.map { "\($0.name) \($0.octave), \(model.words)" } ?? model.words)
        .accessibilityAddTraits(.updatesFrequently)
        .onChange(of: model.words) { if $1 == "in tune" { AccessibilityNotification.Announcement("In tune").post() } }
    }

    /// The letter is in the middle, above the words, and what belongs to it at its right.
    private func note(_ size: CGFloat) -> some View {
        ZStack {
            // A dash as large as a note would look like a picture that did not load.
            if let pitch = model.pitch {
                Text(String(pitch.name.prefix(1))).font(.system(size: size, weight: .bold))
                    .overlay(alignment: .init(horizontal: .trailing, vertical: .lastTextBaseline)) {
                        VStack(alignment: .leading, spacing: 0) {
                            if pitch.name.count > 1 { Text("♭").font(.system(size: size * 0.45, weight: .semibold)) }
                            Text("\(pitch.octave)").font(.system(size: size * 0.22, weight: .semibold)).foregroundStyle(Look.muted)
                        }
                        .fixedSize().alignmentGuide(.trailing) { $0[.leading] - size * 0.04 }
                    }
            } else { Image(systemName: "tuningfork").font(.system(size: 64)) }
        }
        .lineLimit(1).foregroundStyle(isRight ? Look.good : model.pitch == nil ? Look.muted : Look.text).frame(height: size * 1.05)
    }

    // MARK: How far off it is

    private var part: Double { min(max((model.pitch?.off ?? 0) / 50, -1), 1) }

    /// Low is left, high is right. It belongs between the two marks.
    private var needle: some View {
        GeometryReader { space in
            let half = space.size.width / 2 - 12
            let mark = half * Pitch.inTune / 50 + 6
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(isRight ? Look.good : Look.raised)
                ForEach([-mark, mark], id: \.self) { Rectangle().fill(isRight ? Look.ground : Look.muted).frame(width: 2).offset(x: $0) }
                if model.pitch != nil {
                    Capsule().fill(isRight ? Look.ground : Look.text).frame(width: 8).padding(.vertical, 6).offset(x: half * part)
                        .animation(.linear(duration: 0.06), value: part)
                }
            }
        }
    }

    /// Three rings, for the note and the octaves above it. They stand still if the string is in tune.
    private var strobe: some View {
        TimelineView(.animation(paused: !model.isOpen)) { time in
            let rings = model.rings.rings(at: time.date.timeIntervalSinceReferenceDate)
            Canvas { canvas, size in
                let high = (size.height - 8) / 3
                for ring in 0..<3 {
                    let top = CGFloat(ring) * (high + 4)
                    let now = rings?[ring]
                    let color = now == nil ? Look.line : isRight ? Look.good : Look.text
                    let wide = 128 / pow(2, CGFloat(ring))
                    let bright = now?.bright ?? 1
                    let sharp = now?.sharp ?? 1
                    canvas.fill(Path(CGRect(x: 0, y: top, width: size.width, height: high)), with: .color(color.opacity(0.3 * (1 - sharp) * bright)))
                    var x = (CGFloat(now?.at ?? 0) - 1) * wide
                    while x < size.width {
                        let gradient = Gradient(stops: [
                            .init(color: color.opacity(0), location: 0.15), .init(color: color.opacity(sharp * bright), location: 0.35),
                            .init(color: color.opacity(sharp * bright), location: 0.65), .init(color: color.opacity(0), location: 0.85),
                        ])
                        canvas.fill(Path(CGRect(x: x, y: top, width: wide, height: high)), with: .linearGradient(
                            gradient, startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + wide, y: 0)
                        ))
                        x += wide
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12))
        }
    }

    /// Ten boxes, and six small ones above the middle for the last bit.
    private var boxes: some View {
        let off = model.pitch?.off
        // From red at the ends to green in the middle.
        let light = { (at: Int, count: Int, most: Double) -> Bool in
            guard let off, abs(off) <= most || count == 10 else { return false }
            let place = min(max((off / most + 1) / 2, 0), 0.9999)
            return Int(place * Double(count)) == at
        }
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<6, id: \.self) { RoundedRectangle(cornerRadius: 3).fill(light($0, 6, 6) ? Look.good : Look.raised).frame(width: 24) }
            }
            .frame(maxHeight: 16)
            HStack(spacing: 6) {
                ForEach(0..<10, id: \.self) { at in
                    let isNear = at == 4 || at == 5
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isNear && isRight || light(at, 10, 50) ? isNear ? Look.good : at > 1 && at < 8 ? Look.accent : Look.danger : Look.raised)
                }
            }
        }
    }

    // MARK: Muting

    private var aboutMuting: String {
        if model.pedal.state?.readOnly == true { return "Your Pi only looks at the pedal now, so it cannot mute it." }
        if model.isAboutToMute { return "Your sound goes off in a moment." }
        return switch model.mute {
        case .off: "Opens the pedal's own tuner, which silences it. Damp the strings first, or it can crackle."
        case .on: "Your sound comes back when you leave this page."
        case .silent: "The pedal is silent already, so there is nothing to mute. Its own tuner may be open."
        case .failed: "The pedal did not go silent, so you are still heard. Its own tuner may be set to let the sound through."
        }
    }

    private func mute(isLow: Bool) -> some View {
        Toggle(isOn: Binding(get: { model.mute == .on || model.isAboutToMute }, set: { model.setMute($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mute while tuning").font(.body.weight(.semibold))
                Text(aboutMuting).font(.subheadline).foregroundStyle(Look.muted)
            }
        }
        .disabled(!model.canMute).padding(.horizontal, 16).padding(.vertical, isLow ? 6 : 12).frame(minHeight: isLow ? 52 : 72)
        .background(Look.raised, in: .rect(cornerRadius: 16)).frame(maxWidth: 640)
        .dynamicTypeSize(isLow ? ...DynamicTypeSize.large : ...DynamicTypeSize.accessibility2)
    }
}

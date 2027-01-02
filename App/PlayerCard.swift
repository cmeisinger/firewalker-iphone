import SwiftUI

extension Int {
    /// For numbers that come from elsewhere: `Int()` ends the app if one is too large, or none at all.
    init(near number: Double) { self = number.isNaN ? 0 : Int(Swift.min(Swift.max(number, -1e15), 1e15)) }
}

/// Every whole number that this app reads from JSON comes through here, as Swift takes these for its own ones. Adding one to
/// the largest number that there is would end the app, so what holds such a number is refused. The largest that Firewalker
/// takes, as the id of a set list, is one less than this.
extension KeyedDecodingContainer {
    private func small(_ number: Int, _ key: Key) throws -> Int {
        guard number.magnitude <= 9_007_199_254_740_992 else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "No Pi sends a number this large.")
        }
        return number
    }

    func decode(_: Int.Type, forKey key: Key) throws -> Int { try small(Int(decode(Int64.self, forKey: key)), key) }

    func decodeIfPresent(_: Int.Type, forKey key: Key) throws -> Int? {
        try decodeIfPresent(Int64.self, forKey: key).map { try small(Int($0), key) }
    }
}

/// Seconds as minutes and seconds.
func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(near: seconds) / 60, Int(near: seconds) % 60) }

/// What plays through the pedal, a track or an idea, and where it is. Tracks have more below it.
struct PlayerCard<More: View>: View {
    @ObservedObject var model: SongsModel
    @ObservedObject private var link: PiLink
    let id: String
    let name: String
    let about: String
    let seconds: Double
    let track: Track?
    let more: More
    /// Where somebody holds it.
    @State private var held: Double?
    @State private var ends: ClosedRange<Double>?
    /// The start of a loop whose end is not chosen yet.
    @State private var begun: Double?
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: SongsModel, track: Track, @ViewBuilder more: () -> More) {
        (self.model, link, id, name, seconds) = (model, model.link, track.id, track.name, track.seconds)
        about = model.sound(of: track).map { "\(model.live.label($0)) \($0.name)" } ?? ""
        (self.track, self.more) = (track, more())
    }

    init(model: SongsModel, idea: Idea) where More == EmptyView {
        (self.model, link, id, name, seconds) = (model, model.link, idea.id, idea.inFull, idea.seconds)
        (about, track, more) = (idea.preset, nil, EmptyView())
    }

    private var player: Player? { link.player.flatMap { $0.id == id ? $0 : nil } }
    private var part: ClosedRange<Double>? { ends ?? track?.part }
    private var canPlay: Bool { link.tracks?.mayPlay != false && link.isOnline && !link.isLate }

    private func place(_ now: Date) -> Double {
        held ?? player?.place(after: now.timeIntervalSince(link.playerSince), seconds: seconds, part: track?.part) ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title2.weight(.semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                if !about.isEmpty { Text(about).font(.subheadline).foregroundStyle(Look.muted) }
            }
            TimelineView(.periodic(from: .now, by: player?.playing == true ? 0.25 : 60)) { time in
                let at = place(time.date)
                VStack(spacing: 4) {
                    bar(at)
                    HStack {
                        Text(clock(at))
                        Spacer()
                        Text(clock(seconds))
                    }
                    .font(.subheadline).monospacedDigit().foregroundStyle(Look.muted).accessibilityHidden(true)
                }
            }
            buttons
            if let problem = player?.problem { Text(problem).foregroundStyle(Look.danger) }
            if let begun, track?.part == nil {
                Text("The loop begins at \(clock(begun)). Tap Loop to here where it ends.").font(.subheadline).foregroundStyle(Look.muted)
            } else if let track, let part { looping(track, part) }
            more
        }
        .card()
        .onChange(of: id) { (held, ends, begun) = (nil, nil, nil) }
    }

    // MARK: Where it is

    private func bar(_ at: Double) -> some View {
        GeometryReader { space in
            let wide = space.size.width
            let x = { (time: Double) in seconds > 0 ? wide * min(max(time / seconds, 0), 1) : 0 }
            ZStack(alignment: .leading) {
                Capsule().fill(Look.lifted).frame(height: 12)
                if let part { Rectangle().fill(Look.accent.opacity(0.35)).frame(width: max(2, x(part.upperBound) - x(part.lowerBound)), height: 12).offset(x: x(part.lowerBound)) }
                Capsule().fill(Look.accent).frame(width: max(12, x(at)), height: 12)
                Circle().fill(Look.text).frame(width: 20, height: 20).offset(x: x(at) - 10)
            }
            .frame(height: 44).contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { held = min(max($0.location.x / max(wide, 1), 0), 1) * seconds }
                    .onEnded { _ in
                        if let held { model.seek(id, to: held) }
                        // Until the Pi says where it is now, it must not jump back.
                        Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            held = nil
                        }
                    }
            )
            if let track, let part {
                end(x(part.lowerBound), "Start of the loop", part.lowerBound) { new in min(max(new, 0), part.upperBound - 0.5)...part.upperBound } keep: { model.loop(track, $0) }
                end(x(part.upperBound), "End of the loop", part.upperBound) { new in part.lowerBound...max(min(new, seconds), part.lowerBound + 0.5) } keep: { model.loop(track, $0) }
            }
        }
        .frame(height: track?.part == nil ? 44 : 88)
        .disabled(!canPlay)
        .accessibilityElement(children: track?.part == nil ? .ignore : .contain)
        .accessibilityLabel("Position").accessibilityValue("\(clock(at)) of \(clock(seconds))")
        .accessibilityAdjustableAction { model.seek(id, to: min(at + ($0 == .increment ? 5 : -5), seconds)) }
    }

    /// The handle of one end of the loop, below the bar so that a finger does not hide it.
    private func end(
        _ x: CGFloat, _ name: String, _ time: Double, _ change: @escaping (Double) -> ClosedRange<Double>,
        keep: @escaping (ClosedRange<Double>) -> Void
    ) -> some View {
        Image(systemName: "arrowtriangle.up.fill").font(.body).foregroundStyle(Look.accent).frame(width: 44, height: 44).contentShape(.rect)
            .position(x: x, y: 62)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .local)
                    .onChanged { ends = change(time + $0.translation.width / max(wideOfBar, 1) * seconds) }
                    .onEnded { _ in letGo(keep) }
            )
            .accessibilityElement().accessibilityLabel(name).accessibilityValue(clock(time))
            .accessibilityAdjustableAction { keep(change(time + ($0 == .increment ? 0.5 : -0.5))) }
    }

    @State private var wideOfBar: CGFloat = 300

    private func letGo(_ keep: (ClosedRange<Double>) -> Void) {
        if let ends { keep(ends) }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            ends = nil
        }
    }

    // MARK: The buttons

    private var buttons: some View {
        HStack(spacing: 20) {
            Spacer(minLength: 0)
            round("backward.end.fill", "Back to the start", 52) { model.seek(id, to: track?.part?.lowerBound ?? 0) }
            Button { model.toggle(id, with: track.flatMap { model.sound(of: $0)?.index }) } label: {
                Image(systemName: player?.playing == true ? "pause.fill" : "play.fill").font(.title).foregroundStyle(Look.onAccent)
                    .frame(width: 72, height: 72).background(Look.accent, in: .circle)
            }
            .accessibilityLabel(player?.playing == true ? "Pause" : "Play")
            if let track { round("repeat", loopInWords, 52, isOn: track.part != nil || begun != nil) { tapLoop(track) } }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain).disabled(!canPlay).opacity(canPlay ? 1 : 0.5)
        .background { GeometryReader { space in Color.clear.onChange(of: space.size.width, initial: true) { wideOfBar = $1 } } }
    }

    private func round(_ icon: String, _ words: String, _ size: CGFloat, isOn: Bool = false, _ onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            Image(systemName: icon).font(.title3).foregroundStyle(isOn ? Look.onAccent : Look.text).frame(width: size, height: size)
                .background(isOn ? Look.accent : Look.lifted, in: .circle)
        }
        .accessibilityLabel(words)
    }

    /// One button for both ends: first where it begins, then where it ends.
    private var loopInWords: String { track?.part != nil ? "Remove the loop" : begun == nil ? "Loop from here" : "Loop to here" }

    private func tapLoop(_ track: Track) {
        if track.part != nil { return model.loop(track, nil) }
        let now = place(.now)
        if let from = begun {
            begun = nil
            // Somebody may have gone back meanwhile.
            let (least, most) = (min(from, now), max(from, now))
            model.loop(track, least...min(max(most, least + 0.5), max(seconds, least + 0.5)))
        } else { begun = now }
    }

    private func looping(_ track: Track, _ part: ClosedRange<Double>) -> some View {
        HStack {
            Text("Loops \(clock(part.lowerBound)) to \(clock(part.upperBound))").font(.subheadline).monospacedDigit()
            Spacer(minLength: 8)
            Button("Remove") { model.loop(track, nil) }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
    }
}

/// One of them in the list. A tap plays it, and what else can be done is behind the dots.
struct SongRow<Ways: View>: View {
    let name: String
    let about: String
    /// It is the one in the player, and whether it plays.
    let isOn: Bool
    let isPlaying: Bool
    let canPlay: Bool
    /// There is a copy on S3.
    var isCopied = false
    let onTap: () -> Void
    @ViewBuilder let ways: Ways

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    Image(systemName: isOn && isPlaying ? "pause.fill" : "play.fill").foregroundStyle(isOn ? Look.accent : Look.muted).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).multilineTextAlignment(.leading).foregroundStyle(Look.text)
                        Text((isOn ? [isPlaying ? "Playing" : "Paused"] : []).joined() + (isOn && !about.isEmpty ? " · " : "") + about)
                            .font(.subheadline).monospacedDigit().foregroundStyle(isOn ? Look.accent : Look.muted).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    if isCopied { Image(systemName: "cloud").foregroundStyle(Look.muted) }
                }
                .frame(minHeight: 52).contentShape(.rect)
            }
            .disabled(!canPlay).accessibilityLabel(name).accessibilityValue([isOn ? isPlaying ? "Playing" : "Paused" : "", about, isCopied ? "with a copy on S3" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(isOn && isPlaying ? "Pauses it" : "Plays it")
            Menu { ways } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("More for \(name)")
        }
        .buttonStyle(.plain)
        .rows()
    }
}

/// The player at the top, and the list below it or beside it.
struct WithPlayer<Top: View, List: View>: View {
    let hasPlayer: Bool
    @ViewBuilder let player: Top
    @ViewBuilder let list: List
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        GeometryReader { space in
            let isBeside = height == .compact || space.size.width >= 900
            let layout = isBeside ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                if hasPlayer, isBeside {
                    list
                    ScrollView { player.padding(.horizontal, 16).padding(.vertical, 8) }.frame(width: min(400, space.size.width * 0.5))
                } else if hasPlayer {
                    // With all its choices it can be higher than what is left for the list.
                    ScrollView { player.padding(.horizontal, 16).padding(.bottom, 8) }.scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: space.size.height * 0.6).fixedSize(horizontal: false, vertical: true)
                    list
                } else { list }
            }
        }
    }
}

extension View {
    /// A list in the app's colors.
    func plainList() -> some View { modifier(PlainList()) }

    /// Rows that have a height of their own, which the list would add more to.
    func rows() -> some View { listRowBackground(Look.raised).listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20)) }
}

private struct PlainList: ViewModifier {
    @Environment(\.isFirstPage) private var isFirst

    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).contentMargins(.top, 8, for: .scrollContent)
            .background(Look.ground).toolbarBackground(Look.ground, for: .navigationBar)
            // Those that the bar opens have their name where Presets and the tuner have it.
            .toolbarTitleDisplayMode(isFirst ? .inlineLarge : .inline).frame(maxWidth: 800).frame(maxWidth: .infinity)
    }
}

private struct FirstPage: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var isFirstPage: Bool {
        get { self[FirstPage.self] }
        set { self[FirstPage.self] = newValue }
    }
}

/// Words and buttons between the boxes of a list. As rows, the box's round corners would cut them.
struct Loose<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Section {} header: {
            VStack(alignment: .leading, spacing: 12) { content }.frame(maxWidth: .infinity, alignment: .leading)
                .textCase(nil).font(.body).foregroundStyle(Look.text).listRowInsets(EdgeInsets())
        }
    }
}

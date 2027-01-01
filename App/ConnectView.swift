import SwiftUI

/// Looks for the Pi, and asks for its address if it is not where it usually is.
@MainActor
final class Connecting: ObservableObject {
    static let needsFiles = "Your Pi is there, but it still needs Line 6's files. Open its address in a browser on the "
        + "computer that has HX Edit. This goes on by itself after that."
    static let silent = {
        let device = UIDevice.current.model // iPhone or iPad
        return "Your Pi does not answer. Check that it is on, and that this \(device) is on the same Wi-Fi. "
            + "In the \(device)'s Settings, under Apps, Firewalker, Local Network has to be on."
    }()

    @Published var typed: String
    @Published var words = "Looking for your Pi…"
    @Published var isLooking = true
    /// What can be looked at without the Pi.
    let copy: OfflineCopy?
    /// How many of its presets were changed here.
    private let changed = OfflineEdits().count
    var onOffline: (OfflineCopy) -> Void = { _ in }
    private let places: [PiAddress]
    private let found: (PiAddress) -> Void
    private var search: Task<Void, Never>?

    /// With `byHand`, nothing is looked for until somebody says where.
    init(last: PiAddress?, byHand: Bool, copy: OfflineCopy?, found: @escaping (PiAddress) -> Void) {
        typed = last?.shown ?? "firewalker.local"
        places = ([last].compactMap { $0 } + Finder.usual).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        self.found = found
        self.copy = copy
        if byHand {
            isLooking = false
            words = "Type the address you open Firewalker at."
        } else {
            look(in: places)
        }
    }

    /// Look at the address that was typed.
    func connect() {
        guard let address = PiAddress(typed) else {
            words = "That is not an address. It looks like firewalker.local or 192.168.1.20."
            return
        }
        look(in: [address])
    }

    func stop() { search?.cancel() }

    func openCopy() {
        guard let copy else { return }
        stop()
        onOffline(copy)
    }

    /// What is in the copy.
    var copyInWords: String? {
        guard let copy else { return nil }
        let more = switch changed {
        case 0: ""
        case 1: " You changed 1 preset on this \(UIDevice.current.model)."
        default: " You changed \(changed) presets on this \(UIDevice.current.model)."
        }
        return Self.inWords(copy) + (copy.about.backedUp == nil ? "" : more)
    }

    private static func inWords(_ copy: OfflineCopy) -> String {
        guard let day = copy.about.backedUp else { return "Example presets, as your Pi had none of yours to give yet." }
        return "Your presets, as backed up on \(day.formatted(date: .abbreviated, time: .omitted))."
    }

    /// Goes on until it is found, as the phone may still be joining the Wi-Fi, or asking whether the app may look.
    private func look(in places: [PiAddress]) {
        search?.cancel()
        isLooking = true
        words = "Looking for your Pi…"
        search = Task {
            var tries = 0
            while !Task.isCancelled {
                let answer = await Finder.first(of: places)
                if Task.isCancelled { return }
                switch answer {
                case let (address, .ready)?: return found(address)
                case (_, .needsFiles)?:
                    words = Self.needsFiles
                default:
                    tries += 1
                    if tries > 1 { words = Self.silent }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

struct ConnectView: View {
    @ObservedObject var connecting: Connecting
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var isAboutOpen = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                let isLarge = textSize.isAccessibilitySize
                Image("Flame").resizable().scaledToFit().frame(width: isLarge ? 64 : 140, height: isLarge ? 64 : 140)
                    .clipShape(.rect(cornerRadius: isLarge ? 12 : 24))
                    .accessibilityHidden(true)
                Text("Firewalker").font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.5)
                if !isLarge { news(hasRoom: true) }
                TextField("Address of your Pi", text: $connecting.typed)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connecting.connect)
                    .padding(.horizontal)
                    .frame(minHeight: 48)
                    .background(.quaternary, in: .rect(cornerRadius: 12))
                Button(action: connecting.connect) {
                    Text("Connect").bold().foregroundStyle(Color("Ground")).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                if let words = connecting.copyInWords {
                    VStack(spacing: 8) {
                        Button(action: connecting.openCopy) {
                            Text("Open offline copy").bold().frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                        Text(words).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                }
                // Very large, it would push the buttons off the screen. Below them it can grow without moving them.
                if isLarge { news(hasRoom: false) }
                if let validity = Validity.inWords(Validity.end) {
                    Text(validity.words).font(.subheadline).foregroundStyle(validity.isUrgent ? .primary : .secondary)
                }
                Button("Settings and privacy") { isAboutOpen = true }.font(.subheadline).frame(minHeight: 44)
            }
            .padding(20)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $isAboutOpen) { AboutView() }
        .background(Color("Ground"))
        .tint(Color("Flames"))
        .environment(\.colorScheme, .dark)
    }

    /// How the search goes. With `hasRoom` there is room for the longest from the start, as the buttons below must not
    /// move away from a finger.
    private func news(hasRoom: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if connecting.isLooking { ProgressView() }
            ZStack(alignment: .topLeading) {
                if hasRoom { ForEach([Connecting.needsFiles, Connecting.silent], id: \.self) { Text($0).hidden() } }
                Text(connecting.words)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(.quaternary, in: .rect(cornerRadius: 16))
    }
}

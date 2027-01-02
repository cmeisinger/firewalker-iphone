import SwiftUI

/// A picture of gear from the Pi. It is only kept while the app is open: some are Line 6's, and must not stay on the phone.
struct PiPicture: View {
    let link: PiLink
    let name: String?
    let category: String
    @State private var image: UIImage?

    private static let kept: NSCache<NSString, UIImage> = {
        let kept = NSCache<NSString, UIImage>()
        kept.countLimit = 200
        return kept
    }()

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else {
                // The Pi has some drawings in a kind that iOS cannot draw like this.
                Circle().fill(Look.color(of: category).opacity(0.3)).overlay { Circle().strokeBorder(Look.color(of: category), lineWidth: 2) }
                    .padding(8)
            }
        }
        .accessibilityHidden(true)
        .task(id: name) { await load() }
    }

    private func load() async {
        image = name.flatMap { Self.kept.object(forKey: $0 as NSString) }
        guard image == nil, let name, !name.contains("/"), let (data, response) = await link.ask("/pictures/\(name)"),
              response.statusCode == 200, data.count <= Self.largest, let new = await UIImage(data: data)?.byPreparingThumbnail(ofSize: Self.size(data))
        else { return }
        Self.kept.setObject(new, forKey: name as NSString)
        if !Task.isCancelled { image = new }
    }

    /// In bytes. Those of the Pi are far smaller.
    private static let largest = 10_000_000

    private static func size(_ data: Data) -> CGSize {
        let size = UIImage(data: data)?.size ?? CGSize(width: 1, height: 1)
        let scale = min(1, 360 / max(size.width, size.height, 1))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

extension Look {
    /// Each kind of block has its color, as on Firewalker's page. The name is always there too.
    static func color(of category: String) -> Color {
        let hex: UInt32 = switch category {
        case "dynamics": 0x7FB2F0
        case "drive": 0xF0A04B
        case "amp": 0xEF7B6C
        case "preamp": 0xF3B0C0
        case "cab", "ir": 0xD99A7C
        case "eq": 0xB9C36A
        case "modulation": 0xB79AF0
        case "delay": 0x5FC9B2
        case "reverb": 0x64BFE0
        case "wah": 0xE58FC0
        case "pitch": 0xD58CE8
        case "filter": 0x9FD06F
        case "looper": 0xF2B84B
        default: 0xA9B4C0
        }
        return Color(hex: hex)
    }
}

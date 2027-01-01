import Foundation

/// Asks whether there is a Pi with Firewalker at an address.
enum Finder {
    enum Answer: Equatable {
        case ready
        /// Firewalker runs there, but has no list of amps and effects yet.
        case needsFiles
        /// Something else answered.
        case another
        case silent
    }

    /// Where a Pi is unless somebody set it up otherwise: at home, and on its own Wi-Fi.
    static let usual = ["firewalker.local", "10.73.71.1"].compactMap(PiAddress.init)

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 4
        settings.timeoutIntervalForResource = 6
        settings.httpCookieStorage = nil
        return URLSession(configuration: settings)
    }()

    /// The first of these that answers. All are asked at once, and an earlier one counts more.
    static func first(of addresses: [PiAddress]) async -> (PiAddress, Answer)? {
        let asked = addresses.map { address in Task { await ask(address) } }
        defer { asked.forEach { $0.cancel() } }
        for task in asked {
            let (address, answer) = await task.value
            if answer == .ready || answer == .needsFiles { return (address, answer) }
        }
        return nil
    }

    /// Says too where the Pi is from now on. If it sends the app on to `https`, all else goes right there.
    static func ask(_ address: PiAddress) async -> (PiAddress, Answer) {
        guard let (status, build, place) = await get("/build", address) else { return (address, .silent) }
        guard status == 200, isBuild(build) else { return (address, .another) }
        let address = address.secured(by: place) ?? address
        // The page that asks for Line 6's files has no models to list. With a passcode, this is 401 until it is given.
        guard let (models, _, _) = await get("/models", address) else { return (address, .silent) }
        return (address, models == 404 ? .needsFiles : .ready)
    }

    private static func get(_ path: String, _ address: PiAddress) async -> (Int, String, URL?)? {
        var request = URLRequest(url: address.url.appending(path: path))
        Keys.add(to: &request, for: address)
        guard let (data, response) = try? await session.data(for: request, delegate: Redirects(most: 50 << 20)),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return nil }
        return (status, String(decoding: data.prefix(100), as: UTF8.self), response.url)
    }

    /// Firewalker says which commit it was built from.
    static func isBuild(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "unknown" || text.wholeMatch(of: /[0-9a-f]{7,40}/) != nil
    }
}

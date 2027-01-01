import Foundation

/// Where a Pi is: `http://firewalker.local`, or whatever somebody typed.
struct PiAddress: Hashable {
    /// Only the scheme, the name and maybe a port.
    let url: URL

    /// Takes what people type: a name or an address, with or without `http://`, a port or a path.
    init?(_ typed: String) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = typed.contains("://") ? typed : "http://\(typed)"
        guard let parts = URLComponents(string: whole),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty, !host.contains(" "),
              parts.user == nil
        else { return nil }
        var own = URLComponents()
        own.scheme = scheme
        own.host = host
        own.port = parts.port
        guard let url = own.url else { return nil }
        self.url = url
    }

    /// The same Pi with `https`, if that is where it sent the app. Any other place is not taken for the Pi, as somebody
    /// else in the network could name one.
    func secured(by answered: URL?) -> PiAddress? {
        guard url.scheme == "http", let answered, answered.scheme?.lowercased() == "https",
              answered.host()?.lowercased() == url.host()
        else { return nil }
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.port) = ("https", answered.host(), answered.port)
        return parts.string.flatMap(PiAddress.init)
    }

    /// Whether both lead to the same Pi for sure: it is the same address, or one with `https` in place of `http`.
    func isSame(as other: PiAddress) -> Bool {
        self == other || secured(by: other.url) != nil || other.secured(by: url) != nil
    }

    /// Whether what goes to this one could be read on the way, and did not before.
    func isLessSafe(than last: PiAddress?) -> Bool { url.scheme == "http" && last?.url.scheme == "https" }

    /// As people would type it.
    var shown: String {
        let text = url.absoluteString
        return text.hasPrefix("http://") ? String(text.dropFirst("http://".count)) : text
    }

    /// The Pi's address of what a page asks for. Path and question stay exactly as they were written.
    func of(_ asked: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let wanted = URLComponents(url: asked, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.percentEncodedPath = wanted.percentEncodedPath
        parts.percentEncodedQuery = wanted.percentEncodedQuery
        return parts.url
    }

    /// The Pi's address for a live link.
    func live(_ path: String) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        parts.path = path
        return parts.url
    }
}

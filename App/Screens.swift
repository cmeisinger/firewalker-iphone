import Foundation
import WebKit

/// Answers what the screens ask for: with files from the app, or by asking the Pi.
@MainActor
final class Screens: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "firewalker"
    nonisolated static let start = URL(string: "firewalker://pi/")!

    /// Which version of Firewalker the screens are from.
    struct Origin: Decodable {
        let commit: String
        let version: String
    }

    nonisolated static let folder = Bundle.main.bundleURL.appending(path: "Web/screens")
    nonisolated static let origin: Origin? = (try? Data(contentsOf: folder.appending(path: "from.json")))
        .flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }

    private static let kinds = [
        "html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
        "svg": "image/svg+xml", "png": "image/png", "webmanifest": "application/manifest+json",
    ]
    /// Of the Pi's answer, what the page needs to know. The rest was between the app and the Pi.
    private static let passedOn = ["Content-Type", "Content-Disposition", "Cache-Control"]

    private let address: PiAddress
    private let session: URLSession
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Called when the Pi turns out to have no list of amps and effects.
    var onNeedsFiles: () -> Void = {}

    init(address: PiAddress) {
        self.address = address
        let settings = URLSessionConfiguration.default
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 30
        // Photos of the gear.
        settings.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 200 << 20)
        session = URLSession(configuration: settings)
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        running[id] = Task {
            let result = await answer(task.request)
            // A task that was stopped must not hear anything any more.
            guard running.removeValue(forKey: id) != nil else { return }
            switch result {
            case let .success((response, data)):
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            case let .failure(error):
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private func answer(_ request: URLRequest) async -> Result<(HTTPURLResponse, Data), Error> {
        guard let url = request.url else { return .failure(URLError(.badURL)) }
        let own = Self.file(url.path())
        // Somebody can have stripes of their own on the Pi.
        if let own, !url.path().hasPrefix("/stripes") { return .success((Self.response(url, 200, own.headers), own.data)) }
        let theirs = await askPi(request, url)
        if let own, (try? theirs.get().0.statusCode) != 200 {
            return .success((Self.response(url, 200, own.headers), own.data))
        }
        return theirs
    }

    /// One of the files in the app.
    static func file(_ path: String) -> (data: Data, headers: [String: String])? {
        let name = path == "/" || path.isEmpty ? "index.html" : String(path.dropFirst())
        guard !name.contains("/"), let kind = kinds[(name as NSString).pathExtension],
              let data = try? Data(contentsOf: folder.appending(path: name))
        else { return nil }
        return (data, ["Content-Type": kind, "Cache-Control": "no-cache"])
    }

    private func askPi(_ request: URLRequest, _ url: URL) async -> Result<(HTTPURLResponse, Data), Error> {
        guard let there = address.of(url) else { return .failure(URLError(.badURL)) }
        var asked = URLRequest(url: there)
        asked.httpMethod = request.httpMethod
        for name in ["Content-Type", "X-Firewalker", "Accept"] {
            asked.setValue(request.value(forHTTPHeaderField: name), forHTTPHeaderField: name)
        }
        asked.httpBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        Keys.add(to: &asked, for: address)
        do {
            let (data, response) = try await session.data(for: asked)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if url.path() == "/passcode", let key = Keys.key(in: response.value(forHTTPHeaderField: "Set-Cookie")) {
                Keys.keep(key, for: address)
            }
            if url.path() == "/models", response.statusCode == 404 { onNeedsFiles() }
            var headers: [String: String] = [:]
            for name in Self.passedOn { headers[name] = response.value(forHTTPHeaderField: name) }
            return .success((Self.response(url, response.statusCode, headers), data))
        } catch {
            return .failure(error)
        }
    }

    private static func response(_ url: URL, _ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var part = [UInt8](repeating: 0, count: 64 * 1024)
        while case let count = stream.read(&part, maxLength: part.count), count > 0 {
            data.append(contentsOf: part[..<count])
        }
        return data
    }
}

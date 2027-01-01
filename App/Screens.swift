import Foundation
import WebKit

/// Answers what the screens ask for, by asking the Pi.
///
/// The screens themselves are the Pi's own too, as those of another version may not fit it: the ones of 1.2.2 and
/// the ones after it do not go together. With a copy, all answers are from there, and the Pi is not asked.
@MainActor
final class Screens: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "firewalker"
    nonisolated static let start = URL(string: "firewalker://pi/")!

    /// The screens that come with the app, for when the Pi cannot give its own.
    nonisolated static let folder = Bundle.main.bundleURL.appending(path: "Web/screens")

    private static let kinds = [
        "html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
        "svg": "image/svg+xml", "png": "image/png", "webmanifest": "application/manifest+json",
    ]
    /// Of the Pi's answer, what the page needs to know. The rest was between the app and the Pi.
    private static let passedOn = ["Content-Type", "Content-Disposition", "Cache-Control", "Content-Security-Policy"]

    private let address: PiAddress
    private let copy: OfflineCopy?
    private let session: URLSession
    /// Whether the page that is open came with the app. All of its files are then from there.
    private var isOurs = false
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Called when the Pi turns out to have no list of amps and effects.
    var onNeedsFiles: () -> Void = {}

    init(address: PiAddress, copy: OfflineCopy? = nil) {
        self.address = address
        self.copy = copy
        let settings = URLSessionConfiguration.default
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 30
        // Pictures of the gear. They do not stay on the phone this way, as some are Line 6's.
        settings.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 0)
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
        if let copy {
            guard request.httpMethod == "GET", let (data, type) = copy.file(url.path()) ?? Self.noPicture(url.path()) else {
                return .failure(URLError(.notConnectedToInternet))
            }
            return .success((Self.response(url, 200, ["Content-Type": type, "Cache-Control": "no-cache"]), data))
        }
        if url.path() == "/" {
            let theirs = await askPi(request, url)
            isOurs = (try? theirs.get().0.statusCode) != 200
            if !isOurs { return theirs }
        }
        if isOurs, let (data, headers) = Self.file(url.path()) { return .success((Self.response(url, 200, headers), data)) }
        return await askPi(request, url)
    }

    /// What shows offline for gear whose picture is not in the copy.
    private static func noPicture(_ path: String) -> (data: Data, type: String)? {
        guard path.hasPrefix("/pictures/"), let url = Bundle.main.url(forResource: "no-picture", withExtension: "svg") else {
            return nil
        }
        return (try? Data(contentsOf: url)).map { ($0, "image/svg+xml") }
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
        // The page waits 45 seconds for a preset that it sends, and gives up by itself.
        if url.path() == "/offline-edits", request.httpMethod == "POST" { asked.timeoutInterval = 60 }
        Keys.add(to: &asked, for: address)
        do {
            let (data, response) = try await session.data(for: asked, delegate: Redirects())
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

/// Where an answer may lead: to the same Pi, and nowhere else, as the Pi's key would go along. What is too large to be from a
/// Pi is not waited for.
///
/// What is sent to the Pi never turns into a question for it. That is what iOS makes of a POST that is answered with 302,
/// and the page would take the answer to the question for one to what it sent.
final class Redirects: NSObject, URLSessionTaskDelegate {
    /// In bytes. The largest that a Pi gives are its backups, with a few megabytes.
    private let most: Int64
    private var watching: NSKeyValueObservation?

    init(most: Int64 = 200 << 20) { self.most = most }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        watching = task.observe(\.countOfBytesReceived) { [most] task, _ in
            if task.countOfBytesReceived > most { task.cancel() }
        }
    }

    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let first = task.originalRequest, let old = first.url.flatMap({ PiAddress($0.absoluteString) }) else {
            return completionHandler(nil)
        }
        let isSecured = old.secured(by: newRequest.url) != nil
        if ["GET", "HEAD"].contains(first.httpMethod ?? "GET") {
            let isThere = newRequest.url.flatMap { PiAddress($0.absoluteString) } == old
            return completionHandler(isThere || isSecured ? newRequest : nil)
        }
        // To the same Pi with `https` it goes once more as it was.
        guard isSecured else { return completionHandler(nil) }
        var again = first
        again.url = newRequest.url
        completionHandler(again)
    }
}

import Foundation

/// Files of the Pi that somebody wants to keep, such as the sound of an idea.
@MainActor
final class PiFiles {
    private let address: PiAddress
    private let session: URLSession

    init(address: PiAddress) {
        self.address = address
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.timeoutIntervalForRequest = 30
        session = URLSession(configuration: settings)
    }

    func finish() { session.invalidateAndCancel() }

    /// It can be large, so it goes right to a file, which is called `name`.
    func file(_ path: String, name: String) async throws -> URL {
        var asked = URLRequest(url: address.url.appending(path: path))
        asked.setValue("1", forHTTPHeaderField: "X-Firewalker")
        Keys.add(to: &asked, for: address)
        let (file, response) = try await session.download(for: asked, delegate: Listening(most: 1 << 30))
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let place = Self.place(for: name)
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: place)
        return place
    }

    /// In a new folder, so that the file can have any name. Somebody else may have chosen that, so it must not lead out of there.
    nonisolated static func place(for name: String) -> URL {
        let plain = name.replacingOccurrences(of: "/", with: "_").drop { $0 == "." }.prefix(100)
        return FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: plain.isEmpty ? "file" : String(plain), directoryHint: .notDirectory)
    }
}

extension URLSession {
    /// The whole answer, if it is not larger than this, in bytes. What was packed counts as it is unpacked. The largest that a
    /// Pi gives are its backups, with a few megabytes.
    func answer(to request: URLRequest, most: Int = 200 << 20) async throws -> (Data, URLResponse) {
        let task = dataTask(with: request)
        let listener = Listening(most: most)
        task.delegate = listener
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                listener.onEnd = { continuation.resume(with: $0) }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }
}

/// Where an answer may lead: to the same Pi, and nowhere else, as the Pi's key would go along. What is too large to be from a
/// Pi is not waited for.
///
/// What is sent to the Pi never turns into a question for it. That is what iOS makes of a POST that is answered with 302,
/// and the app would take the answer to the question for one to what it sent.
///
/// The session calls it from one queue only.
final class Listening: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let most: Int
    private var data = Data()
    var onEnd: (Result<(Data, URLResponse), Error>) -> Void = { _ in }

    init(most: Int) { self.most = most }

    private var watching: NSKeyValueObservation?

    /// What goes right to a file does not come by below.
    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        guard task is URLSessionDownloadTask else { return }
        watching = task.observe(\.countOfBytesReceived) { [most] task, _ in
            if task.countOfBytesReceived > most { task.cancel() }
        }
    }

    func urlSession(_: URLSession, dataTask task: URLSessionDataTask, didReceive part: Data) {
        data.append(part)
        if data.count > most { task.cancel() }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { return onEnd(.failure(error)) }
        guard data.count <= most, let response = task.response else { return onEnd(.failure(URLError(.badServerResponse))) }
        onEnd(.success((data, response)))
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

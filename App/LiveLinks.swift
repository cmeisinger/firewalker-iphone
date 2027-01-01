import Foundation

/// The live links of the screens to the Pi: one for the pedal, and one while the tuner listens.
@MainActor
final class LiveLinks: NSObject {
    enum News {
        case open, message(String), closed
    }

    private let address: PiAddress
    private let tell: (Int, News) -> Void
    private var isFinished = false
    private var links: [Int: URLSessionWebSocketTask] = [:]
    private lazy var session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.timeoutIntervalForRequest = 10
        return URLSession(configuration: settings, delegate: self, delegateQueue: .main)
    }()

    init(address: PiAddress, tell: @escaping (Int, News) -> Void) {
        self.address = address
        self.tell = tell
    }

    func open(_ id: Int, _ path: String) {
        guard !isFinished else { return } // the system would end the app
        guard let url = address.live(path) else { return tell(id, .closed) }
        var request = URLRequest(url: url)
        Keys.add(to: &request, for: address)
        let link = session.webSocketTask(with: request)
        link.maximumMessageSize = 16 << 20
        links[id] = link
        link.resume()
        listen(id, link)
    }

    func send(_ id: Int, _ text: String) {
        guard let link = links[id] else { return }
        link.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in self?.end(id, link) }
        }
    }

    func close(_ id: Int) {
        links[id]?.cancel(with: .goingAway, reason: nil)
        links[id] = nil
    }

    /// Close all without a word, as the page that had them is gone.
    func closeAll() {
        for id in links.keys { close(id) }
    }

    /// Done with all of them for good.
    func finish() {
        isFinished = true
        closeAll()
        session.invalidateAndCancel()
    }

    private func listen(_ id: Int, _ link: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                let heard = try? await link.receive()
                guard let self, self.links[id] === link else { return }
                switch heard {
                case let .string(text): self.tell(id, .message(text))
                case .data: break
                default: return self.end(id, link)
                }
            }
        }
    }

    private func end(_ id: Int, _ link: URLSessionWebSocketTask) {
        guard links[id] === link else { return }
        links[id] = nil
        link.cancel()
        tell(id, .closed)
    }
}

extension LiveLinks: URLSessionWebSocketDelegate {
    /// The address is the right one already, and the Pi's key must not go to another.
    nonisolated func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }

    nonisolated func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        MainActor.assumeIsolated {
            guard let id = links.first(where: { $0.value === webSocketTask })?.key else { return }
            tell(id, .open)
        }
    }
}

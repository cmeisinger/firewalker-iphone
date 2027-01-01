import Network
import XCTest
@testable import Firewalker

/// What a stranger in the same network could try: to answer in the Pi's place, or to send the app elsewhere.
final class SafetyTests: XCTestCase {
    /// A small server of our own. It notes what it was asked.
    private final class Server: @unchecked Sendable {
        private let listener: NWListener
        private let queue = DispatchQueue(label: "server")
        private var heard: [String] = []
        var requests: [String] { queue.sync { heard } }
        var port: UInt16 { listener.port?.rawValue ?? 0 }

        init(_ answer: @escaping @Sendable (String) -> Data) async throws {
            listener = try NWListener(using: .tcp)
            listener.newConnectionHandler = { [unowned self] link in
                link.start(queue: queue)
                link.receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { data, _, _, _ in
                    let request = String(decoding: data ?? Data(), as: UTF8.self)
                    self.heard.append(request)
                    let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    link.send(content: answer(path), isComplete: true, completion: .contentProcessed { _ in })
                }
            }
            await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
                listener.stateUpdateHandler = { [listener] state in
                    guard case .ready = state else { return }
                    listener.stateUpdateHandler = nil
                    ready.resume()
                }
                listener.start(queue: queue)
            }
        }

        func stop() { listener.cancel() }

        static func says(_ text: String, _ head: String = "200 OK") -> Data {
            Data("HTTP/1.1 \(head)\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)".utf8)
        }

        static let likeFirewalker: @Sendable (String) -> Data = { says($0 == "/build" ? "unknown" : "[]") }
    }

    private func address(_ server: Server, _ host: String = "127.0.0.1") throws -> PiAddress {
        try XCTUnwrap(PiAddress("\(host):\(server.port)"))
    }

    @MainActor
    private func until(_ seconds: Double = 12, _ isSo: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !isSo(), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
    }

    /// Only the address that somebody chose opens by itself.
    @MainActor
    func testAStrangerIsNotOpenedWithoutAQuestion() async throws {
        let server = try await Server(Server.likeFirewalker)
        defer { server.stop() }
        let there = try address(server)
        var found: [PiAddress] = []
        let last = try XCTUnwrap(PiAddress("https://127.0.0.1:9"))
        let connecting = Connecting(last: last, byHand: false, copy: nil, usual: [there]) { found.append($0) }
        defer { connecting.stop() }
        try await until { connecting.offer != nil }
        XCTAssertEqual(connecting.offer, there)
        XCTAssert(connecting.offerInWords.contains("encrypted"), connecting.offerInWords)
        XCTAssertEqual(found, [])
        connecting.answer(false)
        try await Task.sleep(for: .seconds(3))
        XCTAssertNil(connecting.offer, "somebody said no")
        XCTAssertEqual(found, [])
    }

    @MainActor
    func testTheChosenOneOpensByItself() async throws {
        let server = try await Server(Server.likeFirewalker)
        defer { server.stop() }
        let there = try address(server)
        var found: [PiAddress] = []
        let again = Connecting(last: there, byHand: false, copy: nil, usual: []) { found.append($0) }
        try await until { !found.isEmpty }
        let typed = Connecting(last: nil, byHand: true, copy: nil, usual: []) { found.append($0) }
        typed.typed = there.shown
        typed.connect()
        try await until { found.count == 2 }
        XCTAssertEqual(found, [there, there])
        XCTAssertNil(again.offer)
        // The first time, nobody has chosen anything yet.
        let first = Connecting(last: nil, byHand: false, copy: nil, usual: [there]) { found.append($0) }
        try await until { first.offer != nil }
        first.answer(true)
        XCTAssertEqual(found.count, 3)
        // The same name without https has to be asked about, also if somebody typed it.
        let safe = try XCTUnwrap(PiAddress("https://127.0.0.1"))
        let less = Connecting(last: safe, byHand: true, copy: nil, usual: []) { found.append($0) }
        less.typed = there.shown
        less.connect()
        try await until { less.offer != nil }
        XCTAssertEqual(less.offer, there)
        XCTAssertEqual(found.count, 3)
        less.stop()
    }

    /// The key stays with the Pi that gave it, whoever asks.
    @MainActor
    func testTheKeyIsNotSentElsewhere() async throws {
        let other = try await Server(Server.likeFirewalker)
        let place = "http://localhost:\(other.port)"
        let pi = try await Server { Server.says("", "302 Found\r\nLocation: \(place)\($0)") }
        defer {
            pi.stop()
            other.stop()
        }
        let there = try address(pi)
        Keys.keep("made-up", for: there)
        defer { Keys.keep("", for: there) }
        _ = await Finder.ask(there)
        _ = try? await Copier(there, to: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)).update()
        let links = LiveLinks(address: there) { _, _ in }
        links.open(1, "/live")
        try await until(5) { pi.requests.count >= 3 }
        try await Task.sleep(for: .milliseconds(300))
        links.finish()
        XCTAssertGreaterThanOrEqual(pi.requests.count, 3)
        XCTAssert(pi.requests.allSatisfy { $0.contains("firewalker=made-up") })
        XCTAssertEqual(other.requests, [])
    }

    func testWhatIsTooLargeIsNotWaitedFor() async throws {
        let packed = try (Data(count: 4 << 20) as NSData).compressed(using: .zlib) as Data
        let server = try await Server { path in
            if path == "/plain" { return Server.says(String(repeating: "x", count: 4 << 20)) }
            // `deflate` without its frame, as iOS makes it here. It has a few kilobytes on the way.
            return Data("HTTP/1.1 200 OK\r\nContent-Encoding: deflate\r\nConnection: close\r\nContent-Length: \(packed.count)\r\n\r\n".utf8) + packed
        }
        defer { server.stop() }
        XCTAssertLessThan(packed.count, 100_000)
        for path in ["plain", "packed"] {
            let request = URLRequest(url: try address(server).url.appending(path: path))
            let (data, _) = try await URLSession.shared.answer(to: request)
            XCTAssertEqual(data.count, 4 << 20, path)
            do {
                _ = try await URLSession.shared.answer(to: request, most: 1 << 20)
                XCTFail("all of \(path) came")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .cancelled, path)
            }
        }
    }

    /// A page in the Pi's place cannot send what it reads to somebody else, nor make the app look for a Pi again.
    @MainActor
    func testAPageOnlyReachesItsPi() async throws {
        let other = try await Server(Server.likeFirewalker)
        let script = """
        const refused = [];
        addEventListener("securitypolicyviolation", (event) => refused.push(event.effectiveDirective));
        fetch("http://127.0.0.1:\(other.port)/secret").catch(() => {}).then(async () => {
          const own = await fetch("/build").then((answer) => answer.text());
          const tell = (message) => webkit.messageHandlers.firewalker.postMessage(message);
          for (let turn = 0; turn < 5; turn += 1) tell({ type: "leave" });
          if (own === "unknown" && refused.includes("connect-src")) tell({ type: "awake", on: true });
        });
        """
        let pi = try await Server { path in
            switch path {
            case "/": Server.says("<!DOCTYPE html><script src=\"/app.js\"></script>", """
                200 OK\r\nContent-Type: text/html\r\nContent-Security-Policy: default-src 'self'; connect-src 'self' ws: wss:
                """)
            case "/app.js": Server.says(script, "200 OK\r\nContent-Type: text/javascript")
            case "/build": Server.says("unknown")
            default: Server.says("[]")
            }
        }
        defer {
            pi.stop()
            other.stop()
        }
        var edits = OfflineEdits()
        edits.folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let screens = ScreensController(address: try address(pi), edits: edits)
        screens.updateCopy = { false }
        var left = 0
        screens.onLeave = { left += 1 }
        UIApplication.shared.isIdleTimerDisabled = false
        screens.loadViewIfNeeded()
        try await until { UIApplication.shared.isIdleTimerDisabled }
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "the page did not run to its end, or was not refused anything")
        XCTAssertEqual(other.requests, [])
        XCTAssertEqual(left, 0, "only the offline copy can be left")
        screens.finish()
    }
}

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

    /// An idea has no backup. If the question said that it can come back from S3, the copy has to be there at the yes too.
    @MainActor
    func testAnIdeaStaysIfItsCopyIsGone() async throws {
        let idea = Idea(id: "a", made: 0, preset: "", name: "Riff", seconds: 1)
        let whole = IdeaCopies.There(isThere: true, isWhole: true)
        for (answer, isDeleted) in [
            (Server.says(#"{"is_there":true,"is_whole":true}"#), true), (Server.says(#"{"is_there":false,"is_whole":false}"#), false),
            (Server.says(#"{"is_there":true,"is_whole":false}"#), false), (Server.says(#"{"problem":"S3 is away."}"#, "502 Bad Gateway"), false),
        ] {
            let server = try await Server { _ in answer }
            defer { server.stop() }
            let copies = IdeaCopies(link: PiLink(address: try address(server)))
            var deleted: [String] = []
            await copies.deleteHere(.init(idea: idea, there: whole, canLook: true)) { deleted.append($0.id) }
            XCTAssertEqual(deleted, isDeleted ? ["a"] : [])
            XCTAssertEqual(server.requests.filter { $0.hasPrefix("GET /remote/ideas/a ") }.count, 1)
            if !isDeleted { XCTAssert(copies.link.message.contains("nothing was deleted"), copies.link.message) }
            // Somebody who read that it cannot be undone is not kept waiting.
            await copies.deleteHere(.init(idea: idea, there: .init(isThere: false, isWhole: false), canLook: true)) { deleted.append($0.id) }
            XCTAssertEqual(deleted.count, isDeleted ? 2 : 1)
            XCTAssertEqual(server.requests.count, 1)
        }
    }

    /// The other way round: the question said that it stays on the Pi.
    @MainActor
    func testACopyStaysIfTheIdeaIsGone() async throws {
        let copy = CopiedIdea(id: "a", about: nil, hasSound: true, bytes: 1)
        let (stays, last) = (IdeaCopies.Dropping(idea: copy, staysOnPi: true), IdeaCopies.Dropping(idea: copy, staysOnPi: false))
        XCTAssertNil(stays.problem(isHere: true, isOnline: true))
        XCTAssertEqual(stays.problem(isHere: false, isOnline: true)?.contains("nothing was deleted"), true)
        XCTAssertEqual(stays.problem(isHere: true, isOnline: false)?.contains("nothing was deleted"), true)
        XCTAssertNil(last.problem(isHere: false, isOnline: true), "the question said that it may be the last")
        let server = try await Server { _ in Server.says("") }
        defer { server.stop() }
        let copies = IdeaCopies(link: PiLink(address: try address(server)))
        await copies.deleteCopy(stays)
        XCTAssertEqual(server.requests, [])
        await copies.deleteCopy(last)
        XCTAssert(server.requests.first?.hasPrefix("POST /remote/ideas/delete ") == true)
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

    /// The key goes along with each request, so the app must not be led to somebody else, also not with a file to keep.
    @MainActor
    func testAFileIsOnlyFromItsPi() async throws {
        let other = try await Server { _ in Server.says("stolen") }
        let pi = try await Server { path in
            switch path {
            case "/ideas/1/sound": Server.says("", "302 Found\r\nLocation: http://127.0.0.1:\(other.port)/secret")
            case "/ideas/2/sound": Server.says("a sound")
            default: Server.says("no", "404 Not Found")
            }
        }
        defer {
            pi.stop()
            other.stop()
        }
        let files = PiFiles(address: try address(pi))
        defer { files.finish() }
        for path in ["/ideas/1/sound", "/ideas/3/sound"] {
            do {
                _ = try await files.file(path, name: "Riff.wav")
                XCTFail("\(path) is no file")
            } catch {}
        }
        XCTAssertEqual(other.requests, [])
        let place = try await files.file("/ideas/2/sound", name: "Riff.wav")
        defer { try? FileManager.default.removeItem(at: place.deletingLastPathComponent()) }
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "a sound")
        XCTAssertEqual(place.lastPathComponent, "Riff.wav")
    }

    /// The whole app with one Pi asks only that one. Without the list of gear, it goes back to where that is explained.
    @MainActor
    func testTheAppGoesBackWithoutTheListOfGear() async throws {
        let pi = try await Server { $0 == "/build" ? Server.says("unknown") : Server.says("no", "404 Not Found") }
        defer { pi.stop() }
        var edits = OfflineEdits()
        edits.folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let app = PiController(address: try address(pi), edits: edits)
        app.updateCopy = { false }
        var isBack = false
        app.onNeedsFiles = { isBack = true }
        app.loadViewIfNeeded()
        try await until { isBack }
        XCTAssert(isBack)
        XCTAssertEqual(app.pages.shown, .page(.start))
        app.finish()
    }
}

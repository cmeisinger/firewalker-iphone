import WebKit
import XCTest
@testable import Firewalker

final class OfflineEditsTests: XCTestCase {
    private var edits = OfflineEdits()

    override func setUp() {
        edits.folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: edits.folder) }

    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: edits.folder.path)) ?? [] }

    func testTheyComeBackAsTheyWere() throws {
        XCTAssertNil(edits.kept())
        XCTAssertEqual(edits.count, 0)
        // A number that would be rounded, and letters that end a line in JavaScript.
        let some = #"{"format":1,"slots":{"3":{"stored":{"name":"Höhe \u2028 \"x\"","value":0.30000001192092896}}}}"#
        try edits.keep(some)
        XCTAssertEqual(edits.kept(), some)
        XCTAssertEqual(edits.count, 1)
        try edits.keep(#"{"format":1,"slots":{}}"#)
        XCTAssertEqual(edits.count, 0)
        XCTAssertEqual(files, ["edits.json"])
    }

    /// What was sent stays until the copy has it, but it is no change any more, unless there is something new.
    func testWhatWasSentDoesNotCount() throws {
        let sent = #""stored":{},"sent":{"fingerprint":"1f0c","at":1798790000,"before":null}"#
        try edits.keep(#"{"format":1,"slots":{"1":{"stored":{}},"2":{\#(sent)},"3":{\#(sent),"playing":{}}}}"#)
        XCTAssertEqual(edits.count, 2)
    }

    func testWhatIsNoneDoesNotReplaceThem() throws {
        let some = #"{"format":1,"slots":{"0":{}}}"#
        try edits.keep(some)
        for bad in ["", "null", "[]", #"{"format":1}"#, #"{"format":1,"slots":{"0""#] {
            XCTAssertThrowsError(try edits.keep(bad), bad)
        }
        XCTAssertEqual(edits.kept(), some)
    }

    func testWhatCannotBeReadIsPutAside() throws {
        try edits.keep(#"{"format":1,"slots":{"0":{}}}"#)
        try Data("half a fi".utf8).write(to: edits.folder.appending(path: "edits.json"))
        XCTAssertNil(edits.kept())
        try edits.keep(#"{"format":1,"slots":{"1":{}}}"#)
        XCTAssertEqual(files.count, 2)
        let aside = try XCTUnwrap(files.first { $0.hasPrefix("unreadable") })
        XCTAssertEqual(try String(contentsOf: edits.folder.appending(path: aside), encoding: .utf8), "half a fi")
    }

    /// A newer format is the page's to refuse. Here it has to stay as it is.
    func testALaterFormatIsPassedOn() throws {
        let later = #"{"format":9,"slots":{"0":{}},"more":true}"#
        try edits.keep(later)
        XCTAssertEqual(edits.kept(), later)
    }

    /// A page in place of Firewalker's, in the app's own web view.
    @MainActor
    private func open(_ page: String) throws -> (ScreensController, WKWebView) {
        let copy = edits.folder.appending(path: "copy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try Data("<!DOCTYPE html><div id=start></div><button id=go-offline disabled></button>\(page)".utf8)
            .write(to: copy.appending(path: "0"))
        let address = try XCTUnwrap(PiAddress("test-pi.local"))
        let about = OfflineCopy.About(address: address.url, build: "abc1234", backedUp: nil,
                                      files: ["/": .init(name: "0", type: "text/html")])
        try JSONEncoder().encode(about).write(to: copy.appending(path: OfflineCopy.list))
        let screens = ScreensController(address: address, copy: try XCTUnwrap(OfflineCopy(in: copy)), edits: edits)
        return (screens, try XCTUnwrap(screens.view.subviews.first as? WKWebView))
    }

    /// Wait for something, such as the page. The first one after a start can take most of a minute on GitHub's computers.
    @MainActor
    private func wait(for isThere: () async -> Bool) async throws {
        for _ in 0..<1200 {
            if await isThere() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw URLError(.timedOut)
    }

    @MainActor
    private func isLoaded(_ web: WKWebView) async -> Bool {
        let script = "return document.readyState === 'complete' && Boolean(window.firewalkerStart) && !window.old"
        return (try? await web.callAsyncJavaScript(script, contentWorld: .page) as? Bool) == true
    }

    /// Firewalker's page waits half a second with a knob that is being turned. Leaving must not lose the last of it.
    @MainActor
    func testLeavingKeepsTheLastChange() async throws {
        let last = #"{"format":1,"slots":{"7":{}}}"#
        let (screens, web) = try open("""
        <button id=leave-offline></button><script>
        document.getElementById("leave-offline").onclick = () => { firewalkerApp.offline.keep(\(last)); };
        </script>
        """)
        var keptWhenLeft: [String?] = []
        screens.onLeave = { keptWhenLeft.append(self.edits.kept()) }
        try await wait { await isLoaded(web) }
        _ = try? await web.callAsyncJavaScript("document.getElementById('leave-offline').click()", contentWorld: .page)
        try await wait { !keptWhenLeft.isEmpty }
        XCTAssertEqual(keptWhenLeft, [last])
        screens.finish()
    }

    /// The app can also close the page by itself.
    @MainActor
    func testClosingKeepsTheLastChange() async throws {
        let last = #"{"format":1,"slots":{"8":{}}}"#
        var (screens, web): (ScreensController?, WKWebView?) = try open("""
        <script>addEventListener("pagehide", () => { firewalkerApp.offline.keep(\(last)); });</script>
        """)
        try await wait { await isLoaded(web!) }
        screens?.finish()
        (screens, web) = (nil, nil)
        for _ in 0..<50 where edits.kept() == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(edits.kept(), last)
    }

    /// It stays a moment for that. What else it asks for then must not reach the app.
    @MainActor
    func testAClosedPageOnlyKeepsEdits() async throws {
        let last = #"{"format":1,"slots":{"9":{}}}"#
        let (screens, web) = try open("""
        <script>addEventListener("pagehide", () => {
          webkit.messageHandlers.firewalker.postMessage({ type: "awake", on: true });
          webkit.messageHandlers.firewalker.postMessage({ type: "choose" });
          firewalkerApp.offline.keep(\(last));
        });</script>
        """)
        var chosen = false
        screens.onChoose = { chosen = true }
        try await wait { await isLoaded(web) }
        screens.finish()
        for _ in 0..<50 where edits.kept() == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(edits.kept(), last)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        XCTAssertFalse(chosen)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Once changes are on the pedal, the copy has to have them too. One that comes while the copy is made needs another.
    @MainActor
    func testTheCopyFollowsWhatIsKeptWhileConnected() async throws {
        // Nobody is there, so the screens that come with the app show.
        let screens = ScreensController(address: try XCTUnwrap(PiAddress("127.0.0.1:9")), edits: edits)
        var copies = 0
        screens.updateCopy = {
            copies += 1
            try? await Task.sleep(for: .seconds(1))
            return true
        }
        let web = try XCTUnwrap(screens.view.subviews.first as? WKWebView)
        defer { screens.finish() }
        func keep() async throws {
            _ = try await web.callAsyncJavaScript(
                "await firewalkerApp.offline.keep({ format: 1, slots: {} }); return true", contentWorld: .page
            )
        }
        try await wait { await isLoaded(web) }
        XCTAssertEqual(copies, 0)
        try await keep()
        try await wait { copies == 1 }
        try await keep()
        try await wait { copies == 2 }
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(copies, 2)
    }

    /// The copy itself cannot be brought up to date without the Pi.
    @MainActor
    func testTheCopyStaysWithoutThePi() async throws {
        let (screens, web) = try open("")
        defer { screens.finish() }
        var copies = 0
        screens.updateCopy = { copies += 1; return true }
        try await wait { await isLoaded(web) }
        _ = try await web.callAsyncJavaScript(
            "await firewalkerApp.offline.keep({ format: 1, slots: {} }); return true", contentWorld: .page
        )
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(copies, 0)
    }

    /// The page forgets what was sent before the copy has it. If the app ends in between, Offline would show the old preset.
    @MainActor
    func testWhatWasSentShowsUntilTheCopyHasIt() async throws {
        let (gone, new) = (#"{"stored":{"tempo":93.1},"sent":{"fingerprint":"1f0c"}}"#, #"{"stored":{"tempo":80}}"#)
        try edits.keep(#"{"format":1,"slots":{"1":\#(gone),"2":\#(new)}}"#)
        let address = try XCTUnwrap(PiAddress("127.0.0.1:9"))
        let shown = "return Object.entries(firewalkerApp.offline.edits?.slots ?? {}).map(([i, e]) => i + ':' + e.stored.tempo).join()"
        func look(_ work: (ScreensController, WKWebView) async throws -> Void = { _, _ in }) async throws -> String? {
            let screens = ScreensController(address: address, edits: edits)
            screens.updateCopy = { false }
            let web = try XCTUnwrap(screens.view.subviews.first as? WKWebView)
            defer { screens.finish() }
            try await wait { await isLoaded(web) }
            let before = try await web.callAsyncJavaScript(shown, contentWorld: .page) as? String
            try await work(screens, web)
            return before
        }
        func forget(_ web: WKWebView) async throws {
            _ = try await web.callAsyncJavaScript(
                "await firewalkerApp.offline.keep({ format: 1, slots: { 2: { stored: { tempo: 81 } } } }); return true",
                contentWorld: .page
            )
        }
        var copies = 0
        let first = try await look { screens, web in
            screens.updateCopy = { copies += 1; return false } // the Pi went away
            try await forget(web)
            try await wait { copies == 1 }
        }
        XCTAssertEqual(first, "1:93.1,2:80")
        XCTAssertEqual(edits.count, 1)
        let second = try await look { screens, web in
            screens.updateCopy = { copies += 1; return true }
            try await forget(web)
            try await wait { copies == 2 }
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTAssertEqual(second, "1:93.1,2:81")
        let third = try await look()
        XCTAssertEqual(third, "2:81")
    }

    /// The system ends the app if a link is asked for after the links are done.
    @MainActor
    func testNoLinkOpensAfterTheLast() throws {
        let links = LiveLinks(address: try XCTUnwrap(PiAddress("127.0.0.1:9"))) { _, _ in }
        links.finish()
        links.open(1, "/live")
    }

    @MainActor
    func testThePageGetsWhatWasKeptLast() async throws {
        let (screens, web) = try open("")
        defer { screens.finish() }
        func ask(_ script: String) async throws -> String? {
            try await web.callAsyncJavaScript(script, contentWorld: .page) as? String
        }
        let now = "return JSON.stringify(firewalkerApp.offline.edits)"

        try await wait { await isLoaded(web) }
        var has = try await ask(now)
        XCTAssertEqual(has, "null")
        let some = #"{"format":1,"slots":{"3":{"stored":{"name":"Höhe \"x\""}}}}"#
        _ = try await ask("window.old = true; await firewalkerApp.offline.keep(\(some))")
        XCTAssertEqual(edits.kept(), some)

        // As Firewalker's page does it for another version.
        _ = try? await ask("location.reload()")
        try await wait { await isLoaded(web) }
        has = try await ask(now)
        XCTAssertEqual(has, some)

        // What cannot be kept is not taken for kept.
        has = try await ask("return firewalkerApp.offline.keep({}).then(() => 'kept', () => 'refused')")
        XCTAssertEqual(has, "refused")
        XCTAssertEqual(edits.kept(), some)
    }
}

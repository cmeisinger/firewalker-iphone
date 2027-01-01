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
        XCTAssertEqual(files.sorted(), ["Earlier", "edits.json"])
    }

    private func slots() throws -> [String: Any] {
        let all = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(edits.kept()).utf8)) as? [String: Any]
        return try XCTUnwrap(all?["slots"] as? [String: Any])
    }

    /// The page comes from whoever answers, and could throw away what was not sent.
    func testAPageCannotPushOutWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        for turn in 0..<300 { // more than there is room for
            try edits.keep(#"{"format":1,"slots":{"5":{"stored":{"name":"Junk \#(turn)"}}}}"#)
            try edits.keep(#"{"format":1,"slots":{}}"#)
        }
        XCTAssertEqual(edits.count, 0)
        let mine = try XCTUnwrap(edits.earlierVersions().first { $0.slots == [3] })
        try edits.keep(#"{"format":1,"slots":{"8":{"stored":{}}}}"#)
        try edits.bringBack(mine)
        XCTAssertEqual(Set(try slots().keys), ["3", "8"])
        XCTAssertEqual(((try slots()["3"] as? [String: Any])?["stored"] as? [String: String])?["name"], "Mine")
        XCTAssertFalse(edits.earlierVersions().contains { $0.slots == [3] }, "it is there already")
        let all = try FileManager.default.contentsOfDirectory(atPath: edits.folder.appending(path: "Earlier").path)
        XCTAssertLessThanOrEqual(all.count, 410)
    }

    /// Nor by making the app open the Pi again and again.
    func testOpeningAgainDoesNotPushOutWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        for turn in 0..<25 {
            for slot in 10..<35 { try edits.keep(#"{"format":1,"slots":{"\#(slot)":{"stored":{"name":"Junk \#(turn)"}}}}"#) }
            try edits.open(for: pi, copied: nil)
        }
        XCTAssert(edits.earlierVersions().contains { $0.slots == [3] })
    }

    /// Those that are older than a month go, if there are enough others.
    func testOldVersionsGo() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        let earlier = edits.folder.appending(path: "Earlier", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        for day in 1...40 {
            let time = String(format: "%015.0f", (Date().timeIntervalSince1970 - Double(day) * 86400) * 1000)
            try Data(#"{"format":1,"slots":{"\#(day)":{}}}"#.utf8).write(to: earlier.appending(path: "\(time)-abcd-opened.json"))
        }
        try edits.keep(#"{"format":1,"slots":{"99":{}}}"#)
        try edits.open(for: pi, copied: nil)
        let slots = edits.earlierVersions().flatMap(\.slots)
        // The one of day 30 is a moment older than that by now. What is there now is not listed.
        XCTAssertEqual(slots.sorted(), Array(1...29))
    }

    func testAnotherFormatDoesNotKeepThemAway() throws {
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.keep(#"{"format":99,"slots":{"4":{}}}"#)
        try edits.bringBack(XCTUnwrap(edits.earlierVersions().first))
        XCTAssertEqual(Array(try slots().keys), ["3"])
        XCTAssertEqual(edits.earlierVersions().map(\.slots), [[4]])
    }

    func testTooMuchIsRefused() throws {
        try edits.keep(#"{"format":1,"slots":{"3":{}}}"#)
        XCTAssertThrowsError(try edits.keep(#"{"format":1,"slots":{"4":"\#(String(repeating: "x", count: 21 << 20))"}}"#))
        XCTAssertEqual(edits.count, 1)
        XCTAssertNotNil(try slots()["3"])
    }

    /// Not a slot less, but another content.
    func testAPageCannotReplaceWhatWasThere() throws {
        let pi = try XCTUnwrap(PiAddress("test-pi.local"))
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Mine"}}}}"#)
        try edits.open(for: pi, copied: nil)
        try edits.keep(#"{"format":1,"slots":{"3":{"stored":{"name":"Junk"}}}}"#)
        try edits.bringBack(XCTUnwrap(edits.earlierVersions().first))
        XCTAssertEqual(((try slots()["3"] as? [String: Any])?["stored"] as? [String: String])?["name"], "Mine")
    }

    /// Changes for one pedal must not end up on another one.
    func testEachPedalHasItsOwn() throws {
        let (one, two) = (try XCTUnwrap(PiAddress("one.local")), try XCTUnwrap(PiAddress("two.local")))
        let secure = try XCTUnwrap(PiAddress("https://one.local"))
        let (mine, other) = (#"{"format":1,"slots":{"1":{"stored":{}}}}"#, #"{"format":1,"slots":{"2":{"stored":{}}}}"#)
        try edits.keep(mine) // from before the app noted whose they are
        XCTAssertNil(edits.another(than: one, copied: nil))
        XCTAssertEqual(edits.another(than: two, copied: one), one)
        try edits.open(for: one, copied: nil)
        XCTAssertNil(edits.another(than: secure, copied: nil))
        try edits.open(for: secure, copied: nil)
        XCTAssertEqual(edits.another(than: two, copied: two), secure)
        try edits.open(for: two, copied: nil)
        XCTAssertNil(edits.kept())
        XCTAssertEqual(edits.earlierVersions(), [])
        try edits.keep(other)
        XCTAssertNil(edits.another(than: secure, copied: nil), "its own are waiting, so it is known")
        try edits.open(for: secure, copied: nil)
        XCTAssertEqual(edits.kept(), mine)
        try edits.open(for: two, copied: nil)
        XCTAssertEqual(edits.kept(), other)
        // The same one under another address.
        let moved = try XCTUnwrap(PiAddress("192.168.1.20"))
        XCTAssertEqual(edits.another(than: moved, copied: nil), two)
        try edits.open(for: moved, copied: nil, isSame: true)
        XCTAssertEqual(edits.kept(), other)
        XCTAssertNil(edits.another(than: moved, copied: nil))
    }

    /// As while the device is locked.
    func testWhatCannotBeReadNowIsNotReplaced() throws {
        let (some, file) = (#"{"format":1,"slots":{"0":{}}}"#, edits.folder.appending(path: "edits.json"))
        try edits.keep(some)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertNil(edits.kept())
        XCTAssertThrowsError(try edits.keep(#"{"format":1,"slots":{}}"#))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(edits.kept(), some)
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
        // A page may only run scripts from files, as Firewalker's own does.
        let parts = page.components(separatedBy: "<script>")
        let script = parts.count > 1 ? parts[1].replacingOccurrences(of: "</script>", with: "") : ""
        let whole = "<!DOCTYPE html><div id=start></div><button id=go-offline disabled></button>\(parts[0])<script src=/app.js></script>"
        for (name, text) in [("0", whole), ("1", script)] { try Data(text.utf8).write(to: copy.appending(path: name)) }
        let address = try XCTUnwrap(PiAddress("test-pi.local"))
        let about = OfflineCopy.About(address: address.url, build: "abc1234", backedUp: nil,
                                      files: ["/": .init(name: "0", type: "text/html"), "/app.js": .init(name: "1", type: "text/javascript")])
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

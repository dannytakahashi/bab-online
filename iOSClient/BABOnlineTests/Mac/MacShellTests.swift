#if os(macOS)
import XCTest
import AppKit
@testable import BAB_Online

/// The Mac app shell (Mac PR3): Cmd-Q (`applicationShouldTerminate`) and Cmd-W / the close button
/// (`windowShouldClose` through MacWindowCloseGuard) while seated go through the table's Leave
/// (SeatedLeave): Exit leaves, then quits or closes; Cancel keeps the window; off a seat they quit
/// and close at once. Every quit sends the SFU room's sfuLeave first.
@MainActor
final class MacShellTests: XCTestCase {
    final class Owner {}

    final class Timers {
        var due: [@MainActor () -> Void] = []
        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) { due.append(work) }
        @MainActor func run() { let now = due; due = []; now.forEach { $0() } }
    }

    /// A table whose Leave alert is answered by the test.
    final class Table {
        var seated = true
        var asks: [@MainActor (Bool) -> Void] = []
        @MainActor func answer(_ exit: Bool) { asks.removeFirst()(exit) }
    }

    private struct Rig {
        let delegate: MacAppDelegate
        let leave: SeatedLeave
        let timers: Timers
        /// SeatedLeave's next-turn queue (what waits for the table runs there).
        let soon: Timers
        let table: Table
        let owner: Owner
    }

    private var quits = 0
    private var sfuLeaves = 0
    private var reveals = 0

    private func rig(table: Bool = true) -> Rig {
        let timers = Timers(), soon = Timers()
        let leave = SeatedLeave(after: { timers.after($0, $1) }, soon: { soon.after(0, $0) })
        let t = Table(), owner = Owner()
        if table {
            leave.install(owner: owner) { answered in
                guard t.seated else { return false }
                t.asks.append(answered)
                return true
            }
        }
        let d = MacAppDelegate(seatedLeave: leave, terminate: { [weak self] in self?.quits += 1 },
                               leaveVoiceRoom: { [weak self] in self?.sfuLeaves += 1 },
                               reveal: { [weak self] in self?.reveals += 1 },
                               windowShown: { true }, whenShown: { _ in XCTFail("the window is on screen: no wait") })
        return Rig(delegate: d, leave: leave, timers: timers, soon: soon, table: t, owner: owner)
    }

    func testOffATableQuitAndCloseGoThroughAtOnce() {
        let r = rig(table: false)
        XCTAssertEqual(r.delegate.terminateReply(), .terminateNow)
        XCTAssertEqual(sfuLeaves, 1, "the SFU leave before quitting")
        XCTAssertTrue(r.delegate.shouldClose(NSWindow()))
    }

    func testAPureSpectatorQuitsAtOnce() {
        let r = rig()
        r.table.seated = false
        XCTAssertEqual(r.delegate.terminateReply(), .terminateNow)
        XCTAssertTrue(r.table.asks.isEmpty)
    }

    /// Seated, Cmd-Q asks and the quit is cancelled; Cancel keeps the app; Exit waits for the table
    /// to go, then quits again, and that quit goes through (with the SFU leave).
    func testSeatedQuitAsksThenExitQuitsOnceTheTableIsGone() {
        let r = rig()
        XCTAssertEqual(r.delegate.terminateReply(), .terminateCancel)
        XCTAssertEqual(r.table.asks.count, 1)
        XCTAssertEqual(reveals, 1, "the window comes forward for the sheet")
        XCTAssertEqual(sfuLeaves, 0)
        r.table.answer(false)
        XCTAssertEqual(quits, 0, "Cancel keeps the app")
        XCTAssertFalse(r.delegate.exitConfirmed)

        XCTAssertEqual(r.delegate.terminateReply(), .terminateCancel, "asks again")
        r.table.answer(true)
        XCTAssertEqual(quits, 0, "waits for the leave to land")
        r.leave.remove(owner: r.owner)  // the server's leftGame took the table down
        XCTAssertEqual(quits, 0, "never inside the table's onDisappear")
        r.soon.run()
        XCTAssertEqual(quits, 1)
        XCTAssertTrue(r.delegate.exitConfirmed)
        XCTAssertEqual(r.delegate.terminateReply(), .terminateNow)
        XCTAssertEqual(sfuLeaves, 1)
        r.timers.run()
        XCTAssertEqual(quits, 1, "once")
    }

    /// The leave never answered: the quit goes ahead after SeatedLeave.leaveWait.
    func testExitQuitsAfterTheWaitWhenTheTableStays() {
        let r = rig()
        XCTAssertEqual(r.delegate.terminateReply(), .terminateCancel)
        r.table.answer(true)
        r.timers.run()
        XCTAssertEqual(quits, 1)
        XCTAssertEqual(r.delegate.terminateReply(), .terminateNow, "no second question")
        XCTAssertTrue(r.delegate.shouldClose(NSWindow()), "nor for the window's close (the table is still up)")
        XCTAssertTrue(r.table.asks.isEmpty)
    }

    /// Seated, Cmd-W / the close button keep the window and ask; Cancel keeps it; Exit closes it
    /// once the table is gone (and the close then quits without asking).
    func testSeatedCloseAsksThenExitClosesTheWindow() {
        let r = rig()
        let w = NSWindow(contentRect: CGRect(origin: TestWindow.offscreenOrigin, size: CGSize(width: 200, height: 200)),
                         styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        var closes = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: nil) { _ in
            closes += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertFalse(r.delegate.shouldClose(w))
        r.table.answer(false)
        XCTAssertEqual(closes, 0, "Cancel keeps the window")
        XCTAssertFalse(r.delegate.shouldClose(w))
        r.table.answer(true)
        r.leave.remove(owner: r.owner)
        XCTAssertEqual(closes, 0, "never inside the table's onDisappear")
        r.soon.run()
        XCTAssertEqual(closes, 1, "Exit closed the window")
        XCTAssertTrue(r.delegate.shouldClose(w))
        XCTAssertEqual(r.delegate.terminateReply(), .terminateNow)
    }

    /// A quit from the Dock's menu while the app is hidden or the window is in the Dock: the window
    /// is brought back and the quit cancelled without asking (a sheet needs a window on screen);
    /// once the window is back the quit runs again and asks there.
    func testAQuitWithTheWindowOffScreenAsksOnceItIsBack() {
        var shown = false
        var waiting: [@MainActor () -> Void] = []
        let timers = Timers(), soon = Timers()
        let leave = SeatedLeave(after: { timers.after($0, $1) }, soon: { soon.after(0, $0) })
        let t = Table(), owner = Owner()
        leave.install(owner: owner) { answered in
            t.asks.append(answered)
            return true
        }
        let d = MacAppDelegate(seatedLeave: leave, terminate: { [weak self] in self?.quits += 1 },
                               leaveVoiceRoom: { [weak self] in self?.sfuLeaves += 1 },
                               reveal: { [weak self] in self?.reveals += 1 },
                               windowShown: { shown }, whenShown: { waiting.append($0) })
        XCTAssertEqual(d.terminateReply(), .terminateCancel)
        XCTAssertEqual(reveals, 1, "the window is brought back")
        XCTAssertTrue(t.asks.isEmpty, "no sheet on a window that is not on screen")
        XCTAssertEqual(waiting.count, 1)
        shown = true
        waiting.removeFirst()()
        XCTAssertEqual(quits, 1, "the quit runs again once the window is back")
        XCTAssertEqual(d.terminateReply(), .terminateCancel, "NSApp.terminate's second ask")
        XCTAssertEqual(t.asks.count, 1, "asked on the window")
        XCTAssertTrue(waiting.isEmpty, "no second wait")
        t.answer(false)
        XCTAssertEqual(quits, 1, "Cancel keeps the app")
        XCTAssertEqual(sfuLeaves, 0)

        // the window never comes back (the wait ran out): it still asks (and the presenter answers
        // Cancel with no window), never waits twice
        shown = false
        XCTAssertEqual(d.terminateReply(), .terminateCancel)
        waiting.removeFirst()()
        XCTAssertEqual(quits, 2)
        XCTAssertEqual(d.terminateReply(), .terminateCancel)
        XCTAssertEqual(t.asks.count, 1)
        XCTAssertTrue(waiting.isEmpty)
        withExtendedLifetime(owner) {}
    }

    // MARK: MacWindowCloseGuard

    final class InnerDelegate: NSObject, NSWindowDelegate {
        var shouldCloseAnswer = true
        var asked = 0
        var resized = 0
        func windowShouldClose(_ sender: NSWindow) -> Bool { asked += 1; return shouldCloseAnswer }
        func windowDidResize(_ notification: Notification) { resized += 1 }
    }

    /// The guard asks first, then the window's own (SwiftUI's) delegate; everything else reaches
    /// that delegate unchanged.
    func testTheCloseGuardAsksFirstAndForwardsTheRest() {
        let inner = InnerDelegate()
        var allow = false
        let guarded = MacWindowCloseGuard(inner: inner) { _ in allow }
        let w = NSWindow(contentRect: CGRect(origin: TestWindow.offscreenOrigin, size: CGSize(width: 200, height: 200)),
                         styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.delegate = guarded
        XCTAssertFalse(guarded.windowShouldClose(w))
        XCTAssertEqual(inner.asked, 0, "refused before the inner delegate is asked")
        allow = true
        XCTAssertTrue(guarded.windowShouldClose(w))
        XCTAssertEqual(inner.asked, 1)
        inner.shouldCloseAnswer = false
        XCTAssertFalse(guarded.windowShouldClose(w), "the inner delegate still has its say")

        XCTAssertTrue(guarded.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        XCTAssertFalse(guarded.responds(to: #selector(NSWindowDelegate.windowDidMiniaturize(_:))))
        w.setContentSize(CGSize(width: 300, height: 260))
        XCTAssertEqual(inner.resized, 1, "a delegate message reaches the inner delegate")
        w.delegate = nil
    }

    /// Only the app's main window ("main", SwiftUI's scene id) is guarded; panels, sheets and
    /// windows that cannot close are not.
    func testOnlyTheMainWindowIsGuarded() {
        func window(_ id: String?, _ style: NSWindow.StyleMask = [.titled, .closable]) -> NSWindow {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: style, backing: .buffered, defer: true)
            w.isReleasedWhenClosed = false
            if let id { w.identifier = NSUserInterfaceItemIdentifier(id) }
            return w
        }
        XCTAssertTrue(MacWindowCloseGuard.isMainWindow(window("main")))
        XCTAssertTrue(MacWindowCloseGuard.isMainWindow(window("main-AppWindow-1")))
        XCTAssertFalse(MacWindowCloseGuard.isMainWindow(window("stats")))
        XCTAssertFalse(MacWindowCloseGuard.isMainWindow(window(nil)))
        XCTAssertFalse(MacWindowCloseGuard.isMainWindow(window("main", [.titled])))
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable],
                            backing: .buffered, defer: true)
        panel.identifier = NSUserInterfaceItemIdentifier("main")
        XCTAssertFalse(MacWindowCloseGuard.isMainWindow(panel))
    }
}
#endif

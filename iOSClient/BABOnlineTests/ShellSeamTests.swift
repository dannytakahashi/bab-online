import XCTest
@testable import BAB_Online

/// The platform-neutral seams Mac PR3's app shell uses: SeatedLeave (Cmd-W / Cmd-Q at the table
/// through the in-game Leave), TurnAttention (the Dock bounce on my turn; nothing on iOS) and
/// clientHello's client name.
@MainActor
final class ShellSeamTests: XCTestCase {
    final class Owner {}

    /// Timers run by hand.
    final class Timers {
        var due: [@MainActor () -> Void] = []
        func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) { due.append(work) }
        @MainActor func run() { let now = due; due = []; now.forEach { $0() } }
    }

    // MARK: SeatedLeave

    func testNoTableAsksNothing() {
        let leave = SeatedLeave(after: { _, _ in })
        XCTAssertFalse(leave.hasTable)
        XCTAssertFalse(leave.request { _ in XCTFail("no answer without a table") })
        var done = 0
        leave.afterLeaving { done += 1 }
        XCTAssertEqual(done, 1, "no table: at once")
    }

    func testTheTablesAskAnswersAndAPureSpectatorIsNotAsked() {
        let leave = SeatedLeave(after: { _, _ in })
        let owner = Owner()
        var seated = true
        var pending: [@MainActor (Bool) -> Void] = []
        leave.install(owner: owner) { answered in
            guard seated else { return false }
            pending.append(answered)
            return true
        }
        var answers: [Bool] = []
        XCTAssertTrue(leave.request { answers.append($0) })
        pending.removeFirst()(false)
        XCTAssertEqual(answers, [false])
        seated = false
        XCTAssertFalse(leave.request { answers.append($0) }, "a pure spectator closes and quits at once")
        XCTAssertEqual(answers, [false])
    }

    /// After Exit, the close or quit waits for the table to go, at most `leaveWait`, and runs once.
    func testAfterLeavingWaitsForTheTableOrTheTimeoutOnce() {
        let timers = Timers(), soon = Timers()
        let leave = SeatedLeave(after: { timers.after($0, $1) }, soon: { soon.after(0, $0) })
        let owner = Owner()
        leave.install(owner: owner) { _ in true }
        var done = 0
        leave.afterLeaving { done += 1 }
        XCTAssertEqual(done, 0, "waits for the table to go")
        leave.remove(owner: owner)
        XCTAssertEqual(done, 0, "never inside the table's onDisappear")
        soon.run()
        XCTAssertEqual(done, 1, "the next main-queue turn")
        XCTAssertFalse(leave.hasTable)
        timers.run()
        XCTAssertEqual(done, 1, "the timeout after the table went does nothing")

        // the server never answers: the wait runs out
        let owner2 = Owner()
        leave.install(owner: owner2) { _ in true }
        leave.afterLeaving { done += 1 }
        timers.run()
        XCTAssertEqual(done, 2)
        leave.remove(owner: owner2)
        soon.run()
        XCTAssertEqual(done, 2, "once")
    }

    /// A late removal by an older table (a new table already installed) changes nothing.
    func testAnOlderTablesRemovalKeepsTheNewTable() {
        let leave = SeatedLeave(after: { _, _ in })
        let old = Owner(), new = Owner()
        leave.install(owner: old) { _ in true }
        leave.install(owner: new) { _ in true }
        leave.remove(owner: old)
        XCTAssertTrue(leave.hasTable)
        XCTAssertTrue(leave.request { _ in })
        leave.remove(owner: new)
        XCTAssertFalse(leave.hasTable)
    }

    // MARK: TurnAttention

    final class Attention {
        var active = false
        var nextId = 0
        var requests: [Int] = []
        var cancels: [Int] = []
        var output: TurnAttention.Output {
            TurnAttention.Output(isActive: { self.active },
                                 request: { self.nextId += 1; self.requests.append(self.nextId); return self.nextId },
                                 cancel: { self.cancels.append($0) })
        }
    }

    private func cue(_ trick: Int) -> TurnCue {
        TurnCue(gameId: "g", dealSeq: 1, action: .play, trick: trick)
    }

    /// My turn while the app is not in front: one request per turn (the same turn seen again asks
    /// nothing, a newer one replaces it), cancelled when the app activates; in front: nothing.
    func testOneRequestPerTurnWhileInactiveCancelledOnActivation() {
        let a = Attention()
        let t = TurnAttention(output: a.output)
        t.turnOpened(cue(1))
        t.turnOpened(cue(1))
        XCTAssertEqual(a.requests, [1])
        t.turnOpened(cue(2))
        XCTAssertEqual(a.requests, [1, 2])
        XCTAssertEqual(a.cancels, [1], "the newer turn's request replaces the older")
        t.appActivated()
        XCTAssertEqual(a.cancels, [1, 2])
        XCTAssertNil(t.pending)
        t.appActivated()
        XCTAssertEqual(a.cancels, [1, 2], "nothing pending: nothing cancelled")
        a.active = true
        t.turnOpened(cue(3))
        XCTAssertEqual(a.requests, [1, 2], "in front: no bounce")
    }

    /// iOS asks for nothing, and neither does a hosted test run on the Mac (no Dock icon).
    func testThePlatformOutputUnderTestsAsksNothing() {
        let out = TurnAttention.platformOutput
        XCTAssertTrue(out.isActive())
        XCTAssertNil(out.request())
    }

    // MARK: clientHello

    /// The macOS app says "macos" with every iOS cap; iOS still says "ios".
    func testTheClientNameIsThePlatformsAndTheCapsAreShared() {
        let payload = ClientHello.payload(version: "1.2.10", build: "64")
        #if os(macOS)
        XCTAssertEqual(payload["client"] as? String, "macos")
        #else
        XCTAssertEqual(payload["client"] as? String, "ios")
        #endif
        XCTAssertEqual(payload["caps"] as? [String], ClientHello.caps)
        XCTAssertEqual(ClientHello.caps.count, 14)
        XCTAssertNotNil((payload["client"] as? String)?.range(of: "^[a-z0-9-]{1,16}$", options: .regularExpression),
                        "the contract's client pattern")
    }
}

import Foundation

/// Closing the window or quitting while I hold a seat (macOS, Mac PR3: Cmd-W, the red close
/// button and Cmd-Q, `MacAppDelegate`) goes through the in-game Leave, the same "Exit game?"
/// alert and LeaveAlertFlow as the Exit button: Exit leaves the game (`/leave`), then the window
/// closes or the app quits; Cancel keeps both. Off a table, or as a pure spectator (whose Exit
/// asks nothing), they close and quit as usual.
///
/// The table (GameContainerView) installs its ask while it is on screen and removes it when it
/// goes; nothing here knows AppKit, and iOS never asks.
@MainActor
final class SeatedLeave {
    static let shared = SeatedLeave()

    /// Opens the table's Leave and answers once, `true` for Exit (after its `/leave` went out),
    /// `false` for Cancel or a table that went away first; returns false (and never answers)
    /// when nothing is asked: I hold no seat there.
    typealias Ask = (_ answered: @escaping @MainActor (Bool) -> Void) -> Bool

    /// The longest a close or quit after Exit waits for the table to go (the server's leftGame).
    static let leaveWait: TimeInterval = 3

    private var ask: Ask?
    private weak var owner: AnyObject?
    private var whenGone: [@MainActor () -> Void] = []
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let soon: (@escaping @MainActor () -> Void) -> Void

    /// `after`: the wait for the table to go; `soon`: the next main-queue turn (tests run both by hand).
    init(after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }, soon: @escaping (@escaping @MainActor () -> Void) -> Void = { work in
        DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
    }) {
        self.after = after
        self.soon = soon
    }

    /// A table is on screen (`owner`: its scene, so a late removal by an older table does nothing).
    func install(owner: AnyObject, _ ask: @escaping Ask) {
        self.owner = owner
        self.ask = ask
    }

    /// That table went away: what waits for it runs on the next main-queue turn, never inside
    /// the table's onDisappear (a quit's terminate, with the SFU leave's short run loop, or the
    /// window's close would otherwise run inside SwiftUI's update).
    func remove(owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        ask = nil
        let waiting = whenGone
        whenGone = []
        guard !waiting.isEmpty else { return }
        soon { waiting.forEach { $0() } }
    }

    /// A table is on screen.
    var hasTable: Bool { ask != nil && owner != nil }

    /// Asks the table's Leave; false: no table, or no seat to leave (close or quit at once).
    func request(_ answered: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard hasTable, let ask else { return false }
        return ask(answered)
    }

    /// `done` once the table has gone (the leave answered), or after `leaveWait`, whichever comes
    /// first; at once with no table. Runs once.
    func afterLeaving(_ done: @escaping @MainActor () -> Void) {
        guard hasTable else { return done() }
        var ran = false
        let once: @MainActor () -> Void = {
            guard !ran else { return }
            ran = true
            done()
        }
        whenGone.append(once)
        after(Self.leaveWait, once)
    }
}

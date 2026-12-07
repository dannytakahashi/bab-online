#if os(macOS)
import XCTest
@testable import BAB_Online

/// The spectator chat bubble sits just above the spectator eye on the Mac table (owner
/// 2026-12-06: "a spectator's chat bubble appears over the right-side player instead of above
/// the spectator eye icon"), as on iOS and the web: at every Mac window size
/// (MacTableSizesTests.windows) with the inspector closed and open, seated and spectating, for
/// a short, a full-width and a two-line bubble, the bubble overlaps the eye across, its bottom
/// within `maxLift` of the eye's top (on a pane narrower than `roomy`, above, right beside or
/// just below it), inside the safe rect under the toolbar, and clear of the
/// seats, their card backs, the trick cards, my hand and my seat's row. A seat's bid bubble
/// (up while bidding and the first trick) may be covered for the line's 5 s, as on a phone:
/// the right seat's sits right above the seated eye at every Mac size.
@MainActor
final class MacSpectatorBubbleTests: XCTestCase {
    static let maxLift: CGFloat = 24
    static let bubbles = [CGSize(width: 120, height: 34), CGSize(width: 200, height: 34),
                          CGSize(width: 220, height: 34), CGSize(width: 200, height: 52)]

    /// Every Mac table pane MacTableSizesTests draws (window x inspector closed / open).
    static var layouts: [(String, TableLayout)] {
        var out: [(String, TableLayout)] = []
        // the contact sheet's windows, then a sweep of the window sizes in between (64 pt steps)
        var windows = MacTableSizesTests.windows + [CGSize(width: 1024, height: 700), CGSize(width: 1440, height: 900),
                                                    CGSize(width: 1728, height: 1039)]
        for w in stride(from: 960, through: 2560, by: 64) {
            for h in stride(from: 640, through: 1440, by: 64) { windows.append(CGSize(width: w, height: h)) }
        }
        for window in windows {
            let content = CGSize(width: window.width, height: window.height - MacWindowLayoutTests.toolbar)
            for open in [false, true] {
                var state = MacInspectorState(closedByPlayer: !open)
                if open && !state.isOpen(in: content) { state.toggle(in: content) }
                let pane = state.tablePane(in: content)
                out.append(("\(Int(window.width))x\(Int(window.height)) inspector \(open ? "open" : "closed") pane \(Int(pane.width))x\(Int(pane.height))",
                            TableLayout(size: pane, chrome: MacTableSizesTests.macChrome)))
            }
        }
        return out
    }

    /// What the bubble must never cover (scene coordinates), by name.
    static func keeps(_ L: TableLayout, spectating: Bool) -> [(String, CGRect)] {
        var k: [(String, CGRect)] = []
        let all: [Positions.RelativePosition] = [.top, .left, .right, .bottom]
        for r in all { k.append(("trick.\(r)", L.trickRect(r))) }
        for r in spectating ? all : [.top, .left, .right] {
            k.append(("seat.\(r)", L.seatFootprint(r)))
        }
        for (r, f) in L.fans(spectating: spectating) ?? [:] { k.append(("fan.\(r)", f)) }
        if !spectating {
            k.append(("hand", CGRect(x: L.safeRect.minX, y: L.safeRect.minY, width: L.safeRect.width, height: max(0, L.liftTop - L.safeRect.minY))))
            k.append(("seatRow", L.accessoryContent))
        }
        return k
    }

    func testTheBubbleSitsJustAboveTheEye() {
        for (tag, L) in Self.layouts {
            XCTAssertFalse(L.isDegraded, tag)
            for spectating in [false, true] {
                let badge = L.spectatorBadge(spectating: spectating)
                for size in Self.bubbles {
                    let b = TableLayout.rect(L.spectatorBubbleCenter(badge: badge, bubbleSize: size, spectating: spectating), size)
                    let what = "\(tag) \(spectating ? "spectating" : "seated") bubble \(size): eye \(badge) bubble \(b)"
                    let roomy = L.paneSize.width >= Self.roomy
                    let above = b.minY >= badge.maxY - 0.01 && b.minY <= badge.maxY + Self.maxLift
                        && min(b.maxX, badge.maxX) - max(b.minX, badge.minX) >= 16
                    let beside = min(b.maxY, badge.maxY) - max(b.minY, badge.minY) >= 16
                        && (abs(b.maxX - badge.minX) <= TableLayout.gap + 0.5 || abs(b.minX - badge.maxX) <= TableLayout.gap + 0.5)
                    let below = b.maxY <= badge.minY + 0.01 && b.maxY >= badge.minY - Self.maxLift
                        && min(b.maxX, badge.maxX) - max(b.minX, badge.minX) >= 16
                    if roomy {
                        // scene y is up: the bubble's bottom at or above the eye's top, and near it, over it across
                        XCTAssertTrue(above, "just above the eye: \(what)")
                    } else {
                        XCTAssertTrue(above || beside || below, "by the eye: \(what)")
                    }
                    XCTAssertTrue(b.minX >= L.safeRect.minX - 0.01 && b.maxX <= L.safeRect.maxX + 0.01
                                  && b.minY >= L.safeRect.minY - 0.01 && b.maxY <= L.topLimit + 0.01, "inside the pane: \(what)")
                    // a narrow pane (the inspector open on a window up to ~1250 pt) may have room by the eye
                    // only over a trick card: as on a phone, the 5 s line may cover one there, never a
                    // seat, its card backs, my hand or my seat's row
                    let hits = Self.keeps(L, spectating: spectating).filter { TableLayout.overlaps($0.1, b) }.map(\.0)
                        .filter { roomy || !$0.hasPrefix("trick.") }
                    XCTAssertTrue(hits.isEmpty, "covers \(hits): \(what)")
                }
            }
        }
    }

    /// From this pane width the bubble is always right above the eye and off the trick cards.
    static let roomy: CGFloat = 960

    /// The watcher's eye (over-the-shoulder view, the mic above it) on the Mac: the bubble by
    /// the eye too, never on the mic.
    func testAWatchersBubbleSitsByTheEyeOffTheMic() {
        for (tag, L) in Self.layouts {
            for bidding in [false, true] {
                let c = L.watcherCluster(bidding: bidding)
                for size in Self.bubbles {
                    let b = TableLayout.rect(L.spectatorBubbleCenter(badge: c.badge, bubbleSize: size, spectating: false, voice: c.voice), size)
                    let what = "\(tag) watcher bidding=\(bidding) \(size): eye \(c.badge) mic \(c.voice) bubble \(b)"
                    XCTAssertFalse(TableLayout.overlaps(b, c.voice), "on the mic: \(what)")
                    XCTAssertFalse(TableLayout.overlaps(b, c.badge), "on the eye: \(what)")
                    let hits = Self.keeps(L, spectating: false).filter { TableLayout.overlaps($0.1, b) }.map(\.0)
                        .filter { L.paneSize.width >= Self.roomy || !$0.hasPrefix("trick.") }
                    XCTAssertTrue(hits.isEmpty, "covers \(hits): \(what)")
                }
            }
        }
    }

    /// The same panes without the Mac's chrome (iOS's) keep the old order: the change is the Mac's.
    func testWithoutTheMacChromeTheOrderIsUnchanged() {
        for (tag, mac) in Self.layouts {
            var c = MacTableSizesTests.macChrome
            c.scoreBarInToolbar = false
            let L = TableLayout(size: mac.paneSize, chrome: c)
            XCTAssertTrue(mac.spectatorBubbleHugsBadge, tag)
            XCTAssertFalse(L.spectatorBubbleHugsBadge, tag)
        }
    }
}
#endif

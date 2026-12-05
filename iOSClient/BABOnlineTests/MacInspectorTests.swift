#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac table's game log inspector (plan §3.3, MacInspectorState): one stream as on iOS (owner
/// 2026-12-04); it collapses by itself where it would leave the table pane under 900 x 600, comes
/// back when the room returns unless the player closed it, and the player's toggle always does
/// what it says; its unread count shows on the toolbar toggle only while it is hidden.
final class MacInspectorTests: XCTestCase {
    /// The window's content below the unified toolbar (MacWindowLayoutTests.toolbar).
    private func content(_ w: CGFloat, _ h: CGFloat) -> CGSize {
        CGSize(width: w, height: h - MacWindowLayoutTests.toolbar)
    }

    func testTheInspectorTakesItsWidthAndTheSeparatorFromThePane() {
        XCTAssertEqual(MacInspectorState.width, 300)
        XCTAssertEqual(MacInspectorState.minTablePane, CGSize(width: 900, height: 600))
        let c = CGSize(width: 1400, height: 900)
        XCTAssertEqual(MacInspectorState.tablePane(content: c, open: true), CGSize(width: 1099, height: 900))
        XCTAssertEqual(MacInspectorState.tablePane(content: c, open: false), c)
        XCTAssertEqual(MacInspectorState.tablePane(content: CGSize(width: 100, height: 50), open: true).width, 0)
        XCTAssertEqual(MacInspectorState().tablePane(in: c), CGSize(width: 1099, height: 900))
    }

    func testRoomIsATablePaneOfAtLeast900By600() {
        XCTAssertTrue(MacInspectorState.hasRoom(CGSize(width: 1201, height: 600)))
        XCTAssertFalse(MacInspectorState.hasRoom(CGSize(width: 1200.5, height: 600)))
        XCTAssertFalse(MacInspectorState.hasRoom(CGSize(width: 1201, height: 599.5)))
        XCTAssertFalse(MacInspectorState.hasRoom(.zero))
        // the minimum window has no room, nor the default one (1180 wide: a 879 pt pane)
        XCTAssertFalse(MacInspectorState.hasRoom(content(MacWindow.minSize.width, MacWindow.minSize.height)))
        XCTAssertFalse(MacInspectorState.hasRoom(content(MacWindow.standardSize.width, MacWindow.standardSize.height)))
        XCTAssertTrue(MacInspectorState.hasRoom(content(1201, 652)))
        XCTAssertFalse(MacInspectorState.hasRoom(content(1201, 651)))
    }

    func testItCollapsesWithoutRoomAndReopensWhenTheRoomReturns() {
        var s = MacInspectorState()
        let wide = content(1440, 900), narrow = content(1100, 900), short = content(1440, 640)
        XCTAssertTrue(s.isOpen(in: wide))
        s.sized(narrow)
        XCTAssertFalse(s.isOpen(in: narrow), "a table pane under 900 wide collapses it")
        s.sized(short)
        XCTAssertFalse(s.isOpen(in: short), "a table pane under 600 tall collapses it")
        s.sized(wide)
        XCTAssertTrue(s.isOpen(in: wide), "the room back: it reopens")
        XCTAssertEqual(s, MacInspectorState(), "resizing alone changes nothing the player chose")
    }

    func testThePlayersCloseHoldsInEverySize() {
        var s = MacInspectorState()
        let wide = content(1440, 900), narrow = content(1100, 900)
        s.toggle(in: wide)
        XCTAssertTrue(s.closedByPlayer)
        XCTAssertFalse(s.isOpen(in: wide))
        for size in [narrow, wide, content(2560, 1600)] {
            s.sized(size)
            XCTAssertFalse(s.isOpen(in: size), "closed by the player at \(size)")
        }
        s.toggle(in: wide)
        XCTAssertTrue(s.isOpen(in: wide))
        XCTAssertEqual(s, MacInspectorState(), "opened again where there is room: the automatic rule")
    }

    func testThePlayerOpensItWithoutRoomUntilTheRoomReturns() {
        var s = MacInspectorState()
        let standard = content(MacWindow.standardSize.width, MacWindow.standardSize.height)
        let minimum = content(MacWindow.minSize.width, MacWindow.minSize.height)
        let wide = content(1440, 900)
        XCTAssertFalse(s.isOpen(in: standard), "the default window opens with it collapsed")
        s.toggle(in: standard)
        XCTAssertTrue(s.openedWithoutRoom)
        XCTAssertTrue(s.isOpen(in: standard), "the toggle opens it anyway")
        s.sized(minimum)
        XCTAssertTrue(s.isOpen(in: minimum), "smaller still: the player's open holds")
        s.sized(wide)
        XCTAssertFalse(s.openedWithoutRoom, "the room is back: the automatic rule covers it")
        XCTAssertTrue(s.isOpen(in: wide))
        s.sized(standard)
        XCTAssertFalse(s.isOpen(in: standard), "then a shrink collapses it as usual")
        // closing an inspector opened without room closes it for good
        s.toggle(in: standard)
        XCTAssertTrue(s.isOpen(in: standard))
        s.toggle(in: standard)
        XCTAssertFalse(s.isOpen(in: standard))
        XCTAssertEqual(s, MacInspectorState(closedByPlayer: true, openedWithoutRoom: false))
    }

    func testTheToggleAlwaysFlipsWhatShows() {
        for w in stride(from: CGFloat(960), through: 2560, by: 80) {
            for h in stride(from: CGFloat(640), through: 1600, by: 80) {
                let c = content(w, h)
                for start in [MacInspectorState(), MacInspectorState(closedByPlayer: true),
                              MacInspectorState(openedWithoutRoom: true)] {
                    var s = start
                    let before = s.isOpen(in: c)
                    s.toggle(in: c)
                    XCTAssertNotEqual(s.isOpen(in: c), before, "\(Int(w)) x \(Int(h)) from \(start)")
                }
            }
        }
    }

    /// By itself the inspector never leaves the table pane under 900 x 600, in any window.
    func testTheAutomaticRuleNeverLeavesASmallTablePane() {
        var opened = 0
        for w in MacWindowLayoutTests.widths {
            for h in MacWindowLayoutTests.heights {
                let c = content(w, h)
                let s = MacInspectorState()
                guard s.isOpen(in: c) else { continue }
                opened += 1
                let pane = s.tablePane(in: c)
                XCTAssertGreaterThanOrEqual(pane.width, 900, "\(Int(w)) x \(Int(h))")
                XCTAssertGreaterThanOrEqual(pane.height, 600, "\(Int(w)) x \(Int(h))")
            }
        }
        XCTAssertGreaterThan(opened, 0)
    }

    /// One stream (owner 2026-12-04): the inspector reads chat while it shows, so the toolbar's log
    /// toggle counts unread lines only while it is hidden.
    func testTheToolbarBadgeCountsOnlyWhileTheInspectorIsHidden() {
        XCTAssertEqual(MacInspectorState.badge(unread: 3, open: false), 3)
        XCTAssertEqual(MacInspectorState.badge(unread: 3, open: true), 0, "the open inspector shows them")
        XCTAssertEqual(MacInspectorState.badge(unread: 0, open: false), 0)
        XCTAssertEqual(MacInspectorState.badge(unread: -1, open: false), 0)
    }

    /// A table with one spectator's line unread (the inspector hidden, so nothing has read it).
    @MainActor
    private func tableWithUnreadChat() -> GameState {
        let store = GameState()
        store.apply(.local(.identity(username: "me", playerId: "sid-me")))
        store.apply(.local(.enterGameContext(gameId: "g1", tournamentId: nil)))
        store.apply(T.ev("positionUpdate", [
            "positions": [1, 2, 3, 4], "sockets": ["sid-me", "bot:l", "sid-p", "bot:r"],
            "usernames": [["username": "me"], ["username": "L"], ["username": "P"], ["username": "R"]], "pics": [1, 2, 3, 4], "seq": 1,
        ]))
        store.apply(T.ev("gameStart", ["gameId": "g1", "hand": [T.card("spades", "A")], "trump": T.card("diamonds", "5"),
                                       "score1": 0, "score2": 0, "dealer": 4, "position": 1, "currentHand": 1, "seq": 2]))
        store.apply(T.ev("chatMessage", ["username": "fan", "message": "hi", "position": NSNull(),
                                         "isSpectator": true, "type": "player", "seq": 3]))
        return store
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 3, _ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// Hidden, the line counts on the toolbar toggle; shown (GameInspector hosted, one stream over
    /// `GameLogPanel(style: .docked)` as the Duo's panel), it is read at once, and a line that
    /// comes while it shows is read too, so the toggle never counts what is on screen.
    @MainActor
    func testTheInspectorReadsChatWhenShownAndWhileItShows() throws {
        let store = tableWithUnreadChat()
        XCTAssertEqual(store.unreadChatCount, 1)
        XCTAssertEqual(MacInspectorState.badge(unread: store.unreadChatCount, open: false), 1, "hidden: the toggle counts it")
        let window = TestWindow(size: CGSize(width: MacInspectorState.width, height: 600))
        window.host(GameInspector().environmentObject(store).environmentObject(SafetyState()))
        window.show()
        defer { window.hide() }
        waitUntil { store.unreadChatCount == 0 }
        XCTAssertEqual(store.unreadChatCount, 0, "shown: read")
        store.apply(T.ev("chatMessage", ["username": "fan", "message": "still here", "position": NSNull(),
                                         "isSpectator": true, "type": "player", "seq": 4]))
        XCTAssertEqual(store.unreadChatCount, 1, "the reducer counts it")
        waitUntil { store.unreadChatCount == 0 }
        XCTAssertEqual(store.unreadChatCount, 0, "a line that comes while it shows is read")
    }

    /// The segmented Chat | Log switch is gone: the inspector neither reads nor writes its old
    /// `macInspectorSegment` setting, and a value left by an earlier build changes nothing (the
    /// line is read whatever it says).
    @MainActor
    func testAnOldSegmentSettingChangesNothing() throws {
        let key = "macInspectorSegment"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set("log", forKey: key)
        let store = tableWithUnreadChat()
        let window = TestWindow(size: CGSize(width: MacInspectorState.width, height: 600))
        window.host(GameInspector().environmentObject(store).environmentObject(SafetyState()))
        window.show()
        defer { window.hide() }
        waitUntil { store.unreadChatCount == 0 }
        XCTAssertEqual(store.unreadChatCount, 0, "the old Log segment no longer hides the chat")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "log", "nothing writes it")
    }
}
#endif

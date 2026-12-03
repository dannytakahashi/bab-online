#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The main room card's View Players popover (Mac PR4b): the list's own size, which every card's
/// players fit in without scrolling (a family lobby of 8, a game's two partnerships), never
/// wider than its column nor taller than the profile page it turns into (`MacProfilePopover.size`).
/// What it lists is `LobbyMembers` (LobbySelectionTests); the menu, the drill-in and Escape are
/// the VM's `LobbyParityUITests.testTheMacCardMenuViewsPlayers`.
@MainActor
final class LobbyPlayersPopoverTests: XCTestCase {
    private func size(_ members: LobbyMembers) -> CGSize {
        let host = NSHostingView(rootView: LobbyPlayersPopover(members: members))
        host.layout()
        return host.fittingSize
    }

    private func lobby(_ names: [String]) -> LobbyMembers {
        let lobby = Lobby(id: "l1", name: "Friday night", players: [], playerCount: min(names.count, 4),
                          memberCount: names.count, capacity: 8, memberUsernames: names)
        return LobbyMembers.of(lobby, inProgress: false, me: names.first)!
    }

    func testTheListFitsEveryMemberInItsColumn() {
        let three = size(lobby(["kim", "hal", "\u{1F916} Bot"]))
        let eight = size(lobby(["ann", "bob", "cat", "dan", "eve", "fay", "gus", "a-twenty-char-name-x"]))
        // the column is a fixed width (so these hold by construction); a name too long for it
        // stays on one line: eight rows with one 40-letter name are as tall as eight short ones
        let eightShort = size(lobby(["ann", "bob", "cat", "dan", "eve", "fay", "gus", "hal"]))
        let eightLong = size(lobby(["ann", "bob", "cat", "dan", "eve", "fay", "gus", String(repeating: "w", count: 40)]))
        XCTAssertEqual(eightLong.height, eightShort.height, accuracy: 0.5, "a long name truncates to one line")
        XCTAssertEqual(three.width, LobbyPlayersPopover.listWidth, accuracy: 0.5)
        XCTAssertEqual(eight.width, LobbyPlayersPopover.listWidth, accuracy: 0.5, "the column's fixed width")
        XCTAssertGreaterThan(eight.height, three.height + 4 * 30, "one row per member, no scrolling")
        XCTAssertLessThan(eight.height, MacProfilePopover.size.height, "8 members fit under the profile's height")
    }

    func testAGamesPartnershipsFit() {
        let game = Lobby(id: "g1", name: "uma & wes vs vic & xan", players: [], playerCount: 4, isInProgress: true,
                         progress: GameProgress(currentHand: 5, team1Score: 120, team2Score: -85,
                                                team1Names: ["uma", "wes"], team2Names: ["vic", "xan"], spectatorCount: 2))
        let s = size(LobbyMembers.of(game, inProgress: true, me: nil)!)
        XCTAssertEqual(s.width, LobbyPlayersPopover.listWidth, accuracy: 0.5)
        XCTAssertGreaterThan(s.height, 0)
        XCTAssertLessThan(s.height, MacProfilePopover.size.height)
    }
}
#endif

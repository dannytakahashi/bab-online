import SwiftUI
import XCTest
@testable import BAB_Online

/// A spectator's chat line in the table's game log (owner 2026-12-07: "spectator chat is hard to
/// notice"): every chatMessage with isSpectator (a pure spectator's, a watching owner's) is a
/// spectator row, live and when a snapshot rebuilds the log, drawn with the fault / help /
/// tutorial rows' chrome in the spectator green, an eye, the name in that green and the message
/// in the normal text colour; one VoiceOver element "<name>, watching: <message>".
final class SpectatorLogRowsTests: XCTestCase {
    private func spectatorRows(_ s: TableState) -> [String] {
        s.log.entries.filter { $0.type == .spectator }.map { "\($0.username): \($0.message)" }
    }

    // MARK: - Reducer

    func testALiveSpectatorLineIsASpectatorRowAndAPlayersIsNot() {
        var s = T.dealtState()
        func next() -> Int { (s.sync.lastSeq ?? 0) + 1 }
        TableReducer.reduce(&s, T.ev("chatMessage", ["username": "lou", "message": "watching from the rail", "isSpectator": true, "seq": next()]))
        TableReducer.reduce(&s, T.ev("chatMessage", ["username": "kim", "message": "gl", "position": 2, "isSpectator": false, "seq": next()]))
        // a watching owner speaks as a spectator too (sent without a position)
        TableReducer.reduce(&s, T.ev("chatMessage", ["username": "hal", "message": "brb", "isSpectator": true, "seq": next()]))
        // an older server's `type` alone
        TableReducer.reduce(&s, T.ev("chatMessage", ["username": "zed", "message": "hi", "type": "spectator", "seq": next()]))
        XCTAssertEqual(spectatorRows(s), ["lou: watching from the rail", "hal: brb", "zed: hi"])
        let kim = s.log.entries.first { $0.username == "kim" }!
        XCTAssertEqual(kim.type, .player)
        XCTAssertEqual(GameLogEntryView.rowIdentifier(kim), "", "a player's line keeps the plain chat row")
        XCTAssertNil(GameLogEntryView.chrome(kim).tint)
    }

    func testTheSnapshotLogRebuildsTheSpectatorLinesInPlace() throws {
        let snap = try T.snapshot("trick-mid-lead3") { raw in
            var log = raw["log"] as? [[String: Any]] ?? []
            let at = (log.last?["at"] as? Int) ?? 1_767_268_800_000
            log.append(["message": "lou: watching from the rail", "type": "chat", "position": NSNull(), "at": at + 1])
            log.append(["message": "kim: gl: all", "type": "chat", "position": 2, "at": at + 2])
            log.append(["message": "🤖 Mike: he sends a boy", "type": "chat", "position": 3, "at": at + 3])
            log.append(["message": "hal: a: b", "type": "chat", "position": NSNull(), "at": at + 4])
            log.append(["message": "no separator", "type": "chat", "position": NSNull(), "at": at + 5])
            raw["log"] = log
        }
        var s = TableState()
        TableReducer.reduce(&s, .local(.identity(username: "ivy", playerId: "ui")))
        TableReducer.reduce(&s, .snapshot(snap, .rejoin, hints: nil))
        XCTAssertEqual(spectatorRows(s), ["lou: watching from the rail", "hal: a: b"], "the name ends at the first \": \"")
        XCTAssertEqual(s.log.entries.count, snap.log.count, "every stored line, once")
        let lou = try XCTUnwrap(s.log.entries.first { $0.type == .spectator })
        XCTAssertEqual(lou.username, "lou")
        XCTAssertEqual(lou.message, "watching from the rail")
        XCTAssertEqual(lou.timestamp, ChatMessage.serverDate(snap.log[snap.log.count - 5].at))
        // a seated player's and a bot's stored lines (their seat) and an odd one stay as before
        XCTAssertTrue(s.log.entries.contains { $0.message == "kim: gl: all" && $0.type == .system })
        XCTAssertTrue(s.log.entries.contains { $0.message == "🤖 Mike: he sends a boy" && $0.type == .system })
        XCTAssertTrue(s.log.entries.contains { $0.message == "no separator" && $0.type == .system })
        // the same snapshot again (a reconnect): the same rows, not twice
        TableReducer.reduce(&s, .snapshot(snap, .requested("again"), hints: nil))
        XCTAssertEqual(spectatorRows(s), ["lou: watching from the rail", "hal: a: b"])
    }

    func testTheStoredLinesName() {
        XCTAssertEqual(ChatMessage.storedSpectatorLine("lou: hi")?.name, "lou")
        XCTAssertEqual(ChatMessage.storedSpectatorLine("lou: hi")?.text, "hi")
        XCTAssertEqual(ChatMessage.storedSpectatorLine("Spectator: : x")?.text, ": x")
        XCTAssertEqual(ChatMessage.storedSpectatorLine("lou: ")?.text, "")
        XCTAssertNil(ChatMessage.storedSpectatorLine(": hi"))
        XCTAssertNil(ChatMessage.storedSpectatorLine("lou:hi"))
        XCTAssertNil(ChatMessage.storedSpectatorLine("a:b: hi"))
    }

    // MARK: - The row

    func testTheRowIsTheSpectatorGreensChromeWithItsHandleAndWords() {
        let row = ChatMessage(username: "lou", message: "watching from the rail", type: .spectator)
        let chrome = GameLogEntryView.chrome(row)
        XCTAssertEqual(chrome.tint, Theme.success)
        XCTAssertEqual(chrome.tint, Theme.Palette.success.color, "the success token, #4ade80 (web --success)")
        XCTAssertEqual(chrome.groundOpacity, 0.12)
        XCTAssertEqual(GameLogEntryView.rowIdentifier(row), "logSpectatorRow")
        XCTAssertEqual(GameLogEntryView.spokenLine(row), "lou, watching: watching from the rail")
        XCTAssertFalse(GameLogEntryView.isHighlighted(row), "isHighlighted is the system rows' (semibold, upright)")
        // the other rows keep their chrome
        var fault = ChatMessage(username: "System", message: "Fault: a (bid 1, took 0)", type: .system)
        fault.isFault = true
        XCTAssertEqual(GameLogEntryView.chrome(fault).tint, Theme.danger)
        XCTAssertEqual(GameLogEntryView.chrome(fault).groundOpacity, 0.16)
        var tutorial = ChatMessage(username: "System", message: "ann turned on the tutorial.", type: .system)
        tutorial.isTutorial = true
        XCTAssertEqual(GameLogEntryView.chrome(tutorial).tint, Theme.gold)
        XCTAssertEqual(GameLogEntryView.chrome(tutorial).groundOpacity, 0.14)
        XCTAssertNotEqual(GameLogEntryView.chrome(tutorial).tint, GameLogEntryView.chrome(row).tint)
        var help = ChatMessage(username: "System", message: "ann used /help.", type: .system)
        help.isHelp = true
        XCTAssertEqual(GameLogEntryView.chrome(help).tint, Theme.gold)
        XCTAssertEqual(GameLogEntryView.chrome(help).groundOpacity, 0.14)
        XCTAssertNil(GameLogEntryView.chrome(ChatMessage(username: "System", message: "x", type: .system)).tint)
    }

    func testTheRowKeepsItsLongPressMenu() {
        let row = ChatMessage(username: "lou", message: "hi", type: .spectator)
        XCTAssertEqual(ReportBlockMenuModifier.items(for: row, currentUsername: "ivy", canViewProfile: true), [.viewProfile, .report, .block])
        XCTAssertEqual(ReportBlockMenuModifier.items(for: row, currentUsername: "lou", canViewProfile: true), [.viewProfile], "my own line")
    }
}

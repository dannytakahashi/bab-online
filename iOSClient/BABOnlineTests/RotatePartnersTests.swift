import XCTest
@testable import BAB_Online

/// Rotate partners (owner 2026-11-28; server/socket/lobbyRotation.js): the lobby's
/// `rotatePartners` (present only while on, with the family keys), the startDraw / snapshot
/// `rotate` flag on planned teams, and the words, held to the web's (client/src/ui/drawCopy.js
/// ROTATED and client/src/ui/screens/GameLobby.js ROTATE_*). Shipped builds (41 to 54) ignore
/// `rotate` and show the planned teams with the tournament words: the same partners.
final class RotatePartnersTests: XCTestCase {
    private typealias P = TableSnapshot.PlannedTeamPlayer
    private static let teams: [[P]] = [
        [P(username: "ann", isBot: false), P(username: "bo", isBot: false)],
        [P(username: "cy", isBot: false), P(username: "🤖 Mary", isBot: true)],
    ]
    private static func wire(_ t: [[P]]) -> [[[String: Any]]] { t.map { $0.map { ["username": $0.username, "isBot": $0.isBot] } } }
    private static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func family(rotate: Bool?, mode: String? = nil) -> [String: Any] {
        let members: [[String: Any]] = ["ann", "bo", "cy"].map { ["socketId": "sid-\($0)", "username": $0, "ready": false, "playing": true] }
        var d: [String: Any] = ["lobbyId": "l1", "players": members, "members": members, "host": "ann",
                                "settings": ["spectatorsCanTalk": true], "capacity": 8]
        if let rotate { d["rotatePartners"] = rotate }
        if let mode { d["mode"] = mode }
        return d
    }

    // MARK: - The lobby

    func testTheLobbyReadsRotatePartnersFromTheFamilyKeys() {
        let lobby = LobbyState()
        XCTAssertFalse(lobby.rotatePartners)
        XCTAssertFalse(lobby.offersRotatePartners, "no family keys yet (an older server)")
        lobby.applyPlayers(from: family(rotate: true), namesHeldSeats: true)
        XCTAssertTrue(lobby.rotatePartners)
        XCTAssertTrue(lobby.offersRotatePartners)
        // absent on the next list: off
        lobby.applyPlayers(from: family(rotate: nil), namesHeldSeats: true)
        XCTAssertFalse(lobby.rotatePartners)
        // only true counts
        lobby.applyPlayers(from: family(rotate: true), namesHeldSeats: true)
        var odd = family(rotate: nil)
        odd["rotatePartners"] = "yes"
        lobby.applyPlayers(from: odd, namesHeldSeats: true)
        XCTAssertFalse(lobby.rotatePartners)
        // an event without the family keys (a legacy payload) leaves it alone
        lobby.applyPlayers(from: family(rotate: true), namesHeldSeats: true)
        lobby.applyPlayers(from: ["lobbyId": "l1", "players": [["socketId": "sid-ann", "username": "ann", "ready": false]]], namesHeldSeats: true)
        XCTAssertTrue(lobby.rotatePartners)
        lobby.reset()
        XCTAssertFalse(lobby.rotatePartners)
    }

    func testGetYourBidNeverOffersIt() {
        let lobby = LobbyState()
        lobby.applyLobby(family(rotate: nil, mode: "gyb"), isBlocked: { _ in false })
        XCTAssertEqual(lobby.mode, .gyb)
        XCTAssertFalse(lobby.offersRotatePartners)
    }

    // MARK: - The draw

    func testStartDrawRotateNeedsTeams() throws {
        func decode(_ data: [String: Any]) -> WirePayload.StartDraw? {
            guard case .success(let e) = ServerEvent.decode(name: "startDraw", payload: [data], strict: true),
                  case .startDraw(let p) = e.event else { return nil }
            return p
        }
        XCTAssertEqual(decode(["start": true, "teams": Self.wire(Self.teams), "rotate": true])?.rotate, true)
        XCTAssertEqual(decode(["start": true, "teams": Self.wire(Self.teams)])?.rotate, false, "a tournament table")
        XCTAssertEqual(decode(["start": true, "rotate": true])?.rotate, false, "no teams: a casual draw")
        XCTAssertEqual(decode(["start": true, "teams": Self.wire(Self.teams), "rotate": "yes"])?.rotate, false)
        XCTAssertEqual(decode(["start": true, "teams": Self.wire(Self.teams), "rotate": "yes"])?.teams, Self.teams, "a bad flag never drops the teams")
    }

    func testTheReducerAndTheSnapshotCarryIt() throws {
        var s = TableState()
        TableReducer.reduce(&s, .local(.enterGameContext(gameId: "g", tournamentId: nil)))
        TableReducer.reduce(&s, T.ev("startDraw", ["start": true, "teams": Self.wire(Self.teams), "rotate": true]))
        XCTAssertEqual(s.table.phase.draw?.plannedTeams, Self.teams)
        XCTAssertEqual(s.table.phase.draw?.rotatesPartners, true)
        TableReducer.reduce(&s, T.ev("startDraw", ["start": true, "teams": Self.wire(Self.teams)]))
        XCTAssertEqual(s.table.phase.draw?.rotatesPartners, false)
        TableReducer.reduce(&s, T.ev("startDraw", ["start": true]))
        XCTAssertEqual(s.table.phase.draw?.rotatesPartners, false)

        let snap = try T.snapshot("draw-in-progress") { raw in
            var draw = raw["draw"] as? [String: Any] ?? [:]
            draw["teams"] = Self.wire(Self.teams)
            draw["rotate"] = true
            raw["draw"] = draw
        }
        XCTAssertEqual(snap.draw?.rotate, true)
        let r = TableReducer.state(from: snap, hints: nil, previous: nil, source: .rejoin)
        XCTAssertEqual(r.table.phase.draw?.rotatesPartners, true)
        // the contract's fixture without it: not rotated
        XCTAssertEqual(try T.state(fixture: "draw-in-progress").table.phase.draw?.rotatesPartners, false)
    }

    @MainActor
    func testTheStoreSaysSoAndOnlyWithTeams() {
        let store = GameState()
        store.apply(.local(.enterGameContext(gameId: "g", tournamentId: nil)))
        _ = store.apply(serverEvent: "startDraw", payload: [["start": true, "teams": Self.wire(Self.teams), "rotate": true]])
        XCTAssertTrue(store.drawRotatesPartners)
        XCTAssertEqual(store.drawPlannedTeams, Self.teams)
        _ = store.apply(serverEvent: "startDraw", payload: [["start": true]])
        XCTAssertFalse(store.drawRotatesPartners)
    }

    // MARK: - Words

    func testTheRotatedWords() {
        XCTAssertEqual(DrawCopy.title(planned: true, rotated: true), "Draw for First Deal")
        XCTAssertEqual(DrawCopy.rules(planned: true, rotated: true), "Partners rotate each game. The highest card deals first.")
        XCTAssertEqual(DrawCopy.rules(planned: true), DrawCopy.planned.rules, "a tournament table keeps its words")
        XCTAssertEqual(DrawCopy.rules(planned: false, rotated: true), DrawCopy.casual.rules, "no teams: casual")
        XCTAssertLessThanOrEqual(DrawCopy.rotated.rules.count, DrawCopy.planned.rules.count, "never longer than the words the layout was checked with")
        for w in [DrawCopy.rotated.rules, RotatePartnersCopy.label, RotatePartnersCopy.onNote] {
            XCTAssertNil(w.range(of: #"Team [12]|T[12]\b|Your Team|Opponents"#, options: .regularExpression), w)
        }
        XCTAssertEqual(DrawCopy.teamsLine(Self.teams, me: "bo"), "You & ann vs cy & 🤖 Mary")
    }

    /// The words are the web's (read from the checkout).
    func testTheWordsAreTheWebs() throws {
        let draw = Self.root.appendingPathComponent("client/src/ui/drawCopy.js")
        let lobby = Self.root.appendingPathComponent("client/src/ui/screens/GameLobby.js")
        guard FileManager.default.fileExists(atPath: draw.path), FileManager.default.fileExists(atPath: lobby.path) else {
            throw XCTSkip("the checkout is not reachable from this test host")
        }
        let js = try String(contentsOf: draw, encoding: .utf8)
        let block = try XCTUnwrap(js.range(of: #"export const ROTATED = Object\.freeze\(\{[^}]*\}\)"#, options: .regularExpression))
        let text = String(js[block])
        XCTAssertTrue(text.contains("title: '\(DrawCopy.rotated.title)'"), text)
        XCTAssertTrue(text.contains("rules: '\(DrawCopy.rotated.rules)'"), text)
        let screen = try String(contentsOf: lobby, encoding: .utf8)
        XCTAssertTrue(screen.contains("export const ROTATE_LABEL = '\(RotatePartnersCopy.label)';"))
        XCTAssertFalse(screen.contains("export const ROTATE_HINT ="), "no line under the switch (owner 2026-12-02)")
        XCTAssertTrue(screen.contains("export const ROTATE_ON_NOTE = '\(RotatePartnersCopy.onNote)';"))
        XCTAssertFalse(screen.contains("ROTATE_HINT_READONLY"), "no read-only switch for a member (owner 2026-12-06)")
    }

    /// Only the host has the switch (owner 2026-12-06: a member's read-only switch did nothing and
    /// confused a player); everyone else sees the note while it is on, nothing while it is off.
    func testOnlyTheHostGetsTheSwitch() {
        XCTAssertEqual(RotatePartnersCopy.shown(isHost: true, on: false), .hostSwitch)
        XCTAssertEqual(RotatePartnersCopy.shown(isHost: true, on: true), .hostSwitch)
        XCTAssertEqual(RotatePartnersCopy.shown(isHost: false, on: true), .note)
        XCTAssertEqual(RotatePartnersCopy.shown(isHost: false, on: false), .none)
        XCTAssertEqual(RotatePartnersCopy.onNote, "Partners rotate each game.")
    }

    // MARK: - The host's switch while it waits (review 2026-11-28)

    func testAnEarlierTapsTimerNeverEndsALaterTapsWait() {
        var pending = RotateSwitchPending()
        let first = pending.send(true)
        XCTAssertEqual(pending.sent, true)
        pending.answered()  // the server's list at once
        XCTAssertNil(pending.sent)
        let second = pending.send(false)
        XCTAssertEqual(pending.sent, false)
        // the first tap's 5 s timer ends now: the second tap still waits
        pending.expire(first)
        XCTAssertEqual(pending.sent, false, "the first tap's timer must not re-enable the switch")
        // its own timer ends it
        pending.expire(second)
        XCTAssertNil(pending.sent)
    }

    func testEveryFamilyEventAnswersTheSwitchEvenWithTheSameValue() {
        let lobby = LobbyState()
        lobby.applyPlayers(from: family(rotate: true), namesHeldSeats: true)
        let before = lobby.familyAnswers
        // setRotatePartners with the value it had: the list comes back, rotatePartners unchanged
        lobby.applyPlayers(from: family(rotate: true), namesHeldSeats: true)
        XCTAssertTrue(lobby.rotatePartners)
        XCTAssertEqual(lobby.familyAnswers, before + 1)
        // an event without the family keys says nothing of the option
        lobby.applyPlayers(from: ["players": [["socketId": "sid-ann", "username": "ann", "ready": false]]], namesHeldSeats: true)
        XCTAssertEqual(lobby.familyAnswers, before + 1)
    }

    func testTheHelloSaysThisAppShowsTheSwitch() {
        // the server turns the option off under a host whose app lacks it (lobbyRotation.settleHost)
        XCTAssertEqual(RotatePartnersCopy.cap, "rotatePartners")
        XCTAssertTrue(ClientHello.caps.contains(RotatePartnersCopy.cap))
    }
}

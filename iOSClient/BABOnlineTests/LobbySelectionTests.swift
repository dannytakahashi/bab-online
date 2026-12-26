import XCTest
@testable import BAB_Online

/// The Mac's main-room list (audit item 2, 2026-12-04: a system List whose Return / double click
/// and Game menu items run a row's button, State/LobbySelection.swift); the Stats and Admin windows' rules
/// (App/MacAuxWindows.swift); the lobbies' tooltips' words; a card's View Players
/// (`LobbyMembers`, player names only). Pure, so they run on both platforms.
final class LobbySelectionTests: XCTestCase {
    // MARK: - The Mac's list: rows, Return / double click, Game > Join / Spectate / View Players

    private func rows() throws -> [MainRoomRow] {
        let open = try lobby(["id": "l1", "name": "Open", "playerCount": 2, "players": [["username": "ann"], ["username": "bob"]]])
        let mine = try lobby(["id": "l2", "name": "Mine", "playerCount": 4, "players": [],
                              "memberUsernames": ["ann", "bob", "cat", "dan"]])
        let full = try lobby(["id": "l3", "name": "Full", "playerCount": 4, "players": [],
                              "memberUsernames": ["eve", "fay", "gus", "hal"]])
        let game = try lobby(["gameId": "g1", "inProgress": true, "players": [["position": 1, "username": "ann"]]])
        func t(_ id: String, _ phase: String) throws -> TournamentSummary {
            try XCTUnwrap(TournamentSummary.from(["id": id, "name": "Cup", "playerCount": 4, "phase": phase]))
        }
        return MainRoomRow.of(lobbies: [open, mine, full], games: [game],
                              tournaments: [try t("t1", "lobby"), try t("t2", "round_active"), try t("t3", "complete")], me: "cat")
    }

    private func row(_ id: MainRoomRowID) throws -> MainRoomRow {
        try XCTUnwrap(try rows().first { $0.id == id })
    }

    func testTheRowsAreInTheListsOrderEachWithItsKind() throws {
        XCTAssertEqual(try rows().map(\.id), [.lobby("l1"), .lobby("l2"), .lobby("l3"), .game("g1"),
                                              .tournament("t1"), .tournament("t2"), .tournament("t3")],
                       "waiting lobbies, then games, then tournaments: the arrow keys walk them as shown")
        XCTAssertEqual(MainRoomRowID.game("g1").raw, "g1")
        XCTAssertNotEqual(MainRoomRowID.lobby("x"), MainRoomRowID.game("x"), "the kind is part of the identity")
        XCTAssertEqual(try row(.lobby("l1")).members?.usernames, ["ann", "bob"])
        XCTAssertNil(try row(.tournament("t1")).members, "a tournament lists no names")
    }

    func testReturnOrADoubleClickRunsTheRowsButton() throws {
        XCTAssertEqual(LobbySelection.primaryAction(try row(.lobby("l1")), canSend: true), .join(lobbyId: "l1"))
        XCTAssertEqual(LobbySelection.primaryAction(try row(.lobby("l2")), canSend: true), .rejoin(lobbyId: "l2"), "my held seat")
        XCTAssertNil(LobbySelection.primaryAction(try row(.lobby("l3")), canSend: true), "a Full lobby: nothing")
        XCTAssertEqual(LobbySelection.primaryAction(try row(.game("g1")), canSend: true), .spectate(gameId: "g1"))
        XCTAssertEqual(LobbySelection.primaryAction(try row(.tournament("t1")), canSend: true), .joinTournament(id: "t1"))
        XCTAssertEqual(LobbySelection.primaryAction(try row(.tournament("t2")), canSend: true), .joinTournament(id: "t2"), "running: late arrivals join")
        XCTAssertNil(LobbySelection.primaryAction(try row(.tournament("t3")), canSend: true))
        XCTAssertNil(LobbySelection.primaryAction(nil, canSend: true), "no selection")
        for item in try rows() {
            XCTAssertNil(LobbySelection.primaryAction(item, canSend: false), "the session gate: \(item.id)")
        }
    }

    func testTheMenusJoinAndSpectateSplitTheRowsAction() throws {
        XCTAssertEqual(LobbySelection.join(try row(.lobby("l1")), canSend: true), .join(lobbyId: "l1"))
        XCTAssertEqual(LobbySelection.join(try row(.lobby("l2")), canSend: true)?.title, "Rejoin")
        XCTAssertEqual(LobbySelection.join(try row(.tournament("t1")), canSend: true), .joinTournament(id: "t1"))
        XCTAssertNil(LobbySelection.join(try row(.game("g1")), canSend: true), "a game is spectated, not joined")
        XCTAssertNil(LobbySelection.join(try row(.lobby("l3")), canSend: true))
        XCTAssertEqual(LobbySelection.spectate(try row(.game("g1")), canSend: true), .spectate(gameId: "g1"))
        XCTAssertEqual(LobbySelection.spectate(try row(.tournament("t2")), canSend: true), .spectateTournament(id: "t2"))
        XCTAssertNil(LobbySelection.spectate(try row(.lobby("l1")), canSend: true), "a waiting lobby cannot be watched")
        XCTAssertNil(LobbySelection.spectate(try row(.lobby("l3")), canSend: true))
        XCTAssertNil(LobbySelection.join(try row(.lobby("l1")), canSend: false))
        XCTAssertNil(LobbySelection.spectate(try row(.game("g1")), canSend: false))
        XCTAssertNil(LobbySelection.spectate(try row(.tournament("t2")), canSend: false))
        XCTAssertEqual(LobbySelection.join(try row(.tournament("t2")), canSend: true), .joinTournament(id: "t2"))
        XCTAssertEqual([LobbyRowAction.join(lobbyId: "x"), .rejoin(lobbyId: "x"), .joinTournament(id: "x"),
                        .spectate(gameId: "x"), .spectateTournament(id: "x")].map(\.joins), [true, true, true, false, false])
    }

    func testViewPlayersNeedsNamesAndNeverTheSession() throws {
        XCTAssertTrue(LobbySelection.viewPlayers(try row(.lobby("l1"))))
        XCTAssertTrue(LobbySelection.viewPlayers(try row(.lobby("l3"))), "a Full lobby still lists its players")
        XCTAssertTrue(LobbySelection.viewPlayers(try row(.game("g1"))))
        XCTAssertFalse(LobbySelection.viewPlayers(try row(.tournament("t1"))))
        XCTAssertFalse(LobbySelection.viewPlayers(nil))
    }

    func testARowThatLeftTheListIsNoLongerSelected() throws {
        let all = try rows()
        XCTAssertEqual(LobbySelection.kept(.lobby("l1"), in: all), .lobby("l1"))
        XCTAssertNil(LobbySelection.kept(.lobby("gone"), in: all))
        XCTAssertNil(LobbySelection.kept(.game("l1"), in: all), "the same id as another kind is another row")
        XCTAssertNil(LobbySelection.kept(nil, in: all))
        XCTAssertNil(LobbySelection.kept(.lobby("l1"), in: []))
        XCTAssertEqual(LobbySelection.row(.game("g1"), in: all)?.action, .spectate(gameId: "g1"))
        XCTAssertNil(LobbySelection.row(nil, in: all))
    }

    // MARK: - What a row's activation does

    private func lobby(_ dict: [String: Any]) throws -> Lobby { try XCTUnwrap(Lobby.from(dict)) }

    func testALobbysActionIsItsButtons() throws {
        let open = try lobby(["id": "l1", "name": "Open", "playerCount": 2, "players": [["username": "ann"], ["username": "bob"]]])
        XCTAssertEqual(LobbyRowAction.of(open, inProgress: false, username: "cat"), .join(lobbyId: "l1"))
        let full = try lobby(["id": "l2", "name": "Full", "playerCount": 4, "players": [],
                              "memberUsernames": ["ann", "bob", "cat", "dan"]])
        XCTAssertNil(LobbyRowAction.of(full, inProgress: false, username: "eve"), "Full: nothing to do")
        XCTAssertEqual(LobbyRowAction.of(full, inProgress: false, username: "cat"), .rejoin(lobbyId: "l2"), "my seat: Rejoin")
        let game = try lobby(["gameId": "g1", "inProgress": true, "players": [["position": 1, "username": "ann"]]])
        XCTAssertEqual(LobbyRowAction.of(game, inProgress: true, username: "eve"), .spectate(gameId: "g1"))
        XCTAssertEqual([LobbyRowAction.join(lobbyId: "x"), .rejoin(lobbyId: "x"), .spectate(gameId: "x")].map(\.title),
                       ["Join", "Rejoin", "Spectate"])
    }

    func testATournamentsActionFollowsItsPhase() throws {
        func t(_ phase: String) throws -> TournamentSummary {
            try XCTUnwrap(TournamentSummary.from(["id": "t1", "name": "Cup", "playerCount": 4, "phase": phase]))
        }
        XCTAssertEqual(LobbyRowAction.of(try t("lobby")), .joinTournament(id: "t1"))
        XCTAssertNil(LobbyRowAction.second(try t("lobby")), "before it starts there is nothing to watch")
        for phase in ["starting", "round_active", "between_rounds"] {
            XCTAssertEqual(LobbyRowAction.of(try t(phase)), .joinTournament(id: "t1"), "\(phase): late arrivals join")
            XCTAssertEqual(LobbyRowAction.second(try t(phase)), .spectateTournament(id: "t1"), phase)
        }
        let cut = try XCTUnwrap(TournamentSummary.from(["id": "t1", "name": "Cup", "playerCount": 4, "phase": "round_active", "cut": true]))
        XCTAssertEqual(LobbyRowAction.of(cut), .spectateTournament(id: "t1"), "the cut takes nobody new")
        XCTAssertNil(LobbyRowAction.second(cut))
        XCTAssertNil(LobbyRowAction.of(try t("complete")))
        XCTAssertNil(LobbyRowAction.second(try t("complete")))
        XCTAssertEqual(LobbyRowAction.joinTournament(id: "t1").title, "Join")
        XCTAssertEqual(LobbyRowAction.spectateTournament(id: "t1").title, "Spectate")
    }

    // MARK: - View Players (the Mac card menu's popover)

    /// Every word View Players shows or speaks.
    private func words(_ m: LobbyMembers) -> [String] {
        [m.title, m.subtitle] + m.groups.flatMap { g in
            [g.heading, g.spokenHeading].compactMap { $0 } + g.members.flatMap { [$0.username, $0.spokenLabel, $0.profileHint] }
        }
    }

    /// Player names only (owner rule): never a team number or a side's label.
    private func assertNamesOnly(_ m: LobbyMembers, file: StaticString = #filePath, line: UInt = #line) {
        for text in words(m) {
            for banned in ["Team", "team", "T1", "T2", "Your Team", "Opponents"] {
                XCTAssertFalse(text.contains(banned), "\"\(text)\" says \(banned)", file: file, line: line)
            }
        }
    }

    func testViewPlayersListsEveryMemberOfAFamilyLobby() throws {
        let family = try lobby(["id": "l2", "name": "Family", "playerCount": 4, "memberCount": 6, "capacity": 8,
                                "players": [["username": "ann"], ["username": "bob"], ["username": "cat"], ["username": "dan"]],
                                "memberUsernames": ["ann", "bob", "cat", "dan", "eve", "fay"]])
        let m = try XCTUnwrap(LobbyMembers.of(family, inProgress: false, me: "eve"))
        XCTAssertEqual(m.title, "Family")
        XCTAssertEqual(m.subtitle, "6/8 players")
        XCTAssertEqual(m.groups.count, 1)
        XCTAssertNil(m.groups[0].heading)
        XCTAssertEqual(m.usernames, ["ann", "bob", "cat", "dan", "eve", "fay"], "everyone, in the server's order")
        XCTAssertEqual(m.groups[0].members.filter(\.isMe).map(\.username), ["eve"])
        XCTAssertEqual(m.groups[0].members[4].spokenLabel, "eve, you")
        XCTAssertEqual(m.groups[0].members[4].profileHint, "Opens your profile")
        XCTAssertEqual(m.groups[0].members[0].profileHint, "Opens their profile")
        XCTAssertTrue(m.groups[0].members.allSatisfy(\.hasProfile))
        assertNamesOnly(m)
    }

    func testViewPlayersFallsBackToPlayersOnAnOlderServer() throws {
        let open = try lobby(["id": "l1", "name": "Open", "playerCount": 3,
                              "players": [["username": "kim"], ["username": "hal"], ["username": "\u{1F916} Bot"]]])
        let m = try XCTUnwrap(LobbyMembers.of(open, inProgress: false, me: nil))
        XCTAssertEqual(m.usernames, ["kim", "hal", "\u{1F916} Bot"])
        XCTAssertEqual(m.subtitle, "3/4 players")
        XCTAssertFalse(m.groups[0].members.contains(where: \.isMe), "nobody signed in: nobody is me")
        XCTAssertEqual(LobbyMembers.of(open, inProgress: false, me: "")?.groups[0].members.contains(where: \.isMe), false)
    }

    func testABotHasNoProfile() {
        let bot = LobbyMembers.Member(username: "\u{1F916} Bot", isMe: false)
        XCTAssertTrue(bot.isBot)
        XCTAssertFalse(bot.hasProfile)
        XCTAssertEqual(bot.spokenLabel, "Bot", "no emoji read out")
        XCTAssertEqual(LobbyMembers.Member(username: "\u{1F916} Mary", isMe: false).spokenLabel, "Mary, bot")
        let kim = LobbyMembers.Member(username: "kim", isMe: false)
        XCTAssertFalse(kim.isBot)
        XCTAssertTrue(kim.hasProfile)
        XCTAssertEqual(kim.spokenLabel, "kim")
    }

    func testAGameInProgressGroupsPartnersByName() throws {
        let game = try lobby(["gameId": "g1", "inProgress": true, "currentHand": 5, "spectatorCount": 2,
                              "score": ["team1": 120, "team2": -85],
                              "players": [["position": 1, "username": "uma"], ["position": 2, "username": "vic"],
                                          ["position": 3, "username": "wes"], ["position": 4, "username": "xan"]]])
        let m = try XCTUnwrap(LobbyMembers.of(game, inProgress: true, me: "vic"))
        XCTAssertEqual(m.subtitle, "Hand 5 \u{2022} 2 watching")
        XCTAssertEqual(m.groups.map(\.heading), ["uma & wes", "vic & xan"])
        XCTAssertEqual(m.groups.map(\.score), [120, -85])
        XCTAssertEqual(m.groups.map(\.tint), [.first, .second])
        XCTAssertEqual(m.groups.map(\.spokenHeading), ["uma and wes, 120", "vic and xan, -85"])
        XCTAssertEqual(m.groups[1].members.map(\.username), ["vic", "xan"])
        XCTAssertTrue(m.groups[1].members[0].isMe)
        assertNamesOnly(m)
    }

    /// A bot partner's heading is read without its emoji, as its row is ("Bot 2").
    func testABotPartnersHeadingIsSpokenWithoutTheEmoji() throws {
        let game = try lobby(["gameId": "g2", "inProgress": true, "currentHand": 3,
                              "score": ["team1": 120, "team2": 40],
                              "players": [["position": 1, "username": "\u{1F916} Bot 2"], ["position": 2, "username": "vic"],
                                          ["position": 3, "username": "wes"], ["position": 4, "username": "xan"]]])
        let m = try XCTUnwrap(LobbyMembers.of(game, inProgress: true, me: nil))
        XCTAssertEqual(m.groups.map(\.spokenHeading), ["Bot 2 and wes, 120", "vic and xan, 40"])
        XCTAssertEqual(m.groups[0].members[0].spokenLabel, "Bot 2")
        XCTAssertFalse(m.groups.compactMap(\.spokenHeading).joined().contains("\u{1F916}"))
    }

    func testABotsRowShowsItsNameWithoutTheEmojiAndTheBotTag() {
        let mary = LobbyMembers.Member(username: "\u{1F916} Mary", isMe: false)
        XCTAssertEqual(mary.shownName, "Mary")
        XCTAssertTrue(mary.showsBotTag)
        for plain in ["\u{1F916} Bot", "\u{1F916} Bot 2", "\u{1F916}"] {
            let bot = LobbyMembers.Member(username: plain, isMe: false)
            XCTAssertFalse(bot.shownName.contains("\u{1F916}"), plain)
            XCTAssertFalse(bot.showsBotTag, "\(plain): never \"Bot BOT\"")
        }
        let kim = LobbyMembers.Member(username: "kim", isMe: true)
        XCTAssertEqual(kim.shownName, "kim")
        XCTAssertFalse(kim.showsBotTag)
        let botanist = LobbyMembers.Member(username: "botanist", isMe: false)
        XCTAssertEqual(botanist.shownName, "botanist", "a person whose name starts with bot")
        XCTAssertFalse(botanist.showsBotTag)
    }

    func testTheFixturesGamesShowTheirPartnersByName() throws {
        // what the main-room-cards fixture seeds (LobbyParityUITests.testTheMacCardMenuViewsPlayers)
        let g1 = Lobby(id: "g1", name: "uma & wes vs vic & xan",
                       players: ["uma", "vic", "wes", "xan"].map { LobbyPlayer(id: $0, username: $0, isReady: true, isBot: false) },
                       playerCount: 4, isInProgress: true,
                       progress: GameProgress(currentHand: 5, team1Score: 120, team2Score: -85,
                                              team1Names: ["uma", "wes"], team2Names: ["vic", "xan"], spectatorCount: 2))
        let m = try XCTUnwrap(LobbyMembers.of(g1, inProgress: true, me: "me"))
        XCTAssertEqual(m.groups.compactMap(\.heading), ["uma & wes", "vic & xan"])
        assertNamesOnly(m)
    }

    func testGetYourBidListsEachSeatWithItsScore() throws {
        let game = try lobby(["gameId": "g2", "inProgress": true, "mode": "gyb", "currentHand": 3, "scores": [26, 13, 0],
                              "players": [["position": 1, "username": "ann"], ["position": 2, "username": "bob"],
                                          ["position": 3, "username": "cat"]]])
        let m = try XCTUnwrap(LobbyMembers.of(game, inProgress: true, me: nil))
        XCTAssertEqual(m.groups.count, 1)
        XCTAssertNil(m.groups[0].heading, "no partnerships")
        XCTAssertEqual(m.groups[0].members.map(\.username), ["ann", "bob", "cat"])
        XCTAssertEqual(m.groups[0].members.map(\.score), [26, 13, 0])
        XCTAssertEqual(m.groups[0].members[0].spokenLabel, "ann, 26 points")
        XCTAssertEqual(m.subtitle, "Hand 3")
        assertNamesOnly(m)
    }

    func testAGameWithoutDetailsListsItsPlayers() throws {
        // an older server: no positions, scores or hand
        let game = try lobby(["gameId": "g3", "inProgress": true,
                              "players": [["username": "abe"], ["username": "bea"], ["username": "cal"], ["username": "dot"]]])
        let m = try XCTUnwrap(LobbyMembers.of(game, inProgress: true, me: nil))
        XCTAssertEqual(m.usernames, ["abe", "bea", "cal", "dot"])
        XCTAssertNil(m.groups[0].heading)
        XCTAssertEqual(m.subtitle, "4/4 players")
    }

    func testNoMembersMeansNoViewPlayers() throws {
        let empty = try lobby(["id": "l9", "name": "Empty", "playerCount": 0, "players": []])
        XCTAssertNil(LobbyMembers.of(empty, inProgress: false, me: "kim"))
        XCTAssertNil(LobbyMembers.of(try lobby(["id": "l8", "name": "x", "players": [], "memberUsernames": []]),
                                     inProgress: false, me: nil))
        XCTAssertNil(LobbyMembers.of(try lobby(["gameId": "g9", "inProgress": true]), inProgress: true, me: nil))
    }

    func testMemberNamesUnchanged() throws {
        // the card's line reads memberList now (the same names, the same order)
        let open = try lobby(["id": "l1", "name": "Open", "players": [["username": "kim"], ["username": "hal"]]])
        XCTAssertEqual(open.memberNames, "kim, hal")
        XCTAssertEqual(open.memberList, ["kim", "hal"])
        let family = try lobby(["id": "l2", "name": "F", "players": [["username": "ivy"]],
                                "memberUsernames": ["ivy", "jon", "ora", "max"]])
        XCTAssertEqual(family.memberNames, "ivy, jon, ora, max")
        XCTAssertEqual(family.memberList, ["ivy", "jon", "ora", "max"])
    }

    func testTheMenuItemSaysViewPlayers() {
        #if os(macOS)
        XCTAssertEqual(LobbyPlayersPopover.menuTitle, "View Players")
        #endif
    }

    // MARK: - The Stats and Admin windows

    func testStatsClosesOnSignOutOnly() {
        XCTAssertFalse(MacAuxWindowRules.statsStaysOpen(screen: .signIn))
        XCTAssertFalse(MacAuxWindowRules.statsStaysOpen(screen: .register))
        for screen in [AppState.Screen.mainRoom, .gameLobby, .tournamentLobby, .game] {
            XCTAssertTrue(MacAuxWindowRules.statsStaysOpen(screen: screen), "\(screen)")
        }
    }

    func testAdminFollowsThePanel() {
        XCTAssertTrue(MacAuxWindowRules.adminStaysOpen(isPresented: true))
        XCTAssertFalse(MacAuxWindowRules.adminStaysOpen(isPresented: false))
    }

    func testEverySidebarRowHasASymbol() {
        XCTAssertEqual(Set(StatsTab.allCases.map(MacAuxWindowRules.symbol)).count, StatsTab.allCases.count)
        XCTAssertEqual(Set(AdminTab.allCases.map(MacAuxWindowRules.symbol)).count, AdminTab.allCases.count)
        XCTAssertEqual([MacWindowID.main, MacWindowID.stats, MacWindowID.admin], ["main", "stats", "admin"],
                       "main is the close guard's id (MacWindowCloseGuard.isMainWindow)")
    }

    // MARK: - Tooltips

    func testTheLobbiesTooltipsSayWhatTheButtonDoes() {
        XCTAssertEqual(LobbyTooltips.back("Leave"), "Leave this lobby")
        XCTAssertEqual(LobbyTooltips.back("Main Room"), "Back to the main room")
        XCTAssertEqual(LobbyTooltips.back("Stop Watching"), "Stop watching this tournament")
        XCTAssertEqual(LobbyTooltips.back("Something"), "Something")
        XCTAssertNotEqual(LobbyTooltips.ready(isReady: false, watchesOnly: false), LobbyTooltips.ready(isReady: true, watchesOnly: false))
        XCTAssertTrue(LobbyTooltips.ready(isReady: false, watchesOnly: true).contains("watch"))
        for text in [LobbyTooltips.addBot, LobbyTooltips.ready(isReady: false, watchesOnly: false)] {
            XCTAssertFalse(text.contains("Team 1") || text.contains("Team 2"), "names, never team numbers")
        }
    }

    /// The app is dark only: every Mac window's root asks for the dark appearance (the main window
    /// through ContentView, Settings, and the Stats and Admin windows). Without it, in a light Mac,
    /// the Admin window's unstyled section headers were black on Theme.background. Read from the
    /// checkout, since a scene's appearance cannot be read in a unit test.
    func testEveryMacWindowIsDark() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let aux = try String(contentsOf: root.appendingPathComponent("BABOnline/App/MacAuxWindows.swift"), encoding: .utf8)
        // each scene from its `Window("` line (code, not the doc comment that names the main
        // window) up to its `.defaultSize`
        let lines = aux.components(separatedBy: "\n")
        let starts = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("Window(\"") }
        XCTAssertEqual(starts.count, 3, "the Stats, Admin and Game History windows")
        for start in starts {
            let rest = lines[start...]
            let end = rest.firstIndex { $0.contains(".defaultSize") } ?? lines.endIndex
            let scene = lines[start..<end].joined(separator: "\n")
            XCTAssertTrue(scene.contains(".preferredColorScheme(.dark)"), "dark: \(lines[start])")
        }
        for file in ["BABOnline/ContentView.swift", "BABOnline/Views/Settings/MacSettingsView+macOS.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(text.contains(".preferredColorScheme(.dark)"), file)
        }
    }
}

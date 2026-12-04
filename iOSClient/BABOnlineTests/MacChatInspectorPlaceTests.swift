import XCTest
@testable import BAB_Online

/// The Mac's lobby chat inspectors (Mac PR4b, `Views/Components/MacChatInspector.swift`): the
/// remembered choice, the toolbar toggle's ids, words and screen gate, and the tournament lobby's
/// standings column. Pure, so it runs on both platforms; the fixture reset is the Mac's.
final class MacChatInspectorPlaceTests: XCTestCase {
    func testTheKeys() {
        // the main room's key is pinned: renaming it would forget every player's saved choice
        XCTAssertEqual(MacChatInspectorPlace.mainRoomDefaultsKey, "macMainRoomInspectorClosed")
        // the two lobbies share one choice, apart from the main room's and the table's
        XCTAssertEqual(MacChatInspectorPlace.lobby.defaultsKey, "macLobbyInspectorClosed")
        XCTAssertEqual(MacChatInspectorPlace.tournament.defaultsKey, "macLobbyInspectorClosed")
        XCTAssertEqual(Set(MacChatInspectorPlace.defaultsKeys), ["macMainRoomInspectorClosed", "macLobbyInspectorClosed"])
        XCTAssertFalse(MacChatInspectorPlace.defaultsKeys.contains("macInspectorClosed"), "the table's Chat | Log keeps its own")
    }

    // MARK: - The hidden chat's unread lines (MacChatUnread)

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func line(_ who: String, _ text: String = "hi", at s: Double, type: ChatMessage.MessageType = .player) -> ChatMessage {
        ChatMessage(username: who, message: text, type: type, timestamp: base.addingTimeInterval(s))
    }

    /// Someone else's chat counts; mine, the room's lines and private rows never do.
    func testOnlyOtherPeoplesChatCounts() {
        XCTAssertTrue(MacChatUnread.counts(line("hal", at: 0), me: "ivy"))
        XCTAssertTrue(MacChatUnread.counts(line("hal", at: 0, type: .spectator), me: "ivy"), "a watcher's line")
        XCTAssertFalse(MacChatUnread.counts(line("ivy", at: 0), me: "ivy"), "mine (another device)")
        XCTAssertFalse(MacChatUnread.counts(line("System", "kim is ready", at: 0, type: .system), me: "ivy"))
        XCTAssertFalse(MacChatUnread.counts(line("kim", "kim joined", at: 0, type: .system), me: "ivy"), "a system line with a name")
        XCTAssertFalse(MacChatUnread.counts(line("System", at: 0), me: "ivy"), "a player-typed line named System")
        XCTAssertFalse(MacChatUnread.counts(line("", at: 0), me: "ivy"))
        for flag in [\ChatMessage.isPrivate, \.isFault, \.isHelp, \.isTutorial] {
            var m = line("hal", at: 0)
            m[keyPath: flag] = true
            XCTAssertFalse(MacChatUnread.counts(m, me: "ivy"), "\(flag)")
        }
        // no name yet (signed out): every named line is someone else's
        XCTAssertTrue(MacChatUnread.counts(line("hal", at: 0), me: ""))
    }

    /// Seen at arrival, then lines while the chat is hidden count; opening it clears them.
    func testLinesAfterTheLastSeenCount() {
        var chat = [line("kim", at: 0), line("System", at: 1, type: .system), line("hal", at: 2)]
        var unread = MacChatUnread()
        unread.markSeen(chat)  // arriving in the lobby: its history never badges
        XCTAssertEqual(unread.count(chat, me: "ivy"), 0)
        chat += [line("hal", "you there?", at: 3), line("ivy", "brb", at: 4), line("System", at: 5, type: .system), line("kim", at: 6)]
        XCTAssertEqual(unread.count(chat, me: "ivy"), 2, "hal's and kim's, never mine or System's")
        unread.markSeen(chat)  // opened
        XCTAssertEqual(unread.count(chat, me: "ivy"), 0)
        chat.append(line("jon", at: 7))
        XCTAssertEqual(unread.count(chat, me: "ivy"), 1)
    }

    /// An empty chat seen: every counted line after it is unread.
    func testNothingSeenCountsEveryLine() {
        var unread = MacChatUnread()
        unread.markSeen([])
        let chat = [line("hal", at: 0), line("ivy", at: 1), line("kim", at: 2)]
        XCTAssertEqual(unread.count(chat, me: "ivy"), 2)
        XCTAssertEqual(MacChatUnread().count(chat, me: "ivy"), 2, "a fresh state is the same")
    }

    /// Trimming older lines keeps the anchor; a list without it falls back to the server's times,
    /// never negative and never the whole history again.
    func testATrimmedOrReplacedListKeepsASaneCount() {
        let chat = (0..<10).map { line($0 % 2 == 0 ? "hal" : "kim", "line \($0)", at: Double($0)) }
        var unread = MacChatUnread()
        unread.markSeen(chat)
        let later = chat + [line("hal", "new", at: 20)]
        // trimmed from the front, anchor still there
        XCTAssertEqual(unread.count(Array(later.dropFirst(8)), me: "ivy"), 1)
        // replaced (a rejoin's history: same times, fresh ids)
        let replaced = later.map { line($0.username, $0.message, at: $0.timestamp.timeIntervalSince(base)) }
        XCTAssertEqual(unread.count(replaced, me: "ivy"), 1, "only the line after the anchor's time")
        // replaced by history older than the anchor: nothing, never negative
        XCTAssertEqual(unread.count(Array(replaced.prefix(5)), me: "ivy"), 0)
        // trimmed past the anchor: the times decide
        XCTAssertEqual(unread.count([line("kim", at: 30), line("hal", at: 31)], me: "ivy"), 2)
        // emptied (the lobby reset)
        XCTAssertEqual(unread.count([], me: "ivy"), 0)
        // the anchor's own line removed (a block) with a later line kept
        var blocked = later
        blocked.remove(at: 9)
        XCTAssertEqual(unread.count(blocked, me: "ivy"), 1)
    }

    /// The badge caps at "9+"; VoiceOver hears "n unread", nothing at 0; the tooltip says it too.
    func testTheBadgeAndTheSpokenWords() {
        XCTAssertNil(MacChatUnread.badge(0))
        XCTAssertNil(MacChatUnread.badge(-3), "never a negative badge")
        XCTAssertEqual(MacChatUnread.badge(1), "1")
        XCTAssertEqual(MacChatUnread.badge(9), "9")
        XCTAssertEqual(MacChatUnread.badge(10), "9+")
        XCTAssertEqual(MacChatUnread.badge(250), "9+")
        XCTAssertNil(MacChatUnread.spoken(0))
        XCTAssertEqual(MacChatUnread.spoken(1), "1 unread")
        XCTAssertEqual(MacChatUnread.spoken(12), "12 unread")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: false, unread: 3), "Show the lobby chat: 3 unread (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.tournament.help(open: false, unread: 1), "Show the tournament chat: 1 unread (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: false, unread: 0), "Show the lobby chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: true, unread: 3), "Hide the lobby chat (\u{2325}\u{2318}I)", "open: nothing unread")
    }

    /// The main room has no unread badge, deliberately: the lobbies only.
    func testTheMainRoomHasNoUnreadSignal() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BABOnline/Views/MainRoom/MainRoomView.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("MacChatUnread."), "the main room's chat toggle counts nothing")
        XCTAssertFalse(source.contains(".badge("), "no badge in the main room")
    }

    func testTheToggleIdsAndWords() {
        XCTAssertEqual(MacChatInspectorPlace.lobby.identifier, "lobby.inspector")
        XCTAssertEqual(MacChatInspectorPlace.tournament.identifier, "tournament.inspector")
        XCTAssertEqual(MacChatInspectorPlace.label(open: true), "Hide Chat")
        XCTAssertEqual(MacChatInspectorPlace.label(open: false), "Show Chat")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: true), "Hide the lobby chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: false), "Show the lobby chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.tournament.help(open: true), "Hide the tournament chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.tournament.help(open: false), "Show the tournament chat (\u{2325}\u{2318}I)")
        // player names, never team words
        for place in MacChatInspectorPlace.allCases {
            for open in [true, false] {
                let words = [MacChatInspectorPlace.label(open: open), place.help(open: open)]
                for w in words {
                    for banned in ["Team", "T1", "T2", "Opponents"] {
                        XCTAssertFalse(w.contains(banned), "\(w)")
                    }
                }
            }
        }
    }

    /// The toggle is in the toolbar only while its own screen is the app's, so the 0.3 s crossfade
    /// between two screens never shows two "Hide Chat" buttons.
    func testTheToggleShowsOnlyOnItsOwnScreen() {
        XCTAssertEqual(MacChatInspectorPlace.lobby.screen, .gameLobby)
        XCTAssertEqual(MacChatInspectorPlace.tournament.screen, .tournamentLobby)
        let screens: [AppState.Screen] = [.signIn, .register, .mainRoom, .gameLobby, .tournamentLobby, .game]
        for place in MacChatInspectorPlace.allCases {
            let shown = screens.filter { place.showsToggle(on: $0) }
            XCTAssertEqual(shown, [place.screen], "\(place)")
        }
    }

    func testTheStandingsColumn() {
        // the 960 pt minimum window with a 300 pt inspector: a phone's width, never 45% (297)
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(660), 340)
        // the default 1180 pt window: the iPad's 45%
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(880), 396, accuracy: 0.001)
        // the inspector dragged to 380 pt at the minimum: the players keep 320
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(580), 260)
        for content in stride(from: CGFloat(320), through: 2400, by: 20) {
            let standings = TournamentLobbyView.macStandingsWidth(content)
            XCTAssertGreaterThanOrEqual(content - standings, 320 - 0.001, "players at \(content)")
            XCTAssertGreaterThanOrEqual(standings, 0)
            if content >= 660 { XCTAssertGreaterThanOrEqual(standings, 340, "standings at \(content)") }
        }
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(100), 0, "never a negative width")
        XCTAssertEqual(MacChatInspectorPlace.contentColumnMaxWidth, 640)
    }

    #if os(macOS)
    /// A fixture launch opens every chat inspector again, keeps the table's own key, and does
    /// nothing outside fixture mode.
    func testTheFixtureResetOpensTheChats() throws {
        let suite = "MacChatInspectorPlaceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func closeAll() {
            defaults.set(true, forKey: "macMainRoomInspectorClosed")
            defaults.set(true, forKey: "macLobbyInspectorClosed")
            defaults.set(true, forKey: "macInspectorClosed")
            defaults.set("log", forKey: "macInspectorSegment")
        }
        closeAll()
        UIFixture.resetMacInspectors(defaults, active: false)
        XCTAssertTrue(defaults.bool(forKey: "macLobbyInspectorClosed"), "a developer's own run keeps the choice")
        XCTAssertTrue(defaults.bool(forKey: "macMainRoomInspectorClosed"))
        XCTAssertEqual(defaults.string(forKey: "macInspectorSegment"), "log")

        UIFixture.resetMacInspectors(defaults, active: true)
        XCTAssertNil(defaults.object(forKey: "macInspectorSegment"), "the table inspector's segment back on Chat (its default)")
        XCTAssertEqual(GameInspector.segmentDefaultsKey, "macInspectorSegment", "the key the players' choice is stored under")
        XCTAssertNil(defaults.object(forKey: "macLobbyInspectorClosed"))
        XCTAssertNil(defaults.object(forKey: "macMainRoomInspectorClosed"))
        XCTAssertTrue(defaults.bool(forKey: "macInspectorClosed"), "never the table's Chat | Log")
        // (a launch argument such as `-macLobbyInspectorClosed YES` lives in the argument domain,
        // which removeObject never touches: LobbyControlsTests.testLobbyChatRemembersClosed)
    }
    #endif
}

#if os(macOS)
import Combine
import XCTest
@testable import BAB_Online

/// The members' pictures and profiles in the Mac's game and tournament lobbies (owner 2026-12-07:
/// "on the macOS client in a game lobby I can't see player avatars (and they're not clickable to
/// see the profile)"): which names a lobby asks cards for, the picture a row draws, the requests'
/// timing (once per lobby, batched, after the pause, connected only, one retry), and what the
/// views must keep, read from the checkout (System Settings' trailing ⓘ to the profile popover,
/// the context menu's View Profile, plain pictures and names; iOS's row untouched).
@MainActor
final class MacLobbyMembersTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The text between two markers (the row structs of a form).
    private func slice(_ text: String, from: String, to: String) -> String {
        guard let a = text.range(of: from), let b = text.range(of: to, range: a.upperBound..<text.endIndex) else {
            XCTFail("markers \(from) / \(to) not found"); return ""
        }
        return String(text[a.lowerBound..<b.lowerBound])
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: - Rules

    func testOnlyPeopleAreAskedForOnceEach() {
        let names: [(username: String, isBot: Bool)] = [("ivy", false), ("Mary", true), ("kim", false), ("", false),
                                                        ("ivy", false), ("\u{1F916} Bot 2", true), ("hal", false)]
        XCTAssertEqual(MacLobbyProfileRules.people(names), ["ivy", "kim", "hal"])
        XCTAssertEqual(MacLobbyProfileRules.people([]), [])
    }

    func testTheCardsPictureWinsOverTheEventsStockNumber() {
        let cards = ["kim": "/avatar/kim?v=3", "hal": "22"]
        XCTAssertEqual(MacLobbyProfileRules.pictureKey("kim", pic: "5", cards: cards), "/avatar/kim?v=3")
        XCTAssertEqual(MacLobbyProfileRules.pictureKey("hal", pic: nil, cards: cards), "22")
        // a tournament member's stock pic shows until the card comes
        XCTAssertEqual(MacLobbyProfileRules.pictureKey("ivy", pic: "31", cards: cards), "31")
        // a game lobby's member carries none: the initial until the card comes
        XCTAssertNil(MacLobbyProfileRules.pictureKey("ivy", pic: nil, cards: cards))
    }

    func testTheProbeNamesEachRowsPicture() {
        XCTAssertEqual(MacLobbyProfileRules.probe([("ivy", false, "31"), ("kim", false, "/avatar/kim?v=3"),
                                                   ("hal", false, nil), ("Mary", true, nil)]),
                       "ivy:31,kim:/avatar/kim?v=3,hal:-,Mary:bot")
    }

    func testTheWords() {
        XCTAssertEqual(MacLobbyProfileRules.viewProfile, "View Profile")
        XCTAssertEqual(MacLobbyProfileRules.viewProfile, PlayersWindowRules.viewProfile, "the Players window's word")
        XCTAssertEqual(MacLobbyProfileRules.label("kim"), "View profile for kim")
    }

    // MARK: - Requests

    /// A scheduler the test runs by hand.
    private final class Clock {
        var pending: [(delay: TimeInterval, work: () -> Void, cancelled: Bool)] = []
        func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
            pending.append((delay, work, false))
            let i = pending.count - 1
            return { [weak self] in self?.pending[i].cancelled = true }
        }
        /// Runs every live task scheduled with `delay` (and any it schedules with another delay stays).
        func run(_ delay: TimeInterval) {
            let due = pending.enumerated().filter { $0.element.delay == delay && !$0.element.cancelled }
            for (i, _) in due { pending[i].cancelled = true }
            for (_, task) in due { task.work() }
        }
        var live: Int { pending.filter { !$0.cancelled }.count }
    }

    private func requests(_ clock: Clock, sent: @escaping ([String]) -> Void, connected: @escaping () -> Bool = { true },
                          known: @escaping () -> [String: String] = { [:] }) -> LobbyPictureRequests {
        let r = LobbyPictureRequests()
        r.send = sent
        r.isConnected = connected
        r.known = known
        r.schedule = { clock.schedule($0, $1) }
        return r
    }

    func testEachNameIsAskedOncePerLobbyAfterThePause() {
        let clock = Clock()
        var sent: [[String]] = []
        let r = requests(clock, sent: { sent.append($0) })
        r.want(["ivy", "kim"], room: "lobby:l1")
        XCTAssertEqual(sent, [], "nothing before the pause")
        r.want(["ivy", "kim", "hal"], room: "lobby:l1")
        clock.run(r.debounce)
        XCTAssertEqual(sent, [["ivy", "kim", "hal"]], "one request after the last change")
        // the same people again (a ready flag changed): nothing more
        r.want(["ivy", "kim", "hal"], room: "lobby:l1")
        clock.run(r.debounce)
        XCTAssertEqual(sent.count, 1)
        // a newcomer: only the newcomer
        r.want(["ivy", "kim", "hal", "jon"], room: "lobby:l1")
        clock.run(r.debounce)
        XCTAssertEqual(sent.last, ["jon"])
        // another lobby asks afresh (a changed picture is refreshed)
        r.want(["ivy", "kim"], room: "lobby:l2")
        clock.run(r.debounce)
        XCTAssertEqual(sent.last, ["ivy", "kim"])
        XCTAssertEqual(r.room, "lobby:l2")
    }

    func testAHundredNamesARequest() {
        let clock = Clock()
        var sent: [[String]] = []
        let r = requests(clock, sent: { sent.append($0) })
        let names = (1...230).map { "p\($0)" }
        r.want(names, room: "tournament:t1")
        clock.run(r.debounce)
        XCTAssertEqual(sent.map(\.count), [100, 100, 30])
        XCTAssertEqual(sent.flatMap { $0 }, names)
    }

    func testOfflineNamesWaitForTheNextWant() {
        let clock = Clock()
        var sent: [[String]] = []
        var online = false
        let r = requests(clock, sent: { sent.append($0) }, connected: { online })
        r.want(["ivy", "kim"], room: "lobby:l1")
        clock.run(r.debounce)
        XCTAssertEqual(sent, [], "nothing sent offline")
        XCTAssertTrue(r.asked.isEmpty, "and nothing counted as asked")
        online = true
        r.want(["ivy", "kim"], room: "lobby:l1")   // the session came back (the view's canSend)
        clock.run(r.debounce)
        XCTAssertEqual(sent, [["ivy", "kim"]])
    }

    func testANameWithoutACardIsAskedOnceMore() {
        let clock = Clock()
        var sent: [[String]] = []
        var cards: [String: String] = [:]
        let r = requests(clock, sent: { sent.append($0) }, known: { cards })
        r.want(["ivy", "kim", "hal"], room: "lobby:l1")
        clock.run(r.debounce)
        cards = ["ivy": "31"]   // kim's and hal's reply lost (or refused by the rate limit)
        clock.run(r.retryDelay)
        XCTAssertEqual(sent, [["ivy", "kim", "hal"], ["kim", "hal"]])
        // never a third time in that lobby
        clock.run(r.retryDelay)
        r.want(["ivy", "kim", "hal"], room: "lobby:l1")
        clock.run(r.debounce)
        clock.run(r.retryDelay)
        XCTAssertEqual(sent.count, 2)
    }

    func testStopDropsWhatWaits() {
        let clock = Clock()
        var sent: [[String]] = []
        let r = requests(clock, sent: { sent.append($0) })
        r.want(["ivy"], room: "lobby:l1")
        r.stop()
        clock.run(r.debounce)
        XCTAssertEqual(sent, [])
        XCTAssertNil(r.room)
        XCTAssertEqual(clock.live, 0)
    }

    func testTheRepliesLandInThePlayersCards() {
        // the default hooks: PlayerSearchState's request and its cards (ProfileSocketHandler
        // routes playerCardsResponse there), so fixture mode answers the lobby too
        let search = PlayerSearchState()
        search.applyCards(response: ["success": true, "players": [["username": "hal", "profilePic": 22]],
                                     "avatarUrls": ["kim": "/avatar/kim?v=3"]])
        XCTAssertEqual(search.cards["hal"], "22")
        XCTAssertEqual(MacLobbyProfileRules.pictureKey("hal", pic: nil, cards: search.cards), "22")
    }

    // MARK: - The views

    func testTheGameLobbysRowsHaveTheDetailsButton() throws {
        let form = try source("BABOnline/Views/GameLobby/GameLobbyForm+macOS.swift")
        XCTAssertTrue(form.contains("LobbyPictureRequests.shared.want(wanted, room: picturesRoom)"), "the lobby asks for its people's cards")
        XCTAssertTrue(form.contains("\"lobby:\\(lobbyState.lobbyId)\""))
        XCTAssertTrue(form.contains("@ObservedObject private var search = PlayerSearchState.shared"), "and draws them as they come")
        XCTAssertTrue(form.contains("pictureKey: pictureKey(player.username, pic: player.pic)"))
        XCTAssertFalse(form.contains("AvatarImageView(pictureKey: player.pic"), "never the event's empty pic alone")
        // the picture and the name are plain; a person's row has the trailing ⓘ, a bot's none
        XCTAssertTrue(form.contains("if !player.isBot {\n                MacLobbyProfileButton(username: player.username)\n            }\n            readyMark"),
                      "the ⓘ just before the ready mark, a person's only")
        XCTAssertTrue(form.contains("MacLobbyProfileButton(username: username)"), "an expected player's too")
        XCTAssertTrue(form.contains("if !player.isBot {\n                MacLobbyProfileRequests.menuItem(player.username)"), "the context menu's View Profile, not on a bot's row")
        let rows = slice(form, from: "struct MacLobbyPlayerRow: View", to: "struct MacDontWaitButton: View")
        XCTAssertFalse(rows.contains("onTapGesture"), "no clickable picture or label")
        XCTAssertTrue(form.contains("MacLobbyPicturesProbe(identifier: \"lobby.pictures\""))
    }

    func testTheTournamentLobbysRowsDoTheSame() throws {
        let form = try source("BABOnline/Views/Tournament/TournamentLobbyForm+macOS.swift")
        XCTAssertTrue(form.contains("LobbyPictureRequests.shared.want(wanted, room: picturesRoom)"))
        XCTAssertTrue(form.contains("AvatarImageView(pictureKey: pictureKey, name: player.username)"))
        XCTAssertFalse(form.contains("AvatarImageView(pictureKey: player.pic"))
        XCTAssertTrue(form.contains("MacLobbyProfileButton(username: player.username, identifierPrefix: \"tournament\")\n            if let myMark"))
        XCTAssertTrue(form.contains("MacLobbyProfileRequests.menuItem(player.username, identifierPrefix: \"tournament\")"))
        XCTAssertFalse(slice(form, from: "struct MacTournamentPlayerRow: View", to: "struct MacTournamentLobbyToolbar").contains("onTapGesture"))
        XCTAssertTrue(form.contains("MacLobbyPicturesProbe(identifier: \"tournament.pictures\""))
    }

    func testTheDetailsButtonIsSystemSettingsInfoButton() throws {
        let file = try source("BABOnline/Views/GameLobby/MacLobbyMembers+macOS.swift")
        // a borderless info.circle Button (Tab with Keyboard Navigation, Space), named for the
        // player, opening the profile popover from itself
        XCTAssertTrue(file.contains("Image(systemName: \"info.circle\")"))
        XCTAssertTrue(file.contains(".buttonStyle(.borderless)"))
        XCTAssertTrue(file.contains(".accessibilityLabel(MacLobbyProfileRules.label(username))"))
        XCTAssertTrue(file.contains(".help(MacLobbyProfileRules.label(username))"))
        XCTAssertTrue(file.contains(".profilePopover(item: $profile, entry: .lobbyPlayers, arrowEdge: .trailing)"))
        XCTAssertFalse(file.contains(".focusable(false)"))
    }

    func testTheMenuItemOpensThatRowsPopover() {
        var got: [String] = []
        let sub = MacLobbyProfileRequests.subject.sink { got.append($0) }
        MacLobbyProfileRequests.subject.send("lobby:kim")
        MacLobbyProfileRequests.subject.send("tournament:hal")
        XCTAssertEqual(got, ["lobby:kim", "tournament:hal"], "the row's ⓘ listens for its own prefix and name")
        sub.cancel()
    }

    func testIOSRowsAreUntouched() throws {
        let row = try source("BABOnline/Views/GameLobby/LobbyPlayerRow.swift")
        XCTAssertFalse(row.contains("MacLobbyAvatarButton"))
        XCTAssertFalse(row.contains("LobbyPictureRequests"))
        let list = try source("BABOnline/Views/Tournament/TournamentPlayerListView.swift")
        XCTAssertFalse(list.contains("LobbyPictureRequests"))
    }
}
#endif

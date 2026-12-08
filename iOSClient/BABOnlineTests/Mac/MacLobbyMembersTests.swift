#if os(macOS)
import XCTest
@testable import BAB_Online

/// The members' pictures and profiles in the Mac's game and tournament lobbies (owner 2026-12-07:
/// "on the macOS client in a game lobby I can't see player avatars (and they're not clickable to
/// see the profile)"): which names a lobby asks cards for, the picture a row draws, the requests'
/// timing (once per lobby, batched, after the pause, connected only, one retry), and what the
/// views must keep, read from the checkout (the picture a button to the profile popover, the
/// name a click target, the context menu and VoiceOver's action; iOS's row untouched).
@MainActor
final class MacLobbyMembersTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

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
        XCTAssertEqual(MacLobbyProfileRules.hint(isMe: true), "Opens your profile")
        XCTAssertEqual(MacLobbyProfileRules.hint(isMe: false), "Opens their profile")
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

    func testTheGameLobbysRowsOpenProfilesFromThePictureAndTheName() throws {
        let form = try source("BABOnline/Views/GameLobby/GameLobbyForm+macOS.swift")
        XCTAssertTrue(form.contains("LobbyPictureRequests.shared.want(wanted, room: picturesRoom)") && form.contains("\"lobby:\\(lobbyState.lobbyId)\""), "the lobby asks for its people's cards")
        XCTAssertTrue(form.contains("@ObservedObject private var search = PlayerSearchState.shared"), "and draws them as they come")
        XCTAssertTrue(form.contains("pictureKey: pictureKey(player.username, pic: player.pic)"))
        XCTAssertFalse(form.contains("AvatarImageView(pictureKey: player.pic"), "never the event's empty pic alone")
        XCTAssertTrue(form.contains("MacLobbyAvatarButton(username: player.username"), "a member's picture is the button")
        XCTAssertTrue(form.contains("MacLobbyAvatarButton(username: username"), "an expected player's too")
        XCTAssertEqual(form.components(separatedBy: ".profilePopover(item: $profile, entry: .lobbyPlayers, arrowEdge: .trailing)").count - 1, 2)
        XCTAssertTrue(form.contains(".macLobbyNameOpensProfile(player.isBot ? nil : openProfile)"), "a click on a person's name, never a bot's")
        XCTAssertTrue(form.contains("Button(MacLobbyProfileRules.viewProfile, action: openProfile)"), "the context menu's View Profile")
        XCTAssertTrue(form.contains("if !player.isBot {\n                Button(MacLobbyProfileRules.viewProfile"), "not on a bot's row")
        XCTAssertTrue(form.contains("MacLobbyPicturesProbe(identifier: \"lobby.pictures\""))
    }

    func testTheTournamentLobbysRowsDoTheSame() throws {
        let form = try source("BABOnline/Views/Tournament/TournamentLobbyForm+macOS.swift")
        XCTAssertTrue(form.contains("LobbyPictureRequests.shared.want(wanted, room: picturesRoom)"))
        XCTAssertTrue(form.contains("MacLobbyAvatarButton(username: player.username"))
        XCTAssertFalse(form.contains("AvatarImageView(pictureKey: player.pic"))
        XCTAssertTrue(form.contains(".profilePopover(item: $profile, entry: .lobbyPlayers, arrowEdge: .trailing)"))
        XCTAssertTrue(form.contains(".macLobbyNameOpensProfile(openProfile)"))
        XCTAssertTrue(form.contains("Button(MacLobbyProfileRules.viewProfile, action: openProfile)"))
        XCTAssertTrue(form.contains("MacLobbyPicturesProbe(identifier: \"tournament.pictures\""))
    }

    func testThePictureButtonIsReachableByKeyboardAndVoiceOver() throws {
        let file = try source("BABOnline/Views/GameLobby/MacLobbyMembers+macOS.swift")
        // a real Button (Tab with Keyboard Navigation, Space), named, hinted, with the action
        XCTAssertTrue(file.contains("Button(action: open) {\n            AvatarImageView(pictureKey: pictureKey, name: username)"))
        XCTAssertTrue(file.contains(".accessibilityLabel(username)"))
        XCTAssertTrue(file.contains(".accessibilityHint(MacLobbyProfileRules.hint(isMe: isMe))"))
        XCTAssertTrue(file.contains(".accessibilityAction(named: MacLobbyProfileRules.viewProfile, open)"))
        XCTAssertTrue(file.contains(".help(MacLobbyProfileRules.viewProfile)"))
        XCTAssertFalse(file.contains(".focusable(false)"))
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

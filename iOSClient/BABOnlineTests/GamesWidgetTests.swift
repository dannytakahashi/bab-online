import SwiftUI
import WidgetKit
import XCTest
@testable import BAB_Online

/// The games widget (docs/claude/ios-widget.md): the parts the app and the extension share, read
/// from the app's module, and the app's side of it (the session's copy, refreshes, taps). The
/// extension's own files (provider, push handler) are checked as built products and by the project
/// checks here; nothing here talks to a server.
@MainActor
final class GamesWidgetTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let now = Date(timeIntervalSince1970: 1_798_300_000)
    static let session = GamesWidgetSession(username: "Zach", sessionToken: ["made", "up"].joined(separator: "-"), server: "https://bab.invalid")

    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("GamesWidgetTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func fixture() throws -> Data {
        let url = Self.root.appendingPathComponent("contract/widget/games-v1.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("the checkout is not reachable from this test host") }
        return try Data(contentsOf: url)
    }

    private func file(_ path: String) throws -> URL {
        let url = Self.root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: Self.root.appendingPathComponent("iOSClient").path) else { throw XCTSkip("no checkout") }
        return url
    }

    // MARK: The list

    func testTheSharedFixtureDecodes() throws {
        let list = try XCTUnwrap(GamesList.from(fixture()))
        XCTAssertEqual(list.lobbies, [
            GamesLobby(id: "lobby-1", name: "Zach's Game", seats: 4, capacity: 4, members: ["Zach", "Sharon"]),
            GamesLobby(id: "lobby-2", name: "Get Your Bid", seats: 3, capacity: 3, members: ["Viki"]),
        ])
        XCTAssertEqual(list.games, [
            GamesGame(id: "game-1", hand: 7, watching: 1, sides: [.init(names: ["Gary", "Clara"], score: 142), .init(names: ["Danny", "Matt"], score: -40)]),
            GamesGame(id: "game-2", hand: 3, watching: 0, sides: [.init(names: ["Ann"], score: 12), .init(names: ["Bob"], score: 5), .init(names: ["🤖 Mary"], score: 0)]),
        ])
        XCTAssertEqual(list.tournaments, [GamesTournament(id: "tournament-1", name: "BAB Invitational", phase: "round_active", round: 2, totalRounds: 4, players: 12)])
        XCTAssertEqual(list.items.map(\.id), ["lobby-lobby-1", "lobby-lobby-2", "game-game-1", "game-game-2", "tournament-tournament-1"])
    }

    func testABadRowIsDroppedAndUnknownFieldsAreIgnored() throws {
        let json = """
        {"v": 9, "new": {}, "lobbies": [
          {"id": "a", "name": "  ", "members": ["Zach", 4, ""], "seats": 40, "capacity": 99, "extra": [1]},
          {"name": "no id"}, 7, {"id": "bad id/../", "name": "x"},
          {"id": "b", "name": "Friday", "seats": 4, "capacity": 8, "members": ["1", "2", "3", "4", "5", "6"]},
          {"id": "c", "name": "Three", "mode": "gyb"}],
         "games": [{"id": "g", "sides": [{"names": ["Ann"]}, {"names": ["Bob"], "score": 5}], "hand": 0, "watching": -2},
          {"id": "one side", "sides": []}, {"id": "h", "sides": [{"names": ["Ann"], "score": 1}]}],
         "tournaments": "none"}
        """
        let list = try XCTUnwrap(GamesList.from(Data(json.utf8)))
        XCTAssertEqual(list.lobbies.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(list.lobbies[0], GamesLobby(id: "a", name: "Game", seats: 4, capacity: 4, members: ["Zach"]))
        XCTAssertEqual(list.lobbies.map(\.countText), ["1/4", "6/8", "0/3"])
        XCTAssertEqual(list.lobbies.map(\.hasSeat), [true, false, true])
        XCTAssertEqual(list.items.map(\.id), ["lobby-a", "lobby-c", "lobby-b", "game-g"], "a lobby with a seat left comes before a full one")
        XCTAssertEqual(list.games, [GamesGame(id: "g", hand: nil, watching: 0, sides: [.init(names: ["Ann"], score: 0), .init(names: ["Bob"], score: 5)])])
        XCTAssertEqual(list.tournaments, [])
        // another service's answer is not "no games"
        for body in ["", "<html>", "[]", "{}", "{\"error\":\"slowDown\"}"] { XCTAssertNil(GamesList.from(Data(body.utf8)), body) }
        XCTAssertEqual(GamesList.from(Data("{\"lobbies\":[],\"games\":[],\"tournaments\":[]}".utf8))?.isEmpty, true)
    }

    // MARK: The request

    func testTheRequestCarriesTheSessionInItsHeaderAndTheDeviceInItsBody() throws {
        let push = try XCTUnwrap(GamesPushDevice(token: Data([0x0a, 0xff, 0x10])))
        let request = try XCTUnwrap(GamesFetch.request(Self.session, push: push))
        XCTAssertEqual(request.url?.absoluteString, "https://bab.invalid/api/widget/games")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.session.sessionToken)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertLessThanOrEqual(request.timeoutInterval, 10)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["username", "push"])
        XCTAssertEqual(body["username"] as? String, "Zach")
        #if os(macOS)
        let platform = "macos"
        #else
        let platform = "ios"
        #endif
        XCTAssertEqual(body["push"] as? [String: String], ["token": "0aff10", "platform": platform, "environment": "sandbox"], "tests are a Debug build")
        let bare = try XCTUnwrap(GamesFetch.request(Self.session, push: nil)?.httpBody)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: bare) as? [String: String], ["username": "Zach"])
        XCTAssertNil(GamesPushDevice(token: nil))
        XCTAssertNil(GamesPushDevice(token: Data()))
    }

    func testTheSessionGoesOnlyToHttpsOrThisMachine() {
        func origin(_ server: String) -> String? { GamesWidgetSession(username: "a", sessionToken: "b", server: server).origin?.absoluteString }
        XCTAssertEqual(origin("https://bab.invalid"), "https://bab.invalid")
        XCTAssertEqual(origin("http://127.0.0.1:38100"), "http://127.0.0.1:38100")
        XCTAssertEqual(origin("http://localhost:38100"), "http://localhost:38100")
        for bad in ["http://bab.invalid", "ftp://bab.invalid", "https://", "", "https://a:b@bab.invalid", "https://bab.invalid/x", "https://bab.invalid?x=1"] {
            XCTAssertNil(origin(bad), bad)
        }
        XCTAssertNotNil(GamesWidgetSession(username: "a", sessionToken: "b", server: ServerConfig.baseURL).origin, "the app's own server is one the widget accepts")
    }

    func testTheAnswerIsReadByItsStatus() throws {
        let data = try fixture()
        XCTAssertEqual(GamesFetch.answer(status: 200, data: data), .list(data))
        XCTAssertEqual(GamesFetch.answer(status: 200, data: Data("hello".utf8)), .failed)
        XCTAssertEqual(GamesFetch.answer(status: 200, data: Data(count: GamesFetch.maxBytes + 1)), .failed)
        XCTAssertEqual(GamesFetch.answer(status: 401, data: Data()), .signedOut)
        for status in [302, 400, 404, 429, 500, 503] { XCTAssertEqual(GamesFetch.answer(status: status, data: data), .failed, "\(status)") }
    }

    // MARK: The timeline

    private func sample() -> GamesList { GamesList(lobbies: [GamesLobby(id: "l", name: "Zach's Game", members: ["Zach"])]) }

    func testAFreshListAgesAndExpires() {
        let t = GamesTimeline.of(sample(), readAt: Self.now, now: Self.now)
        XCTAssertEqual(t.entries, [
            GamesEntry(date: Self.now, state: .list(sample(), readAt: Self.now, aged: false)),
            GamesEntry(date: Self.now + 30 * 60, state: .list(sample(), readAt: Self.now, aged: true)),
            GamesEntry(date: Self.now + 2 * 3600, state: .expired),
        ])
        XCTAssertEqual(t.next, Self.now + 15 * 60)
        XCTAssertEqual(GamesTimeline.of(GamesList(), readAt: Self.now, now: Self.now).next, Self.now + 20 * 60, "nothing on: ask less often")
        // the system asks later than told: an empty list has time to be read again unmarked
        XCTAssertLessThanOrEqual(GamesTimeline.refreshQuiet, GamesTimeline.agedAfter - 10 * 60)
    }

    func testAKeptListShowsItsRealAge() {
        let read = Self.now - 45 * 60
        let t = GamesTimeline.of(sample(), readAt: read, now: Self.now)
        XCTAssertEqual(t.entries.map(\.date), [Self.now, read + 2 * 3600])
        XCTAssertEqual(t.entries.map(\.state), [.list(sample(), readAt: read, aged: true), .expired])
        XCTAssertEqual(GamesTimeline.of(sample(), readAt: Self.now - 3 * 3600, now: Self.now).entries.map(\.state), [.expired])
        // the clock went back: never younger than new, never in the future
        XCTAssertEqual(GamesTimeline.of(sample(), readAt: Self.now + 3600, now: Self.now).entries.first?.state, .list(sample(), readAt: Self.now, aged: false))
    }

    private func loader(_ session: GamesWidgetSessionRead, _ answer: GamesFetch.Answer, at now: Date = GamesWidgetTests.now) -> GamesLoader {
        GamesLoader(session: { session }, fetch: { _, _ in answer }, files: GamesWidgetFiles(folder: folder), now: { now })
    }

    func testAFailedReadKeepsTheLastListAndA401DropsIt() async throws {
        let data = try fixture(), list = try XCTUnwrap(GamesList.from(data)), files = GamesWidgetFiles(folder: folder)
        var t = await loader(.signedIn(Self.session), .failed).load()
        XCTAssertEqual(t.entries.map(\.state), [.expired], "never read")
        XCTAssertEqual(t.next, Self.now + 15 * 60)
        t = await loader(.signedIn(Self.session), .list(data)).load()
        XCTAssertEqual(t.entries.first?.state, .list(list, readAt: Self.now, aged: false))
        t = await loader(.signedIn(Self.session), .failed, at: Self.now + 40 * 60).load()
        XCTAssertEqual(t.entries.first?.state, .list(list, readAt: Self.now, aged: true))
        // another account or server never sees it
        let other = GamesWidgetSession(username: "Sharon", sessionToken: "x", server: Self.session.server)
        XCTAssertNil(files.kept(for: other))
        XCTAssertNil(files.kept(for: GamesWidgetSession(username: "Zach", sessionToken: "x", server: "https://other.invalid")))
        t = await loader(.signedIn(Self.session), .signedOut).load()
        XCTAssertEqual(t.entries.map(\.state), [.signedOut])
        XCTAssertNil(files.kept(for: Self.session), "a list of a session that ended is gone")
    }

    func testSignedOutAsksNothingAndALockedKeychainIsNotASignOut() async throws {
        let files = GamesWidgetFiles(folder: folder)
        files.keep(try fixture(), of: Self.session, readAt: Self.now)
        var asked = 0
        func load(_ read: GamesWidgetSessionRead) async -> GamesTimeline {
            await GamesLoader(session: { read }, fetch: { _, _ in asked += 1; return .failed }, files: files, now: { Self.now }).load()
        }
        var t = await load(.locked)
        XCTAssertEqual(t.entries.map(\.state), [.expired])
        XCTAssertNotNil(files.kept(for: Self.session))
        t = await load(.signedOut)
        XCTAssertEqual(t.entries.map(\.state), [.signedOut])
        XCTAssertEqual(t.next, Self.now + 30 * 60)
        XCTAssertNil(files.kept(for: Self.session))
        XCTAssertEqual(asked, 0)
    }

    func testThePushTokenIsKeptAndSent() async {
        let files = GamesWidgetFiles(folder: folder)
        XCTAssertNil(files.pushToken)
        files.keep(pushToken: Data([1, 2]))
        XCTAssertEqual(files.pushToken, Data([1, 2]))
        var sent: GamesPushDevice?
        _ = await GamesLoader(session: { .signedIn(Self.session) }, push: { GamesPushDevice(token: files.pushToken) },
                              fetch: { _, push in sent = push; return .failed }, files: files).load()
        XCTAssertEqual(sent?.token, "0102")
    }

    func testWidgetsAskingTogetherShareOneRead() async {
        let shared = GamesSharedFetch()
        let counter = Counter()
        let fetch: @Sendable (GamesWidgetSession, GamesPushDevice?) async -> GamesFetch.Answer = { _, _ in
            await counter.add()
            try? await Task.sleep(nanoseconds: 200_000_000)
            return .signedOut
        }
        let session = Self.session
        let answers = await withTaskGroup(of: GamesFetch.Answer.self) { group in
            for _ in 0..<4 { group.addTask { await shared.run(session, push: nil, fetch: fetch) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(answers, Array(repeating: .signedOut, count: 4))
        var count = await counter.count
        XCTAssertEqual(count, 1)
        // a second widget that asks just after the answer gets it too
        let next = await shared.run(session, push: nil, fetch: fetch)
        XCTAssertEqual(next, .signedOut)
        count = await counter.count
        XCTAssertEqual(count, 1)
        _ = await shared.run(GamesWidgetSession(username: "Sharon", sessionToken: "x", server: session.server), push: nil, fetch: fetch)
        count = await counter.count
        XCTAssertEqual(count, 2, "never another account's")
        try? await Task.sleep(nanoseconds: UInt64((GamesSharedFetch.kept + 0.1) * 1_000_000_000))
        _ = await shared.run(session, push: nil, fetch: fetch)
        count = await counter.count
        XCTAssertEqual(count, 3, "a later one reads again")
        XCTAssertLessThan(GamesSharedFetch.kept, GamesWidgetReloader.listWait, "a reload never gets the list from before its change")
    }

    func testAFailedReadIsTriedAgainAtOnce() async {
        let shared = GamesSharedFetch(), counter = Counter()
        for _ in 0..<2 {
            _ = await shared.run(Self.session, push: nil) { _, _ in await counter.add(); return .failed }
        }
        let count = await counter.count
        XCTAssertEqual(count, 2)
    }

    /// A widget just added reads at once, and again when WidgetKit gives its token: that token must
    /// reach the server although the first read is still under way.
    func testANewPushTokenIsNotLostInARunningRead() async {
        let shared = GamesSharedFetch(), sent = Sent()
        let fetch: @Sendable (GamesWidgetSession, GamesPushDevice?) async -> GamesFetch.Answer = { _, push in
            await sent.add(push?.token)
            try? await Task.sleep(nanoseconds: 300_000_000)
            return .signedOut
        }
        let session = Self.session
        async let first = shared.run(session, push: nil, fetch: fetch)
        try? await Task.sleep(nanoseconds: 100_000_000)
        async let second = shared.run(session, push: GamesPushDevice(token: Data([1, 2])), fetch: fetch)
        _ = await (first, second)
        let tokens = await sent.tokens
        XCTAssertEqual(tokens, [nil, "0102"])
    }

    private actor Sent {
        var tokens: [String?] = []
        func add(_ token: String?) { tokens.append(token) }
    }

    private actor Counter {
        var count = 0
        func add() { count += 1 }
    }

    // MARK: Links

    func testLinksRoundTripAndParseStrictly() throws {
        let links: [GamesLink] = [.lobby(id: "a-1", host: "Zach"), .lobby(id: "a-1", host: nil), .lobby(id: "a", host: "Ann & Bob #1+é"),
                                  .game(id: "g"), .tournament(id: "t"), .app]
        for link in links { XCTAssertEqual(GamesLink(link.url), link) }
        for bad in ["https://lobby?id=a", "bab-widget://lobby", "bab-widget://lobby?id=", "bab-widget://lobby?id=a&id=b", "bab-widget://lobby?id=a&x=1",
                    "bab-widget://lobby/x?id=a", "bab-widget://lobby?id=a#f", "bab-widget://u@lobby?id=a", "bab-widget://lobby:80?id=a",
                    "bab-widget://lobby?id=a%2Fb", "bab-widget://lobby?id=a&host=", "bab-widget://game?id=a&host=b", "bab-widget://open?id=a",
                    "bab-widget://other?id=a", "bab-widget:lobby?id=a", "bab-widget://lobby?id=\(String(repeating: "a", count: 101))"] {
            XCTAssertNil(URL(string: bad).flatMap(GamesLink.init), bad)
        }
        // no page and no other iOS app may open one: the scheme is registered nowhere
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes"))
    }

    func testAnItemsLinkNamesAPersonInTheLobby() {
        XCTAssertEqual(GamesItem.lobby(GamesLobby(id: "l", name: "x", members: ["🤖 Mary", "Zach"])).link, .lobby(id: "l", host: "Zach"))
        XCTAssertEqual(GamesItem.lobby(GamesLobby(id: "l", name: "x", members: [])).link, .lobby(id: "l", host: nil))
        XCTAssertEqual(GamesState.signedOut.link, .app)
        XCTAssertEqual(GamesState.list(GamesList(), readAt: Self.now, aged: false).link, .app)
        XCTAssertEqual(GamesState.list(sample(), readAt: Self.now, aged: true).link, .lobby(id: "l", host: "Zach"))
    }

    func testALobbyTapJoinsThroughTheNotificationsPathAndAGameOnlyOpensTheApp() {
        var joined: [String] = []
        let taps = NewGameTaps()
        taps.place = { .mainRoom }
        taps.join = { joined.append($0) }
        taps.isFront = { true }
        taps.settle = 0
        for link in [GamesLink.game(id: "g"), .tournament(id: "t"), .app] { GamesWidgetTaps.open(link.url, taps: taps) }
        GamesWidgetTaps.open(URL(string: "https://bab.invalid/lobby?id=l")!, taps: taps)
        XCTAssertEqual(joined, [])
        XCTAssertNil(taps.held)
        GamesWidgetTaps.open(GamesLink.lobby(id: "lobby-1", host: "Zach").url, taps: taps)
        XCTAssertEqual(joined, ["lobby-1"])
    }

    // MARK: The session's copy

    func testTheSessionEncodesAndReadsBack() throws {
        XCTAssertEqual(GamesWidgetSession.decode(try XCTUnwrap(Self.session.encode())), Self.session)
        XCTAssertNil(GamesWidgetSession.decode(Data("{}".utf8)))
        XCTAssertNil(GamesWidgetSession.decode(try XCTUnwrap(GamesWidgetSession(username: "", sessionToken: "x", server: "https://bab.invalid").encode())))
    }

    func testTheKeychainItemIsTheAppsOwnInTheSharedGroup() throws {
        XCTAssertEqual(GamesWidgetKeychain.appBundleID("com.bab-online.BABOnline.Widget"), "com.bab-online.BABOnline")
        XCTAssertEqual(GamesWidgetKeychain.appBundleID("com.bab-online.BABOnline.dev.Widget"), "com.bab-online.BABOnline.dev")
        XCTAssertEqual(GamesWidgetKeychain.appBundleID("com.bab-online.BABOnline"), "com.bab-online.BABOnline")
        let query = GamesWidgetKeychain(app: "x").query
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, "9SYNY7K2HE.com.bab-online.shared")
        XCTAssertNotEqual(query[kSecAttrService as String] as? String, "com.bab-online.auth", "the app's own queries name no group and would find it")
        let project = try String(contentsOf: file("iOSClient/BABOnline.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertTrue(project.contains("DEVELOPMENT_TEAM = 9SYNY7K2HE;"), "the group's prefix is the team's")
    }

    /// The real item, where this test host may use the shared group.
    func testTheKeychainItemIsWrittenUpdatedAndRemoved() throws {
        let store = GamesWidgetKeychain(app: "test-\(UUID().uuidString)")
        store.write(Self.session)
        guard store.read() == .signedIn(Self.session) else { throw XCTSkip("no keychain entitlement for the shared group in this test host") }
        defer { store.write(nil) }
        var query = store.query
        query[kSecReturnAttributes as String] = true
        var found: AnyObject?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &found), errSecSuccess)
        XCTAssertEqual((found as? [String: Any])?[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        let next = GamesWidgetSession(username: "Sharon", sessionToken: "x", server: "https://bab.invalid")
        store.write(next)
        XCTAssertEqual(store.read(), .signedIn(next))
        store.write(nil)
        XCTAssertEqual(store.read(), .signedOut)
    }

    private final class MemoryStore: GamesWidgetSessionStore {
        var session: GamesWidgetSession?
        func read() -> GamesWidgetSessionRead { session.map(GamesWidgetSessionRead.signedIn) ?? .signedOut }
        func write(_ session: GamesWidgetSession?) { self.session = session }
    }

    func testTheAppSharesTheSessionWhereverItIsSavedRestoredOrCleared() throws {
        let auth = AuthState(), store = MemoryStore()
        XCTAssertNil(auth.widgetSession, "a test's session never reaches a widget on this device")
        let before = (auth.username, auth.sessionToken)
        defer { (auth.username, auth.sessionToken) = before; auth.saveCredentials() }
        auth.widgetSession = store
        var changes = 0
        let watch = auth.widgetSessionChanged.sink { changes += 1 }
        defer { watch.cancel() }
        (auth.username, auth.sessionToken) = ("Zach", "one")
        auth.saveCredentials()
        XCTAssertEqual(store.session, GamesWidgetSession(username: "Zach", sessionToken: "one", server: ServerConfig.baseURL))
        // a failed restore saves an empty token
        auth.sessionToken = ""
        auth.saveCredentials()
        XCTAssertNil(store.session)
        // a restore that worked, by someone signed in since before the widget
        auth.sessionToken = "two"
        auth.shareWithWidget()
        XCTAssertEqual(store.session?.sessionToken, "two")
        auth.clearCredentials()
        XCTAssertNil(store.session)
        XCTAssertEqual(changes, 4)
        let handler = try String(contentsOf: file("iOSClient/BABOnline/Networking/Handlers/AuthSocketHandler.swift"), encoding: .utf8)
        XCTAssertEqual(handler.components(separatedBy: "authState.shareWithWidget()").count, 2, "the restore shares it once")
    }

    // MARK: Refreshes

    private func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func lobby(_ id: String, _ names: [String], host: Bool = false) -> Lobby {
        Lobby(id: id, name: "Zach's Game", players: names.map { LobbyPlayer.from(["username": $0]) }.compactMap { $0 }, playerCount: names.count)
    }

    func testTheWidgetRefreshesWhenWhatItShowsChanges() {
        var reloads = 0
        let auth = AuthState(), room = MainRoomState(), presence = AppPresence.shared
        auth.widgetSession = MemoryStore()
        let reloader = GamesWidgetReloader(isFront: { true }) { reloads += 1 }
        reloader.attach(auth: auth, mainRoom: room, listWait: 0.1, sessionWait: 0.05)
        // a change right after the start counts; a burst is one
        room.lobbies = [lobby("l", ["Zach"])]
        room.lobbies = [lobby("l", ["Zach", "Sharon"])]
        XCTAssertEqual(reloads, 0)
        pump(0.35)
        XCTAssertEqual(reloads, 1)
        // the same list again, or there and back
        room.lobbies = [lobby("l", ["Zach", "Sharon"])]
        pump(0.35)
        room.lobbies = []
        room.lobbies = [lobby("l", ["Zach", "Sharon"])]
        pump(0.35)
        XCTAssertEqual(reloads, 1)
        room.tournaments = [TournamentSummary(id: "t", name: "x", playerCount: 4, phase: "lobby", currentRound: 0, totalRounds: 2, creatorUsername: "z")]
        pump(0.35)
        XCTAssertEqual(reloads, 2)
        // the session, and the background, at once
        auth.shareWithWidget()
        auth.shareWithWidget()
        pump(0.2)
        XCTAssertEqual(reloads, 3)
        presence.transitions.send(.background)
        XCTAssertEqual(reloads, 4)
        presence.transitions.send(.foreground(withinKeepAlive: true))
        XCTAssertEqual(reloads, 4)
    }

    func testBehindOtherWindowsListChangesRefreshRarelyAndTheLastOneCounts() {
        var reloads = 0, front = false
        let auth = AuthState(), room = MainRoomState()
        auth.widgetSession = MemoryStore()
        let reloader = GamesWidgetReloader(isFront: { front }) { reloads += 1 }
        reloader.attach(auth: auth, mainRoom: room, listWait: 0.05, sessionWait: 0.05, behindGap: 1)
        room.lobbies = [lobby("l", ["Zach"])]
        pump(0.2)
        XCTAssertEqual(reloads, 1, "the first at once")
        for names in [["Zach", "Sharon"], ["Zach", "Sharon", "Gary"]] {
            room.lobbies = [lobby("l", names)]
            pump(0.2)
        }
        XCTAssertEqual(reloads, 1)
        pump(0.9)
        XCTAssertEqual(reloads, 2, "the last state, once")
        // in front each change counts, and nothing is left waiting
        room.lobbies = [lobby("l", ["Zach"])]
        pump(0.2)
        XCTAssertEqual(reloads, 2)
        front = true
        room.lobbies = []
        pump(0.2)
        XCTAssertEqual(reloads, 3)
        pump(1.1)
        XCTAssertEqual(reloads, 3)
    }

    func testOnlyWhatTheWidgetShowsCounts() {
        func game(_ id: String, score: Int = 10, watching: Int = 0) -> Lobby {
            var g = lobby(id, ["Gary", "Danny", "Clara", "Matt"])
            g.progress = GameProgress(currentHand: 2, team1Score: score, team2Score: 5, spectatorCount: watching)
            return g
        }
        typealias Shown = GamesWidgetReloader.Shown
        let full = lobby("full", ["1", "2", "3", "4"]), open = lobby("open", ["Zach"])
        // as many games as the largest widget has rows for beside the two lobbies, and one more
        let rows = GamesFamily.mostRows, more = (1..<rows - 2).map { game("g\($0)") }
        let base = Shown([full, open], [game("a")] + more + [game("b")], [])
        XCTAssertEqual(base.rows.map(\.id), ["open", "full", "a"] + more.map(\.id), "the widget's order, as many as any family shows")
        XCTAssertEqual(base, Shown([full, open], [game("a", watching: 3)] + more + [game("b")], []), "who watches")
        XCTAssertEqual(base, Shown([full, open], [game("a")] + more + [game("b", score: 80)], []), "a game that is only counted")
        XCTAssertNotEqual(base, Shown([full, open], [game("a", score: 80)] + more + [game("b")], []))
        XCTAssertNotEqual(base, Shown([full, open], [game("a")] + more.dropLast() + [game("g\(rows - 3)", score: 80), game("b")], []), "the last row")
        XCTAssertNotEqual(base, Shown([full, open], [game("a")] + more, []), "one fewer")
        XCTAssertNotEqual(base, Shown([open], [game("a")] + more + [game("b")], []))
    }

    func testTheAppsWaitsAreTheDocuments() {
        XCTAssertEqual(GamesWidgetReloader.listWait, 3)
        XCTAssertEqual(GamesWidgetReloader.behindGap, 120)
        XCTAssertEqual(GamesWidgetReloader.sessionWait, 0.5)
        XCTAssertEqual(GamesWidgetKind.games, "Games", "widgets on Home Screens are lost if the kind changes")
    }

    // MARK: Words

    func testVoiceOverWords() throws {
        let list = try XCTUnwrap(GamesList.from(fixture()))
        XCTAssertEqual(list.items.map(GamesWords.spoken), [
            "Zach's Game, 2 of 4 seats taken: Zach, Sharon",
            "Get Your Bid, 1 of 3 seats taken: Viki",
            "Game in progress: Gary and Clara 142, Danny and Matt minus 40, hand 7, 1 watching",
            "Game in progress: Ann 12, Bob 5, Mary 0, hand 3",
            "BAB Invitational, tournament, Round 2 of 4",
        ])
        XCTAssertEqual(GamesWords.spoken(.lobby(GamesLobby(id: "l", name: "Friday", capacity: 8, members: ["1", "2", "3", "4", "5"]))),
                       "Friday, 5 people in, 4 seats: 1, 2, 3, 4, 5")
        XCTAssertEqual(GamesWords.spokenEnd(rest: "+1 game", readAt: nil), ", 1 game more")
        XCTAssertEqual(GamesWords.spokenEnd(rest: "+4 more", readAt: nil), ", 4 more")
        XCTAssertEqual(GamesWords.spokenEnd(rest: nil, readAt: nil), "")
    }

    func testWhatElseIsOnIsCounted() throws {
        let items = try XCTUnwrap(GamesList.from(fixture())).items
        XCTAssertNil(GamesWords.rest([]))
        XCTAssertEqual(GamesWords.rest(items[1..<2]), "+1 lobby")
        XCTAssertEqual(GamesWords.rest(items[2..<4]), "+2 games")
        XCTAssertEqual(GamesWords.rest(items[1...]), "+4 more")
        XCTAssertEqual(GamesWords.rest(items[3...], full: true), "+1 game  +1 tournament")
        XCTAssertEqual(GamesWords.score(-40), "\u{2212}40")
    }

    /// A score never stands without a name while one fits.
    func testTheLineAboveTheClockNamesTheTeams() throws {
        let items = try XCTUnwrap(GamesList.from(fixture())).items
        XCTAssertEqual(GamesWords.inline(items[2]), ["Gary/Clara 142 · Danny/Matt \u{2212}40", "Gary/Clara 142 · \u{2212}40", "Hand 7: 142 · \u{2212}40"])
        XCTAssertEqual(GamesWords.inline(items[3]), ["Ann 12 · Bob 5 · Mary 0", "Hand 3: 12 · 5 · 0"])
        XCTAssertEqual(GamesWords.inline(items[0]), ["Zach's Game 2/4", "2/4 in a lobby"])
    }

    /// The main room card's words for a tournament.
    func testTournamentWordsAreTheMainRooms() {
        func phase(_ phase: String, round: Int = 2, cut: Bool = false) -> String {
            GamesWords.phase(GamesTournament(id: "t", name: "x", phase: phase, round: round, totalRounds: 4, cut: cut))
        }
        XCTAssertEqual(phase("round_active", cut: true), CutCopy.mainRoomCard)
        XCTAssertTrue(TournamentRounds.lobbyCardLine(totalRounds: 4).hasPrefix(phase("lobby")))
        XCTAssertEqual(phase("round_active"), "Round 2 of 4")
        XCTAssertEqual(phase("round_active", round: 0), "In progress")
        XCTAssertEqual(phase("a new one"), "In progress", "never the wire's word")
    }

    func testTheTimeIsThePersonsClock() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC")), at = Date(timeIntervalSince1970: 15 * 3600 + 42 * 60)
        XCTAssertEqual(GamesWords.time(at, locale: Locale(identifier: "en_US"), timeZone: utc).replacingOccurrences(of: "\u{202f}", with: " "), "3:42 PM")
        XCTAssertEqual(GamesWords.time(at, locale: Locale(identifier: "de_DE"), timeZone: utc), "15:42")
    }

    // MARK: Looks

    /// Every colour words are drawn in, on the felt's lightest part, as drawn and as seen under the
    /// white the system lays over it (at the content's top edge, where it is strongest).
    func testWordsKeepTheirContrastOnTheFelt() {
        func luminance(_ c: [Double]) -> Double {
            let l = c.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        func parts(_ c: ThemeColor) -> [Double] { [c.red, c.green, c.blue] }
        for underGlass in [false, true] {
            let white = underGlass ? GamesGlass.white(at: 0.1) : 0
            for stop in GamesFelt.stops {
                let felt = GamesFelt.drawn(stop.colour, y: stop.y, underGlass: underGlass).map { $0 + white * (1 - $0) }
                for (name, colour) in [("primary", Theme.Palette.Text.primary), ("secondary", Theme.Palette.Text.secondary)]
                    + GamesLook.sideColours.enumerated().map({ ("side \($0.offset)", $0.element) }) {
                    // a see-through colour over the felt
                    let shown = zip(parts(colour), felt).map { $0 * colour.alpha + $1 * (1 - colour.alpha) }
                    XCTAssertGreaterThanOrEqual((luminance(shown) + 0.05) / (luminance(felt) + 0.05), 4.5, "\(name), glass \(underGlass), stop \(stop.at)")
                }
            }
        }
        // undone where the glass is as strong as it is taken to be
        let base = Theme.Palette.Felt.base, white = GamesGlass.white(at: 0.38)
        let seen = GamesFelt.drawn(base, y: 0.38, underGlass: true).map { $0 + white * (1 - $0) }
        XCTAssertEqual(seen[1], base.green, accuracy: 0.001)
        XCTAssertEqual(seen[2], base.blue, accuracy: 0.001)
    }

    func testDynamicTypeAsksForMoreAndTheFrameDecides() {
        XCTAssertEqual(GamesFamily.typeFactor(.large), 1)
        XCTAssertLessThan(GamesFamily.typeFactor(.xSmall), 1)
        XCTAssertGreaterThan(GamesFamily.typeFactor(.xxxLarge), GamesFamily.typeFactor(.xLarge))
        XCTAssertEqual(GamesFamily.typeFactor(.accessibility5), GamesFamily.typeFactor(.accessibility1))
        XCTAssertEqual(GamesFamily.small.scale(in: GamesFamily.small.design), 1)
        XCTAssertEqual(GamesFamily.small.scale(in: .zero), 1)
        XCTAssertLessThan(GamesFamily.small.scale(in: CGSize(width: 126, height: 126)), 1)
        XCTAssertEqual(GamesFace.types(1), [1])
        XCTAssertEqual(GamesFace.types(1.3).first, 1.3)
        XCTAssertEqual(GamesFace.types(1.3).last, 1)
        // the narrowest widget's smallest words, and a long name's
        let narrow = GamesScale(k: 109.0 / 138, t: 109.0 / 138)
        XCTAssertEqual(narrow.text(12), 11)
        XCTAssertEqual(narrow.low(13), 11)
        XCTAssertEqual(GamesScale(k: 1, t: 1.3).low(16), 16 * 0.85, "larger words shrink as far as normal ones before a name is cut")
    }

    func testFewThingsAreBigAndTheRestAreRowsOrCounted() {
        XCTAssertEqual([1, 1.14, 1.21, 1.3].map(GamesFamily.medium.rows), [3, 3, 2, 2], "large words get fewer rows")
        XCTAssertEqual([1, 1.14, 1.21, 1.3].map(GamesFamily.large.rows), [7, 7, 5, 5])
        XCTAssertEqual([1, 1.14, 1.21, 1.3].map(GamesFamily.extraLarge.rows), [14, 14, 10, 10])
        XCTAssertEqual(GamesFamily.small.rows(type: 1), 1)
        XCTAssertEqual(GamesFamily.mostRows, 14, "what the app's reloads look at")

        XCTAssertEqual((1...3).map { GamesFamily.large.posters($0)?.map(\.count) }, [[1], [2], nil], "each gets half")
        XCTAssertEqual((1...5).map { GamesFamily.extraLarge.posters($0)?.map(\.count) }, [[1], [1, 1], [1, 1, 1], [2, 2], nil], "one form for everything on")

        XCTAssertEqual(GamesFamily.large.rowSizes(3).first, .huge, "few rows are roomy")
        XCTAssertEqual(GamesFamily.large.rowSizes(5).first, .big)
        for rows in 1...7 { XCTAssertEqual(GamesFamily.large.rowSizes(rows).last, .compact, "\(rows) rows end at the smallest") }
        XCTAssertEqual(GamesFamily.large.rowSizes(7), [.compact])

        XCTAssertEqual(GamesWords.half("Christopher's Sunday Night Game").count, "Sunday Night Game".count, "the longer of two lines")
        XCTAssertEqual(GamesWords.half("Friday"), "Friday")
    }

    // MARK: Large and extra large

    /// The frame inside a widget's margins.
    private static let narrowest: [(GamesFamily, CGSize)] = [(.large, CGSize(width: 260, height: 279)), (.extraLarge, CGSize(width: 602, height: 274))]
    private static let types: [DynamicTypeSize] = [.large, .xxLarge, .accessibility3]

    private func scales(_ family: GamesFamily, _ size: CGSize, _ type: DynamicTypeSize = .large) -> [GamesScale] {
        let k = family.scale(in: size)
        return GamesFace.types(GamesFamily.typeFactor(type)).map { GamesScale(k: k, t: k * $0) }
    }
    private func rows(_ items: [GamesItem], _ family: GamesFamily, _ size: CGSize, _ type: DynamicTypeSize = .large, ruler: GamesRuler = GamesRuler()) -> GamesRows {
        family.rows(items, in: size, aged: false, scales: scales(family, size, type), look: GamesLook(), ruler: ruler)
    }
    private func posters(_ items: [GamesItem], _ family: GamesFamily, _ size: CGSize, _ type: DynamicTypeSize = .large, ruler: GamesRuler = GamesRuler()) -> GamesPosters {
        family.posters(items, in: size, aged: false, scales: scales(family, size, type), look: GamesLook(), ruler: ruler)
    }
    private func several(_ name: String) throws -> [GamesItem] {
        try XCTUnwrap((GamesWidgetPictures.several + GamesWidgetPictures.states).first { $0.0 == name }?.1.items, name)
    }

    /// Every item is in one column, in order, or counted at the foot.
    func testColumnsHoldEveryItemOnce() {
        for count in 5...16 {
            let state = GamesWidgetPictures.heaviest(count), items = state.items
            XCTAssertEqual(items.count, count)
            for (family, size) in Self.narrowest {
                for type in Self.types {
                    let shown = rows(items, family, size, type).plans.count, columns = family.columns(shown)
                    XCTAssertEqual(shown, min(count, family.rows(type: GamesFamily.typeFactor(type))))
                    XCTAssertEqual(columns.flatMap { items[$0].map(\.id) }, items.prefix(shown).map(\.id), "\(family), \(count) on")
                    XCTAssertEqual(columns.count, family == .extraLarge ? 2 : 1)
                    if columns.count == 2 { XCTAssertTrue((0...1).contains(columns[0].count - columns[1].count), "the first has the odd one") }
                    XCTAssertEqual(GamesWords.rest(items.dropFirst(shown), full: true), count > shown ? "+\(count - shown) \(count - shown == 1 ? "game" : "games")" : nil)
                }
            }
        }
        XCTAssertEqual(GamesFamily.extraLarge.columns(7), [0..<4, 4..<7])
        for family in [GamesFamily.large, .extraLarge] {
            for count in 1...4 { if let columns = family.posters(count) { XCTAssertEqual(columns.flatMap { $0 }, Array(0..<count)) } }
        }
    }

    /// The ruler's widths are what SwiftUI draws: at least as wide, and hardly wider.
    func testTheRulerMeasuresWhatIsDrawn() throws {
        let weights: [(GamesRuler.Weight, Font.Weight)] = [(.regular, .regular), (.semibold, .semibold)]
        for text in ["ChristopherBankhead/WilhelminaVandermeer", "🤖 Mary", "−1140", "Zach's Game"] {
            for size: CGFloat in [11, 17, 60] {
                for (weight, font) in weights {
                    let renderer = ImageRenderer(content: Text(text).font(.system(size: size, weight: font)).monospacedDigit().fixedSize())
                    renderer.scale = 4
                    let drawn = CGFloat(try XCTUnwrap(renderer.cgImage).width) / 4, asked = GamesRuler().width(text, size, weight)
                    XCTAssertGreaterThanOrEqual(asked, drawn - 0.25, "\(text) at \(size)")
                    XCTAssertLessThanOrEqual(asked, drawn + 1.5 + size * 0.02, "\(text) at \(size)")
                }
            }
        }
        XCTAssertGreaterThan(GamesRuler(bold: true).width("Gary/Clara", 17), GamesRuler().width("Gary/Clara", 17), "Bold Text")
    }

    /// Names get smaller, down to 11 pt, or take a line each before one is cut.
    func testNamesFitTheNarrowestWidgets() throws {
        for (family, size) in Self.narrowest {
            for type in Self.types {
                for (name, state) in GamesWidgetPictures.states + GamesWidgetPictures.several where !state.items.isEmpty {
                    let items = state.items, note = "\(name), \(family), \(type)"
                    if family.posters(items.count) != nil {
                        for plan in posters(items, family, size, type).plans {
                            XCTAssertTrue(plan.whole, note)
                            XCTAssertTrue(plan.name == 0 || plan.name >= GamesScale.least, note)
                        }
                    } else {
                        let rows = rows(items, family, size, type)
                        for (item, plan) in zip(items, rows.plans) {
                            XCTAssertTrue(plan.whole, note)
                            XCTAssertGreaterThanOrEqual(plan.size, GamesScale.least, note)
                            if case .game = item {} else { XCTAssertGreaterThanOrEqual(plan.size, rows.s.text(rows.size.sub), "a title is no smaller than the line under it: \(note)") }
                        }
                    }
                }
            }
        }
        // two partners of 20 characters in the densest rows there are
        let sixteen = rows(try several("Sixteen"), .extraLarge, CGSize(width: 602, height: 274))
        XCTAssertEqual(sixteen.plans.count, 14)
        XCTAssertTrue(sixteen.plans.allSatisfy(\.whole))
        // the few with everything 20 characters long
        for (family, size) in Self.narrowest {
            for type in Self.types {
                for count in 1...4 where family.posters(count) != nil {
                    XCTAssertTrue(posters(GamesWidgetPictures.heaviest(count).items, family, size, type).plans.allSatisfy(\.whole), "\(count) long, \(family), \(type)")
                }
            }
        }
    }

    func testRowsKeepTheirHandAndTheirForm() throws {
        let iPhone = CGSize(width: 306, height: 322), iPad = CGSize(width: 684, height: 310)
        for (family, size) in [(GamesFamily.large, iPhone), (.extraLarge, iPad)] + Self.narrowest {
            for type in Self.types {
                for name in ["Three", "Three, long names", "Four", "Four games", "Five", "Six", "Seven"] {
                    let items = try several(name)
                    guard family.posters(items.count) == nil, family == .extraLarge || items.count < 6 else { continue }
                    let games = zip(items, rows(items, family, size, type).plans).filter { if case .game = $0.0 { return true } else { return false } }
                    XCTAssertEqual(Set(games.map { $0.1.hand == .none }), [false], "\(name), \(family), \(type)")
                    XCTAssertEqual(Set(games.map { $0.1.hand == .under }).count, 1, "the hand is in one place")
                }
            }
        }
        // Get Your Bid: a name over its score, however many rows
        for name in ["Four games", "Six", "Seven", "Ten"] {
            for (item, plan) in zip(try several(name), rows(try several(name), .large, iPhone).plans) {
                if case .game(let g) = item, g.sides.count == 3 { XCTAssertNotEqual(plan.form, .lines, name) }
            }
        }
        // a pair breaks after its slash only where it does not fit
        let long = posters(try several("Two games"), .large, iPhone)
        XCTAssertEqual(long.plans.map(\.lines), [[1, 1], [2, 1]])
        XCTAssertEqual(Set(long.plans.map(\.score)).count, 1, "both games' scores are of one size")
        for (family, size) in [(GamesFamily.large, iPhone), (.extraLarge, iPad)] {
            for type in Self.types {
                XCTAssertEqual(Set(posters(try several("Two Get Your Bids"), family, size, type).plans.map(\.list)).count, 1, "both halves have one form")
                for name in ["Lobby and game", "Lobby and Get Your Bid", "Three", "Four"] {
                    let items = try several(name)
                    guard family.posters(items.count) != nil else { continue }
                    let plans = posters(items, family, size, type).plans
                    XCTAssertLessThanOrEqual(plans.map(\.count).max() ?? 0, plans.map(\.score).filter { $0 > 0 }.min() ?? 0, "a lobby's count is no larger than the scores next to it")
                }
            }
        }
    }

    /// A widget extension has about 30 MB. The sizes are found by measuring words and one view is
    /// built, so the heaviest list costs little more than any other.
    func testTheHeaviestListsStayWithinTheirBudget() {
        _ = ImageRenderer(content: GamesFace(state: GamesWidgetPictures.heaviest(1), family: .large).frame(width: 260, height: 279)).cgImage
        let before = Self.peakMegabytes()
        var slowest = 0.0, most = 0
        for (family, size) in Self.narrowest {
            for type in Self.types {
                for count in [1, 2, 3, 4, 5, 7, 10, 14, 16] {
                    let state = GamesWidgetPictures.heaviest(count), ruler = GamesRuler()
                    if family.posters(count) != nil { _ = posters(state.items, family, size, type, ruler: ruler) } else { _ = rows(state.items, family, size, type, ruler: ruler) }
                    most = max(most, ruler.measured)
                    let start = Date()
                    autoreleasepool {
                        XCTAssertNotNil(ImageRenderer(content: GamesFace(state: state, family: family).frame(width: size.width, height: size.height).environment(\.dynamicTypeSize, type)).cgImage)
                    }
                    slowest = max(slowest, Date().timeIntervalSince(start))
                }
            }
        }
        print("heaviest lists: \(most) measurements, \(Int(slowest * 1000)) ms, \(Int(Self.peakMegabytes() - before)) MB more at the peak")
        XCTAssertLessThan(most, 800, "words measured for one widget")
        XCTAssertLessThan(slowest, 1.5, "seconds for one widget")
        XCTAssertLessThan(Self.peakMegabytes() - before, 40)
    }

    /// The most memory this process has had at once.
    private static func peakMegabytes() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.ledger_phys_footprint_peak) / 1_048_576 : 0
    }

    /// The system's families, and where a tap between the rows goes.
    func testTheFamiliesTheWidgetOffers() throws {
        XCTAssertEqual(GamesFamily(.systemSmall), .small)
        XCTAssertEqual(GamesFamily(.systemMedium), .medium)
        XCTAssertEqual(GamesFamily(.systemLarge), .large)
        XCTAssertEqual(GamesFamily(.systemExtraLarge), .extraLarge)
        let widget = try String(contentsOf: file("iOSClient/BABOnlineWidget/BABOnlineWidget.swift"), encoding: .utf8)
        XCTAssertEqual(widget.components(separatedBy: ".systemSmall, .systemMedium, .systemLarge, .systemExtraLarge").count, 3, "iOS and the Mac")

        let states = Dictionary(uniqueKeysWithValues: GamesWidgetPictures.states)
        let one = try XCTUnwrap(states["Open lobby"]), two = try XCTUnwrap(states["Lobby and game"])
        for family in [GamesFamily.medium, .large, .extraLarge] {
            XCTAssertEqual(family.link(one), one.link, "one thing is the whole widget")
            XCTAssertEqual(family.link(two), .app, "each thing has a link of its own")
        }
        for family in [GamesFamily.small, .lock, .inline] { XCTAssertEqual(family.link(two), two.link) }
    }

    /// Every family, look and state draws at every size (the pictures' code, at 1x and unsaved).
    func testEveryStateDraws() throws {
        for (_, state) in GamesWidgetPictures.states + GamesWidgetPictures.several {
            for family in GamesFamily.allCases {
                let size = family == .lock ? CGSize(width: 126, height: 72) : family == .large ? CGSize(width: 260, height: 279)
                    : family == .extraLarge ? CGSize(width: 602, height: 274) : CGSize(width: 126, height: 126)
                for look in GamesLook.Mode.allCases {
                    let face = GamesFace(state: state, family: family, look: GamesLook(look)).frame(width: size.width, height: size.height)
                    XCTAssertNotNil(ImageRenderer(content: face).cgImage)
                }
            }
        }
    }

    /// TEST_RUNNER_BAB_SHOTS=<folder>: every family and state, at the sizes of an iPhone 17e, an
    /// iPhone 18 Pro, an iPad Air 11 and a Mac.
    func testWritesWidgetPicturesWhenAsked() throws {
        guard let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"], !dir.isEmpty else { throw XCTSkip("set TEST_RUNNER_BAB_SHOTS to a directory") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for board in GamesWidgetPictures.boards {
            let renderer = ImageRenderer(content: board.view)
            renderer.scale = 2
            let data = try XCTUnwrap(PlatformImage(cgImage: XCTUnwrap(renderer.cgImage)).pngData())
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(board.name).png"))
        }
    }

    // MARK: The project

    private func plist(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(NSDictionary(contentsOf: file(path)) as? [String: Any], "no readable \(path)")
    }

    func testTheExtensionsEntitlements() throws {
        let shared = ["$(AppIdentifierPrefix)com.bab-online.shared"]
        let ios = try plist("iOSClient/BABOnlineWidget/BABOnlineWidget.entitlements")
        XCTAssertEqual(Set(ios.keys), ["aps-environment", "keychain-access-groups"])
        XCTAssertEqual(ios["aps-environment"] as? String, "development")
        XCTAssertEqual(ios["keychain-access-groups"] as? [String], shared)
        let mac = try plist("iOSClient/BABOnlineWidget/BABOnlineWidget-macOS.entitlements")
        let store = try plist("iOSClient/scripts/mac-appstore-widget.entitlements")
        // the Mac runs no extension outside the sandbox
        let keys: Set<String> = ["com.apple.security.app-sandbox", "com.apple.security.network.client", "com.apple.developer.aps-environment", "keychain-access-groups"]
        for (name, file) in [("project", mac), ("store", store)] {
            XCTAssertEqual(Set(file.keys), keys, name)
            for key in keys where key.hasPrefix("com.apple.security.") { XCTAssertEqual(file[key] as? Bool, true, "\(name) \(key)") }
        }
        XCTAssertEqual(mac["com.apple.developer.aps-environment"] as? String, "development")
        XCTAssertEqual(mac["keychain-access-groups"] as? [String], shared)
        XCTAssertEqual(store["com.apple.developer.aps-environment"] as? String, "production")
        XCTAssertEqual(store["keychain-access-groups"] as? [String], [GamesWidgetKeychain.accessGroup])
    }

    func testTheExtensionsVersionIsTheAppsAndItsBundleIsInsideTheApps() throws {
        let info = try plist("iOSClient/BABOnlineWidget/Info.plist")
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "$(MARKETING_VERSION)")
        XCTAssertEqual(info["CFBundleVersion"] as? String, "$(CURRENT_PROJECT_VERSION)")
        XCTAssertEqual((info["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String, "com.apple.widgetkit-extension")
        XCTAssertNil(info["CFBundleURLTypes"])
        let project = try String(contentsOf: file("iOSClient/BABOnline.xcodeproj/project.pbxproj"), encoding: .utf8)
        for key in ["MARKETING_VERSION", "CURRENT_PROJECT_VERSION"] {
            let values = project.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("\(key) = ") }
            XCTAssertGreaterThanOrEqual(values.count, 4, key)
            XCTAssertEqual(Set(values).count, 1, "\(key) differs between targets: App Store Connect refuses the upload")
        }
        let blocks = project.components(separatedBy: "isa = XCBuildConfiguration;").filter { $0.contains("INFOPLIST_FILE = BABOnlineWidget/Info.plist;") }
        XCTAssertEqual(blocks.count, 2)
        for block in blocks {
            for key in ["PRODUCT_BUNDLE_IDENTIFIER = \"com.bab-online.BABOnline.Widget\";", "APPLICATION_EXTENSION_API_ONLY = YES;", "SKIP_INSTALL = YES;",
                        "SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator macosx\";",
                        "CODE_SIGN_ENTITLEMENTS = BABOnlineWidget/BABOnlineWidget.entitlements;",
                        "\"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]\" = \"BABOnlineWidget/BABOnlineWidget-macOS.entitlements\";"] {
                XCTAssertTrue(block.contains(key), "the widget's configuration lacks \(key)")
            }
            XCTAssertEqual(block.contains("com.bab-online.BABOnline.dev.Widget"), block.contains("name = Debug;"), "only the Mac's Debug build has its own id")
        }
        XCTAssertTrue(project.contains("dstSubfolderSpec = 13;"), "the app embeds it in PlugIns")
    }

    /// The host app carries the extension, with its own version and no resources.
    func testTheAppEmbedsTheExtension() throws {
        let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("BABOnlineWidget.appex")
        let bundle = try XCTUnwrap(Bundle(url: url), "no extension in the app")
        XCTAssertEqual(bundle.bundleIdentifier, "\(Bundle.main.bundleIdentifier ?? "").Widget")
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: key) as? String, Bundle.main.object(forInfoDictionaryKey: key) as? String, key)
        }
        for resource in ["Assets.car", "PrivacyInfo.xcprivacy"] { XCTAssertNil(bundle.url(forResource: resource, withExtension: nil), resource) }
    }

    /// The names the store and the gallery show.
    func testTheGallerysWords() {
        XCTAssertEqual(GamesWords.displayName, "Games")
        XCTAssertEqual(GamesWords.description, "Open games and live scores.")
        XCTAssertFalse(GamesSample.list.isEmpty)
    }
}

/// The widget's states as pictures.
@MainActor
enum GamesWidgetPictures {
    private static func lobby(_ id: String, _ name: String, _ members: [String], seats: Int = 4, capacity: Int = 8) -> GamesLobby {
        GamesLobby(id: id, name: name, seats: seats, capacity: capacity, members: members)
    }
    private static func on(_ lobbies: [GamesLobby] = [], _ games: [GamesGame] = [], _ tournaments: [GamesTournament] = [], aged: Bool = false) -> GamesState {
        .list(GamesList(lobbies: lobbies, games: games, tournaments: tournaments), readAt: GamesWidgetTests.now, aged: aged)
    }

    /// More things than the smaller widgets have rows for, and pairs: what the large ones show whole.
    static let several: [(String, GamesState)] = {
        func game(_ id: String, _ hand: Int, _ a: [String], _ b: [String], _ scores: (Int, Int)) -> GamesGame {
            GamesGame(id: id, hand: hand, sides: [.init(names: a, score: scores.0), .init(names: b, score: scores.1)])
        }
        func solo(_ id: String, _ hand: Int, _ names: [String], _ scores: [Int]) -> GamesGame {
            GamesGame(id: id, hand: hand, sides: zip(names, scores).map { .init(names: [$0], score: $1) })
        }
        let zach = lobby("l1", "Zach's Game", ["Zach", "Sharon"]), friday = lobby("l6", "Friday", ["Zach", "Sharon", "Gary", "Clara", "Viki", "Matt"])
        let long = lobby("l2", "Christopher's Sunday Night Game", ["ChristopherBankhead", "Barbara", "🤖 Mary"])
        let solos = lobby("l3", "Get Your Bid", ["Viki"], seats: 3, capacity: 3)
        let games = [
            game("g1", 7, ["Gary", "Clara"], ["Danny", "Matt"], (142, 97)), game("g2", 11, ["ChristopherBankhead", "Barbara"], ["Sharon", "🤖 Mary"], (-40, 215)),
            solo("g3", 3, ["Ann", "Bob", "🤖 Mary"], [12, 5, -14]), game("g4", 4, ["Viki", "Ann"], ["Bob", "June"], (61, 58)),
            game("g5", 12, ["Walter", "Nora"], ["Hugo", "Ada"], (188, 204)), game("g6", 2, ["Felix", "🤖 Zach"], ["Tom", "Eve"], (25, -10)),
            solo("g7", 13, ["ChristopherBankhead", "Barbara", "🤖 Mary"], [112, 85, -114]), game("g8", 9, ["Rosa", "Ines"], ["Paul", "Omar"], (130, 91)),
            game("g9", 5, ["Kim", "Lee"], ["Max", "Ivy"], (77, 64)),
        ]
        let tables = [
            game("c1", 6, ["ChristopherBankhead", "WilhelminaVandermeer"], ["Maximilian", "🤖 Mary"], (101, -72)),
            game("c2", 6, ["AlexandraConstantine", "Barbara"], ["Sharon", "TheodoreRoosevelt"], (88, 95)), games[0],
        ]
        let cup = GamesTournament(id: "t1", name: "BAB Invitational", phase: "round_active", round: 2, totalRounds: 4, players: 12)
        return [
            ("Two short games", on([], [games[0], games[3]])), ("Two Get Your Bids", on([], [games[2], games[6]])),
            ("Three", on([zach], [games[0]], [cup])), ("Three, long names", on([long], Array(games[0...1]))),
            ("Four", on([zach], [games[0], games[3]], [cup])), ("Four games", on([], [games[0], games[2], games[3], games[4]])),
            ("Five", on([zach], [games[0], games[1], games[3]], [cup])), ("Six", on([zach, long], Array(games[0...2]), [cup])),
            ("Seven", on([zach, long], Array(games[0...3]), [cup])), ("Ten", on([zach, long, friday], Array(games[0...5]), [cup])),
            ("Tournament, long names", on([], tables, [cup])), ("Sixteen", on([zach, long, solos], games + tables.prefix(2) + [game("c3", 1, ["Leo", "Uma"], ["Ned", "Pia"], (3, 8))], [cup])),
            ("Aged, three", on([zach], [games[0]], [cup], aged: true)), ("Aged, ten", on([zach, long, friday], Array(games[0...5]), [cup], aged: true)),
        ]
    }()

    /// `count` things with every name 20 characters long and the widest scores: a lobby, then games
    /// of two teams and of Get Your Bid in turn.
    static func heaviest(_ count: Int) -> GamesState {
        let names = ["ChristopherBankhead", "WilhelminaVandermeer", "AlexandraConstantine", "TheodoreRoosevelt", "MaximilianTheGreatest"].map { String($0.prefix(20)) }
        let games = (1..<max(count, 1)).map { n in
            GamesGame(id: "g\(n)", hand: 13, watching: 11, sides: n.isMultiple(of: 2)
                ? zip(names, [-1140, 1215, 99]).map { .init(names: [$0], score: $1) }
                : [.init(names: Array(names[0...1]), score: -1140), .init(names: Array(names[2...3]), score: 1215)])
        }
        return on([lobby("l1", "Christopher Bankhead Sunday Game", names + names.prefix(3))], games)
    }

    static let states: [(String, GamesState)] = {
        let zach = lobby("l1", "Zach's Game", ["Zach", "Sharon"])
        let long = lobby("l2", "Christopher's Sunday Night Game", ["ChristopherBankhead", "Barbara", "🤖 Mary"])
        let game = GamesGame(id: "g1", hand: 7, watching: 1, sides: [.init(names: ["Gary", "Clara"], score: 142), .init(names: ["Danny", "Matt"], score: 97)])
        let longGame = GamesGame(id: "g2", hand: 11, sides: [.init(names: ["ChristopherBankhead", "Barbara"], score: -40), .init(names: ["Sharon", "🤖 Mary"], score: 215)])
        let widest = GamesGame(id: "g4", hand: 12, watching: 12, sides: [.init(names: ["ChristopherBankhead", "WilhelminaVanderm"], score: -1140), .init(names: ["Maximilian", "🤖 Mary"], score: 1215)])
        let three = GamesGame(id: "g3", hand: 3, sides: [.init(names: ["Ann"], score: 12), .init(names: ["Bob"], score: 5), .init(names: ["🤖 Mary"], score: -14)])
        let threeLong = GamesGame(id: "g5", hand: 13, sides: [.init(names: ["ChristopherBankhead"], score: 112), .init(names: ["Barbara"], score: 85), .init(names: ["🤖 Mary"], score: -114)])
        let cup = GamesTournament(id: "t1", name: "BAB Invitational", phase: "round_active", round: 2, totalRounds: 4, players: 12)
        return [
            ("Open lobby", on([zach])), ("Three in, a game on", on([lobby("l1", "Zach's Game", ["Zach", "Sharon", "🤖 Mary"])], [game])),
            ("Six in", on([lobby("l6", "Friday", ["Zach", "Sharon", "Gary", "Clara", "Viki", "Matt"])])), ("Long names", on([long], [game, longGame])),
            ("Get Your Bid lobby", on([lobby("l3", "Get Your Bid", ["Viki"], seats: 3, capacity: 3)])),
            ("Live game", on([], [game])), ("Two games", on([], [game, longGame])), ("Long-named game", on([], [longGame])), ("Widest game", on([], [widest])),
            ("Get Your Bid", on([], [three])), ("Get Your Bid, long", on([], [threeLong])), ("Tournament", on([], [], [cup])),
            ("Lobby and game", on([zach], [game])), ("Lobby and Get Your Bid", on([zach], [three])), ("Busy", on([zach, long], [game, longGame], [cup])),
            ("Busy, Get Your Bid", on([zach], [three, longGame])), ("Nothing on", on()),
            ("Aged lobby", on([zach], [game], aged: true)), ("Aged game", on([], [game], aged: true)), ("Aged, long names", on([], [longGame, game], aged: true)),
            ("Aged Get Your Bid", on([], [three], aged: true)), ("Aged, busy", on([zach, long], [game, longGame], aged: true)), ("Aged, nothing", on(aged: true)),
            ("Expired", .expired), ("Signed out", .signedOut),
        ]
    }()

    struct Board {
        let name: String
        let view: AnyView

        init(_ name: String, _ family: GamesFamily, _ width: CGFloat, _ height: CGFloat, columns: Int,
             look: GamesLook = GamesLook(), type: DynamicTypeSize = .large, states: [(String, GamesState)] = GamesWidgetPictures.states) {
            self.name = name
            let accessory = family == .lock || family == .inline
            view = AnyView(LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 10), count: columns), spacing: 10) {
                ForEach(states, id: \.0) { name, state in
                    VStack(spacing: 4) {
                        GamesFace(state: state, family: family, look: look).padding(accessory ? 0 : 16)
                            .frame(width: width, height: height)
                            .background { if !accessory { if look.mode == .color { HomeScreenFelt() } else { Color(white: 0.25) } } }
                            .clipShape(RoundedRectangle(cornerRadius: accessory ? 0 : 24, style: .continuous))
                        Text(name).font(.system(size: 10)).foregroundStyle(.white)
                    }
                }
            }
            .padding(14).background(Color(red: 0.36, green: 0.4, blue: 0.55))
            .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, type))
        }
    }

    /// The large families' states, a few to a picture: one with all of them is too big to draw.
    private static func big(_ name: String, _ width: CGFloat, _ height: CGFloat, look: GamesLook = GamesLook(), type: DynamicTypeSize = .large) -> [Board] {
        let states = GamesWidgetPictures.states + several, wide = width > 500, count = wide ? 8 : 12
        return stride(from: 0, to: states.count, by: count).enumerated().map { n, first in
            Board("\(name)-\(n + 1)", wide ? .extraLarge : .large, width, height, columns: wide ? 2 : 4, look: look, type: type,
                  states: Array(states[first..<min(first + count, states.count)]))
        }
    }

    static let boards = [
        Board("iphone-17e-small", .small, 158, 158, columns: 7), Board("iphone-17e-medium", .medium, 338, 158, columns: 3),
        Board("iphone-18-pro-small", .small, 164, 164, columns: 7), Board("iphone-18-pro-medium", .medium, 347, 164, columns: 3),
        Board("mac-small", .small, 170, 170, columns: 7), Board("mac-medium", .medium, 364, 170, columns: 3),
        Board("small-narrowest", .small, 141, 141, columns: 7), Board("medium-narrowest", .medium, 292, 141, columns: 3),
        Board("lock", .lock, 160, 72, columns: 6, look: GamesLook(.vibrant)), Board("lock-inline", .inline, 234, 26, columns: 4, look: GamesLook(.vibrant)),
        Board("tinted-small", .small, 158, 158, columns: 7, look: GamesLook(.accented)), Board("tinted-medium", .medium, 338, 158, columns: 3, look: GamesLook(.accented)),
        Board("large-type-small", .small, 158, 158, columns: 7, type: .accessibility3), Board("large-type-medium", .medium, 338, 158, columns: 3, type: .accessibility3),
        Board("large-type-lock", .lock, 160, 72, columns: 6, look: GamesLook(.vibrant), type: .accessibility3),
    ] + big("iphone-17e-large", 338, 354) + big("iphone-18-pro-large", 347, 365)
        + big("ipad-air-11-large", 342, 342) + big("ipad-air-11-extra-large", 716, 342) + big("mac-large", 364, 382) + big("mac-extra-large", 752, 382)
        + big("large-narrowest", 292, 311) + big("extra-large-narrowest", 634, 306)
        + big("tinted-large", 338, 354, look: GamesLook(.accented)) + big("tinted-extra-large", 716, 342, look: GamesLook(.accented))
        + big("large-type-large", 338, 354, type: .accessibility3) + big("large-type-extra-large", 716, 342, type: .accessibility3)
}

/// The felt as it is seen on a Home Screen from iOS 26, under the system's white.
private struct HomeScreenFelt: View {
    var body: some View {
        ZStack {
            GamesFelt(underGlass: true)
            LinearGradient(colors: [.white.opacity(GamesGlass.top), .white.opacity(GamesGlass.bottom)], startPoint: .top, endPoint: .bottom)
        }
    }
}

import XCTest
import UserNotifications
@testable import BAB_Online

/// Game notifications ("Notify me when someone starts a game"): what a tapped notification
/// carries, where it lands (`NewGameRoute`, `NewGameTaps`), what a refused join says, and the
/// device's registration (`GamePushSettings`) against a fake notification center.
@MainActor
final class NewGamePushTests: XCTestCase {
    // MARK: - The notification

    func testANewGamePayloadNamesItsLobbyAndHost() {
        let tap = NewGameTap.from(userInfo: ["kind": "newGame", "lobbyId": "lob-1", "aps": [:]],
                                  body: "ann is starting a game!")
        XCTAssertEqual(tap, NewGameTap(lobbyId: "lob-1", host: "ann"))
        // other words: the lobby still, no host
        XCTAssertEqual(NewGameTap.from(userInfo: ["kind": "newGame", "lobbyId": "lob-1"], body: "Something else"),
                       NewGameTap(lobbyId: "lob-1", host: nil))
    }

    func testOtherNotificationsAreNotNewGames() {
        XCTAssertNil(NewGameTap.from(userInfo: [:], body: "Your turn to bid"))  // a Mac turn notification
        XCTAssertNil(NewGameTap.from(userInfo: ["kind": "other", "lobbyId": "x"], body: ""))
        XCTAssertNil(NewGameTap.from(userInfo: ["kind": "newGame"], body: "ann is starting a game!"))
        XCTAssertNil(NewGameTap.from(userInfo: ["kind": "newGame", "lobbyId": ""], body: ""))
        XCTAssertNil(NewGameTap.from(userInfo: ["kind": "newGame", "lobbyId": 42], body: ""))
    }

    func testANewGameShownInFrontShowsNothing() {
        let content = UNMutableNotificationContent()
        content.body = "ann is starting a game!"
        content.userInfo = ["kind": "newGame", "lobbyId": "lob-1"]
        XCTAssertEqual(NewGameNotificationRouting.presentation(for: content), [])
    }

    func testATestNotificationShowsInFront() {
        let content = UNMutableNotificationContent()
        content.title = "BAB Online"
        content.body = "Test notification: game notifications work on this device."
        content.userInfo = ["kind": "test"]
        XCTAssertEqual(NewGameNotificationRouting.presentation(for: content), [.banner, .list, .sound])
        // a tap only opens the app
        XCTAssertNil(NewGameTap.from(userInfo: content.userInfo, body: content.body))
        // the Mac's click leaves the windows as they are (Settings stays in front)
        XCTAssertTrue(NewGameNotificationRouting.isTest(content))
        content.userInfo = ["kind": "newGame", "lobbyId": "l1"]
        XCTAssertFalse(NewGameNotificationRouting.isTest(content))
    }

    func testTheAppAdvertisesTheCap() {
        XCTAssertTrue(ClientHello.caps.contains("newGamePush"))
        XCTAssertEqual(NewGamePush.cap, "newGamePush")
    }

    // MARK: - Where a tap lands

    func testPlaces() {
        XCTAssertEqual(NewGameRoute.place(screen: .mainRoom, canSend: true, isShown: true), .mainRoom)
        XCTAssertEqual(NewGameRoute.place(screen: .mainRoom, canSend: true, isShown: false), .waiting, "under the boot splash")
        XCTAssertEqual(NewGameRoute.place(screen: .mainRoom, canSend: false, isShown: true), .waiting)
        XCTAssertEqual(NewGameRoute.place(screen: .signIn, canSend: false, isShown: false), .waiting)
        XCTAssertEqual(NewGameRoute.place(screen: .register, canSend: false, isShown: false), .waiting)
        for screen in [AppState.Screen.gameLobby, .tournamentLobby, .game] {
            XCTAssertEqual(NewGameRoute.place(screen: screen, canSend: true, isShown: false), .busy, "\(screen)")
        }
        let tap = NewGameTap(lobbyId: "l", host: "ann")
        XCTAssertEqual(NewGameRoute.decide(tap, at: .mainRoom), .join(tap))
        XCTAssertEqual(NewGameRoute.decide(tap, at: .waiting), .hold(tap))
        XCTAssertEqual(NewGameRoute.decide(tap, at: .busy), .ignore)
    }

    func testAHeldTapLivesTenMinutes() {
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(NewGameRoute.isLive(heldAt: t0, now: t0.addingTimeInterval(599)))
        XCTAssertFalse(NewGameRoute.isLive(heldAt: t0, now: t0.addingTimeInterval(600)))
        XCTAssertFalse(NewGameRoute.isLive(heldAt: t0, now: t0.addingTimeInterval(-1)))
    }

    // MARK: - NewGameTaps

    private final class Harness {
        var place = NewGameRoute.Place.waiting
        var joined: [String] = []
        var watched: [String] = []
        var notices: [ServerErrorNotice] = []
        var games: [Lobby] = []
        var now = Date(timeIntervalSince1970: 10_000)
        var front = true
        var scheduled: [(TimeInterval, @MainActor () -> Void)] = []
    }

    private func taps(_ h: Harness) -> NewGameTaps {
        let t = NewGameTaps()
        t.place = { h.place }
        t.join = { h.joined.append($0) }
        t.spectate = { h.watched.append($0) }
        t.notify = { h.notices.append($0) }
        t.gamesInProgress = { h.games }
        t.now = { h.now }
        t.isFront = { h.front }
        t.later = { h.scheduled.append(($0, $1)) }
        t.settle = 0
        return t
    }

    private let tap = NewGameTap(lobbyId: "lob-1", host: "ann")
    private let refused: [String: Any] = ["code": "rejected", "message": "Lobby not found", "handler": "joinLobby"]

    /// A cold start: the session is back while the splash still covers the main room. The room
    /// sends its own joinMainRoom as it appears, which would take the player out of the lobby.
    func testAColdStartsTapWaitsForTheMainRoomToAppear() {
        let service = SocketService.shared, claim = service.claimNewGameJoinError
        let wasReady = service.isSessionReady
        defer {
            service.claimNewGameJoinError = claim
            service.isSessionReady = wasReady
        }
        let h = Harness(), t = taps(h), app = AppState()
        t.attach(app: app, mainRoom: MainRoomState(), socket: service)
        t.isFront = { true }
        service.isSessionReady = true
        app.screen = .mainRoom
        t.tapped(tap)
        t.placeChanged()
        XCTAssertEqual(h.joined, [], "the room is still under the splash")
        t.mainRoomAppeared()
        XCTAssertEqual(h.joined, ["lob-1"])
        // the next main room came before the old one went
        t.mainRoomAppeared(); t.mainRoomDisappeared()
        XCTAssertEqual(t.place(), .mainRoom)
        t.mainRoomDisappeared()
        XCTAssertEqual(t.place(), .waiting)
    }

    func testInTheMainRoomATapJoinsAtOnce() {
        let h = Harness(); h.place = .mainRoom
        let t = taps(h)
        t.tapped(tap)
        XCTAssertEqual(h.joined, ["lob-1"])
        XCTAssertNil(t.held)
    }

    func testATapWaitsForTheAppToBeInFrontAndSettle() {
        let h = Harness(); h.place = .mainRoom; h.front = false
        let t = taps(h)
        t.settle = NewGameTaps.settleTime
        t.tapped(tap)
        // coming to the front: the main room's own joinMainRoom must go out first
        t.placeChanged()
        XCTAssertEqual(h.joined, [])
        h.front = true
        t.cameToFront()
        t.placeChanged()
        XCTAssertEqual(h.joined, [], "not before the settle time")
        XCTAssertEqual(h.scheduled.map(\.0), [NewGameTaps.settleTime])
        h.now += NewGameTaps.settleTime
        h.scheduled.first?.1()
        XCTAssertEqual(h.joined, ["lob-1"])
        // a second activation sends nothing more
        t.cameToFront()
        t.placeChanged()
        XCTAssertEqual(h.joined, ["lob-1"])
    }

    func testATapInFrontAlsoSettles() {
        let h = Harness(); h.place = .mainRoom
        let t = taps(h)
        t.settle = NewGameTaps.settleTime
        t.tapped(tap)
        XCTAssertEqual(h.joined, [])
        h.now += NewGameTaps.settleTime
        h.scheduled.first?.1()
        XCTAssertEqual(h.joined, ["lob-1"])
    }

    func testSignedOutATapWaitsForTheMainRoom() {
        let h = Harness()
        let t = taps(h)
        t.tapped(tap)
        XCTAssertEqual(h.joined, [])
        // the main room before its session: still waiting
        t.placeChanged()
        XCTAssertEqual(h.joined, [])
        h.now += 120
        h.place = .mainRoom
        t.placeChanged()
        XCTAssertEqual(h.joined, ["lob-1"])
        // once only
        t.placeChanged()
        XCTAssertEqual(h.joined, ["lob-1"])
    }

    func testAHeldTapExpiresAfterTenMinutes() {
        let h = Harness()
        let t = taps(h)
        t.tapped(tap)
        h.now += NewGameRoute.holdFor
        h.place = .mainRoom
        t.placeChanged()
        XCTAssertEqual(h.joined, [])
        XCTAssertNil(t.held)
    }

    func testAHeldTapIsDroppedWhenTheRestoreLandsInAGame() {
        let h = Harness()
        let t = taps(h)
        t.tapped(tap)
        h.place = .busy
        t.placeChanged()
        h.place = .mainRoom
        t.placeChanged()
        XCTAssertEqual(h.joined, [])
    }

    func testInALobbyOrAGameATapOnlyOpensTheApp() {
        let h = Harness(); h.place = .busy
        let t = taps(h)
        t.tapped(tap)
        h.place = .mainRoom
        t.placeChanged()
        XCTAssertEqual(h.joined, [])
        XCTAssertEqual(h.notices, [])
    }

    func testARefusedJoinSaysTheGameIsNotOpen() {
        let h = Harness(); h.place = .mainRoom
        let t = taps(h)
        t.tapped(tap)
        h.now += 1
        XCTAssertTrue(t.claim(refused))
        XCTAssertEqual(h.notices.map(\.message), ["That game isn't open anymore."])
        XCTAssertNil(h.notices.first?.action)
        // the next refusal is not this tap's
        XCTAssertFalse(t.claim(refused))
    }

    func testAStartedGameSaysSoAndOffersWatch() {
        let h = Harness(); h.place = .mainRoom
        h.games = [Lobby(id: "game-9", name: "", players: [], playerCount: 4, isInProgress: true,
                         progress: GameProgress(team1Names: ["ann", "cat"], team2Names: ["bo", "dee"]))]
        let t = taps(h)
        t.tapped(tap)
        XCTAssertTrue(t.claim(["code": "rejected", "message": "Lobby not found", "handler": "joinLobby"]))
        let notice = try? XCTUnwrap(h.notices.first)
        XCTAssertEqual(notice?.message, "That game has already started.")
        XCTAssertEqual(notice?.action?.title, "Watch")
        notice?.action?.run()
        XCTAssertEqual(h.watched, ["game-9"])
        // Watch after leaving the main room does nothing
        h.place = .busy
        notice?.action?.run()
        XCTAssertEqual(h.watched, ["game-9"])
    }

    func testOnlyThisTapsJoinRefusalIsClaimed() {
        let h = Harness(); h.place = .mainRoom
        let t = taps(h)
        // no tap: the usual toast
        XCTAssertFalse(t.claim(refused))
        t.tapped(tap)
        // another handler's refusal
        XCTAssertFalse(t.claim(["code": "rejected", "message": "Not in a lobby", "handler": "playerReady"]))
        // a rate limit is not about the lobby
        XCTAssertFalse(t.claim(["code": "rateLimit", "message": "Too many", "handler": "joinLobby"]))
        t.tapped(tap)
        // too late: not this tap's
        h.now += NewGameRefusal.answerWindow
        XCTAssertFalse(t.claim(refused))
        XCTAssertEqual(h.notices, [])
    }

    func testJoiningEndsTheWait() {
        let h = Harness(); h.place = .mainRoom
        let t = taps(h)
        t.tapped(tap)
        h.place = .busy  // the lobby's screen
        t.placeChanged()
        XCTAssertNil(t.awaiting)
        XCTAssertFalse(t.claim(refused))
    }

    func testTheRefusalFindsTheHostsGame() {
        let gyb = Lobby(id: "g2", name: "", players: [], playerCount: 3, isInProgress: true,
                        progress: GameProgress(soloScores: [("eve", 10), ("ann", 0), ("fay", 5)]))
        XCTAssertEqual(NewGameRefusal.of(host: "ann", games: [gyb]), .started(gameId: "g2"))
        XCTAssertEqual(NewGameRefusal.of(host: "zed", games: [gyb]), .closed)
        XCTAssertEqual(NewGameRefusal.of(host: nil, games: [gyb]), .closed)
    }

    // MARK: - Registration (GamePushSettings)

    private final class FakeCenter: PushCenter {
        var grants = true
        var status = PushAuthorization.notDetermined
        var asked = 0
        var registered = 0
        func authorization() async -> PushAuthorization { status }
        func requestAuthorization() async -> Bool {
            asked += 1
            status = grants ? .authorized : .denied
            return grants
        }
        func registerForRemoteNotifications() { registered += 1 }
        var alerts = true
        func showsAlerts() async -> Bool { alerts }
    }

    private var suite: String!
    private var defaults: UserDefaults!
    private var center: FakeCenter!
    private var sent: [[String: Any]] = []
    private var ready = true

    override func setUp() {
        super.setUp()
        suite = "NewGamePushTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        center = FakeCenter()
        sent = []
        ready = true
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func settings() -> GamePushSettings {
        let s = GamePushSettings(defaults: defaults, center: center)
        s.send = { [unowned self] in self.sent.append($0) }
        s.sessionReady = { [unowned self] in self.ready }
        return s
    }

    private func ons() -> [Bool] { sent.compactMap { $0["on"] as? Bool } }

    // MARK: - The test notification

    /// The switch on with a token, on a server that answers testPush; `tests` gets every testPush.
    private func testable(tests: @escaping ([String: Any]) -> Void = { _ in }) async -> (GamePushSettings, [String]) {
        let s = settings()
        var said: [String] = []
        s.announce = { said.append($0) }
        s.sendTest = tests
        await s.set(true)
        s.registered(hexToken: "ab01ff")
        s.acknowledged(["on": true, "caps": ["testPush"]])
        return (s, said)
    }

    func testTheButtonNeedsTheSwitchAndTheServerCap() async {
        let s = settings()
        XCTAssertFalse(s.showsTestButton)
        await s.set(true)
        s.registered(hexToken: "ab01ff")
        s.acknowledged(["on": true])
        XCTAssertFalse(s.showsTestButton, "an older server: no cap, no button")
        s.acknowledged(["on": true, "caps": ["testPush"]])
        XCTAssertTrue(s.showsTestButton)
        s.turnOff()
        XCTAssertFalse(s.showsTestButton, "only while the switch is on")
    }

    func testATestSendsThisDevicesTokenAndShowsTheAnswer() async throws {
        var tests: [[String: Any]] = []
        let s = settings()
        var said: [String] = []
        s.announce = { said.append($0) }
        s.sendTest = { tests.append($0) }
        await s.set(true)
        s.registered(hexToken: "ab01ff")
        s.acknowledged(["on": true, "caps": ["testPush"]])
        center.status = .authorized
        await s.sendTestNotification()
        XCTAssertTrue(s.testing)
        XCTAssertEqual(tests.count, 1)
        XCTAssertEqual(Set(tests[0].keys), ["token", "id"])
        XCTAssertEqual(tests[0]["token"] as? String, "ab01ff")
        let id = try XCTUnwrap(tests[0]["id"] as? Int)
        // a second press while one is on its way sends nothing
        await s.sendTestNotification()
        XCTAssertEqual(tests.count, 1)
        // an answer to another press is not this one's
        s.testAnswered(["result": "off", "id": id + 1])
        XCTAssertTrue(s.testing)
        s.testAnswered(["result": "tried", "devices": [["platform": "ios", "environment": "sandbox", "outcome": "sent"]], "id": id])
        XCTAssertFalse(s.testing)
        XCTAssertEqual(s.testResult, .sent)
        XCTAssertEqual(said, ["Sent. It should arrive in a few seconds."], "spoken for VoiceOver")
        // an answer nobody waits for changes nothing
        s.testAnswered(["result": "off"])
        XCTAssertEqual(s.testResult, .sent)
        // turning the switch off clears the line
        s.turnOff()
        XCTAssertNil(s.testResult)
    }

    func testATestChecksTheSystemPermissionFirst() async {
        var tests = 0
        let (s, _) = await testable { _ in tests += 1 }
        sent = []
        center.status = .denied
        await s.sendTestNotification()
        XCTAssertEqual(s.testResult, .systemOff)
        XCTAssertFalse(s.testing)
        XCTAssertEqual(tests, 0, "nothing sent")
        // the switch goes off as on the screen's return: the server forgets the device, the line says where
        XCTAssertFalse(s.isOn)
        XCTAssertTrue(s.denied)
        XCTAssertEqual(ons(), [false])
        XCTAssertFalse(s.showsTestButton)
    }

    /// Allowed, but nothing would show on screen (quiet delivery, or banners off): said before
    /// anything is sent; the switch stays on.
    func testATestWithBannersOffSaysSo() async {
        var tests = 0
        let (s, _) = await testable { _ in tests += 1 }
        center.status = .authorized
        center.alerts = false
        await s.sendTestNotification()
        XCTAssertEqual(s.testResult, .alertsOff)
        XCTAssertFalse(s.testing)
        XCTAssertEqual(tests, 0, "nothing sent")
        XCTAssertTrue(s.isOn)
        center.alerts = true
        await s.sendTestNotification()
        XCTAssertEqual(tests, 1)
    }

    /// The switch off (or a sign-out) drops a test on its way: no progress left, and its late
    /// answer is ignored; an answer after the timeout is not credited to the next press.
    func testATestOnItsWayIsDroppedAndALateAnswerIgnored() async throws {
        var tests: [[String: Any]] = []
        let (s, _) = await testable { tests.append($0) }
        center.status = .authorized
        await s.sendTestNotification()
        let first = try XCTUnwrap(tests.last?["id"] as? Int)
        s.turnOff()
        XCTAssertFalse(s.testing)
        await s.set(true)
        s.acknowledged(["on": true, "caps": ["testPush"]])
        XCTAssertTrue(s.showsTestButton)
        XCTAssertNil(s.testResult)
        await s.sendTestNotification()
        XCTAssertTrue(s.testing, "the button works again at once")
        s.testAnswered(["result": "tried", "devices": [["platform": "ios", "outcome": "sent"]], "id": first])
        XCTAssertTrue(s.testing, "the old press's answer is not this one's")
        XCTAssertNil(s.testResult)
        // a sign-out drops it too
        s.signingOut()
        XCTAssertFalse(s.testing)
        await s.sendTestNotification()
        s.signedOutByServer()
        XCTAssertFalse(s.testing)
        // after a timeout, that press's late answer does not answer the next one
        s.testTimeout = 0.05
        await s.sendTestNotification()
        let timedOut = try XCTUnwrap(tests.last?["id"] as? Int)
        let deadline = Date().addingTimeInterval(2)
        while s.testing, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(s.testResult, .noReply)
        s.testTimeout = 20
        await s.sendTestNotification()
        s.testAnswered(["result": "off", "id": timedOut])
        XCTAssertTrue(s.testing)
        s.testAnswered(["result": "off", "id": try XCTUnwrap(tests.last?["id"] as? Int)])
        XCTAssertEqual(s.testResult, .serverOff)
    }

    func testATestWithoutATokenOrASessionSendsNothing() async {
        var tests = 0
        let s = settings()
        s.sendTest = { _ in tests += 1 }
        s.announce = { _ in }
        await s.set(true)
        s.acknowledged(["on": false, "caps": ["testPush"]])
        center.status = .authorized
        await s.sendTestNotification()
        XCTAssertEqual(s.testResult, .notRegistered, "no token here yet")
        s.registered(hexToken: "ab01ff")
        ready = false
        await s.sendTestNotification()
        XCTAssertEqual(s.testResult, .unavailable, "not signed in")
        XCTAssertEqual(tests, 0)
    }

    func testATestNobodyAnswersTimesOut() async {
        let (s, _) = await testable()
        s.testTimeout = 0.05
        center.status = .authorized
        await s.sendTestNotification()
        XCTAssertTrue(s.testing)
        let deadline = Date().addingTimeInterval(2)
        while s.testing, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(s.testResult, .noReply)
    }

    func testTheServersAnswers() {
        func r(_ d: [String: Any]) -> GamePushTestResult { GamePushTestResult.from(d) }
        func tried(_ device: [String: Any]) -> [String: Any] { ["result": "tried", "devices": [device]] }
        XCTAssertEqual(r(tried(["platform": "ios", "outcome": "sent"])), .sent)
        XCTAssertEqual(r(tried(["platform": "ios", "outcome": "rejected", "reason": "BadDeviceToken", "removed": true])), .refused("BadDeviceToken"))
        XCTAssertEqual(r(tried(["platform": "ios", "outcome": "rejected", "reason": "DeviceTokenNotForTopic"])), .refused("DeviceTokenNotForTopic"))
        XCTAssertEqual(r(tried(["platform": "ios", "outcome": "failed", "reason": "timeout"])), .serviceFailed)
        XCTAssertEqual(r(tried(["platform": "ios", "outcome": "failed", "reason": "InvalidProviderToken"])), .serviceFailed)
        XCTAssertEqual(r(tried(["platform": "macos", "outcome": "noSender"])), .notConfigured)
        XCTAssertEqual(r(["result": "noDevice"]), .notRegistered)
        XCTAssertEqual(r(["result": "off"]), .serverOff)
        XCTAssertEqual(r(["result": "notConfigured"]), .notConfigured)
        XCTAssertEqual(r(["result": "refused", "refused": "Try again in a minute"]), .tooSoon)
        XCTAssertEqual(r(["result": "refused", "refused": "Sign in first"]), .unavailable)
        XCTAssertEqual(r(["result": "something new"]), .unavailable)
    }

    func testOffByDefaultAndNothingAsked() {
        let s = settings()
        XCTAssertFalse(s.isOn)
        s.sessionEstablished()
        XCTAssertEqual(center.asked, 0)
        XCTAssertEqual(center.registered, 0)
        XCTAssertTrue(sent.isEmpty)
    }

    func testTurningOnAsksRegistersAndSendsTheToken() async {
        let s = settings()
        await s.set(true)
        XCTAssertEqual(center.asked, 1)
        XCTAssertEqual(center.registered, 1)
        XCTAssertTrue(s.isOn)
        XCTAssertTrue(defaults.bool(forKey: GamePushSettings.Key.isOn), "per device, kept")
        XCTAssertTrue(sent.isEmpty, "no token yet")
        s.registered(token: Data([0xAB, 0x01, 0xFF]))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0]["token"] as? String, "ab01ff")
        XCTAssertEqual(sent[0]["on"] as? Bool, true)
        XCTAssertEqual(sent[0]["platform"] as? String, GamePushSettings.platform)
        XCTAssertEqual(sent[0]["environment"] as? String, "sandbox", "a Debug build's token is the sandbox's")
        // the same token again sends nothing more on this connection
        s.registered(token: Data([0xAB, 0x01, 0xFF]))
        XCTAssertEqual(sent.count, 1)
    }

    func testAPlatformPerBuild() {
        #if os(macOS)
        XCTAssertEqual(GamePushSettings.platform, "macos")
        #else
        XCTAssertEqual(GamePushSettings.platform, "ios")
        #endif
    }

    func testRefusedTheSwitchGoesBackOff() async {
        center.grants = false
        let s = settings()
        await s.set(true)
        XCTAssertFalse(s.isOn)
        XCTAssertTrue(s.denied)
        XCTAssertEqual(center.registered, 0)
        XCTAssertTrue(sent.isEmpty)
        // turning it off clears the line
        await s.set(false)
        XCTAssertFalse(s.denied)
    }

    func testAllowedInSettingsClearsTheLine() async {
        center.grants = false
        let s = settings()
        await s.set(true)
        XCTAssertTrue(s.denied)
        // allowed in Settings (the system then grants a request without asking)
        center.status = .authorized
        center.grants = true
        await s.recheckPermission()
        XCTAssertFalse(s.denied)
        XCTAssertFalse(s.isOn, "still off until turned on")
        await s.set(true)
        XCTAssertTrue(s.isOn)
    }

    func testTurningOffSendsOffForTheToken() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        await s.set(false)
        XCTAssertEqual(ons(), [true, false])
        XCTAssertEqual(sent.last?["token"] as? String, "abcd")
        XCTAssertFalse(s.isOn)
        XCTAssertFalse(defaults.bool(forKey: GamePushSettings.Key.isOn))
    }

    func testATokenBeforeTheSessionWaitsForIt() async {
        ready = false
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        XCTAssertTrue(sent.isEmpty)
        ready = true
        await s.refreshForSession()
        XCTAssertEqual(ons(), [true])
        XCTAssertEqual(center.registered, 2, "registered again on the connect")
    }

    func testEveryConnectSendsAgain() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        await s.refreshForSession()  // a reconnect: sends the known token, asks APNs again
        XCTAssertEqual(ons(), [true])  // same connection's token already sent... until the gate closes
        s.sessionEstablished()  // the next signed-in connect resets what was sent
        await s.refreshForSession()
        XCTAssertEqual(ons(), [true, true])
        // a new token from APNs goes too
        s.registered(hexToken: "beef")
        XCTAssertEqual(sent.last?["token"] as? String, "beef")
        XCTAssertEqual(defaults.string(forKey: GamePushSettings.Key.token), "beef")
    }

    func testAPermissionWithdrawnTurnsTheSwitchOff() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        center.status = .denied
        await s.refreshForSession()
        XCTAssertFalse(s.isOn)
        XCTAssertTrue(s.denied)
        XCTAssertEqual(ons(), [true, false])
    }

    func testSigningOutSendsOffAndKeepsTheSwitch() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        s.signingOut()
        XCTAssertEqual(ons(), [true, false])
        XCTAssertTrue(s.isOn, "the device's switch stays for the next account")
        // the next account's connect moves the token to it
        s.sessionEstablished()
        await s.refreshForSession()
        XCTAssertEqual(ons(), [true, false, true])
    }

    func testSigningOutWithTheSwitchOffSendsNothing() {
        let s = settings()
        s.registered(hexToken: "abcd")
        s.signingOut()
        XCTAssertTrue(sent.isEmpty)
    }

    func testTheTokenIsKeptAcrossLaunches() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        let relaunched = settings()
        XCTAssertTrue(relaunched.isOn)
        XCTAssertEqual(relaunched.token, "abcd")
        relaunched.signingOut()
        XCTAssertEqual(sent.last?["on"] as? Bool, false)
        XCTAssertEqual(sent.last?["token"] as? String, "abcd")
    }

    // MARK: An off that could not go (owed)

    private func offs() -> [String] {
        sent.filter { $0["on"] as? Bool == false }.compactMap { $0["token"] as? String }
    }

    func testTurningOffWhileReconnectingSendsTheOffAtTheNextConnect() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        ready = false  // the socket is reconnecting: the Mac's Settings window is still open
        await s.set(false)
        XCTAssertEqual(ons(), [true], "nothing can go yet")
        XCTAssertFalse(s.isOn)
        XCTAssertEqual(s.pendingOff, "abcd", "owed, kept on disk")
        XCTAssertEqual(settings().pendingOff, "abcd", "across a relaunch too")
        ready = true
        s.sessionEstablished()
        XCTAssertEqual(ons(), [true, false])
        XCTAssertEqual(offs(), ["abcd"])
        XCTAssertEqual(center.registered, 1, "the switch is off: no registration")
        // until the server answers, every connect sends it again
        s.sessionEstablished()
        XCTAssertEqual(offs(), ["abcd", "abcd"])
        s.acknowledged(["on": false])
        XCTAssertNil(s.pendingOff, "the server's plain off settles it")
        s.sessionEstablished()
        XCTAssertEqual(offs(), ["abcd", "abcd"], "nothing more")
    }

    func testARefusedOffStaysOwed() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        await s.set(false)
        XCTAssertEqual(offs(), ["abcd"])
        s.acknowledged(["on": false, "refused": "Try again later"])
        XCTAssertEqual(s.pendingOff, "abcd", "a refusal changed nothing on the server")
        s.sessionEstablished()
        XCTAssertEqual(offs(), ["abcd", "abcd"])
        s.acknowledged(["on": false])
        XCTAssertNil(s.pendingOff)
    }

    func testSigningOutWhileReconnectingSendsTheOffAtTheNextConnect() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        ready = false
        s.signingOut()
        XCTAssertEqual(ons(), [true])
        XCTAssertEqual(s.pendingOff, "abcd")
        XCTAssertTrue(s.isOn, "the device's switch stays")
        // the next account signs in with the switch on: on: true moves the token to it, so no
        // off goes first (the server could run the two out of order)
        ready = true
        s.sessionEstablished()
        await s.refreshForSession()
        XCTAssertEqual(ons(), [true, true])
        XCTAssertNil(s.pendingOff, "on: true for the same token settles it")
    }

    func testSigningOutSendsAnOffStillOwed() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        ready = false
        await s.set(false)
        ready = true  // back, signed in again (this connect's off not answered yet), then Sign Out
        s.signingOut()
        XCTAssertEqual(offs(), ["abcd"], "sent while this account is still signed in")
    }

    func testAServerSignOutOwesTheOff() async {
        let s = settings()
        await s.set(true)
        s.registered(hexToken: "abcd")
        ready = false  // forceLogout: the socket is no longer signed in
        s.signedOutByServer()
        XCTAssertEqual(ons(), [true])
        XCTAssertEqual(s.pendingOff, "abcd")
        // turned off before anyone signs in again: the next sign-in sends the off (the server
        // removes it only if that account holds the token)
        await s.set(false)
        ready = true
        s.sessionEstablished()
        XCTAssertEqual(ons(), [true, false])
        XCTAssertEqual(offs(), ["abcd"])
    }

    func testAServerSignOutWithTheSwitchOffOwesNothing() {
        let s = settings()
        s.registered(hexToken: "abcd")
        s.signedOutByServer()
        XCTAssertNil(s.pendingOff)
        s.sessionEstablished()
        XCTAssertTrue(sent.isEmpty)
    }

    // MARK: The switch while the system asks

    /// A center whose permission question waits for the test to answer it (the alert is up).
    private final class AskingCenter: PushCenter {
        var answer: CheckedContinuation<Bool, Never>?
        func authorization() async -> PushAuthorization { .notDetermined }
        func requestAuthorization() async -> Bool {
            await withCheckedContinuation { answer = $0 }
        }
        func registerForRemoteNotifications() {}
    }

    func testTheSwitchShowsOnWhileTheSystemAsks() async {
        for granted in [true, false] {
            let asking = AskingCenter()
            let s = GamePushSettings(defaults: defaults, center: asking)
            s.send = { [unowned self] in self.sent.append($0) }
            s.sessionReady = { true }
            XCTAssertFalse(s.showsOn)
            let turning = Task { @MainActor in await s.set(true) }
            while asking.answer == nil { await Task.yield() }
            XCTAssertTrue(s.asking)
            XCTAssertFalse(s.isOn, "not stored before the answer")
            XCTAssertTrue(s.showsOn, "the switch stays on under the alert")
            asking.answer?.resume(returning: granted)
            await turning.value
            XCTAssertEqual(s.showsOn, granted, "refused: back off, with the line")
            XCTAssertEqual(s.denied, !granted)
            await s.set(false)
        }
    }

    func testTheServersAnswerIsRead() {
        let s = settings()
        s.acknowledged(["on": false, "refused": "Sign in first"])
        XCTAssertEqual(s.lastAck?.on, false)
        XCTAssertEqual(s.lastAck?.refused, "Sign in first")
        s.acknowledged(["on": true])
        XCTAssertEqual(s.lastAck?.on, true)
        XCTAssertNil(s.lastAck?.refused)
    }
}

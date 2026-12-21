import XCTest
@testable import BAB_Online

/// The main room's one-time game notifications question (`GamePushAsk`, `GamePushAskRules`):
/// when it is due, when it shows, what Turn On and Not Now do, and what is kept on disk.
@MainActor
final class GamePushAskTests: XCTestCase {
    private final class FakeCenter: PushCenter {
        var grants = true
        var status = PushAuthorization.notDetermined
        var asked = 0
        func authorization() async -> PushAuthorization { status }
        func requestAuthorization() async -> Bool {
            asked += 1
            status = grants ? .authorized : .denied
            return grants
        }
        func registerForRemoteNotifications() {}
    }

    private var suite: String!
    private var defaults: UserDefaults!
    private var center: FakeCenter!

    override func setUp() {
        super.setUp()
        suite = "GamePushAskTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        center = FakeCenter()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func push() -> GamePushSettings {
        let s = GamePushSettings(defaults: defaults, center: center)
        s.send = { _ in }
        s.sessionReady = { true }
        return s
    }

    private func ask(_ push: GamePushSettings? = nil, fixture: GamePushAskFixture = .none) -> GamePushAsk {
        GamePushAsk(defaults: defaults, push: push ?? self.push(), fixture: fixture)
    }

    func testTheRules() {
        let shows = GamePushAskRules.shows
        XCTAssertTrue(shows(false, true, false, .notDetermined))
        XCTAssertTrue(shows(false, true, false, .authorized), "allowed already (the Mac's turn notifications): Turn On only registers")
        XCTAssertFalse(shows(false, false, false, .notDetermined), "not due yet")
        XCTAssertFalse(shows(true, true, false, .notDetermined), "answered")
        XCTAssertFalse(shows(false, true, true, .notDetermined), "the switch is on")
        XCTAssertFalse(shows(false, true, false, .denied), "refused: only Settings can change it")
        XCTAssertFalse(shows(false, true, false, nil), "the permission not read yet: no flash")
    }

    func testNotShownUntilDueAndThePermissionIsKnown() async {
        let a = ask()
        XCTAssertFalse(a.shows)
        a.gameFinished()
        XCTAssertFalse(a.shows, "the permission is not read yet")
        await a.checkPermission()
        XCTAssertTrue(a.shows)
    }

    func testAnEmptyRoomMakesItDue() async {
        let a = ask()
        await a.checkPermission()
        a.roomStayedEmpty()
        XCTAssertTrue(a.shows)
        XCTAssertTrue(defaults.bool(forKey: GamePushAsk.Key.due), "kept for the next launch")
    }

    func testDueIsKeptAcrossLaunches() async {
        ask().gameFinished()
        let next = ask()
        await next.checkPermission()
        XCTAssertTrue(next.shows)
    }

    func testNotNowIsForGood() async {
        let a = ask()
        a.gameFinished()
        await a.checkPermission()
        a.notNow()
        XCTAssertFalse(a.shows)
        XCTAssertEqual(center.asked, 0, "Not Now never asks the system")
        let next = ask()
        await next.checkPermission()
        next.gameFinished()
        XCTAssertFalse(next.shows, "never asked again on this device")
    }

    func testTurnOnAsksTheSystemAndTurnsTheSwitchOn() async {
        let p = push()
        let a = ask(p)
        a.gameFinished()
        await a.checkPermission()
        await a.turnOn()
        XCTAssertEqual(center.asked, 1)
        XCTAssertTrue(p.isOn)
        XCTAssertFalse(a.shows)
        XCTAssertTrue(defaults.bool(forKey: GamePushAsk.Key.answered))
    }

    func testTurnOnRefusedIsStillAnswered() async {
        center.grants = false
        let p = push()
        let a = ask(p)
        a.gameFinished()
        await a.checkPermission()
        await a.turnOn()
        XCTAssertFalse(p.isOn)
        XCTAssertTrue(p.denied, "the Settings switch shows where to allow it")
        XCTAssertFalse(a.shows)
        let next = ask()
        next.gameFinished()
        await next.checkPermission()
        XCTAssertFalse(next.shows)
    }

    func testTheSwitchTurnedOnInSettingsAnswersIt() async {
        let p = push()
        let a = ask(p)
        await p.set(true)
        XCTAssertTrue(a.switchOn)
        a.gameFinished()
        await a.checkPermission()
        XCTAssertFalse(a.shows)
        p.turnOff()
        XCTAssertFalse(a.shows, "someone who turned it off is never asked")
    }

    func testAlreadyOnAtLaunchIsAnswered() async {
        defaults.set(true, forKey: GamePushSettings.Key.isOn)
        let a = ask()
        XCTAssertTrue(a.answered)
    }

    func testRefusedInSettingsHidesItAndAllowedShowsIt() async {
        let a = ask()
        a.gameFinished()
        center.status = .denied
        await a.checkPermission()
        XCTAssertFalse(a.shows)
        center.status = .notDetermined
        await a.checkPermission()
        XCTAssertTrue(a.shows)
    }

    func testARefusalFromTheSettingsSwitchHidesIt() async {
        center.grants = false
        let p = push()
        let a = ask(p)
        a.gameFinished()
        await a.checkPermission()
        XCTAssertTrue(a.shows)
        await p.set(true)  // the Settings switch: the system's prompt, Don't Allow
        for _ in 0..<20 where a.permission != .denied { await Task.yield() }
        XCTAssertEqual(a.permission, .denied, "read again once the prompt is answered")
        XCTAssertFalse(a.shows)
    }

    func testTheFixturesTurnOnNeverAsksTheSystem() async {
        let p = push()
        let a = ask(p, fixture: .shown)
        await a.turnOn()
        XCTAssertEqual(center.asked, 0)
        XCTAssertFalse(p.isOn)
        XCTAssertFalse(a.shows)
    }

    func testFixtures() async {
        let hidden = ask(fixture: .hidden)
        hidden.gameFinished()
        hidden.roomStayedEmpty()
        await hidden.checkPermission()
        XCTAssertFalse(hidden.shows, "a fixture that did not ask for the card never shows it")
        let shown = ask(fixture: .shown)
        XCTAssertTrue(shown.shows)
        shown.notNow()
        XCTAssertFalse(shown.shows)
        XCTAssertFalse(defaults.bool(forKey: GamePushAsk.Key.answered), "a fixture keeps nothing")
        XCTAssertFalse(defaults.bool(forKey: GamePushAsk.Key.due))
        defaults.set(true, forKey: GamePushSettings.Key.isOn)
        XCTAssertTrue(ask(fixture: .shown).shows, "a switch left on by an earlier run never hides the fixture's card")
    }

    func testTheWords() {
        XCTAssertEqual(GamePushAskCopy.title, "Get a notification when someone starts a game?")
        XCTAssertEqual(GamePushAskCopy.detail, "Only while you're not in BAB Online. You can change this in Settings.")
        XCTAssertFalse(GamePushAskCopy.detail.lowercased().contains("tap"))
    }
}

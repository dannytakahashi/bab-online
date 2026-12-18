import XCTest

/// Opt-in live check of Same room (docs/claude/voice.md "Same room") with the iOS app and web
/// pages at one casual table against a local server (never production). This app signs in as a
/// seeded account, makes a lobby and then does what the host script asks, one command file at a
/// time: `cmd-<n>.json` in `TEST_RUNNER_BAB_LIVE_CTL` ({"action": …}) is answered with
/// `done-<n>.json` ({"ok": Bool, "detail": String}). Actions: `unmute` (my mic on, so the pages
/// get my track), `house` {user} (the voice panel's Same room button for that player), `undo`
/// (the Same room note's Undo), `ready` (Ready, then wait for the table), `background`
/// {seconds} (home, wait, back), `shot` {name} (a screenshot to `<ctl>/<name>.png`), `stop`.
/// Playback is read from the app's DEBUG probe (`-meshProbeFile <ctl>/ios-probe.json`,
/// `Debug/MeshProbe.swift`), never by listening. Environment: `TEST_RUNNER_BAB_LIVE_SERVER`
/// (a localhost origin), `TEST_RUNNER_BAB_LIVE_USER` and `TEST_RUNNER_BAB_LIVE_PASS` (a seeded
/// test account; keep the password out of logs and the repo), `TEST_RUNNER_BAB_LIVE_CTL`.
/// Grant the app the microphone first (`xcrun simctl privacy <udid> grant microphone
/// com.bab-online.BABOnline`) and mute the Mac. The host script is
/// `scripts/same-room-ios-live.mjs`.
final class LiveSameRoomTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.voice)
    }

    override func setUp() {
        continueAfterFailure = true
    }

    private var app: XCUIApplication!
    private var ctl = ""

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = "live-same-room-\(name)"
        a.lifetime = .keepAlways
        add(a)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: (ctl as NSString).appendingPathComponent("\(name).png")))
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    func testSameRoomWithWebPages() throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["BAB_LIVE_SERVER"], let user = env["BAB_LIVE_USER"], let pass = env["BAB_LIVE_PASS"],
              let ctl = env["BAB_LIVE_CTL"],
              server.hasPrefix("http://localhost:") || server.hasPrefix("http://127.0.0.1:") else {
            throw XCTSkip("opt-in: TEST_RUNNER_BAB_LIVE_SERVER (a localhost origin), _USER, _PASS, _CTL")
        }
        self.ctl = ctl
        app = XCUIApplication()
        app.launchArguments = ["-serverURL", server, "-meshProbeFile", (ctl as NSString).appendingPathComponent("ios-probe.json")]
        app.launch()

        let newGame = Fixture.newGameButton(app)
        let name = app.textFields["Username"]
        if !newGame.waitForExistence(timeout: 5), name.waitForExistence(timeout: 25) {
            // the last run's name may still be in the field
            name.tap()
            let old = (name.value as? String) ?? ""
            if !old.isEmpty && old != "Username" {
                name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2))
            }
            name.typeText(user)
            app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText(pass)
            app.buttons.matching(NSPredicate(format: "label == %@", "Sign In")).firstMatch.tap()
        }
        guard newGame.waitForExistence(timeout: 30) else { return XCTFail("not in the main room after signing in") }
        dismissSavePassword()
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: newGame)], timeout: 15)
        // a tap while the Save Password sheet slides away misses the menu: tap until it opens
        let classic = Fixture.newGameChoice(app, "classic")
        for _ in 0..<4 where !classic.exists {
            sleep(1)
            newGame.tap()
            _ = classic.waitForExistence(timeout: 3)
        }
        classic.tap()
        guard app.buttons["Ready"].waitForExistence(timeout: 20) else {
            shot("ios-0-no-lobby")
            return XCTFail("no game lobby")
        }
        try "lobby".write(toFile: (ctl as NSString).appendingPathComponent("ios-lobby"), atomically: true, encoding: .utf8)
        shot("ios-0-lobby")

        let fm = FileManager.default
        var n = 1
        let deadline = Date().addingTimeInterval(1800)
        while Date() < deadline {
            let cmd = (ctl as NSString).appendingPathComponent("cmd-\(n).json")
            guard let data = fm.contents(atPath: cmd),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let action = obj["action"] as? String else {
                usleep(200_000)
                continue
            }
            if action == "stop" {
                answer(n, true, "stopping")
                break
            }
            let (ok, detail) = run(action, obj)
            answer(n, ok, detail)
            n += 1
        }
        shot("ios-9-end")
        app.terminate()
    }

    /// iOS's "Save Password?" sheet after a sign-in (a simulator that has not answered it yet)
    /// covers the main room: Not Now.
    private func dismissSavePassword() {
        #if os(iOS)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            for root in [app!, springboard] {
                let b = root.buttons["Not Now"]
                if b.exists && b.isHittable { b.tap(); return }
            }
            usleep(250_000)
        }
        #endif
    }

    private func answer(_ n: Int, _ ok: Bool, _ detail: String) {
        let path = (ctl as NSString).appendingPathComponent("done-\(n).json")
        if let data = try? JSONSerialization.data(withJSONObject: ["ok": ok, "detail": detail]) {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    private var mic: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Mute microphone", "Unmute microphone"])).firstMatch
    }

    private func run(_ action: String, _ obj: [String: Any]) -> (Bool, String) {
        switch action {
        case "unmute":
            let off = app.buttons["Unmute microphone"]
            guard off.waitForExistence(timeout: 30) else {
                return (app.buttons["Mute microphone"].exists, "no Unmute microphone button")
            }
            off.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "OK"])).firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
            return (app.buttons["Mute microphone"].waitForExistence(timeout: 10), "mic on")
        case "house":
            guard let who = obj["user"] as? String else { return (false, "no user") }
            guard mic.waitForExistence(timeout: 10) else { return (false, "no mic") }
            Fixture.holdForVoicePanel(app, mic)
            let house = app.buttons["voiceSameRoom.\(who)"]
            guard house.waitForExistence(timeout: 8) else {
                shot("ios-house-missing-\(who)")
                closePanel()
                return (false, "no Same room button for \(who)")
            }
            let before = house.value as? String ?? "?"
            house.tap()
            let changed = expectation(for: NSPredicate(format: "value != %@", before), evaluatedWith: house)
            let ok = XCTWaiter.wait(for: [changed], timeout: 5) == .completed
            let after = house.value as? String ?? "?"
            let label = house.label
            shot(obj["shot"] as? String ?? "ios-house-\(who)")
            closePanel()
            return (ok, "label \(label), value \(before) -> \(after)")
        case "undo":
            // the note shows 8 s: tap first, read the words from the screenshot and the probe
            let undo = app.buttons["sameRoomNotice.primary"]
            guard undo.waitForExistence(timeout: 8) else { return (false, "no note") }
            shot(obj["shot"] as? String ?? "ios-note")
            let label = undo.label
            undo.tap()
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: undo)
            let ok = XCTWaiter.wait(for: [gone], timeout: 5) == .completed
            return (ok, "[\(label)] tapped, the note closed: \(ok)")
        case "ready":
            let ready = app.buttons["Ready"]
            guard ready.waitForExistence(timeout: 30) else { return (false, "no Ready") }
            ready.tap()
            let ok = app.buttons["leave"].waitForExistence(timeout: 90)
            shot("ios-game")
            return (ok, ok ? "at the table" : "the game did not start")
        case "background":
            let seconds = (obj["seconds"] as? NSNumber)?.uint32Value ?? 8
            #if os(iOS)
            XCUIDevice.shared.press(.home)
            sleep(seconds)
            app.activate()
            let ok = app.wait(for: .runningForeground, timeout: 15)
            return (ok, "background \(seconds) s, then foreground")
            #else
            return (false, "no background on the Mac")
            #endif
        case "shot":
            shot(obj["name"] as? String ?? "ios-shot")
            return (true, "shot")
        default:
            return (false, "unknown action \(action)")
        }
    }

    private func closePanel() {
        let done = app.buttons["voice.panel.close"]
        #if os(iOS)
        // the panel's icon; a panel up without it fails (a panel that never opened has none)
        if done.waitForExistence(timeout: 3) {
            done.tap()
        } else {
            XCTAssertFalse(Fixture.voicePanel(app).exists, "the voice panel is up without its close icon")
            app.swipeDown()
        }
        #else
        app.typeKey(.escape, modifierFlags: [])
        #endif
        sleep(1)
    }
}

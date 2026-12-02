import XCTest

/// The table's speaker (the game log's header) and the Account sheet's Sound switch: one
/// setting, "Sound" with an On / Off value, remembered across launches. Fixture mode never
/// plays a sound, so this checks the control, not audio.
final class SoundToggleUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func openLog(_ app: XCUIApplication) {
        // the log is a drawer, except where it is docked open (open-Duo landscape, book pose)
        if !app.textFields["Chat..."].exists { app.buttons["log"].tap() }
        XCTAssertTrue(app.textFields["Chat..."].waitForExistence(timeout: 5))
    }

    /// The speaker: a button with the toggle trait, which XCUITest lists as a switch.
    private func speaker(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "sound").firstMatch
    }

    private func soundValue(_ app: XCUIApplication) -> String {
        let b = speaker(app)
        XCTAssertTrue(b.waitForExistence(timeout: 5))
        XCTAssertEqual(b.label, "Sound")
        return b.value as? String ?? ""
    }

    func testTableSpeakerTogglesAndIsRemembered() {
        var app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 15))
        openLog(app)
        let start = soundValue(app)
        XCTAssertTrue(["On", "Off"].contains(start), start)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "sound-log-header"
        shot.lifetime = .keepAlways
        add(shot)
        speaker(app).tap()
        let flipped = start == "On" ? "Off" : "On"
        XCTAssertEqual(soundValue(app), flipped)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        app.terminate()

        app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 15))
        openLog(app)
        XCTAssertEqual(soundValue(app), flipped, "remembered on the device")
        speaker(app).tap()  // as it was
        XCTAssertEqual(soundValue(app), start)
        app.terminate()
    }

    /// The Sound section sits under the profile and its badges (iOS 1.2.2, 1.2.7): scroll the
    /// Account sheet to it.
    private func revealSound(_ app: XCUIApplication, _ toggle: XCUIElement) {
        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 5))
        for _ in 0..<9 where !(toggle.exists && toggle.isHittable) { app.windows.firstMatch.swipeUp(velocity: .slow) }
    }

    /// The volume row under the Sound switch while sound is on: the switch can come to rest at the
    /// bottom edge (the open Duo), and a List row below it is not in the tree yet.
    private func revealVolume(_ app: XCUIApplication, _ slider: XCUIElement) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        for _ in 0..<3 where !(slider.exists && slider.isHittable) {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -100)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// Players 2026-11-21 (iOS 1.2.4 (33)): "you can't turn the sound all the way off", the
    /// slider stopped at 5%. Dragged to its left end it reads 0% and stays there.
    func testTheVolumeSliderGoesToZero() {
        func openSound(_ app: XCUIApplication) -> XCUIElement {
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
            let toggle = app.switches["settings.sound"]
            revealSound(app, toggle)
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            if toggle.value as? String != "1" { toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap() }
            let slider = app.sliders["settings.soundVolume"]
            revealVolume(app, slider)
            XCTAssertTrue(slider.waitForExistence(timeout: 5))
            return slider
        }
        var app = Fixture.launch("main-room")
        var slider = openSound(app)
        // from the middle (a stored 0 from an earlier run would make the drag below prove nothing)
        slider.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertNotEqual(Fixture.probe(app, "settings.soundVolume.stored"), "0.00", "up from 0 first")
        // as a player does: the thumb dragged past the track's left end (adjust(toNormalized...)
        // stops a little short of an end)
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: slider.normalizedSliderPosition, dy: 0.5))
        thumb.press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: -0.3, dy: 0.5)))
        XCTAssertEqual(Fixture.probe(app, "settings.soundVolume.stored"), "0.00", "all the way down is 0, not 5%")
        app.terminate()
        app = Fixture.launch("main-room")
        slider = openSound(app)
        XCTAssertEqual(Fixture.probe(app, "settings.soundVolume.stored"), "0.00", "0 is remembered on the device")
        slider.adjust(toNormalizedSliderPosition: 0.35)  // back near the default (SoundPlayer.defaultVolume)
        app.terminate()
    }

    func testAccountSheetSwitchIsTheSameSetting() {
        var app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
        var toggle = app.switches["settings.sound"]
        revealSound(app, toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let start = toggle.value as? String ?? ""
        if start == "1" { revealVolume(app, app.sliders["settings.soundVolume"]) }
        XCTAssertEqual(app.sliders["settings.soundVolume"].exists, start == "1", "the volume shows while sound is on")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "sound-account-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let flipped = toggle.value as? String ?? ""
        XCTAssertNotEqual(flipped, start)
        app.terminate()

        // the table's speaker shows what the Account switch set, and flips it back
        app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 15))
        openLog(app)
        XCTAssertEqual(soundValue(app), flipped == "1" ? "On" : "Off")
        // .isToggle: XCUITest lists the button as a switch (a plain button would be .button)
        XCTAssertTrue([.switch, .toggle].contains(speaker(app).elementType), "a toggle to VoiceOver: \(speaker(app).elementType.rawValue)")
        speaker(app).tap()
        XCTAssertEqual(soundValue(app), start == "1" ? "On" : "Off")
        app.terminate()

        app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
        toggle = app.switches["settings.sound"]
        revealSound(app, toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String ?? "", start, "the speaker's flip is the Account switch's setting")
        app.terminate()
    }

    /// "Vibrate on my turn" (player request, owner 2026-11-26): next to Sound in the Account
    /// sheet, on by default, remembered across launches.
    func testVibrateOnMyTurnIsASwitchThatIsRemembered() {
        func open() -> (XCUIApplication, XCUIElement) {
            let app = Fixture.launch("main-room")
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
            let toggle = app.switches["settings.vibrateOnTurn"]
            revealSound(app, toggle)
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            return (app, toggle)
        }
        if !Fixture.isPhone {
            // no haptic engine on an iPad: no switch, and the footer does not promise one
            let app = Fixture.launch("main-room")
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
            let sound = app.switches["settings.sound"]
            revealSound(app, sound)
            XCTAssertTrue(sound.waitForExistence(timeout: 5))
            XCTAssertFalse(app.switches["settings.vibrateOnTurn"].exists, "no Vibrate on my turn on an iPad")
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Vibrate")).firstMatch.exists)
            app.terminate()
            return
        }
        var (app, toggle) = open()
        XCTAssertEqual(toggle.label, "Vibrate on my turn")
        let start = toggle.value as? String ?? ""
        XCTAssertTrue(app.switches["settings.sound"].exists, "beside the Sound switch")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "vibrate-account-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let flipped = toggle.value as? String ?? ""
        XCTAssertNotEqual(flipped, start)
        app.terminate()
        (app, toggle) = open()
        XCTAssertEqual(toggle.value as? String ?? "", flipped, "remembered")
        // back as it was
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String ?? "", start)
        app.terminate()
    }
}

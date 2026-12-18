import XCTest

/// The table's speaker (the game log's header) and the Settings sheet's "Table sounds" switch:
/// one setting under one name (owner 2026-12-18), with an On / Off value, remembered across
/// launches. Fixture mode never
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
        XCTAssertEqual(b.shownText, "Table sounds")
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

    /// The gear, then the sound settings: the Settings sheet's device group ("This iPhone" /
    /// "This iPad"), or the Mac's Settings > Sound & Voice.
    private func openSoundSettings(_ app: XCUIApplication) {
        XCTAssertTrue(Fixture.openSoundSettings(app), "the Sound settings")
    }

    /// The device group is the sheet's second, on its first screen; at a large text size or on
    /// the closed Duo the switch can still start off screen: scroll the sheet to it.
    private func revealSound(_ app: XCUIApplication, _ toggle: XCUIElement) {
        for _ in 0..<9 where !(toggle.exists && toggle.isHittable) { Fixture.scroll(app, velocity: .slow, toward: toggle) }
    }

    /// The volume row under the Sound switch while sound is on: the switch can come to rest at the
    /// bottom edge (the open Duo), and a List row below it is not in the tree yet.
    /// Scrolled until the slider is clear of the window's bottom edge, not just hittable: a row
    /// resting under the home indicator is still hittable, and a sideways drag that starts there
    /// is the system's swipe between apps, not the slider (2026-12-05, the 1.2.12 (77) gate on
    /// the iPhone 17: the slider under the home indicator, the drag moved the whole app and the
    /// volume stayed at 0.41).
    private func revealVolume(_ app: XCUIApplication, _ slider: XCUIElement) {
        let start = Fixture.mainWindow(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        for _ in 0..<6 where !(slider.exists && slider.isHittable && clearOfTheBottomEdge(app, slider)) {
            Fixture.dragScroll(Fixture.scrollView(app, holding: slider), from: start, to: start.withOffset(CGVector(dx: 0, dy: -100)),
                               velocity: .slow, hold: 0.3)
        }
    }

    /// The element's frame ends at least `bottomEdgeBand` above the window's bottom, where the home
    /// indicator's gestures start.
    private static let bottomEdgeBand: CGFloat = 60
    private func clearOfTheBottomEdge(_ app: XCUIApplication, _ element: XCUIElement) -> Bool {
        element.frame.maxY <= Fixture.mainWindow(app).frame.maxY - Self.bottomEdgeBand
    }

    /// Players 2026-11-21 (iOS 1.2.4 (33)): "you can't turn the sound all the way off", the
    /// slider stopped at 5%. Dragged to its left end it reads 0% and stays there.
    func testTheVolumeSliderGoesToZero() {
        func openSound(_ app: XCUIApplication) -> XCUIElement {
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            openSoundSettings(app)
            let toggle = app.switches["settings.sound"]
            revealSound(app, toggle)
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            if toggle.valueText != "1" { toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap() }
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
        XCTAssertTrue(clearOfTheBottomEdge(app, slider),
                      "the slider (\(slider.frame)) is in the bottom edge's band, where a drag is the system's")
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

    func testTheSettingsSwitchIsTheSameSetting() {
        var app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        openSoundSettings(app)
        var toggle = app.switches["settings.sound"]
        revealSound(app, toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let start = (toggle.valueText ?? "")
        if start == "1" { revealVolume(app, app.sliders["settings.soundVolume"]) }
        XCTAssertEqual(app.sliders["settings.soundVolume"].exists, start == "1", "the volume shows while sound is on")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "sound-account-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let flipped = (toggle.valueText ?? "")
        XCTAssertNotEqual(flipped, start)
        app.terminate()

        // the table's speaker shows what the Settings switch set, and flips it back
        app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 15))
        openLog(app)
        XCTAssertEqual(soundValue(app), flipped == "1" ? "On" : "Off")
        // .isToggle: XCUITest lists the button as a switch (a plain button would be .button)
        XCTAssertTrue(Fixture.toggleTypes.contains(speaker(app).elementType), "a toggle to VoiceOver: \(speaker(app).elementType.rawValue)")
        speaker(app).tap()
        XCTAssertEqual(soundValue(app), start == "1" ? "On" : "Off")
        app.terminate()

        app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        openSoundSettings(app)
        toggle = app.switches["settings.sound"]
        revealSound(app, toggle)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual((toggle.valueText ?? ""), start, "the speaker's flip is the Settings switch's setting")
        app.terminate()
    }

    /// "Vibrate on my turn" (player request, owner 2026-11-26): next to Table sounds in the
    /// Settings sheet's device group, on by default, remembered across launches.
    func testVibrateOnMyTurnIsASwitchThatIsRemembered() {
        func open() -> (XCUIApplication, XCUIElement) {
            let app = Fixture.launch("main-room")
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            openSoundSettings(app)
            let toggle = app.switches["settings.vibrateOnTurn"]
            revealSound(app, toggle)
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            return (app, toggle)
        }
        if !Fixture.isPhone {
            // no haptic engine on an iPad: no switch, and the footer does not promise one
            let app = Fixture.launch("main-room")
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            openSoundSettings(app)
            let sound = app.switches["settings.sound"]
            revealSound(app, sound)
            XCTAssertTrue(sound.waitForExistence(timeout: 5))
            XCTAssertFalse(app.switches["settings.vibrateOnTurn"].exists, "no Vibrate on my turn on an iPad")
            if Fixture.isPad {
                XCTAssertTrue(app.staticTexts.matching(Fixture.predicate("label ==[c] %@", "This iPad")).firstMatch.exists, "the group's heading")
            }
            XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label CONTAINS %@", "Vibrate")).firstMatch.exists)
            app.terminate()
            return
        }
        var (app, toggle) = open()
        XCTAssertEqual(toggle.shownText, "Vibrate on my turn")
        let start = (toggle.valueText ?? "")
        XCTAssertTrue(app.switches["settings.sound"].exists, "beside the Table sounds switch")
        XCTAssertEqual(app.switches["settings.sound"].shownText, "Table sounds", "the switch's one name")
        // the group says whose settings these are
        XCTAssertTrue(app.staticTexts.matching(Fixture.predicate("label ==[c] %@", "This iPhone")).firstMatch.exists, "the group's heading")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "vibrate-account-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let flipped = (toggle.valueText ?? "")
        XCTAssertNotEqual(flipped, start)
        app.terminate()
        (app, toggle) = open()
        XCTAssertEqual((toggle.valueText ?? ""), flipped, "remembered")
        // back as it was
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual((toggle.valueText ?? ""), start)
        app.terminate()
    }
}

import XCTest

/// Item 27 done-when: rotating while typing in the main-room chat keeps the draft.
/// Needs a window that rotates (the iPad, the open Duo); on a portrait-only
/// window the rotation is refused and the test skips.
final class DraftRotationTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.device)
    }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        Fixture.setOrientation(.portrait)
    }

    func testMainRoomDraftSurvivesRotation() throws {
        Fixture.setOrientation(.portrait)
        let app = Fixture.launch("main-room")
        let field = app.textFields["mainRoomChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("half a thought")
        let before = Fixture.probe(app, "ui.pose")
        var rotated = false
        for o in [Fixture.Orientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            Fixture.setOrientation(o)
            sleep(2)
            if Fixture.windowSize(Fixture.probe(app, "ui.pose")) != Fixture.windowSize(before) { rotated = true }
            let f = app.textFields["mainRoomChatField"]
            XCTAssertTrue(f.waitForExistence(timeout: 5))
            XCTAssertEqual(f.value as? String, "half a thought", "after rotating to \(o.rawValue) (\(Fixture.probe(app, "ui.pose")))")
        }
        // a portrait-only window (a phone, the closed Duo) refuses the rotation: nothing was checked
        if !rotated {
            app.terminate()
            throw XCTSkip("the window did not rotate (\(before)): run on the iPad or the open Duo")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(Fixture.poseName(before))-main-room-draft-after-rotation"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }
}

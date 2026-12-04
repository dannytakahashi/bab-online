#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac says click, never tap: every instruction the Mac shows or speaks uses pointer words
/// and the Mac's own places (System Settings, the Mac), while iOS keeps its own strings
/// (FamilyLobbyTests, PlayAgainTests, CutForABuckTests and GetYourBidTests pin those on iOS).
@MainActor
final class MacPointerWordsTests: XCTestCase {
    private static let touchWords = ["tap", "touch and hold", "double-tap", "swipe", "iphone", "mic dot"]

    func testTheMacsInstructionsUsePointerWords() {
        let shown: [String: String] = [
            "draw prompt": DrawPhaseView.drawPrompt,
            "cut deck": CutCopy.tapToDraw,
            "cut button": CutCopy.tapDrawButton,
            "back in lobby": LobbyReturn.backInText("Family night"),
            "back in lobby (no name)": LobbyReturn.backInText(""),
            "tutorial welcome": TutorialRules.hiddenWelcomeText,
            "lobby voice hint": VoiceCopy.lobbyHint,
            "lobby voice hint (3 seats)": VoiceCopy.lobbyHint(seats: 3),
            "no mic hint": VoiceCopy.noMicHint,
            "voice panel hint": VoiceCopy.panelHint,
            "muted note": VoiceCopy.mutedNote,
            "denied note": VoiceCopy.deniedNote,
            "voice panel tip": VoicePanelTipRule.micText,
            "voice panel tip (headphones)": VoicePanelTipRule.headphonesText,
        ]
        for (name, text) in shown {
            for word in Self.touchWords {
                XCTAssertFalse(text.lowercased().contains(word), "\(name) says \"\(word)\" on the Mac: \(text)")
            }
        }
        XCTAssertEqual(DrawPhaseView.drawPrompt, "Click to Draw")
        XCTAssertEqual(CutCopy.tapToDraw, "Click the deck to draw")
        XCTAssertEqual(CutCopy.tapDrawButton, "Click Draw a card")
        XCTAssertEqual(VoicePanelTipRule.micText, "Tip: click the arrow beside the mic for the voice panel")
        XCTAssertEqual(VoicePanelTipRule.headphonesText, "Tip: click the arrow beside the headphones for the voice panel")
        XCTAssertTrue(TutorialRules.hiddenWelcomeText.hasSuffix("or click the graduation cap to stop them."))
        // the Mac's microphone switch lives in System Settings, not an app's own Settings page
        XCTAssertTrue(VoiceCopy.deniedNote.contains("System Settings > Privacy & Security > Microphone"))
        XCTAssertTrue(VoiceCopy.noMicHint.contains("System Settings > Privacy & Security > Microphone"))
    }

    /// The deck's prompt is the constant (no literal "Tap to Draw" left in the view).
    func testTheDrawViewReadsTheConstant() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("BABOnline/Views/Game/DrawPhaseView.swift")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("the source is not reachable from this test host") }
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("Text(DrawPhaseView.drawPrompt)"))
        XCTAssertFalse(source.contains("Text(\"Tap to Draw\")"))
    }
}
#endif

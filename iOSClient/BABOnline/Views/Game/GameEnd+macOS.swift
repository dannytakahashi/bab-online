#if os(macOS)
import SwiftUI

/// The Mac's results inside the kept window (GameEndPlacement `.tablePane`; the Mac native-design
/// audit's item 1, 2026-12-04): the results' primary action is the window's standard default button
/// (the accent, Return), and the inspector's chat field says why it is closed.
enum GameEndKeys {
    /// The key of the results' primary button (Return to Lobby, Return to Tournament, Join cut for a
    /// buck): the window's default action (Return), except while a text field has the keys, where
    /// Return is that field's (a chat line sent, never the table left; the Players sheet's search
    /// showed a field without an action handing Return to the default button, `PlayersSearchUITests`).
    static func primaryShortcut(editingText: Bool) -> KeyboardShortcut? {
        editingText ? nil : .defaultAction
    }

    /// The inspector's chat field under the results: the server retires a game at its gameEnd
    /// (`gameHandlers.finishGame` -> `GameManager.endGame`, every `playerGames` entry and the room
    /// gone), so a chatMessage from the results reaches nobody ("Chat rejected: not in a game"); the
    /// play-again lobby's chat would settle the person in the lobby (`lobbyChat` ->
    /// `playAgain.settle`) while their results still show. The field is off with these words; the
    /// log above it stays readable, the mic stays on, and the lobby's chat is one Return away.
    static let chatClosedPrompt = "Chat ended with the game"

    /// The toolbar's Exit while it waits under the results (`GameEndPlacement.exitWaits`).
    static let exitHelp = "The game is over"
}

/// The results' primary button on the Mac: a large prominent push button (the system's default
/// button look, in the accent colour) that Return triggers unless a text field has the keys
/// (`GameEndKeys.primaryShortcut`, through `MacKeyFocus`). iOS keeps its own face (GameEndView,
/// CutScoreStrip).
struct GameEndPrimaryButton: View {
    let title: String
    let action: () -> Void
    @ObservedObject private var keyFocus = MacKeyFocus.shared

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(GameEndKeys.primaryShortcut(editingText: keyFocus.isEditingText))
        .macTooltip(GameEndPrimaryButton.help(title))
    }

    /// "Return to Lobby (Return)": the button's tooltip names its key.
    static func help(_ title: String) -> String { "\(title) (\u{21A9})" }
}
#endif

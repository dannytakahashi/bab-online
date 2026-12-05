#if os(macOS)
import SwiftUI

/// The Mac's results inside the kept window (GameEndPlacement `.tablePane`; the Mac native-design
/// audit's item 1, 2026-12-04): the results' primary action is the window's standard default button
/// (the accent, Return), and the inspector's chat is read-only with a note saying why.
enum GameEndKeys {
    /// The key of the results' primary button (Return to Lobby, Return to Tournament, Join cut for a
    /// buck): the window's default action (Return), except while a text field has the keys, where
    /// Return is that field's (a chat line sent, never the table left; the Players sheet's search
    /// showed a field without an action handing Return to the default button, `PlayersSearchUITests`).
    static func primaryShortcut(editingText: Bool) -> KeyboardShortcut? {
        editingText ? nil : .defaultAction
    }

    /// The inspector's chat under the results: the server retires a game at its gameEnd
    /// (`gameHandlers.finishGame` -> `GameManager.endGame`, every `playerGames` entry and the room
    /// gone), so a chatMessage from the results reaches nobody ("Chat rejected: not in a game"), and
    /// iOS and the web show no chat there either; the play-again lobby's chat would settle the
    /// person in the lobby (`lobbyChat` -> `playAgain.settle`) while their results still show. So
    /// the chat is read-only, as Messages shows a conversation nobody can reply to (owner
    /// 2026-12-04: "a game ended message and indicate chat is disabled"): no field and no Send, this
    /// note in their place (`ChatClosedNote`), and the log ending with "Game over"
    /// (`GameOverLogLine`). The log stays readable, the mic stays on, and the lobby's chat is one
    /// Return away.
    static let chatClosedNote = "The game has ended. Chat is closed."
    /// The log's last line under the results.
    static let gameOverLine = "Game over"
    /// The scroll id of that line (the log scrolls to it when the results come).
    static let gameOverLineId = "gameLog.gameOver"
}

/// Where the chat field was, under the Mac's results: one centred secondary footnote, no field
/// (a disabled field still reads as something to type in), as Messages' read-only conversations.
struct ChatClosedNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Space.s3)
            .padding(.vertical, Theme.Space.s3)
            // named, not only valued: a plain Text on macOS gives the accessibility tree its words
            // as the value with an empty label (VM run gameend3)
            .accessibilityLabel(text)
            .accessibilityIdentifier("gameLog.chatClosed")
    }
}

/// The log's last line under the Mac's results: "Game over", centred, in the time divider's look
/// (`ChatTimeDivider`), a header for VoiceOver's rotor.
struct GameOverLogLine: View {
    var body: some View {
        Text(GameEndKeys.gameOverLine)
            .font(.caption2.weight(.medium))
            .foregroundColor(Theme.textDim)
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.Space.s2)
            .padding(.bottom, Theme.Space.s1)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(GameEndKeys.gameOverLine)
            .accessibilityIdentifier(GameEndKeys.gameOverLineId)
    }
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

import Foundation

/// "Take back control": the button under my own seat while a bot plays it for me (my /lazy, the
/// AFK takeover, an idle seat replaced at a tournament table, or a resigned seat I came back to).
/// A tap sends exactly what typing `/active` sends (chatMessage "/active"; no other wire event).
///
/// Who sees it: my viewer role is `.lazyWatcher`, which the server gives only the owner socket of
/// a bot-controlled seat (snapshotV2: lazy or resigned, seat or watch view), and `/active` from
/// that socket always takes the seat back (chatHandlers.ownerCommand -> seatLifecycle.goActive;
/// docs/claude/server-seats.md, "/leave, /lazy, /active" and "Rejoin as a lazy or resigned owner,
/// and /active"). A seat I left (`/leave`, presence `gone`) leaves me a plain spectator, and the
/// server refuses `/active` there, so no button. Only at the table (bidding, playing, a hand's
/// end), never under the draw or the results.
///
/// The tap waits (`TableSlice.takeBackSent`: the button disabled, a spinner) until my seat comes
/// back (playerActiveMode, restorePlayerState's snapshot), a refusal of the /active arrives
/// (`LocalAction.chatRefused`: its toast says why), or `wait` passes with no change
/// (`takeBackLapsed`): then it may be tapped again. On a paused table the server holds the
/// /active to the resume (`heldLine`, `LocalAction.takeBackHeld`): the button then waits with no
/// lapse, since a second tap would be held too and answered "Not in lazy mode." after the first
/// one runs. My socket dropping (`connectionLost`) ends a held wait: the server drops a held
/// command whose socket is gone.
enum TakeBackRules {
    /// The chat command the button sends (the server's own; still in the chat's command list).
    static let command = "/active"
    /// The button's words (and its VoiceOver label).
    static let buttonTitle = "Take back control"
    /// The Mac's Game menu item (title case, as every menu item).
    static let menuTitle = "Take Back Control"
    /// The line beside the button.
    static let caption = "A bot is playing for you."
    /// VoiceOver's value while the tap waits for the server.
    static let waitingValue = "Taking back control"
    /// VoiceOver's value while a paused table holds the tap to its resume.
    static let heldValue = "Waits for the game to resume"
    /// How long a tap waits for the seat to come back before the button may be tapped again.
    static let wait: TimeInterval = 5
    /// The server's answer to a seat command on a paused table (seatLifecycle HELD_LINE): the
    /// command is held to the resume, not refused, so the tap keeps waiting.
    static let heldLine = "The game is paused. This will happen when it resumes."

    /// The button shows: a bot plays my own seat, at the table.
    static func shows(_ s: TableState) -> Bool {
        s.table.viewer.role == .lazyWatcher && s.table.viewer.position != nil && s.table.phase.showsTable
    }

    /// A tap may send now (shown, and no earlier tap still waiting).
    static func canSend(_ s: TableState) -> Bool { shows(s) && !s.table.takeBackSent }

    /// The refusals the server sends for a chat line other than /active from my bot-played seat
    /// (chatHandlers.ownerCommand): a typed unknown command, a typed /lazy. They leave the wait.
    static let otherLinePrefixes = ["Unknown command:", "Already in lazy mode."]

    /// The paused table's answer to my chat: the /active runs at the resume (the wait goes on).
    static func holds(handler: String?, message: String?) -> Bool {
        handler == "chatMessage" && message == heldLine
    }

    /// A failure the server sent for my chat (serverError / error with handler "chatMessage")
    /// ends the wait, except the paused table's hold (the command still runs at the resume) and
    /// a refusal of another line I typed meanwhile (`otherLinePrefixes`).
    static func endsWait(handler: String?, message: String?) -> Bool {
        guard handler == "chatMessage", message != heldLine else { return false }
        return !otherLinePrefixes.contains { message?.hasPrefix($0) == true }
    }
}

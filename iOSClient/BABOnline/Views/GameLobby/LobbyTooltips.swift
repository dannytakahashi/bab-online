import Foundation

/// The lobbies' tooltips on the Mac (`macTooltip`): what a button does, in the screens' words,
/// with names, never team numbers.
enum LobbyTooltips {
    /// The lobbies' back control (LobbyBackButton): Leave, Stop Watching, Main Room, End.
    static func back(_ title: String) -> String {
        switch title {
        case "Leave": return "Leave this lobby"
        case "Main Room": return "Back to the main room"
        case "Stop Watching": return "Stop watching this tournament"
        default: return title
        }
    }

    static let addBot = "Add a bot to an open seat"

    /// The game lobby's Ready button.
    static func ready(isReady: Bool, watchesOnly: Bool) -> String {
        if watchesOnly { return "The table is full: you'll watch this game" }
        return isReady ? "Not ready yet: the game waits for you" : "Ready: the game starts when every seat is ready"
    }
}

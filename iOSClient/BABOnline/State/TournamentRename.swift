import Foundation

/// The host's new name for the tournament (the web's pencil, `LobbyNav.openRenameDialog`): the lobby
/// phase only. c2s `renameTournament {name}`; the room gets s2c `tournamentSettingsUpdated
/// {totalRounds, by, name}` with the name as the server keeps it (trimmed, profanity-filtered) and
/// a system line, so the header waits for that answer and never shows the typed words first.
enum TournamentRename {
    /// server lobbyNaming.MAX_NAME, counted as the server counts it (`length`).
    static let maxLength = 50

    static let title = "Rename Tournament"
    static let field = "Name"
    static let save = "Save"
    static let cancel = "Cancel"

    /// The host, before the tournament begins (as the Rounds picker: it follows a hand-off).
    static func offers(phase: String, isCreator: Bool, isSpectator: Bool) -> Bool {
        TournamentRounds.showsPicker(phase: phase, isCreator: isCreator, isSpectator: isSpectator)
    }

    /// `text` cut to `maxLength` UTF-16 units (JavaScript's `length`: an emoji is 2 or more), never
    /// through the middle of a character.
    static func clipped(_ text: String) -> String {
        guard text.utf16.count > maxLength else { return text }
        var out = "", length = 0
        for character in text {
            length += character.utf16.count
            if length > maxLength { break }
            out.append(character)
        }
        return out
    }

    static func trimmed(_ draft: String) -> String {
        clipped(draft.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What Save sends: nil for an empty name or the name as it is (a default name, "<host>'s
    /// Tournament", can be longer than a new one may be: its cut is no rename).
    static func toSend(_ draft: String, current: String) -> String? {
        let name = trimmed(draft)
        return name.isEmpty || name == current || name == trimmed(current) ? nil : name
    }

    /// The server's system line (lobbyNaming.renameTournament; fixture mode answers with it).
    static func changedLine(by host: String, to name: String) -> String {
        "\(host) renamed the tournament to \"\(name)\"."
    }
}

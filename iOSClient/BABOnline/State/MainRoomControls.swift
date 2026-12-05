import Foundation

/// New Game's choices (owner 2026-11-26: "we could fold tournament into the spade menu, then the
/// trophy could be for the leaderboard/records"): every way to start something, each its name and
/// one line of what it is, in a native Menu on the spade control (a menu because the descriptions
/// are the point: choices of one kind that need words). The web's New Game dialog has the same three
/// (client/src/ui/screens/MainRoom.js `showCreateGameDialog`, `TOURNAMENT_NAME` / `TOURNAMENT_BLURB`).
enum NewGameChoice: String, CaseIterable, Identifiable {
    /// createLobby {}
    case classic
    /// createLobby {mode: 'gyb'}
    case gyb
    /// createTournament (what the main room's trophy sent before 2026-11-26)
    case tournament

    var id: String { rawValue }

    static let tournamentName = "Tournament"
    /// The web's TOURNAMENT_BLURB, word for word.
    static let tournamentBlurb = "Several rounds, a new partner each round. The top score wins."

    var title: String {
        switch self {
        case .classic: return GybRules.classicName
        case .gyb: return GybRules.name
        case .tournament: return Self.tournamentName
        }
    }

    var blurb: String {
        switch self {
        case .classic: return GybRules.classicBlurb
        case .gyb: return GybRules.blurb
        case .tournament: return Self.tournamentBlurb
        }
    }

    /// The menu item's accessibility identifier, `newGame.<choice>`.
    var identifier: String { "newGame.\(rawValue)" }

    /// The lobby's game mode, nil for a tournament (createTournament, not createLobby).
    var lobbyMode: GameMode? {
        switch self {
        case .classic: return .classic
        case .gyb: return .gyb
        case .tournament: return nil
        }
    }
}

/// The main room's actions, in the header row and, on the open Duo, the vertical bar (owner
/// 2026-11-26): New Game (the spade menu: Back Alley Bridge, Get Your Bid, Tournament) and the
/// trophy, which opens the leaderboard and records (the Stats sheet; the bar-chart Stats icon is
/// gone, and the trophy no longer creates a tournament). One action = one icon. MainRoomView builds
/// the header row and the bar from `items`, with `tint(_:in:)`, `identifier` and `waitsForSession`;
/// on the Mac the header row is the window toolbar's leading items (Mac PR4b, `.header` tints).
enum MainRoomControls {
    enum Item: CaseIterable, Hashable { case newGame, leaderboard }

    static let items: [Item] = Item.allCases

    /// Which of the vertical bar's two pills an item sits in (owner 2026-11-27): New Game alone
    /// on top (the one thing that starts play, as the game's Exit and the lobby's Leave sit
    /// alone), and the trophy first in the bottom pill with Players, Admin and the settings (the
    /// things you look at or manage; it opens the leaderboard and records, it no longer starts
    /// a tournament). The header row (phone, iPad, the closed Duo) is one row and keeps `items`.
    enum BarPill: Equatable { case play, browse }

    static func barPill(_ item: Item) -> BarPill {
        switch item {
        case .newGame: return .play
        case .leaderboard: return .browse
        }
    }

    static func barItems(_ pill: BarPill) -> [Item] { items.filter { barPill($0) == pill } }

    /// Where a control is drawn: the header row (phone, iPad, the closed Duo, and the Mac's
    /// window toolbar, which shows the header's words and tints) or the Duo's vertical bar.
    enum Place: Equatable { case header, bar }

    /// A control's colour: New Game the brand's green everywhere. The trophy is gold in the
    /// header (owner 2026-12-01: beside its word "Leaderboard" and the green spade, white
    /// "looks worse than it does in gold") and the plain text colour in the vertical bar's
    /// bottom pill (owner 2026-11-27: it sits there with Players, Admin and the settings, all
    /// white).
    enum Tint: Equatable { case primary, gold, plain }

    static func tint(_ item: Item, in place: Place) -> Tint {
        switch (item, place) {
        case (.newGame, _): return .primary
        case (.leaderboard, .header): return .gold
        case (.leaderboard, .bar): return .plain
        }
    }

    static func title(_ item: Item) -> String {
        switch item {
        case .newGame: return "New Game"
        case .leaderboard: return "Leaderboard"
        }
    }

    static func icon(_ item: Item) -> String {
        switch item {
        case .newGame: return "suit.spade.fill"
        case .leaderboard: return "trophy.fill"
        }
    }

    static func hint(_ item: Item) -> String {
        switch item {
        case .newGame: return "Choose which game to start"
        case .leaderboard: return "Shows the leaderboard and records"
        }
    }

    /// The trophy's identifier (New Game keeps none: the UI tests find it by its label).
    static func identifier(_ item: Item) -> String? {
        switch item {
        case .newGame: return nil
        case .leaderboard: return "mainRoom.leaderboard"
        }
    }

    /// New Game sends (a lobby or a tournament), so it waits for the session; the trophy opens a
    /// sheet, which needs none (as Stats did).
    static func waitsForSession(_ item: Item) -> Bool { item == .newGame }
}

#if os(macOS)
/// The Mac's empty main room (`LobbyListView.macEmptyState`, owner 2026-12-04: the suits and the
/// words "a lot" bigger): a ContentUnavailableView with the four suits, "No Games", one line and
/// New Game's choices behind "New Game…" (with the ellipsis, so a UI test's exact "New Game"
/// still finds the toolbar's alone).
enum MainRoomEmptyState {
    static let title = "No Games"
    static let description = "Create a game or tournament to get started."
    static let action = "New Game\u{2026}"
    /// What VoiceOver reads for the title and the line, as one element (the suits hidden).
    static var spoken: String { "\(title), \(description)" }
    /// Each suit's box (points): well above ContentUnavailableView's own image size (its symbols
    /// draw about 32 pt tall), in step with the large title (the owner asked for "a lot" bigger).
    static let suitSize: CGFloat = 56
    static let suitSpacing: CGFloat = 18
}
#endif

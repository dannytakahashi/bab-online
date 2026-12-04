import Foundation

/// Where a game's results (GameEndView) show, and what stays around them (pure).
///
/// - iOS (`.window`): over the whole window, with the table's controls and the log gone, as since
///   1.0 (the owner's play-again rule of 2026-11-16: the score screen stays exactly as it is, full
///   screen, as long as the person wants).
/// - macOS (`.tablePane`, the Mac native-design audit's item 1, 2026-12-04: "Keep the window intact
///   when a game ends. Today the results card covers the whole window, the chat inspector closes
///   and the toolbar empties, all at the moment people want to type "gg". Instead, show the
///   results over the table area only, the way the draw already does. Keep the chat, the mic and
///   the toolbar."): over the table pane only, as DrawPhaseView, so the window's toolbar (Exit,
///   the chat and log toggle, my mic), its inspector and the menus' Show Game Log stay. What no
///   longer applies goes as it does at the table: Ask a bot and the tutorial's switch follow
///   `GameState.showsAssistBarItem` (never at `.ended`), Exit and Game > Leave Game… become
///   the results' own way out (`exitReturns`, `returnTitle`), and the score leaves the toolbar
///   for the results.
enum GameEndPlacement: Equatable {
    /// Over the whole window (iOS).
    case window
    /// Over the table pane only, the window's chrome kept (the Mac).
    case tablePane

    /// This platform's place.
    static var platform: GameEndPlacement {
        #if os(macOS)
        return .tablePane
        #else
        return .window
        #endif
    }

    /// The results are up: the game ended and its gameEnd applied (GameContainerView's own test
    /// for showing GameEndView).
    static func resultsUp(phase: PhaseKind, hasResults: Bool) -> Bool {
        phase == .ended && hasResults
    }

    /// The table's chrome (the toolbar's or the vertical bar's controls, the Mac's inspector, the
    /// menus' Show Game Log) is up: at the table or its draw (`inGame`), and also under results
    /// laid over the table pane only.
    static func keepsTableChrome(inGame: Bool, resultsUp: Bool, placement: GameEndPlacement = platform) -> Bool {
        inGame || (resultsUp && placement == .tablePane)
    }

    /// The toolbar's Exit and Game > Leave Game… run the results' own primary action (Return to
    /// Lobby, Return to Tournament) under results laid over the table pane, titled after it, so the
    /// way out is reachable by mouse, keyboard and the menu bar under one name (the audit's review,
    /// 2026-12-04). iOS shows no bar Exit under its full-window results.
    static func exitReturns(resultsUp: Bool, placement: GameEndPlacement = platform) -> Bool {
        resultsUp && placement == .tablePane
    }

    /// The results' primary action's name for the menu bar and Exit's tooltip: "Return to
    /// Tournament" at a tournament table (the card's button reads "Join cut for a buck" while the
    /// cut waits: the same returnToTournament), else "Return to Lobby" (play again's lobby, else
    /// the main room, as the card's button).
    static func returnTitle(inTournament: Bool) -> String {
        inTournament ? "Return to Tournament" : "Return to Lobby"
    }
}

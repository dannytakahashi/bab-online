import SwiftUI

/// The Mac's windows besides the main one (plan §3.1): Stats (its two pages switched by a
/// segmented control in its toolbar, 2026-12-04), Admin (a single-instance `Window` with a sidebar:
/// NavigationSplitView, where navigation really is parallel), and Game History (a NavigationStack:
/// list, game, hand). iOS keeps its sheets
/// (MainRoomView, the Settings sheet); the ids and the rules are shared so the main room and the
/// tests read one source.
enum MacWindowID {
    /// The main window (BABOnlineApp's `Window("BAB Online", id: "main")`).
    static let main = "main"
    /// Leaderboard and Records (the trophy; View > Show Stats).
    static let stats = "stats"
    /// The admin panel (admins only; the main room's toolbar shield, the Mac's one entry: the iOS
    /// Settings sheet's row has no counterpart in Settings).
    static let admin = "admin"
    /// My finished games (Settings > Profile's Show Game History; View > Show Game History).
    static let gameHistory = "gameHistory"
    /// Who is online, and find a player (the main room toolbar's "N online"; macOS only, iOS keeps
    /// the Players sheet): `PlayersWindowView`, Views/MainRoom/PlayersWindow+macOS.swift.
    static let players = "players"
}

/// When the Stats and Admin windows stay open.
enum MacAuxWindowRules {
    /// Stats needs a signed-in session (its requests go over the socket): it closes on sign-out.
    /// It stays open in a lobby, a tournament or at a table (looking up a player mid-game).
    static func statsStaysOpen(screen: AppState.Screen) -> Bool {
        screen != .signIn && screen != .register
    }

    /// Game History is mine only: it closes on sign-out (and closing it empties
    /// GameHistoryState), so another account never sees the previous one's games. It stays open in
    /// a lobby, a tournament or at a table, as Stats.
    static func gameHistoryStaysOpen(screen: AppState.Screen) -> Bool {
        screen != .signIn && screen != .register
    }

    /// Admin follows the panel's own life (`AdminState.isPresented`): it closes off the main room,
    /// when the admin flag drops, on a `forbidden` answer and on sign-out, as the iOS sheet does.
    static func adminStaysOpen(isPresented: Bool) -> Bool { isPresented }

    /// The Game History window's smallest size: a hand with three coach rows still shows some tricks.
    static let gameHistoryMinSize = CGSize(width: 520, height: 640)

    /// A Stats tab's symbol (the sidebar's until 2026-12-04; the window's switch is a segmented
    /// control of words now).
    static func symbol(_ tab: StatsTab) -> String {
        switch tab {
        case .leaderboard: return "trophy"
        case .records: return "rosette"
        }
    }

    /// The sidebar's symbol of an admin section.
    static func symbol(_ tab: AdminTab) -> String {
        switch tab {
        case .players: return "person.2"
        case .merge: return "arrow.triangle.merge"
        case .reports: return "exclamationmark.bubble"
        case .admins: return "shield.lefthalf.filled"
        case .audit: return "list.bullet.rectangle"
        }
    }
}

#if os(macOS)
/// The Stats, Admin, Game History and Players scenes (BABOnlineApp adds them after the main window).
/// None opens at launch or is restored at relaunch, and none is listed in the Window menu by
/// itself (Admin is for admins only; Stats has View > Show Stats, Game History View > Show Game
/// History): they open from the main room or Settings > Profile (`openWindow(id:)`).
struct MacAuxWindows: Scene {
    let graph: AppGraph

    var body: some Scene {
        Window("Stats", id: MacWindowID.stats) {
            StatsWindowView()
                .inject(graph)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                .frame(minWidth: 640, minHeight: 480)
                // the app is dark only (ContentView, Settings): in a light Mac, unstyled text (a
                // section header, a footer) was black on Theme.background and the chrome light
                .preferredColorScheme(.dark)
        }
        // every Leaderboard column at its ideal width with the Table's spacing: Avg HSI on screen,
        // no name cut off at the default size (MacStatsWindowTests lays the Table out at it)
        .defaultSize(LeaderboardTableMetrics.defaultWindow)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Window("Admin", id: MacWindowID.admin) {
            AdminWindowView(admin: .shared)
                .inject(graph)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                .frame(minWidth: MacAuxWindowRules.adminMinSize.width, minHeight: MacAuxWindowRules.adminMinSize.height)
                // dark, as above: the merge plan's "Stats that change" headers were black on the
                // dark form in a light Mac (seen 2026-12-04 in the tart guest)
                .preferredColorScheme(.dark)
        }
        // wide enough for the tables' columns at their ideals (AdminTableColumns)
        .defaultSize(MacAuxWindowRules.adminDefaultSize)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Window("Game History", id: MacWindowID.gameHistory) {
            GameHistoryWindowView()
                .inject(graph)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                .frame(minWidth: MacAuxWindowRules.gameHistoryMinSize.width,
                       minHeight: MacAuxWindowRules.gameHistoryMinSize.height)
                .preferredColorScheme(.dark)
        }
        // the game's table at its columns' ideal widths, and a hand's header, dealt hands and 13
        // tricks with no scrolling (GameHistoryPages+macOS); with the coach's rows the tables scroll
        .defaultSize(width: 820, height: 800)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        // the main room's "N online" (owner 2026-12-04: the Players sheet "doesn't feel like native
        // macOS design language"): a window to browse beside the main room, never a modal sheet
        Window(PlayersWindowRules.title, id: MacWindowID.players) {
            PlayersWindowView()
                .inject(graph)
                .frame(minWidth: PlayersWindowRules.minSize.width, minHeight: PlayersWindowRules.minSize.height)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: PlayersWindowRules.defaultSize.width, height: PlayersWindowRules.defaultSize.height)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()
    }
}
#endif

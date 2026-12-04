import SwiftUI

/// The Mac's windows besides the main one (plan §3.1): Stats and Admin, each a single-instance
/// `Window` with a sidebar (NavigationSplitView: the only places where navigation really is
/// parallel). iOS keeps its sheets (MainRoomView); the ids and the rules are shared so the main
/// room and the tests read one source.
enum MacWindowID {
    /// The main window (BABOnlineApp's `Window("BAB Online", id: "main")`).
    static let main = "main"
    /// Leaderboard and Records (the trophy; View > Show Stats).
    static let stats = "stats"
    /// The admin panel (admins only; the main room's toolbar shield, the Mac's one entry: the iOS
    /// Account sheet's row has no counterpart in Settings > Account).
    static let admin = "admin"
}

/// When the Stats and Admin windows stay open.
enum MacAuxWindowRules {
    /// Stats needs a signed-in session (its requests go over the socket): it closes on sign-out.
    /// It stays open in a lobby, a tournament or at a table (looking up a player mid-game).
    static func statsStaysOpen(screen: AppState.Screen) -> Bool {
        screen != .signIn && screen != .register
    }

    /// Admin follows the panel's own life (`AdminState.isPresented`): it closes off the main room,
    /// when the admin flag drops, on a `forbidden` answer and on sign-out, as the iOS sheet does.
    static func adminStaysOpen(isPresented: Bool) -> Bool { isPresented }

    /// The sidebar's symbol of a Stats tab.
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
/// The Stats and Admin scenes (BABOnlineApp adds them after the main window). Neither opens at
/// launch nor is restored at relaunch, and neither is listed in the Window menu by itself (Admin
/// is for admins only; Stats has View > Show Stats): they open from the main room
/// (`openWindow(id:)`).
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
        .defaultSize(width: 860, height: 680)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Window("Admin", id: MacWindowID.admin) {
            AdminWindowView(admin: .shared)
                .inject(graph)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                .frame(minWidth: 760, minHeight: 520)
                // dark, as above: the merge plan's "Stats that change" headers were black on the
                // dark form in a light Mac (seen 2026-12-04 in the tart guest)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 980, height: 720)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()
    }
}
#endif

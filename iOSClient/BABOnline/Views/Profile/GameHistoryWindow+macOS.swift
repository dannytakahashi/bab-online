#if os(macOS)
import SwiftUI
import AppKit

/// Game History in its own window on the Mac (Settings > Account's Show Game History, View >
/// Show Game History): the iOS pages (the list, a game's scorecard, a hand) in a NavigationStack,
/// whose system back button and page titles ("Game History", "Game", "Hand 3 of 13") work in a
/// plain window. iOS pushes the same pages in the Account sheet.
///
/// Mine only: the window closes on sign-out (and with the main window), and closing it empties
/// GameHistoryState, so one account's games never show after a sign-in as another.
struct GameHistoryWindowView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var path: [GameHistoryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            GameHistoryListView(open: { path.append($0) })
                .navigationDestination(for: GameHistoryRoute.self) { route in
                    route.page { path.append($0) }
                }
        }
        .background(Theme.background.ignoresSafeArea())
        #if DEBUG
        // agents' snapshots: `-uiHistoryOpen <gameId>[:<hand>]` opens that game (and hand)
        .onAppear { path = GameHistoryWindowRules.fixturePath() }
        #endif
        .onAppear { if !MacAuxWindowRules.gameHistoryStaysOpen(screen: appState.screen) { close() } }
        .onChange(of: appState.screen) { _, screen in
            if !MacAuxWindowRules.gameHistoryStaysOpen(screen: screen) { close() }
        }
        // a reconnect while it is up: what its old socket never answered is asked again (a
        // publisher, so SocketService's other changes never redraw the window for it)
        .onReceive(SocketService.shared.$isSessionReady.removeDuplicates().dropFirst()) { ready in
            if ready { DispatchQueue.main.async { GameHistoryState.shared.sessionRestored() } }
        }
        // the main window closing quits the app: this window goes with it
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, MacWindowCloseGuard.isMainWindow(window) { close() }
        }
        // nothing kept, nothing waited for (the Account sheet's onDisappear on iOS)
        .onDisappear { GameHistoryState.shared.close() }
    }

    private func close() {
        GameHistoryState.shared.close()
        dismissWindow(id: MacWindowID.gameHistory)
    }
}

#if DEBUG
/// The window's DEBUG launch path (agents' snapshots).
enum GameHistoryWindowRules {
    /// `-uiHistoryOpen fx-1` -> [.game("fx-1")]; `-uiHistoryOpen fx-1:3` -> [.game, .hand(3)].
    static func fixturePath(_ value: String? = UserDefaults.standard.string(forKey: "uiHistoryOpen")) -> [GameHistoryRoute] {
        guard let value, !value.isEmpty else { return [] }
        let parts = value.split(separator: ":").map(String.init)
        var path: [GameHistoryRoute] = [.game(parts[0])]
        if parts.count > 1, let hand = Int(parts[1]) { path.append(.hand(parts[0], hand)) }
        return path
    }
}
#endif
#endif

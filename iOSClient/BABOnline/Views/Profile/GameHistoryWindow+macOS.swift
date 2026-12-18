#if os(macOS)
import SwiftUI
import AppKit

/// Game History in its own window on the Mac (Settings > Profile's Show Game History, View >
/// Show Game History): the pages (the list, a game's scorecard, a hand) in a NavigationStack,
/// whose system back button and page titles ("Game History", "Game", "Hand 3 of 13") work in a
/// plain window, on the window's own background (2026-12-04: the list is a native Table,
/// GameHistoryTable+macOS, the pages' chrome the system's). iOS pushes the same pages in the
/// Settings sheet.
///
/// Mine only: the window closes on sign-out (and with the main window), and closing it empties
/// GameHistoryState, so one account's games never show after a sign-in as another.
struct GameHistoryWindowView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var path: [GameHistoryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            GameHistoryListView(open: { GameHistoryWindowRules.push($0, onto: &path) })
                .navigationDestination(for: GameHistoryRoute.self) { route in
                    route.page { GameHistoryWindowRules.push($0, onto: &path) }
                }
        }
        // every opening starts at a fresh list: the single-instance window keeps this view's
        // state across a close, and the close emptied GameHistoryState (a reopened window sat
        // on "Loading..." for good). The list's own onAppear asks too (GameHistoryListView,
        // macOS: `GameHistoryWindowRules.asks`), so one of the two sends the request, never both.
        .onAppear {
            path = GameHistoryWindowRules.startPath()
            if GameHistoryWindowRules.asks(isOpen: GameHistoryState.shared.isOpen) { GameHistoryState.shared.open() }
        }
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
        // nothing kept, nothing waited for (the Settings sheet's onDisappear on iOS)
        .onDisappear { GameHistoryState.shared.close() }
    }

    private func close() {
        GameHistoryState.shared.close()
        dismissWindow(id: MacWindowID.gameHistory)
    }
}

/// The window's opening rules.
enum GameHistoryWindowRules {
    /// The list asks for its first page whenever GameHistoryState is closed: on the window's
    /// first opening, and on every reopening after its close emptied the state; never on a
    /// return from a game page (the state stays open, the list is kept).
    static func asks(isOpen: Bool) -> Bool { !isOpen }

    /// Pushes `route` unless it is the page on top already: a double click and the Return key can
    /// both reach a table row's open, and the second must not push the same game again.
    static func push(_ route: GameHistoryRoute, onto path: inout [GameHistoryRoute]) {
        guard path.last != route else { return }
        path.append(route)
    }

    /// Each opening starts at the list (DEBUG: `-uiHistoryOpen`'s game and hand).
    static func startPath() -> [GameHistoryRoute] {
        #if DEBUG
        fixturePath()
        #else
        []
        #endif
    }

    #if DEBUG
    /// `-uiHistoryOpen fx-1` -> [.game("fx-1")]; `-uiHistoryOpen fx-1:3` -> [.game, .hand(3)].
    static func fixturePath(_ value: String? = UserDefaults.standard.string(forKey: "uiHistoryOpen")) -> [GameHistoryRoute] {
        guard let value, !value.isEmpty else { return [] }
        let parts = value.split(separator: ":").map(String.init)
        var path: [GameHistoryRoute] = [.game(parts[0])]
        if parts.count > 1, let hand = Int(parts[1]) { path.append(.hand(parts[0], hand)) }
        return path
    }
    #endif
}
#endif

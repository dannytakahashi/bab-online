#if os(macOS)
import SwiftUI

// View > Leaderboard (Cmd-1) / Records (Cmd-2) / Games Counted for the Stats window (the Stats
// screen pass, 2026-12-18): the toolbar's page switch and games pop-up as menu items. The window
// publishes them through `.focusedSceneValue` while it is key; elsewhere they are greyed, never
// hidden.

/// The Stats window's page and games counted, as the menus see them.
struct StatsCommands {
    var tab: Binding<StatsTab>
    var scope: Binding<StatsScope>
}

extension FocusedValues {
    @Entry var babStats: StatsCommands?
}

extension View {
    /// Publishes the Stats window's page and games counted to the View menu.
    func macCommands(stats make: @autoclosure () -> StatsCommands) -> some View {
        focusedSceneValue(\.babStats, make())
    }
}

/// The View menu's Stats items (BABCommands puts them under Show Stats).
struct StatsMenuItems: View {
    let stats: StatsCommands?

    var body: some View {
        ForEach(StatsTab.allCases) { tab in
            Toggle(tab.title, isOn: Binding(get: { stats?.tab.wrappedValue == tab }, set: { _ in stats?.tab.wrappedValue = tab }))
                .keyboardShortcut(StatsTab.menuKey(tab), modifiers: .command)
        }
        .disabled(stats == nil)
        Picker(StatsScope.macMenuTitle, selection: Binding(get: { Self.checkedScope(stats) },
                                                           set: { stats?.scope.wrappedValue = $0 })) {
            ForEach(StatsScope.allCases) { Text($0.macTitle).tag($0) }
        }
        .disabled(stats == nil)
    }

    /// The Games Counted choice the submenu checks: the window's while it is key, else the saved
    /// one (greyed, it still says what the window will show).
    static func checkedScope(_ stats: StatsCommands?, saved: () -> StatsScope = { StatsScope.saved() }) -> StatsScope {
        stats?.scope.wrappedValue ?? saved()
    }
}

extension StatsTab {
    /// The View menu's key for the page: Cmd-1 Leaderboard, Cmd-2 Records (their toolbar order).
    static func menuKey(_ tab: StatsTab) -> KeyEquivalent {
        tab == .leaderboard ? "1" : "2"
    }
}

extension StatsScope {
    /// The pop-up button's and the View menu's name for the choice.
    static let macMenuTitle = "Games Counted"

    /// The Mac's menu words (title case): All Games, Human Games, Bot Games.
    var macTitle: String {
        switch self {
        case .human: return "Human Games"
        case .bots: return "Bot Games"
        case .all: return "All Games"
        }
    }
}
#endif

#if os(macOS)
import SwiftUI
import AppKit

/// The Mac's Stats window (plan §3.1; native since 2026-12-04, owner: "it'd also be nice to have
/// standard macOS parts for leaderboard stats/records too"): the page fills the window on its own
/// background (no felt, no sidebar), the Leaderboard a sortable Table (LeaderboardTable) and Records
/// a grouped Table (RecordsTable). The toolbar holds Leaderboard | Records as the system's
/// segmented control in its centre (`stats.tabs`), and at its trailing end the games counted as a
/// pop-up button (Human Games / Bot Games / All Games, `StatsScope`, `stats.scope`: a setting, so
/// it no longer looks like the page switch) and Refresh (`stats.refresh`, the spinner while a
/// request waits). The View menu has the same choices while this window is key (Leaderboard
/// Cmd-1, Records Cmd-2, Games Counted: `StatsCommands`). The window's title is the page's name alone, no subtitle: a
/// subtitle joins the window's title as the system reads it, and the sheet's rule (and its UI
/// tests, `Fixture.hasStats`) is a window titled by its tab. The tab, the scope and the sort
/// stay on the states as on iOS, so the sheet's choices and the window's are one. It closes on
/// sign-out and with the main window.
struct StatsWindowView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var leaderboardState: LeaderboardState
    @EnvironmentObject var recordsState: RecordsState
    @Environment(\.dismissWindow) private var dismissWindow
    /// The leaderboard's profile inspector (its toggle is this toolbar's).
    @State private var showsProfile = false

    /// The scope both pages show (each state keeps its own copy for its requests), as the sheet's.
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            leaderboardState.select(s)
            recordsState.select(s)
        })
    }

    private var tab: StatsTab { leaderboardState.tab }

    private var isLoading: Bool {
        switch tab {
        case .leaderboard: return leaderboardState.load.isLoading
        case .records: return recordsState.load.isLoading
        }
    }

    var body: some View {
        Group {
            switch tab {
            case .leaderboard: LeaderboardTable(showsProfile: $showsProfile)
            case .records: RecordsTable()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(tab.title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $leaderboardState.tab) {
                    ForEach(StatsTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("stats.tabs")
                .help("The leaderboard, or the records")
            }
            ToolbarItem(placement: .primaryAction) {
                Picker(StatsScope.macMenuTitle, selection: scope) {
                    ForEach(StatsScope.allCases) { Text($0.macTitle).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityIdentifier("stats.scope")
                .help("Which games count: against people, against bots, or all")
            }
            // a gap of its own, as the Admin window's: two controls side by side share one glass capsule
            ToolbarSpacer(.fixed, placement: .primaryAction)
            // the pages have no pull to refresh on the Mac. While a request waits the button shows
            // the spinner in place of its arrow (the Admin window's, Safari's reload)
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await refresh() }
                } label: {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Waiting for the server")
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                }
                .accessibilityIdentifier("stats.refresh")
                .help(isLoading ? "Waiting for the server" : "Refresh \(tab.title.lowercased())")
            }
            // the leaderboard's profile inspector, last (the standard place for an inspector's toggle)
            if tab == .leaderboard {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { MacProfileInspectorToggle(isPresented: $showsProfile) }
            }
        }
        // the Leaderboard's View Profile opens its inspector; this hosts anything else that asks
        .playerProfileHost()
        // View > Show Profile / Hide Profile (Option-Command-I) while this window is key, on the leaderboard
        // View > Leaderboard (Cmd-1) / Records (Cmd-2) / Games Counted while this window is key
        .macCommands(stats: StatsCommands(tab: $leaderboardState.tab, scope: scope))
        .macCommands(inspector: InspectorCommand(isOpen: showsProfile && tab == .leaderboard, enabled: tab == .leaderboard,
                                                 titles: MacProfileInspectorRules.menuTitles, toggle: { showsProfile.toggle() }))
        .onAppear { if !MacAuxWindowRules.statsStaysOpen(screen: appState.screen) { dismissWindow(id: MacWindowID.stats) } }
        .onChange(of: appState.screen) { _, screen in
            if !MacAuxWindowRules.statsStaysOpen(screen: screen) { dismissWindow(id: MacWindowID.stats) }
        }
        // the main window closing quits the app: this window goes with it
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, MacWindowCloseGuard.isMainWindow(window) {
                dismissWindow(id: MacWindowID.stats)
            }
        }
    }

    private func refresh() async {
        switch tab {
        case .leaderboard: await leaderboardState.refresh()
        case .records: await recordsState.refresh()
        }
    }
}
#endif

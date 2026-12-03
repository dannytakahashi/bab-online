#if os(macOS)
import SwiftUI
import AppKit

/// The Mac's Stats window (plan §3.1): Leaderboard and Records in a sidebar, the iOS sheet's
/// own pages in the detail (LeaderboardView, RecordsView: their columns, sort and empty states
/// unchanged), the games counted (Humans / Bots / All, `StatsScope`) in the toolbar. The tab and
/// the scope stay on the states as on iOS, so the sheet's choices and the window's are one.
/// Pull to refresh is the toolbar's Refresh here. It closes on sign-out and with the main window.
struct StatsWindowView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var leaderboardState: LeaderboardState
    @EnvironmentObject var recordsState: RecordsState
    @Environment(\.dismissWindow) private var dismissWindow

    /// The sidebar's selection (a List's is optional; none selected keeps the tab).
    private var tab: Binding<StatsTab?> {
        Binding(get: { leaderboardState.tab }, set: { if let t = $0 { leaderboardState.tab = t } })
    }

    /// The scope both pages show (each state keeps its own copy for its requests), as the sheet's.
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            leaderboardState.select(s)
            recordsState.select(s)
        })
    }

    var body: some View {
        NavigationSplitView {
            List(StatsTab.allCases, selection: tab) { t in
                Label(t.title, systemImage: MacAuxWindowRules.symbol(t))
                    .tag(t)
                    .accessibilityIdentifier("stats.sidebar.\(t.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
            .accessibilityIdentifier("stats.tabs")
        } detail: {
            Group {
                switch leaderboardState.tab {
                case .leaderboard: LeaderboardView()
                case .records: RecordsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            #if DEBUG
            .overlay(alignment: .topLeading) { LeaderboardAvatarProbe.Dot() }
            #endif
            .navigationTitle(leaderboardState.tab.title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Games", selection: scope) {
                        ForEach(StatsScope.allCases) { s in
                            Text(s.title).accessibilityLabel(s.spokenTitle).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("stats.scope")
                    .help("Which games count: against people, against bots, or all")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("stats.refresh")
                    .help("Refresh \(leaderboardState.tab.title.lowercased())")
                }
            }
        }
        // a leaderboard row's avatar opens that player's profile (owner 2026-11-27)
        .playerProfileHost()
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
        switch leaderboardState.tab {
        case .leaderboard: await leaderboardState.refresh()
        case .records: await recordsState.refresh()
        }
    }
}
#endif

import SwiftUI

/// The main room's Stats sheet, opened by the trophy ("Leaderboard"): the web's Leaderboard and
/// Records pages as two tabs of one sheet. The bar holds the page switch, a Leaderboard / Records
/// segmented control in its centre in place of the title (`stats.tabs`; the navigation title stays
/// the tab's name for VoiceOver and the UI tests), and the games counted as a filter menu (Human
/// games / Bot games / All games, `StatsScope`, `stats.scope`: one choice for both tabs, saved on
/// disk). The filter's symbol is filled when the choice is not Human games, and one line over the
/// page then says what is shown, with Change (the same menu). At accessibility sizes the tabs are
/// a row under the bar again (a segmented control in the bar does not grow with the text), with
/// the title back in the bar. Each tab asks the server when it appears and when the scope
/// changes, keeps its last good data on screen while a refresh runs or after one fails, and
/// refreshes on a pull. The close button is the system's (a symbol, so it also sits in the Duo's
/// vertical bar when the system puts the sheet's toolbar there, the filter under it).
struct StatsView: View {
    @EnvironmentObject var leaderboardState: LeaderboardState
    @EnvironmentObject var recordsState: RecordsState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// VoiceOver on the bar's filter: set when Human games takes the "Showing ..." line, and its
    /// Change with it, away.
    @AccessibilityFocusState private var filterFocused: Bool

    /// The scope both tabs show (each state keeps its own copy for its requests).
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            let lineGoes = s == .human && leaderboardState.scope != .human
            leaderboardState.select(s)
            recordsState.select(s)
            // Change may have held VoiceOver's focus: move it to the filter, which now reads
            // "Games counted, Human games", not wherever the system puts it (the sheet's top)
            if lineGoes { DispatchQueue.main.async { filterFocused = true } }
        })
    }

    /// The tabs sit in the bar's centre (standard type sizes); else a row under the bar.
    private var tabsInBar: Bool { StatsLayout.tabsInBar(typeSize) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !tabsInBar {
                    tabs
                        .padding(.horizontal)
                        .padding(.vertical, Theme.Space.s2)
                        .frame(maxWidth: 480)
                }
                if leaderboardState.scope != .human {
                    StatsScopeLine(scope: scope)
                        .padding(.horizontal, Theme.Space.s4)
                        .frame(maxWidth: 1000)
                }
                Group {
                    switch leaderboardState.tab {
                    case .leaderboard: LeaderboardView()
                    case .records: RecordsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            #if DEBUG
            .overlay(alignment: .topLeading) { LeaderboardAvatarProbe.Dot() }
            #endif
            // the tab on screen (review of PR #438: "Stats" was the name the header no longer uses);
            // the bar shows the tabs in its place, and the title view is still a header named
            // for the tab with the segments inside it (the accessibility tree, iPhone 17,
            // 2026-12-18), which the UI tests read too
            .navigationTitle(leaderboardState.tab.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(identifier: "stats.close") { dismiss() } }
                if tabsInBar {
                    ToolbarItem(placement: .principal) { tabs.fixedSize() }
                }
                ToolbarItem(placement: .primaryAction) { StatsScopeMenu(scope: scope).accessibilityFocused($filterFocused) }
            }
        }
        .sensoryFeedback(.selection, trigger: leaderboardState.tab)
        .sensoryFeedback(.selection, trigger: leaderboardState.scope)
        // a leaderboard row's avatar opens that player's profile (owner 2026-11-27)
        .playerProfileHost()
    }

    /// Leaderboard | Records.
    private var tabs: some View {
        Picker("Stats", selection: $leaderboardState.tab) {
            ForEach(StatsTab.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("stats.tabs")
    }
}

/// Where the Stats sheet puts its controls (pure, tested).
enum StatsLayout {
    /// The tabs in the bar's centre at standard type sizes; at accessibility sizes a row under it.
    static func tabsInBar(_ size: DynamicTypeSize) -> Bool { !size.isAccessibilitySize }
}

/// The games counted: the bar's filter menu (Human games / Bot games / All games). Its symbol is
/// filled when the choice is not the default.
struct StatsScopeMenu: View {
    @Binding var scope: StatsScope

    var body: some View {
        Menu {
            StatsScopePicker(scope: $scope)
        } label: {
            Label(StatsScope.menuTitle, systemImage: scope.filterSymbol)
        }
        .tint(scope == .human ? nil : Theme.primary)
        // the choice in the label: a bar button drops a SwiftUI accessibilityValue
        .accessibilityLabel(scope.spokenMenuLabel)
        .accessibilityIdentifier("stats.scope")
    }
}

/// The three choices, as a menu's picker (a checkmark on the chosen one).
struct StatsScopePicker: View {
    @Binding var scope: StatsScope

    var body: some View {
        Picker(StatsScope.menuTitle, selection: $scope) {
            ForEach(StatsScope.allCases) { Text($0.spokenTitle).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

/// Bot games or All games: one line over the page saying so, with Change (the bar's menu).
struct StatsScopeLine: View {
    @Binding var scope: StatsScope

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
            Text(scope.showingLine)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("stats.showing")
            Menu {
                StatsScopePicker(scope: $scope)
            } label: {
                Text("Change")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Change games counted")
            .accessibilityIdentifier("stats.scopeChange")
        }
    }
}

extension StatsScope {
    /// Under an empty Bots or All page: the server counts games with bots from its update on.
    static let botsFromNowNote = "Games with bots count from this update on."

    /// The filter menu's name (VoiceOver's word for the button).
    static let menuTitle = "Games counted"

    /// What VoiceOver reads for the bar's filter: "Games counted, Human games".
    var spokenMenuLabel: String { "\(Self.menuTitle), \(spokenTitle)" }

    /// The filter's symbol: filled when the choice is not Human games.
    var filterSymbol: String {
        self == .human ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
    }

    /// The line over the page when the choice is not Human games ("" for Human games).
    var showingLine: String {
        switch self {
        case .human: return ""
        case .bots: return "Showing bot games"
        case .all: return "Showing all games"
        }
    }
}

// MARK: - Shared states

/// Waiting for the first answer.
struct StatsLoadingView: View {
    let label: String

    var body: some View {
        VStack(spacing: Theme.Space.s3) {
            ProgressView()
                .controlSize(.large)
                .tint(Theme.textSecondary)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.loading")
    }
}

/// A full-page message: nothing yet, or nothing to show (a symbol, a title, a line, an action).
struct StatsMessageView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var identifier: String

    var body: some View {
        VStack(spacing: Theme.Space.s3) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(Theme.textDim)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, Theme.Space.s5)
                        .padding(.vertical, Theme.Space.s2)
                        .frame(minHeight: 44)
                        .background(Theme.buttonBackground)
                        .foregroundStyle(Theme.buttonForeground)
                        .clipShape(Capsule())
                }
                .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                .padding(.top, Theme.Space.s2)
            }
        }
        .padding(Theme.Space.s6)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

extension StatsMessageView {
    /// The first request failed (no data to keep showing).
    static func failure(_ f: StatsFailure, what: String, retry: @escaping () -> Void) -> StatsMessageView {
        f.isRateLimited
            ? StatsMessageView(symbol: "hourglass", title: "Too Many Requests", message: "Please wait a moment, then try again.",
                               actionTitle: "Try Again", action: retry, identifier: "stats.rateLimited")
            : StatsMessageView(symbol: "exclamationmark.triangle", title: "Couldn't Load \(what)", message: f.message,
                               actionTitle: "Try Again", action: retry, identifier: "stats.error")
    }
}

/// A refresh failed while older data stays on screen: one line above it, with a retry.
struct StatsRefreshBanner: View {
    let failure: StatsFailure
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
            Image(systemName: failure.isRateLimited ? "hourglass" : "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            Text(failure.isRateLimited ? "Too many requests. Showing the last update." : "Couldn't refresh: \(failure.message)")
                .font(.footnote)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry", action: retry)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.primary)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, Theme.Space.s3)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.refreshError")
    }
}

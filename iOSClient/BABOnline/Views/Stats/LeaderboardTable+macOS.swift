#if os(macOS)
import SwiftUI

/// The Mac's Leaderboard (2026-12-04; owner: "standard macOS parts for leaderboard stats/records
/// too"): a native Table with the web's columns (rank, the player with their avatar, then the
/// nine stats), every stat header sorting as the iOS sheet's headers do (`LeaderboardComparator`
/// onto `LeaderboardState.sort`, so `LeaderboardSort` stays the only sorter and the sort is kept
/// for the session), resizable columns and the system's alternating rows and selection. The
/// population row sorts by its averages and is never ranked, as on iOS. A row's profile (any
/// player's, mine included, never the population's) opens in the window's profile inspector on the
/// trailing side (MacProfileInspector, 2026-12-04) from a click on the row (owner 2026-12-05; a
/// double click before), the row's context menu (View Profile), a double click or Return, as the
/// avatar tap does on iOS; while open it follows the selection.
/// Loading, failure and empty states are native (`StatsPageState`); a failed refresh keeps the
/// rows with a bar under them.
struct LeaderboardTable: View {
    @EnvironmentObject var state: LeaderboardState
    @EnvironmentObject var authState: AuthState
    /// The profile inspector (the Stats window's toolbar toggle shares it).
    @Binding var showsProfile: Bool

    @State private var selection: LeaderboardEntry.ID?
    /// The selection while the inspector is hidden (`MacProfileInspectorRules.selection`).
    @State private var selectionAside: LeaderboardEntry.ID?

    private typealias M = LeaderboardTableMetrics

    private var sortOrder: Binding<[LeaderboardComparator]> {
        Binding(get: { LeaderboardTableSort.comparators(for: state.sort) },
                set: { state.sort = LeaderboardTableSort.sort(from: $0, keeping: state.sort) })
    }

    var body: some View {
        content
            // a MacTray, as every Mac tray (owner 2026-12-06; MacTray+macOS.swift)
            .macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal) {
                MacProfileInspector(subject: LeaderboardRowMenu.inspected(selection: selection), entry: .leaderboard)
            }
            .onAppear { state.request() }
            .onChange(of: state.scope) { state.request() }
            // a click on a row opens the profile (MacProfileInspectorRules.opensOnSelect); closing
            // it (the toolbar's toggle, View > Hide Profile) sets the selection aside
            .onChange(of: selection) { _, now in
                let subject = LeaderboardRowMenu.inspected(selection: now)
                guard let name = MacProfileInspectorRules.opensOnSelect(subject, isOpen: showsProfile) else { return }
                MacProfileInspectorRules.announceOpening(name, wasOpen: false)
                showsProfile = true
            }
            .onChange(of: showsProfile) { _, open in
                let next = MacProfileInspectorRules.selection(selection, aside: selectionAside, isOpen: open)
                selectionAside = next.aside
                selection = next.selection
            }
    }

    /// A double click, Return or View Profile: that row selected, the inspector open on it.
    private func open(_ id: LeaderboardEntry.ID) {
        selection = id
        if case .player(let name) = LeaderboardRowMenu.inspected(selection: id) {
            MacProfileInspectorRules.announceOpening(name, wasOpen: showsProfile)
        }
        showsProfile = true
    }

    @ViewBuilder
    private var content: some View {
        switch state.load.display {
        case .loading:
            StatsPageLoading(label: "Loading leaderboard")
        case .failed(let f):
            StatsPageFailure(failure: f, what: "Leaderboard") { state.request() }
        case .content:
            if state.entries.isEmpty {
                let words = StatsWindowCopy.empty(state.scope)
                ContentUnavailableView {
                    Label(words.title, systemImage: "chart.bar")
                } description: {
                    Text(words.message)
                        .accessibilityIdentifier("stats.empty")
                }
            } else {
                table(LeaderboardTableRows.rows(state.entries, sort: state.sort))
            }
        }
    }

    private func table(_ rows: [LeaderboardTableRow]) -> some View {
        Table(rows, selection: $selection, sortOrder: sortOrder) {
            TableColumn("#") { row in
                rankCell(row)
            }
            .width(min: M.rank.min, ideal: M.rank.ideal)
            .alignment(.numeric)
            TableColumn("Player") { row in
                playerCell(row)
            }
            .width(min: M.player.min, ideal: M.player.ideal)
            TableColumnForEach(LeaderboardColumn.allCases) { column in
                TableColumn(column.title, sortUsing: LeaderboardComparator(column)) { row in
                    statCell(row, column)
                }
                .width(min: M.stat(column).min, ideal: M.stat(column).ideal)
                .alignment(.numeric)
            }
        }
        .contextMenu(forSelectionType: LeaderboardEntry.ID.self) { ids in
            if let row = LeaderboardRowMenu.row(ids, in: rows), LeaderboardRowMenu.profile(for: row) != nil {
                Button(LeaderboardRowMenu.viewProfile) { open(row.id) }
            }
        } primaryAction: { ids in
            if let row = LeaderboardRowMenu.row(ids, in: rows), LeaderboardRowMenu.profile(for: row) != nil {
                open(row.id)
            }
        }
        .accessibilityIdentifier("leaderboard.list")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let failure = state.load.failure, !state.load.isLoading {
                    StatsRefreshBar(failure: failure) { state.request() }
                }
                Text(LeaderboardColumn.ratingNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .background(.bar)
                    .accessibilityIdentifier("leaderboard.ratingNote")
            }
        }
    }

    // MARK: Cells

    /// "1", "2", "3" in the medal colours (the web's), the rest secondary, "—" for the population row.
    private func rankCell(_ row: LeaderboardTableRow) -> some View {
        Text(LeaderboardTableRows.rankText(row.rank))
            .monospacedDigit()
            .fontWeight(row.rank.map { $0 <= 3 } == true ? .semibold : .regular)
            .foregroundStyle(row.rank.flatMap { Theme.medal(rank: $0) } ?? Color.secondary)
            .accessibilityHidden(true)
    }

    /// The avatar and the name (" (you)" on mine); the population row a group symbol and
    /// "Population". One VoiceOver element with the iOS row's words and a "View Profile" action.
    private func playerCell(_ row: LeaderboardTableRow) -> some View {
        let e = row.entry
        let me = authState.username
        let name = LeaderboardTableRows.shownName(e, me: me)
        return HStack(spacing: 6) {
            if e.isPopulation {
                Image(systemName: "person.3.fill")
                    .font(.system(size: M.avatar * 0.42))
                    .foregroundStyle(.secondary)
                    .frame(width: M.avatar, height: M.avatar)
                    .background(Circle().fill(.quaternary))
            } else {
                AvatarImageView(pictureKey: e.pictureKey, name: e.username)
                    .frame(width: M.avatar, height: M.avatar)
            }
            Text(name)
                .fontWeight(e.isPopulation || LeaderboardTableRows.isMe(e, me: me) ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        // a name the column cuts off can still be read
        .help(e.isPopulation ? "Population average" : e.username)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LeaderboardTableRows.spokenName(row, me: me))
        .accessibilityActions {
            if e.offersProfile {
                Button(LeaderboardRowMenu.viewProfile) { open(row.id) }
            }
        }
        .accessibilityIdentifier("leaderboard.row.\(e.isPopulation ? "population" : e.username)")
    }

    private func statCell(_ row: LeaderboardTableRow, _ column: LeaderboardColumn) -> some View {
        let e = row.entry
        return Text(column.format(e))
            .monospacedDigit()
            .foregroundStyle(e.isPopulation ? .secondary : .primary)
            .lineLimit(1)
            // a rating says what it means under a resting pointer (an empty tooltip shows none)
            .help(column == .rating ? LeaderboardColumn.explain(e, isMe: LeaderboardTableRows.isMe(e, me: authState.username)) ?? "" : "")
            .accessibilityLabel(column.spoken(e))
            .accessibilityIdentifier("leaderboard.cell.\(e.isPopulation ? "population" : e.username).\(column.rawValue)")
    }
}

// MARK: - The pages' shared states

/// Waiting for a page's first answer: the system's spinner and its words.
struct StatsPageLoading: View {
    let label: String

    var body: some View {
        ProgressView {
            Text(label)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.loading")
    }
}

/// A page's first request failed (nothing to keep showing): a ContentUnavailableView with Try Again.
struct StatsPageFailure: View {
    let failure: StatsFailure
    let what: String
    let retry: () -> Void

    var body: some View {
        let words = StatsWindowCopy.failure(failure, what: what)
        ContentUnavailableView {
            Label(words.title, systemImage: words.symbol)
        } description: {
            Text(words.message)
                .accessibilityIdentifier(words.identifier)
        } actions: {
            Button("Try Again", action: retry)
        }
    }
}

/// A refresh failed while the last data stays on screen: a bar under the page, with Retry.
struct StatsRefreshBar: View {
    let failure: StatsFailure
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Label(StatsWindowCopy.refreshFailed(failure),
                      systemImage: failure.isRateLimited ? "hourglass" : "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry", action: retry)
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stats.refreshError")
    }
}

/// A note under a page (the Records' "Games with bots count from this update on.").
struct StatsNoteBar: View {
    let text: String
    let identifier: String

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Label(text, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(text)
                .accessibilityIdentifier(identifier)
        }
        .background(.bar)
    }
}
#endif

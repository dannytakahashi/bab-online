#if os(macOS)
import SwiftUI

/// The Mac's Leaderboard (2026-12-04; owner: "standard macOS parts for leaderboard stats/records
/// too"): a native Table with the web's columns (rank, the player with their avatar, then the
/// eight stats), every stat header sorting as the iOS sheet's headers do (`LeaderboardComparator`
/// onto `LeaderboardState.sort`, so `LeaderboardSort` stays the only sorter and the sort is kept
/// for the session), resizable columns and the system's alternating rows and selection. The
/// population row sorts by its averages and is never ranked, as on iOS. A row's profile (any
/// player's, mine included, never the population's) opens in a popover at the player cell from
/// the row's context menu (View Profile), a double click or Return, as the avatar tap does on iOS.
/// Loading, failure and empty states are native (`StatsPageState`); a failed refresh keeps the
/// rows with a bar under them.
struct LeaderboardTable: View {
    @EnvironmentObject var state: LeaderboardState
    @EnvironmentObject var authState: AuthState

    @State private var selection: LeaderboardEntry.ID?
    @State private var profile: ProfileTarget?

    private typealias M = LeaderboardTableMetrics

    private var sortOrder: Binding<[LeaderboardComparator]> {
        Binding(get: { LeaderboardTableSort.comparators(for: state.sort) },
                set: { state.sort = LeaderboardTableSort.sort(from: $0, keeping: state.sort) })
    }

    var body: some View {
        content
            .onAppear { state.request() }
            .onChange(of: state.scope) { state.request() }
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
            if let name = LeaderboardRowMenu.profile(for: LeaderboardRowMenu.row(ids, in: rows)) {
                Button(LeaderboardRowMenu.viewProfile) { profile = ProfileTarget(username: name) }
            }
        } primaryAction: { ids in
            if let name = LeaderboardRowMenu.profile(for: LeaderboardRowMenu.row(ids, in: rows)) {
                profile = ProfileTarget(username: name)
            }
        }
        .accessibilityIdentifier("leaderboard.list")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let failure = state.load.failure, !state.load.isLoading {
                StatsRefreshBar(failure: failure) { state.request() }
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
    /// "Population". One VoiceOver element with the iOS row's words and a "View Profile" action;
    /// the profile's popover hangs here, pointing at the player.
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
        .profilePopover(item: profileBinding(e), arrowEdge: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LeaderboardTableRows.spokenName(row, me: me))
        .accessibilityActions {
            if e.offersProfile {
                Button(LeaderboardRowMenu.viewProfile) { profile = ProfileTarget(username: e.username) }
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
            .accessibilityLabel("\(column.spokenTitle) \(column.format(e))")
            .accessibilityIdentifier("leaderboard.cell.\(e.isPopulation ? "population" : e.username).\(column.rawValue)")
    }

    /// The popover's item for one row's player cell: only the row whose profile is open shows it.
    private func profileBinding(_ e: LeaderboardEntry) -> Binding<ProfileTarget?> {
        Binding(get: { profile?.username == e.username && e.offersProfile ? profile : nil },
                set: { target in
                    if let target {
                        profile = target
                    } else if profile?.username == e.username {
                        profile = nil
                    }
                })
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

import SwiftUI

/// The Stats sheet's Records tab: the web RecordsPage (All Time, This Year and This Month,
/// each with its game count, highest / lowest score, biggest win and most / least bags; same
/// labels, tones and lines; "No games yet" for an empty period or record). The periods are
/// cards on surface.s1 in an adaptive grid: three across where they fit (the iPad), each card
/// with its own count under its title. Where only one fits (phones, the closed Duo) the three
/// cards stack under one another, each under a header ("All Time", its count opposite) that
/// stays at the top while its card scrolls: a card is taller than a phone's page, so its
/// records always say which period they are (owner 2026-12-19; a period control before). At
/// accessibility sizes the titled cards stack and nothing is pinned. A count the reply does not
/// give (a server from before periodGames: This Year and This Month) is not shown. Under a
/// period's records, its superlatives (additive 2026-11-20) in a "Superlatives" section: each
/// title, its names joined ", " and its detail, rendered generically (a title this build does
/// not know shows the same way); no section when the period has none.
struct RecordsView: View {
    @EnvironmentObject var state: RecordsState
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var cardMinWidth: CGFloat = 230

    var body: some View {
        GeometryReader { geo in
            content(height: geo.size.height, columns: columns(for: geo.size.width))
        }
        .onAppear { state.request() }
        .onChange(of: state.scope) { state.request() }
    }

    @ViewBuilder
    private func content(height: CGFloat, columns: Int) -> some View {
        switch state.load.display {
        case .loading:
            StatsLoadingView(label: "Loading records")
        case .failed(let f):
            ScrollView {
                StatsMessageView.failure(f, what: "Records") { state.request() }
                    .frame(minHeight: height)
            }
            .refreshable { await state.refresh() }
        case .content:
            ScrollView {
                if columns == 1, !typeSize.isAccessibilitySize {
                    stack
                } else {
                    grid(columns: columns)
                }
            }
            .refreshable { await state.refresh() }
            .accessibilityIdentifier("records.list")
        }
    }

    /// Above the periods: the failed refresh's banner and the bots note.
    @ViewBuilder
    private var notices: some View {
        if let failure = state.load.failure, !state.load.isLoading {
            StatsRefreshBanner(failure: failure) { state.request() }
        }
        if state.scope == .bots, state.load.value?.isEmpty == true { botsNote }
    }

    /// One card across: the periods one under another, each header pinned while its card scrolls.
    private var stack: some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            VStack(spacing: Theme.Space.s4) { notices }
                .padding(.horizontal, Theme.Space.s4)
            if let records = state.load.value {
                ForEach(GameRecords.Period.allCases) { period in
                    Section {
                        PeriodCard(period: period, records: records.periods[period], titled: false)
                            .padding(.horizontal, Theme.Space.s4)
                            .padding(.bottom, Theme.Space.s4)
                    } header: {
                        PeriodHeader(period: period, games: records.games(in: period))
                    }
                }
            }
        }
        .padding(.vertical, Theme.Space.s2)
    }

    /// Two or three titled cards across (one at accessibility sizes).
    private func grid(columns: Int) -> some View {
        VStack(spacing: Theme.Space.s4) {
            notices
            if let records = state.load.value {
                // not lazy: every card is in the accessibility tree
                let periods = GameRecords.Period.allCases
                VStack(spacing: Theme.Space.s4) {
                    ForEach(Array(stride(from: 0, to: periods.count, by: columns)), id: \.self) { start in
                        HStack(alignment: .top, spacing: Theme.Space.s4) {
                            ForEach(periods[start..<min(start + columns, periods.count)]) { period in
                                PeriodCard(period: period, records: records.periods[period], games: records.games(in: period))
                            }
                            // a short last row keeps the cards' width
                            ForEach(0..<max(0, start + columns - periods.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
            }
        }
        .padding(Theme.Space.s4)
        .frame(maxWidth: 1000)
        .frame(maxWidth: .infinity)
    }

    /// Bots with no game yet: the server counts games with bots from its update on.
    private var botsNote: some View {
        Text(StatsScope.botsFromNowNote)
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("records.botsNote")
    }

    /// One, two or three cards across: as many as fit at their minimum width.
    private func columns(for width: CGFloat) -> Int {
        let usable = min(width, 1000) - Theme.Space.s4 * 2
        return max(1, min(3, Int((usable + Theme.Space.s4) / (cardMinWidth + Theme.Space.s4))))
    }

}

/// "1,234 games played" / "1 game played" (the web's toLocaleString count in bold).
private struct GamesPlayedLine: View {
    let count: Int

    var body: some View {
        (Text(count.formatted()).bold().foregroundColor(Theme.textPrimary)
            + Text(count == 1 ? " game played" : " games played").foregroundColor(Theme.textSecondary))
            .font(.subheadline)
    }
}

/// A stacked card's header: the period, its game count opposite (under it where both do not
/// fit on a line). The page's own colour behind it: the records scroll away under it.
private struct PeriodHeader: View {
    let period: GameRecords.Period
    let games: Int?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s3) {
                title
                Spacer(minLength: 0)
                count
            }
            VStack(alignment: .leading, spacing: Theme.Space.s1) {
                title
                count
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.s4)
        .padding(.vertical, Theme.Space.s2)
        .background(PinnedHeaderBackground())
    }

    private var title: some View {
        Text(period.title)
            .font(.headline)
            .foregroundStyle(Theme.textPrimary)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("records.title.\(period.rawValue)")
    }

    @ViewBuilder
    private var count: some View {
        if let games {
            GamesPlayedLine(count: games)
                .accessibilityIdentifier("records.count.\(period.rawValue)")
        }
    }
}

/// One period's box (the web's .records-box).
private struct PeriodCard: View {
    let period: GameRecords.Period
    let records: GameRecords.PeriodRecords?
    /// The period's game count (nil: the reply has none for it, none shown).
    var games: Int?
    /// The title over the count inside the card; false where a `PeriodHeader` sits above it.
    var titled = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            if titled {
                VStack(spacing: Theme.Space.s1) {
                    Text(period.title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if let games {
                        GamesPlayedLine(count: games)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("records.count.\(period.rawValue)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                Divider().background(Theme.divider)
            }
            if let records {
                ForEach(RecordRow.rows(records)) { row in
                    RecordEntry(row: row)
                }
                if !records.superlatives.isEmpty {
                    SuperlativesSection(superlatives: records.superlatives)
                }
            } else {
                Text("No games yet")
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(Theme.textDim)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, Theme.Space.s2)
            }
        }
        .padding(Theme.Space.s4)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.divider, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("records.period.\(period.rawValue)")
    }
}

/// A period's superlatives under its records: a divider, the "Superlatives" header, one entry
/// per title in the server's order.
private struct SuperlativesSection: View {
    let superlatives: [GameRecords.Superlative]

    var body: some View {
        Divider().background(Theme.divider)
        Text("Superlatives")
            .font(.headline)
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("records.superlatives")
        ForEach(superlatives) { SuperlativeEntry(superlative: $0) }
    }
}

/// One superlative, styled as a record: the title in gold, the names as the value, the detail
/// under them.
private struct SuperlativeEntry: View {
    let superlative: GameRecords.Superlative

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(superlative.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.gold)
                .fixedSize(horizontal: false, vertical: true)
            Text(superlative.namesLine)
                .font(.body.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !superlative.detail.isEmpty {
                Text(superlative.detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(superlative.spoken)
        .accessibilityIdentifier("records.superlative.\(superlative.id)")
    }
}

/// One record (the web's .record): the label in its tone, the value, the lines under it.
private struct RecordEntry: View {
    let row: RecordRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tone)
            if let value = row.value {
                Text(value)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                    lineText(line)
                }
            } else {
                Text("No games yet")
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityIdentifier("records.\(row.label)")
    }

    private var tone: Color {
        switch row.tone {
        case .success: return Theme.success
        case .danger: return Theme.error
        case .warning: return Theme.warning
        case .neutral: return Theme.textSecondary
        }
    }

    private func lineText(_ line: RecordRow.Line) -> some View {
        let (text, color): (String, Color) = {
            switch line {
            case .plain(let s): return (s, Theme.textSecondary)
            case .winner(let s): return (s, Theme.success)
            case .loser(let s): return (s, Theme.error)
            }
        }()
        return Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

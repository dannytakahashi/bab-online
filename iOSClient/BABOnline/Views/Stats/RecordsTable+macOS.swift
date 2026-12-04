#if os(macOS)
import SwiftUI

/// The Mac's Records (2026-12-04; owner: "standard macOS parts for leaderboard stats/records
/// too"): one native Table in grouped sections, All Time, This Year and This Month (each header
/// with that period's game count), each period's superlatives (Lucky Buck among them, rendered
/// from the reply alone) in a section of their own after its records. Columns: Record (the web's
/// label in its tone, a superlative's title in gold), Holders (the players; a win's winners and
/// losers in green and red) and Value (a win's score under its margin), resizable. The labels,
/// tones and words are the iOS cards' (`RecordRow`, `GameRecords.Superlative`), and each row is
/// one VoiceOver label with the card's words. Loading, failure and the bots note are native.
struct RecordsTable: View {
    @EnvironmentObject var state: RecordsState

    var body: some View {
        content
            .onAppear { state.request() }
            .onChange(of: state.scope) { state.request() }
    }

    @ViewBuilder
    private var content: some View {
        switch state.load.display {
        case .loading:
            StatsPageLoading(label: "Loading records")
        case .failed(let f):
            StatsPageFailure(failure: f, what: "Records") { state.request() }
        case .content:
            if let records = state.load.value {
                table(records)
            }
        }
    }

    private func table(_ records: GameRecords) -> some View {
        Table(of: RecordsTableRow.self) {
            TableColumn("Record") { row in
                titleCell(row)
            }
            .width(min: 140, ideal: 210)
            TableColumn("Holders") { row in
                holdersCell(row)
            }
            .width(min: 140, ideal: 300)
            TableColumn("Value") { row in
                valueCell(row)
            }
            .width(min: 110, ideal: 200)
        } rows: {
            ForEach(RecordsTableRows.sections(records)) { section in
                Section {
                    ForEach(section.rows) { TableRow($0) }
                } header: {
                    header(section)
                }
            }
        }
        .accessibilityIdentifier("records.list")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                // Bots or All with no game yet: the server counts games with bots from its update on
                if state.scope != .human, records.isEmpty {
                    StatsNoteBar(text: StatsScope.botsFromNowNote, identifier: "records.botsNote")
                }
                if let failure = state.load.failure, !state.load.isLoading {
                    StatsRefreshBar(failure: failure) { state.request() }
                }
            }
        }
    }

    // MARK: Cells

    private func header(_ section: RecordsTableSection) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(section.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(section.identifier)
            Spacer(minLength: 12)
            if let games = section.games {
                Text(games)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("records.count.\(section.period.rawValue)")
            }
        }
    }

    /// The record's label in its tone (the web's), a superlative's title in gold, or "No games yet".
    /// The row's one VoiceOver label (the iOS card's words) is here.
    @ViewBuilder
    private func titleCell(_ row: RecordsTableRow) -> some View {
        if row.kind == .noGames {
            Text(row.title)
                .italic()
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(row.identifier)
        } else {
            Text(row.title)
                .fontWeight(.semibold)
                .foregroundStyle(tone(row.kind))
                .lineLimit(1)
                .help(row.title)
                .accessibilityLabel(row.spoken)
                .accessibilityIdentifier(row.identifier)
        }
    }

    private func holdersCell(_ row: RecordsTableRow) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(row.holders.enumerated()), id: \.offset) { _, line in
                Text(RecordsTableRows.text(line))
                    .foregroundStyle(color(line))
                    .lineLimit(1)
            }
        }
        .help(row.holders.map(RecordsTableRows.text).joined(separator: "  "))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func valueCell(_ row: RecordsTableRow) -> some View {
        if row.kind == .noGames {
            EmptyView()
        } else if let value = row.value {
            HStack(spacing: 8) {
                Text(value)
                    .monospacedDigit()
                    .lineLimit(1)
                if let detail = row.detail {
                    Text(detail)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .help([value, row.detail].compactMap { $0 }.joined(separator: "  "))
            .accessibilityHidden(true)
        } else {
            Text(RecordsTableRows.noGames)
                .italic()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    // MARK: Colours (the web's tones: they mean something)

    private func tone(_ kind: RecordsTableRow.Kind) -> Color {
        switch kind {
        case .record(.success): return Theme.success
        case .record(.danger): return Theme.error
        case .record(.warning): return Theme.warning
        case .record(.neutral): return .secondary
        case .superlative: return Theme.gold
        case .noGames: return .secondary
        }
    }

    private func color(_ line: RecordRow.Line) -> Color {
        switch line {
        case .plain: return .primary
        case .winner: return Theme.success
        case .loser: return Theme.error
        }
    }
}
#endif

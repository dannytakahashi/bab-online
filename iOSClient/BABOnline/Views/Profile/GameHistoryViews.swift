import SwiftUI

/// Where the Settings sheet's navigation goes from its "Game History" row (owner 2026-11-28).
enum GameHistoryRoute: Hashable {
    case list
    case game(String)
    /// A hand of a game, by its place in the game's scorecard.
    case hand(String, Int)
}

extension GameHistoryRoute {
    /// The pushed page.
    @ViewBuilder
    func page(open: @escaping (GameHistoryRoute) -> Void) -> some View {
        switch self {
        case .list: GameHistoryListView(open: open)
        #if os(macOS)
        // the Mac's own pages: tables, plain text and toolbar buttons (GameHistoryPages+macOS)
        case .game(let id): GameHistoryGameMacPage(gameId: id) { open(.hand(id, $0)) }
        case .hand(let id, let index): GameHistoryHandMacPage(gameId: id, index: index)
        #else
        case .game(let id): GameHistoryGameView(gameId: id) { open(.hand(id, $0)) }
        case .hand(let id, let index): GameHistoryHandView(gameId: id, index: index)
        #endif
        }
    }
}

// MARK: - The list

/// My finished games, newest first, 20 at a time (the next page when the last row comes on
/// screen, or Show more); a row opens the game. Only games the server kept the plays of
/// (four people at the start, played since the feature), which the empty line says.
struct GameHistoryListView: View {
    /// Pushes a game: on the Mac GameHistoryTable's double click, Return or Open Game; iOS's rows
    /// are NavigationLinks.
    var open: (GameHistoryRoute) -> Void = { _ in }
    @ObservedObject private var history = GameHistoryState.shared
    /// Asked for once per push: coming back from a game keeps the list.
    @State private var opened = false

    var body: some View {
        list
            .navigationTitle("Game History")
            .inlineNavigationTitle()
            #if !os(macOS)
            .accessibilityIdentifier("history.list")
            #endif
            .onAppear {
                #if os(macOS)
                // the Mac's own window (GameHistoryWindow+macOS) outlives this view's state across a
                // close, which empties GameHistoryState: ask whenever the state is closed
                if GameHistoryWindowRules.asks(isOpen: history.isOpen) { history.open() }
                #else
                guard !opened else { return }
                opened = true
                history.open()
                #endif
            }
    }

    /// The Mac: a native Table (GameHistoryTable+macOS: columns, selection, a double click or
    /// Return opens a game, Show More in a bar under it). iOS: the felt-green grouped list.
    @ViewBuilder
    private var list: some View {
        #if os(macOS)
        GameHistoryTable(history: history, open: open)
        #else
        List {
            switch history.phase {
            case .loading:
                GameHistoryLoading()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            case .failed(let line):
                GameHistoryFailure(line: line, id: "history.list") { history.requestList() }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            case .loaded where history.games.isEmpty:
                Text(GameHistoryState.empty)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Space.s5)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("history.empty")
            case .loaded:
                Section {
                    ForEach(history.games) { game in
                        MacPushRow(route: .game(game.gameId), open: open) {
                            GameHistoryRow(row: GameHistory.listRow(game))
                        }
                        .accessibilityIdentifier("history.game.\(game.gameId)")
                        // iOS: the next page when the last row comes on screen; the Mac pages
                        // from the Show more row instead (ListRowShown.swift)
                        .onAppearExceptOnMac {
                            if game.gameId == history.games.last?.gameId { history.requestMore(retry: false) }
                        }
                    }
                }
                .listRowBackground(Theme.surface)
                footer
            }
        }
        .groupedInsetList()
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        if let line = history.moreFailure {
            GameHistoryFailure(line: line, id: "history.more") { history.requestMore() }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else if history.loadingMore {
            GameHistoryLoading()
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else if history.more {
            Button("Show more") { history.requestMore() }
                .foregroundStyle(Theme.primary)
                .frame(maxWidth: .infinity)
                .listRowBackground(Theme.surface)
                .accessibilityIdentifier("history.showMore")
        }
    }
}

/// "Won 312 – 248", the date, and "with Ann · vs Bo & Cy". One VoiceOver element.
private struct GameHistoryRow: View {
    let row: GameHistory.ListRow
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if typeSize.isAccessibilitySize {
                GameHistoryResult(row: row)
                date
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
                    GameHistoryResult(row: row)
                    Spacer(minLength: Theme.Space.s2)
                    date
                }
            }
            Text(row.who)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityHint("Opens the game")
    }

    private var date: some View {
        Text(row.date)
            .font(.footnote)
            .foregroundStyle(Theme.textDim)
    }
}

/// "Won 312 – 248": mine first, each score in its pair's colour, by seat as on the scorecard.
struct GameHistoryResult: View {
    let row: GameHistory.ListRow
    var font: Font = .body

    var body: some View {
        // one Text, so a large size wraps (after the dash) instead of cutting a score
        (Text(row.result.rawValue + " ").foregroundColor(resultColour).bold()
            + Text(GameHistory.scoreText(row.mine)).foregroundColor(Theme.team(row.colours[0])).bold()
            + Text("\u{00A0}\u{2013} ").foregroundColor(HistoryInk.dim)
            + Text(GameHistory.scoreText(row.theirs)).foregroundColor(Theme.team(row.colours[1])).bold())
            .font(font.monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }

    private var resultColour: Color { Self.colour(row.result) }

    /// Won green, Lost red, Tied grey (the Mac's Result column too).
    static func colour(_ result: GameHistory.Result) -> Color {
        switch result {
        case .won: return Theme.success
        case .lost: return Theme.error
        case .tied: return HistoryInk.secondary
        }
    }
}

struct GameHistoryLoading: View {
    var body: some View {
        #if os(macOS)
        // the Mac: the system's spinner in the middle of the page, as the Admin window's tables
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Loading")
            .accessibilityIdentifier("history.loading")
        #else
        HStack(spacing: Theme.Space.s2) {
            ProgressView()
            Text("Loading\u{2026}")
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.s4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("history.loading")
        #endif
    }
}

/// A line and Try again.
struct GameHistoryFailure: View {
    let line: String
    let id: String
    let retry: () -> Void

    var body: some View {
        #if os(macOS)
        // the Mac: the system's empty-state view, its title and symbol from the line
        // (GameHistoryMacCopy.failure), the line itself and a standard Try Again button
        let head = GameHistoryMacCopy.failure(line)
        ContentUnavailableView {
            Label(head.title, systemImage: head.symbol)
        } description: {
            Text(line)
                .accessibilityIdentifier("\(id).failure")
        } actions: {
            Button("Try Again", action: retry)
                .accessibilityIdentifier("\(id).retry")
        }
        .onAppear { A11y.announce(line) }
        #else
        VStack(spacing: Theme.Space.s3) {
            Text(line)
                .font(.subheadline)
                .foregroundStyle(Theme.error)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id).failure")
            Button(action: retry) {
                Text("Try again")
                    .padding(.horizontal, Theme.Space.s4)
                    .frame(minHeight: Theme.hitTarget)
                    .secondaryButtonStyle()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(id).retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.s4)
        .onAppear { A11y.announce(line) }
        #endif
    }
}

#if !os(macOS)
// iOS's game and hand pages (the Mac's: GameHistoryPages+macOS).

// MARK: - A game

/// One game: its result, names and date, then our scorecard seen from my seat, each row opening
/// its hand.
struct GameHistoryGameView: View {
    let gameId: String
    let openHand: (Int) -> Void

    @ObservedObject private var history = GameHistoryState.shared

    var body: some View {
        page
            .historyPageBackground()
            .navigationTitle("Game")
        .inlineNavigationTitle()
        .onAppear { history.openDetail(gameId) }
    }

    @ViewBuilder
    private var page: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Space.s4) {
                if let detail = history.details[gameId] {
                    content(detail)
                } else if let line = history.detailFailures[gameId] {
                    GameHistoryFailure(line: line, id: "history.detail") { history.requestDetail(gameId) }
                } else {
                    GameHistoryLoading()
                }
            }
            .padding(.vertical, Theme.Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func content(_ detail: GameHistory.Detail) -> some View {
        let row = GameHistory.listRow(detail.game)
        let sheet = GameHistory.sheet(detail)
        VStack(alignment: .leading, spacing: 2) {
            GameHistoryResult(row: row, font: .title3)
            Text([row.date, row.who].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                .font(.subheadline)
                .foregroundStyle(HistoryInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.s4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("history.game.header")

        Text("Tap a hand to see every trick.")
            .font(.footnote)
            .foregroundStyle(Theme.textDim)
            .padding(.horizontal, Theme.Space.s4)

        ScorecardTable(model: sheet.model, redeals: sheet.redeals) { r in
            if let i = sheet.index[r.handNo] { openHand(i) }
        }
        .padding(.horizontal, Theme.Space.s2)
        .padding(.vertical, Theme.Space.s2)
        // edge to edge: the closed Duo's page is about 374 pt and the columns need 350 of them
        .background(Theme.surface)

        if let coach = GameHistory.coach(detail) {
            GameHistoryCoachSection(rows: coach, openHand: openHand)
                .padding(.horizontal, Theme.Space.s4)
        }
    }
}

/// My costliest choices of the game and what the Mary bot does there, each row opening its hand.
private struct GameHistoryCoachSection: View {
    let rows: [GameHistory.CoachRow]
    let openHand: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            GameHistoryCoachTitle()
            Text(rows.isEmpty ? GameHistory.coachNone : GameHistory.coachIntro)
                .font(.footnote)
                .foregroundStyle(HistoryInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(rows.isEmpty ? "history.coach.none" : "history.coach.intro")
            if !rows.isEmpty { GameHistoryCoachPanel(rows: rows, openHand: openHand) }
            Text(GameHistory.coachPrivate)
                .font(.footnote)
                .foregroundStyle(HistoryInk.dim)
                .accessibilityIdentifier("history.coach.private")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The coach's rows on a felt card: buttons with a chevron on the game's page, plain on the hand's.
private struct GameHistoryCoachPanel: View {
    let rows: [GameHistory.CoachRow]
    var openHand: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 0) {
                    if row.id != rows.first?.id {
                        Rectangle().fill(HistoryInk.rule).frame(height: 1).padding(.leading, Theme.Space.s3)
                    }
                    if let openHand {
                        Button { openHand(row.hand) } label: {
                            HStack(spacing: Theme.Space.s2) {
                                GameHistoryCoachRow(row: row)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(HistoryInk.dim)
                            }
                            .coachRowInset()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.spoken)
                        .accessibilityHint("Opens the hand")
                        .accessibilityIdentifier("history.coach.\(row.id)")
                    } else {
                        GameHistoryCoachRow(row: row)
                            .coachRowInset()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(row.spoken)
                            .accessibilityIdentifier("history.hand.coach.\(row.id)")
                    }
                }
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
    }
}

// MARK: - A hand

/// One hand: trump and dealer, the four hands as dealt with each bid and the tricks taken, the
/// faults, then a row per trick with a column per seat (my seat first, my partner, then the
/// next in turn and its partner): a mark on the lead, a gold outline on the winner, "bot" on a
/// card a bot played. Wide (the iPad, the open Duo in landscape) the dealt hands stand beside
/// the tricks; at the accessibility sizes each trick is a small list instead of a table row.
struct GameHistoryHandView: View {
    let gameId: String
    @State var index: Int

    @ObservedObject private var history = GameHistoryState.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .footnote) private var numberW: CGFloat = 24
    @ScaledMetric(relativeTo: .caption2) private var ledW: CGFloat = 11

    private var model: GameHistory.HandModel? {
        history.details[gameId].flatMap { GameHistory.hand($0, index: index) }
    }

    /// Two columns from here (points); never at the accessibility sizes.
    static let wide: CGFloat = 640

    var body: some View {
        Group {
            if let m = model {
                ScrollView(.vertical) {
                    page(m)
                        .padding(.horizontal, Theme.Space.s4)
                        .padding(.vertical, Theme.Space.s4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // another hand starts at its top
                .id(index)
                .safeAreaInset(edge: .bottom, spacing: 0) { steppers(m) }
            } else {
                GameHistoryFailure(line: GameHistoryState.detailGone, id: "history.hand") { history.requestDetail(gameId) }
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .historyPageBackground()
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .navigationTitle(model?.place ?? "Hand")
        .inlineNavigationTitle()
    }

    @ViewBuilder
    private func page(_ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            header(m)
            if width >= Self.wide, !typeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: Theme.Space.s4) {
                    VStack(alignment: .leading, spacing: Theme.Space.s3) {
                        dealt(m)
                        faults(m)
                        coach(m)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: Theme.Space.s3) {
                        tricks(m)
                        legend
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                dealt(m)
                faults(m)
                coach(m)
                tricks(m)
                legend
            }
        }
    }

    // MARK: the hand

    private func header(_ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Hand of \(m.size)")
                .font(.title3.bold())
                .foregroundStyle(HistoryInk.primary)
            FlowLayout(spacing: Theme.Space.s3) {
                if let trump = m.trump {
                    HStack(spacing: Theme.Space.s1) {
                        Text("Trump")
                        CardChip(face: trump)
                    }
                }
                if !m.dealer.isEmpty { Text("Dealer \(m.dealer)") }
            }
            .font(.subheadline)
            .foregroundStyle(HistoryInk.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Hand of \(m.size)", m.trump.map { "trump \($0.spoken)" }, m.dealer.isEmpty ? nil : "dealer \(m.dealer)"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("history.hand.header")
    }

    private func dealt(_ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            ForEach(m.players) { p in
                VStack(alignment: .leading, spacing: Theme.Space.s1) {
                    FlowLayout(spacing: Theme.Space.s2) {
                        Text(p.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.team(p.colour))
                        BidChip(cell: p.cell)
                        if p.by != .player { GameHistoryMark(text: p.by == .bot ? "bot" : "time") }
                        Text("took \(p.took)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(HistoryInk.secondary)
                    }
                    FlowLayout(spacing: 3) {
                        ForEach(Array(p.dealt.enumerated()), id: \.offset) { _, f in CardChip(face: f) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(p.spoken)
                .accessibilityIdentifier("history.dealt.\(p.position)")
                #if DEBUG
                .accessibilityValue("\(p.bid)\(p.by == .bot ? "b" : p.by == .timeout ? "t" : "") \(p.took) \(p.dealt.map(\.text).joined(separator: " "))")
                .exposesValueOnMac()
                #endif
            }
        }
        .cardPanel()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func faults(_ m: GameHistory.HandModel) -> some View {
        // by place: two deleted partners at fault alike read the same
        ForEach(Array(m.faults.enumerated()), id: \.offset) { _, f in
            Text(f)
                .font(.footnote)
                .foregroundStyle(Theme.error)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("history.fault")
        }
    }

    @ViewBuilder
    private func coach(_ m: GameHistory.HandModel) -> some View {
        if !m.coach.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                GameHistoryCoachTitle()
                GameHistoryCoachPanel(rows: m.coach)
            }
        }
    }

    @ViewBuilder
    private func tricks(_ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
                ForEach(m.tricks) { t in trick(t) { stackedTrick(t, m) } }
            } else {
                HStack(alignment: .bottom, spacing: 0) {
                    Text("#").foregroundStyle(HistoryInk.dim).frame(width: numberW, alignment: .leading)
                    ForEach(m.players) { p in
                        Text(p.name)
                            .foregroundStyle(Theme.team(p.colour))
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 2)
                            .frame(maxWidth: .infinity)
                    }
                }
                .font(.caption.weight(.semibold))
                .padding(.bottom, Theme.Space.s1)
                .accessibilityHidden(true)
                ForEach(m.tricks) { t in trick(t) { tableTrick(t) } }
            }
        }
        .cardPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.tricks")
    }

    private func trick(_ t: GameHistory.TrickRow, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(HistoryInk.rule).frame(height: 1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t.spoken)
            .accessibilityIdentifier("history.trick.\(t.no)")
            #if DEBUG
            .accessibilityValue(t.cells.map { "\($0.face.text)\($0.led ? "L" : "")\($0.won ? "W" : "")\($0.auto ? "b" : "")" }.joined(separator: " "))
            .exposesValueOnMac()
            #endif
    }

    private func tableTrick(_ t: GameHistory.TrickRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Text("\(t.no)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(HistoryInk.dim)
                    .padding(.top, 3)
                    .frame(width: numberW, alignment: .leading)
                ForEach(t.cells) { c in
                    VStack(spacing: 2) {
                        CardChip(face: c.face, won: c.won)
                            .overlay(alignment: .leading) {
                                // beside the card, so the cards of a column line up
                                if c.led { LedMark().offset(x: -ledW) }
                            }
                        if c.auto { GameHistoryMark(text: "bot") }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if !t.note.isEmpty {
                Text(t.note)
                    .font(.caption)
                    .foregroundStyle(HistoryInk.dim)
                    .padding(.leading, numberW)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 6)
    }

    private func stackedTrick(_ t: GameHistory.TrickRow, _ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            Text("Trick \(t.no)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(HistoryInk.dim)
            ForEach(Array(zip(t.cells, m.players)), id: \.0.id) { c, p in
                FlowLayout(spacing: Theme.Space.s2) {
                    Text(p.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.team(p.colour))
                    HStack(spacing: Theme.Space.s1) {
                        if c.led { LedMark() }
                        CardChip(face: c.face, won: c.won)
                        if c.auto { GameHistoryMark(text: "bot") }
                    }
                }
            }
            if !t.note.isEmpty {
                Text(t.note).font(.footnote).foregroundStyle(HistoryInk.dim)
            }
        }
        .padding(.vertical, Theme.Space.s3)
    }

    private var legend: some View {
        // a mark never on another line than its words
        FlowLayout(spacing: Theme.Space.s2) {
            HStack(spacing: Theme.Space.s1) {
                LedMark()
                Text("led the trick")
            }
            HStack(spacing: Theme.Space.s1) {
                Text("gold").foregroundStyle(Theme.gold).fontWeight(.semibold)
                Text("won it")
            }
            HStack(spacing: Theme.Space.s1) {
                GameHistoryMark(text: "bot")
                Text("a bot played or bid for the player")
            }
            HStack(spacing: Theme.Space.s1) {
                GameHistoryMark(text: "time")
                Text("the bid clock ran out")
            }
        }
        .font(.caption)
        .foregroundStyle(HistoryInk.dim)
        // every row says it in words
        .accessibilityHidden(true)
    }

    // MARK: another hand

    @ViewBuilder
    private func steppers(_ m: GameHistory.HandModel) -> some View {
        // words where both fit, else the two chevrons alone
        ViewThatFits(in: .horizontal) {
            stepperRow(m, words: true)
            stepperRow(m, words: false)
        }
        .padding(.horizontal, Theme.Space.s4)
        .frame(minHeight: Theme.hitTarget)
        .background {
            // under the closed Duo's vertical bar too
            Theme.surface
                .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
                .ignoresSafeArea(edges: [.bottom, .horizontal])
        }
    }

    private func stepperRow(_ m: GameHistory.HandModel, words: Bool) -> some View {
        HStack(spacing: Theme.Space.s4) {
            step(previous: true, words, to: m.index - 1, enabled: m.index > 0)
            Spacer(minLength: 0)
            // which hand, whatever the page's scroll: the closed Duo hides a scrolled page's
            // title, and keeps it hidden over the next hand's unscrolled one
            Text(m.placeShort)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(HistoryInk.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(m.place)
                .accessibilityIdentifier("history.place")
            Spacer(minLength: 0)
            step(previous: false, words, to: m.index + 1, enabled: m.index < m.count - 1)
        }
    }

    @ViewBuilder
    private func step(previous: Bool, _ words: Bool, to next: Int, enabled: Bool) -> some View {
        let title = previous ? "Previous hand" : "Next hand"
        Button {
            index = next
            if let m = model { A11y.announce("Hand of \(m.size), \(m.place)") }
        } label: {
            HStack(spacing: Theme.Space.s1) {
                if previous { Image(systemName: "chevron.left") }
                if words { Text(title).lineLimit(1) }
                if !previous { Image(systemName: "chevron.right") }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(enabled ? Theme.primary : Theme.textDim)
            .frame(minWidth: Theme.hitTarget, minHeight: Theme.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "history.previous" : "history.next")
    }
}

// MARK: - Pieces

/// A card's index and suit mark in the four-colour deck's inks on dark (hearts red, diamonds
/// blue, clubs green, spades and the jokers the text colour: gold is the trick's winner here).
private struct CardChip: View {
    let face: GameHistory.Face
    var won = false
    @ScaledMetric(relativeTo: .footnote) private var minW: CGFloat = 30

    var body: some View {
        HStack(spacing: 1) {
            Text(face.rank).font(face.joker ? .caption2.bold() : .footnote.weight(.semibold).monospacedDigit())
            Text(face.symbol).font(.footnote)
        }
        .lineLimit(1)
        .foregroundStyle(face.joker ? Theme.textPrimary : Theme.suitOnDark(face.suit))
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .frame(minWidth: minW)
        .background(HistoryInk.chip, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(won ? Theme.gold : HistoryInk.rule, lineWidth: won ? 2 : 1))
        .fixedSize()
    }
}

/// "bid 3" in the scorecard's dress (a red pill at fault, a green outline for a bore, both red
/// for a set bore).
private struct BidChip: View {
    let cell: Scorecard.Cell

    var body: some View {
        Text("bid \(cell.bid ?? "\u{2013}")")
            .font(.footnote.monospacedDigit().weight(cell.role == .plain ? .regular : .semibold))
            .foregroundStyle(cell.role == .plain ? Theme.textSecondary : ScorecardCellView.colour(cell.ink))
            .padding(.horizontal, cell.role == .plain ? 0 : 5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 6).fill(cell.role == .fault || cell.role == .boreSet ? Theme.error.opacity(0.18) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(cell.role == .bore ? Theme.primary : cell.role == .boreSet ? Theme.error : .clear, lineWidth: 1.5))
            .fixedSize()
    }
}

/// "bot" / "time": the seat's player did not make this bid or play this card.
private struct GameHistoryMark: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(HistoryInk.dim)
            .padding(.horizontal, 4)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(HistoryInk.rule, lineWidth: 1))
            .fixedSize()
    }
}

/// The card that led the trick.
private struct LedMark: View {
    var body: some View {
        Image(systemName: "arrowtriangle.right.fill")
            .font(.system(.caption2))
            .imageScale(.small)
            .foregroundStyle(HistoryInk.secondary)
    }
}

private extension View {
    /// A coach row's place on its card: at least a touch target tall, all of it tappable.
    func coachRowInset() -> some View {
        padding(.horizontal, Theme.Space.s3)
            .padding(.vertical, Theme.Space.s2)
            .frame(maxWidth: .infinity, minHeight: Theme.hitTarget, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// The dealt hands' and the tricks' panel: a felt surface card.
    @ViewBuilder
    func cardPanel() -> some View {
        padding(Theme.Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
    }

    /// A game's and a hand's page ground: the felt.
    @ViewBuilder
    func historyPageBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }
}
#endif

/// The pages' chrome inks: iOS the felt's text colours, macOS the system's label colours (the
/// Mac's game and hand pages are GameHistoryPages+macOS). Content keeps its own (the pairs'
/// colours, the cards' suit inks, the faults' red, the winner's gold).
private enum HistoryInk {
    #if os(macOS)
    static let primary = Color.primary
    static let secondary = Color.secondary
    static let dim = Color.secondary
    static func suit(_ suit: Suit) -> Color { MacSuitInk.colour(suit) }
    #else
    static let primary = Theme.textPrimary
    static let secondary = Theme.textSecondary
    static let dim = Theme.textDim
    static let rule = Theme.divider
    static let chip = Theme.surfaceLight
    static func suit(_ suit: Suit) -> Color { suit == .joker ? Theme.textPrimary : Theme.suitOnDark(suit) }
    #endif
}

struct GameHistoryCoachTitle: View {
    var body: some View {
        Text(GameHistory.coachTitle)
            .font(.headline)
            .foregroundStyle(HistoryInk.primary)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("history.coach.title")
    }
}

/// Where the choice was, then what I did and what the Mary bot does, with the cost at the end (under
/// them at the accessibility sizes). Whoever places it gives it the row's sentence.
struct GameHistoryCoachRow: View {
    let row: GameHistory.CoachRow
    @Environment(\.dynamicTypeSize) private var typeSize

    #if os(macOS)
    // the Mac's tables' text size
    private static let font = Font.body, placeFont = Font.subheadline
    #else
    private static let font = Font.subheadline, placeFont = Font.footnote
    #endif

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: Theme.Space.s3))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.place)
                    .font(Self.placeFont)
                    .foregroundStyle(HistoryInk.secondary)
                Text(line)
                    .font(Self.font)
                    .foregroundStyle(HistoryInk.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.cost)
                .font(Self.font.weight(.semibold).monospacedDigit())
                .foregroundStyle(HistoryInk.primary)
                .fixedSize()
        }
    }

    /// One text, so it wraps as a sentence; a card in its suit's ink.
    private var line: AttributedString {
        row.line.reduce(into: AttributedString()) { out, piece in
            var part = AttributedString(piece.text)
            switch piece {
            case .words: break
            case .bid: part.inlinePresentationIntent = .stronglyEmphasized
            case .card(let face):
                part.inlinePresentationIntent = .stronglyEmphasized
                part.foregroundColor = HistoryInk.suit(face.suit)
            }
            out += part
        }
    }
}

/// Its views in reading order, wrapping to the width; each line's are centred on it. A view wider
/// than a whole line gets the line (a long name at a large size wraps, never clips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ subviews: Subviews, _ width: CGFloat) -> [Line] {
        var out: [Line] = []
        var line = Line()
        for (i, v) in subviews.enumerated() {
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !line.items.isEmpty, line.width + spacing + size.width > width + 0.5 {
                out.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((i, size))
        }
        if !line.items.isEmpty { out.append(line) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(subviews, proposal.width ?? .infinity)
        return CGSize(width: all.map(\.width).max() ?? 0,
                      height: all.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, all.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (line.height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + spacing
        }
    }
}

/// A row that pushes `route`. iOS: a NavigationLink, as before. macOS (Game History's own
/// window, GameHistoryWindow+macOS): a button that appends to the stack's path, with the link's
/// chevron. A List's NavigationLink stayed selected after the page's Back (a path pop) and a
/// second click on it pushed nothing (seen in the VM, PR4b).
struct MacPushRow<Label: View>: View {
    let route: GameHistoryRoute
    let open: (GameHistoryRoute) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        #if os(macOS)
        Button { open(route) } label: {
            HStack {
                label()
                Spacer(minLength: Theme.Space.s2)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #else
        NavigationLink(value: route) { label() }
        #endif
    }
}

#if os(macOS)
import SwiftUI

// Game History's game and hand pages on the Mac (2026-12-04, the owner: "game history is
// similarly non macOS native style and has to be updated"): system tables, plain system text and
// toolbar buttons instead of the web's scorecard grid, card chips, legend and bottom bar. iOS
// keeps GameHistoryGameView / GameHistoryHandView exactly (GameHistoryRoute.page picks).

// MARK: - A game

/// One game on the Mac: a short summary (result and score, date, partner, the other pair) in
/// plain system text, then a native Table with a row per hand: Hand (size and trump), Dealer, a
/// column per player ("2 → 3", red where the player was at fault) and a column per pair (its
/// running total with the hand's points after it). A deal thrown away is a row that says
/// "Redealt". A click selects; a double click, Return, the row's trailing chevron, the toolbar's
/// Open Hand or the row's context menu opens the hand (GameHistoryOpening).
struct GameHistoryGameMacPage: View {
    let gameId: String
    let openHand: (Int) -> Void

    @ObservedObject private var history = GameHistoryState.shared

    var body: some View {
        page
            .navigationTitle("Game")
            .onAppear { history.openDetail(gameId) }
    }

    @ViewBuilder
    private var page: some View {
        if let detail = history.details[gameId] {
            GameHistorySheetMac(detail: detail, openHand: openHand)
        } else if let line = history.detailFailures[gameId] {
            GameHistoryFailure(line: line, id: "history.detail") { history.requestDetail(gameId) }
        } else {
            GameHistoryLoading()
        }
    }
}

private struct GameHistorySheetMac: View {
    let detail: GameHistory.Detail
    let openHand: (Int) -> Void
    @State private var selection: String?

    var body: some View {
        let row = GameHistory.listRow(detail.game)
        let sheet = GameHistory.sheet(detail)
        let lines = GameHistoryMacPages.sheetLines(sheet)
        VStack(alignment: .leading, spacing: 0) {
            summary(row)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            Divider()
            table(sheet.model, lines)
            if let coach = GameHistory.coach(detail) {
                Divider()
                GameHistoryCoachMac(rows: coach, openHand: openHand)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    // a short window shortens the table, which scrolls
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Lost 167 – 232", then Date / With / Against as label: value lines (Get Info's look).
    private func summary(_ row: GameHistory.ListRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.result.rawValue)
                    .foregroundStyle(GameHistoryResult.colour(row.result))
                Text(GameHistoryMacPages.score(row))
                    .monospacedDigit()
            }
            .font(.title3.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
                ForEach(GameHistoryMacPages.summaryLines(row), id: \.label) { line in
                    GridRow {
                        Text(line.label + ":")
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(line.value)
                            .lineLimit(1)
                            .help(line.value)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("history.game.header")
    }

    private func table(_ model: Scorecard.Model, _ lines: [GameHistoryMacPages.SheetLine]) -> some View {
        Table(lines, selection: $selection) {
            TableColumn("Hand") { (l: GameHistoryMacPages.SheetLine) in handCell(l) }
                .width(min: 44, ideal: 52, max: 70)
            TableColumn("Dealer") { (l: GameHistoryMacPages.SheetLine) in
                Text(l.hand?.dealer ?? "")
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            .width(min: 50, ideal: 80)
            TableColumnForEach(Array(model.players.indices), id: \.self) { i in
                TableColumn(model.players[i].name) { (l: GameHistoryMacPages.SheetLine) in playerCell(l, i) }
                    .width(min: 44, ideal: 62)
                    .alignment(.center)
            }
            TableColumnForEach(Array(model.scoreColumns.indices), id: \.self) { i in
                TableColumn(model.scoreColumns[i].label) { (l: GameHistoryMacPages.SheetLine) in scoreCell(l, i) }
                    .width(min: 60, ideal: 116)
                    .alignment(.numeric)
            }
            // a hand's row opens (a redeal's does not): the chevron says so and opens it
            TableColumn("") { (l: GameHistoryMacPages.SheetLine) in
                if let i = l.index {
                    GameHistoryOpenChevron(opening: .hand, id: "scorecard.open.\(l.handNo)") { openHand(i) }
                }
            }
            .width(GameHistoryOpening.chevronColumn)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let i = GameHistoryMacPages.opening(ids, lines) {
                Button(GameHistoryOpening.hand.title) { openHand(i) }
            }
        } primaryAction: { ids in
            if let i = GameHistoryMacPages.opening(ids, lines) { openHand(i) }
        }
        // Return opens the selected hand (the window pushes a page once, as the list's Return)
        .onKeyPress(.return) {
            guard let id = selection, let i = GameHistoryMacPages.opening([id], lines) else { return .ignored }
            openHand(i)
            return .handled
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                GameHistoryOpenButton(opening: .hand, enabled: selection.flatMap { GameHistoryMacPages.opening([$0], lines) } != nil) {
                    if let id = selection, let i = GameHistoryMacPages.opening([id], lines) { openHand(i) }
                }
            }
        }
        .accessibilityIdentifier("scorecard")
        #if DEBUG
        .macContainerValueProbe("scorecard", GameHistoryMacPages.sheetProbe(lines))
        #endif
    }

    /// "12 ♠" (the suit in its ink, `MacSuitInk`), "8" with no trump; a redeal's size greyed. The row's
    /// VoiceOver sentence and the UI tests' identifier are on this cell (the others are hidden).
    @ViewBuilder
    private func handCell(_ l: GameHistoryMacPages.SheetLine) -> some View {
        if let row = l.hand {
            HStack(spacing: 3) {
                Text("\(row.hand.size)").monospacedDigit()
                if !row.hand.symbol.isEmpty {
                    MacSuitText(text: row.hand.symbol, ink: MacSuitInk.trump(row.hand))
                        .font(row.hand.joker ? .caption.weight(.semibold) : .body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken)
            .accessibilityHint(l.index == nil ? "" : GameHistoryOpening.hand.hint)
            .accessibilityAction(named: GameHistoryOpening.hand.title) { if let i = l.index { openHand(i) } }
            .accessibilityIdentifier("scorecard.row.\(row.handNo)")
            #if DEBUG
            .accessibilityValue(ScorecardTable.probe(row))
            .exposesValueOnMac()
            #endif
        } else if let redeal = l.redeal {
            Text("\(redeal.handSize)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func playerCell(_ l: GameHistoryMacPages.SheetLine, _ i: Int) -> some View {
        if let row = l.hand, row.cells.indices.contains(i) {
            let cell = row.cells[i]
            Text(cell.text)
                .monospacedDigit()
                .foregroundStyle(GameHistoryMacPages.atFault(cell) ? Color.red : Color.primary)
                .help(GameHistoryMacPages.cellHelp(cell))
                .accessibilityHidden(true)
        } else if let redeal = l.redeal, redeal.bids.indices.contains(i) {
            Text(redeal.bids[i])
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func scoreCell(_ l: GameHistoryMacPages.SheetLine, _ i: Int) -> some View {
        if let row = l.hand, let scores = row.scores, scores.indices.contains(i) {
            let s = GameHistoryMacPages.scoreParts(scores[i])
            HStack(spacing: 6) {
                if let delta = s.delta {
                    Text(delta).foregroundStyle(.secondary)
                }
                Text(s.total).fontWeight(.medium)
            }
            .monospacedDigit()
            .accessibilityHidden(true)
        } else if l.redeal != nil, i == 0 {
            Text(GameHistoryMacPages.redealt)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// My costliest choices and what the Mary bot does there, under the game's table: a group box with
/// a row each, a click opening its hand.
private struct GameHistoryCoachMac: View {
    let rows: [GameHistory.CoachRow]
    let openHand: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GameHistoryCoachTitle()
            Text(rows.isEmpty ? GameHistory.coachNone : GameHistory.coachIntro)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(rows.isEmpty ? "history.coach.none" : "history.coach.intro")
            if !rows.isEmpty {
                GameHistoryCoachBox(rows: rows, openHand: openHand)
            }
            Text(GameHistory.coachPrivate)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("history.coach.private")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The coach's rows: buttons with the tables' chevron on the game's page, plain on the hand's.
private struct GameHistoryCoachBox: View {
    let rows: [GameHistory.CoachRow]
    var openHand: ((Int) -> Void)?

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        if row.id != rows.first?.id { Divider() }
                        if let openHand {
                            Button { openHand(row.hand) } label: {
                                HStack(spacing: 8) {
                                    GameHistoryCoachRow(row: row)
                                    Image(systemName: GameHistoryOpening.symbol)
                                        .imageScale(.small)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(GameHistoryOpening.hand.chevronHelp)
                            .accessibilityLabel(row.spoken)
                            .accessibilityHint(GameHistoryOpening.hand.hint)
                            .accessibilityIdentifier("history.coach.\(row.id)")
                        } else {
                            GameHistoryCoachRow(row: row)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(row.spoken)
                                .accessibilityIdentifier("history.hand.coach.\(row.id)")
                        }
                    }
                }
            }
            .padding(4)
        }
    }
}

// MARK: - A hand

/// One hand on the Mac: Previous / Next Hand as a pair of toolbar buttons (Command-Left /
/// Command-Right, disabled at the ends; the window's title says which hand), Cards / Trump /
/// Dealer as label: value lines, the faults in red with the system's warning symbol, the four
/// hands as dealt in a group box (player, bid, took, the cards as text), then a native Table of
/// the tricks with a column per seat in the page's order: cards as "Q♦" (hearts and diamonds
/// red), the winner bold with a checkmark, the leader with a small triangle, a bot's card with a
/// CPU symbol, "Trump broken" in its own column; a footnote names the symbols.
struct GameHistoryHandMacPage: View {
    let gameId: String
    @State var index: Int

    @ObservedObject private var history = GameHistoryState.shared

    private var model: GameHistory.HandModel? {
        history.details[gameId].flatMap { GameHistory.hand($0, index: index) }
    }

    var body: some View {
        Group {
            if let m = model {
                page(m)
            } else {
                GameHistoryFailure(line: GameHistoryState.detailGone, id: "history.hand") { history.requestDetail(gameId) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle(model?.place ?? "Hand")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                step(previous: true)
                step(previous: false)
            }
        }
    }

    private func page(_ m: GameHistory.HandModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(m)
            ForEach(Array(m.faults.enumerated()), id: \.offset) { _, f in
                Label {
                    Text(f)
                } icon: {
                    Image(systemName: GameHistoryMacPages.Symbol.fault)
                        .foregroundStyle(.red)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(f)
                .accessibilityIdentifier("history.fault")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Dealt").font(.headline)
                GroupBox { dealt(m) }
            }
            if !m.coach.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    GameHistoryCoachTitle()
                    GameHistoryCoachBox(rows: m.coach)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Tricks").font(.headline)
                tricks(m)
                footnote(m)
            }
        }
        .padding(20)
        // another hand starts with nothing selected and the tricks at the top
        .id(index)
    }

    /// Cards / Trump / Dealer, labels trailing as in Get Info.
    private func header(_ m: GameHistory.HandModel) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
            GridRow {
                label("Cards")
                Text("\(m.size)").monospacedDigit()
            }
            if let trump = m.trump {
                GridRow {
                    label("Trump")
                    CardText(face: trump)
                }
            }
            if !m.dealer.isEmpty {
                GridRow {
                    label("Dealer")
                    Text(m.dealer)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Hand of \(m.size)", m.trump.map { "trump \($0.spoken)" }, m.dealer.isEmpty ? nil : "dealer \(m.dealer)"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("history.hand.header")
    }

    private func label(_ words: String) -> some View {
        Text(words + ":")
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    /// A row per player: name, bid (red at fault; a CPU or timer symbol where a bot or the bid
    /// clock bid), took, and the cards dealt as text. The row's sentence is on the name.
    private func dealt(_ m: GameHistory.HandModel) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
            GridRow {
                ForEach(GameHistoryMacPages.dealtColumns, id: \.self) { Text($0) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Divider()
            ForEach(m.players) { p in
                GridRow {
                    Text(p.name)
                        .lineLimit(1)
                        .accessibilityLabel(p.spoken)
                        .accessibilityIdentifier("history.dealt.\(p.position)")
                        #if DEBUG
                        .accessibilityValue("\(p.bid)\(p.by == .bot ? "b" : p.by == .timeout ? "t" : "") \(p.took) \(p.dealt.map(\.text).joined(separator: " "))")
                        .exposesValueOnMac()
                        #endif
                    HStack(spacing: 4) {
                        Text(p.bid)
                            .monospacedDigit()
                            .foregroundStyle(GameHistoryMacPages.atFault(p.cell) ? Color.red : Color.primary)
                        if let mark = GameHistoryMacPages.bidMark(p.by) {
                            Image(systemName: mark.symbol)
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                                .help(mark.words)
                        }
                    }
                    .accessibilityHidden(true)
                    Text("\(p.took)")
                        .monospacedDigit()
                        .accessibilityHidden(true)
                    HStack(spacing: 7) {
                        ForEach(Array(p.dealt.enumerated()), id: \.offset) { _, f in CardText(face: f) }
                    }
                    // the cards take the row's slack, so a short hand's columns stay together
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
    }

    private func tricks(_ m: GameHistory.HandModel) -> some View {
        Table(m.tricks) {
            TableColumn("#") { (t: GameHistory.TrickRow) in
                Text("\(t.no)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(t.spoken)
                    .accessibilityIdentifier("history.trick.\(t.no)")
                    #if DEBUG
                    .accessibilityValue(t.cells.map { "\($0.face.text)\($0.led ? "L" : "")\($0.won ? "W" : "")\($0.auto ? "b" : "")" }.joined(separator: " "))
                    .exposesValueOnMac()
                    #endif
            }
            .width(min: 24, ideal: 28, max: 40)
            TableColumnForEach(m.players) { p in
                TableColumn(p.name) { (t: GameHistory.TrickRow) in
                    if let c = t.cells.first(where: { $0.position == p.position }) { TrickCellText(cell: c) }
                }
                .width(min: 56, ideal: 90)
            }
            TableColumn("") { (t: GameHistory.TrickRow) in
                Text(t.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            .width(min: 70, ideal: 100)
        }
        .tableStyle(.bordered(alternatesRowBackgrounds: true))
        .accessibilityIdentifier("history.tricks")
    }

    /// What the symbols mean (only those this hand shows, the leader and the winner always).
    private func footnote(_ m: GameHistory.HandModel) -> some View {
        HStack(spacing: 14) {
            ForEach(GameHistoryMacPages.legend(m), id: \.symbol) { item in
                Label(item.words, systemImage: item.symbol)
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.caption)
        .foregroundStyle(.secondary)
        // every row says it in words
        .accessibilityHidden(true)
    }

    // MARK: another hand

    private func step(previous: Bool) -> some View {
        let m = model
        let to = (m?.index ?? index) + (previous ? -1 : 1)
        let enabled = m.map { GameHistoryMacPages.canStep(previous: previous, index: $0.index, count: $0.count) } ?? false
        let title = GameHistoryMacCopy.stepTitle(previous: previous)
        return Button {
            index = to
            if let m = model { A11y.announce("Hand of \(m.size), \(m.place)") }
        } label: {
            Label(title, systemImage: previous ? "chevron.left" : "chevron.right")
        }
        .keyboardShortcut(previous ? .leftArrow : .rightArrow, modifiers: .command)
        .help(GameHistoryMacCopy.stepHelp(previous: previous))
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "history.previous" : "history.next")
    }
}

/// The four-colour deck (owner 2026-12-18: the Mac's history had stayed red and black) on the
/// Mac's system tables (the window is always dark): diamonds blue and clubs green in the deck's
/// inks on dark, hearts the system red, spades and the jokers the label colour.
enum MacSuitInk {
    static func colour(_ suit: Suit) -> Color {
        switch suit {
        case .hearts: return .red
        case .diamonds, .clubs: return Theme.suitOnDark(suit)
        case .spades, .joker: return .primary
        }
    }

    /// A hand's trump; a turned HI joker is red, as on the scorecard.
    static func trump(_ hand: Scorecard.HandLabel) -> Color {
        guard let suit = hand.suit else { return .primary }
        return hand.hi ? .red : colour(suit)
    }
}

/// A suit or card in its ink; in a selected row under the accent fill, the system's selected text
/// colour (a blue diamond would vanish on it).
private struct MacSuitText: View {
    let text: String
    let ink: Color
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Text(text).foregroundStyle(prominence == .increased ? Color.primary : ink)
    }
}

/// A card as text, in its suit's ink: "Q♦".
private struct CardText: View {
    let face: GameHistory.Face

    var body: some View {
        MacSuitText(text: face.text, ink: MacSuitInk.colour(face.suit))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }
}

/// A trick's card: the leader's triangle before it, the winner bold with a checkmark, a bot's
/// card with a CPU symbol.
private struct TrickCellText: View {
    let cell: GameHistory.TrickCell

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: GameHistoryMacPages.Symbol.led)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .opacity(cell.led ? 1 : 0)
                .help("Led the trick")
            CardText(face: cell.face)
                .fontWeight(cell.won ? .bold : .regular)
            if cell.won {
                Image(systemName: GameHistoryMacPages.Symbol.won)
                    .imageScale(.small)
                    .fontWeight(.semibold)
                    .help("Won the trick")
            }
            if cell.auto {
                Image(systemName: GameHistoryMacPages.Symbol.bot)
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .help("A bot played it")
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Rules and words

/// The Mac pages' rows, words and small rules. Pure, for MacGameHistoryTests.
enum GameHistoryMacPages {
    /// The SF Symbols the hand page draws (the footnote names them).
    enum Symbol {
        static let led = "arrowtriangle.right.fill"
        static let won = "checkmark"
        static let bot = "cpu"
        static let timeout = "timer"
        static let fault = "exclamationmark.triangle.fill"
    }

    /// The word a redeal's row shows (in the first pair's column).
    static let redealt = "Redealt"

    /// The dealt hands' columns.
    static let dealtColumns = ["Player", "Bid", "Took", "Cards"]

    /// A row of the game's table: a hand, or a deal thrown away before it.
    struct SheetLine: Identifiable, Equatable {
        let id: String
        let handNo: Int
        let hand: Scorecard.Row?
        let redeal: Scorecard.Redeal?
        /// The hand page this row opens (`GameHistory.hand(_:index:)`); nil for a redeal.
        let index: Int?
    }

    /// Every hand in play order, each after the deals thrown away before it.
    static func sheetLines(_ sheet: GameHistory.Sheet) -> [SheetLine] {
        sheet.model.rows.flatMap { row -> [SheetLine] in
            let thrown = (sheet.redeals[row.handNo] ?? []).enumerated().map { k, r in
                SheetLine(id: "redeal.\(row.handNo).\(k)", handNo: row.handNo, hand: nil, redeal: r, index: nil)
            }
            return thrown + [SheetLine(id: "hand.\(row.handNo)", handNo: row.handNo, hand: row, redeal: nil, index: sheet.index[row.handNo])]
        }
    }

    /// The hand a double click, Return or Open Hand opens: exactly one hand's row selected.
    static func opening(_ ids: Set<String>, _ lines: [SheetLine]) -> Int? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return lines.first { $0.id == id }?.index
    }

    /// "table hands=13 redeals=3:0,0,0,0" (the UI tests' reading of the game's table).
    static func sheetProbe(_ lines: [SheetLine]) -> String {
        let redeals = lines.compactMap { l in l.redeal.map { "\(l.handNo):\($0.bids.joined(separator: ","))" } }
        return "table hands=\(lines.filter { $0.hand != nil }.count)" + (redeals.isEmpty ? "" : " redeals=" + redeals.joined(separator: ";"))
    }

    /// "167 – 232": mine first, a true minus.
    static func score(_ row: GameHistory.ListRow) -> String {
        "\(GameHistory.scoreText(row.mine)) \u{2013} \(GameHistory.scoreText(row.theirs))"
    }

    /// The summary's lines under the result: Date (when known), With, Against. Names, never a
    /// team's number.
    static func summaryLines(_ row: GameHistory.ListRow) -> [(label: String, value: String)] {
        var out: [(label: String, value: String)] = []
        if !row.date.isEmpty { out.append(("Date", row.date)) }
        out.append(("With", row.partner))
        out.append(("Against", GameHistoryMacCopy.against(row)))
        return out
    }

    /// A pair's score cell: the running total and, after the first hand, the hand's points.
    static func scoreParts(_ s: Scorecard.ScoreCell) -> (total: String, delta: String?) {
        (GameHistory.scoreText(s.total), s.showDelta ? Scorecard.signed(s.delta) : nil)
    }

    /// The only colour of a bid: red where the player was at fault or a bore was set.
    static func atFault(_ cell: Scorecard.Cell) -> Bool { cell.role == .fault || cell.role == .boreSet }

    /// A player cell's tooltip.
    static func cellHelp(_ cell: Scorecard.Cell) -> String {
        guard let bid = cell.bid else { return "" }
        let bidWords = bid.contains("B") ? "Bid \(Scorecard.boreWords(bid))" : "Bid \(bid)"
        let took = cell.took.map { ", took \($0)" } ?? ""
        let end = cell.role == .boreSet ? ", set" : cell.role == .fault ? ", at fault" : ""
        return bidWords + took + end
    }

    /// The symbol and tooltip beside a bid the seat's player did not make.
    static func bidMark(_ by: GameHistory.By) -> (symbol: String, words: String)? {
        switch by {
        case .player: return nil
        case .bot: return (Symbol.bot, "A bot bid for them")
        case .timeout: return (Symbol.timeout, "The bid clock ran out")
        }
    }

    /// The footnote under the tricks: the leader and the winner always, a bot's card or bid and
    /// the bid clock only where this hand has them.
    static func legend(_ m: GameHistory.HandModel) -> [(symbol: String, words: String)] {
        var out: [(symbol: String, words: String)] = [(Symbol.led, "Led the trick"), (Symbol.won, "Won it")]
        if m.players.contains(where: { $0.by == .bot }) || m.tricks.contains(where: { $0.cells.contains(where: \.auto) }) {
            out.append((Symbol.bot, "A bot played or bid for the player"))
        }
        if m.players.contains(where: { $0.by == .timeout }) { out.append((Symbol.timeout, "The bid clock ran out")) }
        return out
    }

    /// Previous Hand from the second hand on, Next Hand up to the last.
    static func canStep(previous: Bool, index: Int, count: Int) -> Bool {
        previous ? index > 0 : index < count - 1
    }
}
#endif

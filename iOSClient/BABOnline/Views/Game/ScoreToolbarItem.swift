import SwiftUI

/// Where the Mac's table shows the score (Mac PR4, plan §3.3 "Score bar"): the window toolbar's
/// principal slot (`ScoreToolbarItem`) instead of the score bar over the felt. Kept on because
/// `MacWindowLayoutTests.testTheScoreBarInTheToolbarSweep` shows the table gains height with no
/// degraded layout in any window size or inspector state (the felt is the score bar's 71 to
/// 109 pt taller, and the zoom grows wherever the height held it). One line to turn it off:
/// `enabled`, and the score bar is back over the felt, as in PR3. iOS never uses it.
enum MacScoreBar {
    /// The switch (macOS).
    static let enabled = true

    /// The score is a toolbar item: on the Mac with the switch on, never on iOS.
    static var inToolbar: Bool {
        #if os(macOS)
        return enabled
        #else
        return false
        #endif
    }
}

/// The score bar's content as the toolbar item shows it (pure over the store: tests render it
/// with any names and scores).
struct ScoreToolbarModel: Equatable {
    /// One side of a team game: its two names, score in its team's colour, bore level, bids
    /// and tricks (the content bar's three lines in two).
    struct Side: Equatable {
        var names: ScoreBarView.SideNames?
        var score: Int
        var team: Int
        var level: String?
        var bids: String?
        var tricks: String
    }

    var mine: Side
    var theirs: Side
    /// Get Your Bid's three players (nil in a team game).
    var solo: [ScoreBarView.SoloColumn]?
    var trump: Card?
    var hand: Int
    var hasScorecard: Bool

    @MainActor
    static func from(_ g: GameState) -> ScoreToolbarModel {
        let myTeam = Positions.getTeamNumber(g.viewPosition)
        let names = ScoreBarView.viewerTeams(position: g.watchedSeat ?? g.position, spectator: g.isPlainSpectator,
                                             usernames: g.players.teamNames)
        let mults = ScoreBarView.sideMults(team1: g.team1Mult, team2: g.team2Mult, myTeam: myTeam)
        return ScoreToolbarModel(
            mine: Side(names: names.team, score: g.teamScore, team: myTeam, level: ScoreBarView.boreLevel(mults.mine),
                       bids: g.teamBids, tricks: ScoreBarView.tricksText(g.teamTricks, of: g.bidTotals?.mine)),
            theirs: Side(names: names.opp, score: g.oppScore, team: 3 - myTeam, level: ScoreBarView.boreLevel(mults.theirs),
                         bids: g.oppBids, tricks: ScoreBarView.tricksText(g.oppTricks, of: g.bidTotals?.theirs)),
            solo: g.isGyb ? ScoreBarView.soloColumns(g) : nil,
            trump: g.trump, hand: g.currentHand, hasScorecard: g.hasScorecard)
    }
}

/// The score in the Mac window's toolbar (principal slot): the store's score as
/// `ScoreToolbarContent`, and the scorecard sheet a click on it opens (as the score bar's tap).
struct ScoreToolbarItem: View {
    @EnvironmentObject var gameState: GameState
    /// The window's width (the item's room is what the toolbar's other items leave).
    let windowWidth: CGFloat
    @State private var showsScorecard = false

    var body: some View {
        ScoreToolbarContent(model: .from(gameState), width: ScoreToolbarContent.width(windowWidth: windowWidth),
                            openScorecard: { showsScorecard = true })
            .sheet(isPresented: $showsScorecard) {
                ScorecardSheet().environmentObject(gameState)
            }
            // the game's end has its own Scorecard tab: the sheet goes with the table
            .onChange(of: gameState.phase) { _, phase in if phase == .ended || phase == .none { showsScorecard = false } }
    }
}

/// The toolbar's score: two lines in `width` points. A team game: my side (names, then score,
/// bore level, bids and tricks), the trump and the hand in the middle, their side; Get Your
/// Bid: the three players and the trump and hand. Names are fitted as the content bar's (both
/// names and the "/" always show); the second line shrinks to 0.75 before it cuts. The content
/// bar's accessibility identifiers, so the tests find the score wherever it is.
struct ScoreToolbarContent: View {
    let model: ScoreToolbarModel
    let width: CGFloat
    var openScorecard: () -> Void = {}

    /// The trump and hand column.
    static let centreWidth: CGFloat = 92
    static let spacing: CGFloat = 12
    /// What the rest of the toolbar takes (points): the window controls, Exit, the window's
    /// title and subtitle, the trailing items (mic, Log / Chat, Ask, the tutorial).
    static let othersWidth: CGFloat = 560
    static let minWidth: CGFloat = 300, maxWidth: CGFloat = 560
    /// The item's tallest (points): two lines inside the toolbar's controls.
    static let maxHeight: CGFloat = 36

    /// The item's room in a window `windowWidth` wide.
    static func width(windowWidth: CGFloat) -> CGFloat {
        min(maxWidth, max(minWidth, windowWidth - othersWidth))
    }

    /// A team side's (or a Get Your Bid player's) column width in `width`.
    static func columnWidth(_ width: CGFloat, columns: Int) -> CGFloat {
        max(60, (width - centreWidth - spacing * CGFloat(columns)) / CGFloat(columns))
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Self.spacing) {
            if let solo = model.solo {
                let w = Self.columnWidth(width, columns: solo.count)
                ForEach(solo, id: \.position) { soloColumn($0, width: w) }
                centre
            } else {
                let w = Self.columnWidth(width, columns: 2)
                side(model.mine, width: w, alignment: .trailing, mine: true)
                centre
                side(model.theirs, width: w, alignment: .leading, mine: false)
            }
        }
        .frame(width: width, height: Self.maxHeight)
        // a toolbar draws a Label as its icon alone: the bids' "2/4" beside the target too
        .labelStyle(.titleAndIcon)
        .contentShape(Rectangle())
        .onTapGesture { if model.hasScorecard { openScorecard() } }
        .help(model.hasScorecard ? "Click for the scorecard" : "")
    }

    private func side(_ s: ScoreToolbarModel.Side, width: CGFloat, alignment: HorizontalAlignment, mine: Bool) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(s.names.map { ScoreBarView.fittedNames($0, width: width, measure: ScoreBarView.captionWidth(typeSize)) } ?? " ")
                .font(.caption2)
                .foregroundColor(Theme.textDim)
                .lineLimit(1)
                .minimumScaleFactor(ScoreBarView.namesMinScale)
                .accessibilityLabel(ScoreBarView.namesAccessibilityLabel(s.names))
                .accessibilityIdentifier(mine ? "scoreBar.teamNames" : "scoreBar.oppNames")
            Self.scoreLine(s, mine: mine)
                .lineLimit(1)
                .minimumScaleFactor(Self.lineMinScale)
        }
        .frame(width: width, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    /// The second line shrinks to this before it cuts (the content bar's bids line's factor).
    static let lineMinScale: CGFloat = 0.75

    /// A side's second line: the score in its team's colour, the bore level, the bids, the tricks.
    static func scoreLine(_ s: ScoreToolbarModel.Side, mine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s1) {
            Text("\(s.score)")
                .font(.title3.bold())
                .foregroundColor(Theme.team(s.team))
                .accessibilityIdentifier(mine ? "scoreBar.teamScore" : "scoreBar.oppScore")
            if let level = s.level {
                Text(level)
                    .font(.caption2.bold())
                    .foregroundColor(Theme.warning)
                    .accessibilityLabel(ScoreBarView.multiplierAccessibilityLabel(level, names: s.names))
                    .accessibilityIdentifier(mine ? "scoreBar.teamMult" : "scoreBar.oppMult")
            }
            if let bids = s.bids {
                ScoreBarView.bidLabel(bids)
                    .font(.caption2)
                    .foregroundColor(Theme.textSecondary)
            }
            Text(s.tricks)
                .font(.caption2)
                .foregroundColor(Theme.textSecondary)
        }
    }

    /// A Get Your Bid player's second line: the score in the seat's colour, "Bid n · Won m".
    static func soloLine(_ c: ScoreBarView.SoloColumn) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s1) {
            Text("\(c.score)")
                .font(.title3.bold())
                .foregroundColor(Theme.team(Positions.colour(c.position, seats: GybRules.seats)))
                .accessibilityIdentifier("scoreBar.seat.\(c.position).score")
            Text(c.line)
                .font(.caption2)
                .foregroundColor(Theme.textSecondary)
        }
    }

    private func soloColumn(_ c: ScoreBarView.SoloColumn, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(c.name.isEmpty ? " " : c.name)
                .font(.caption2.weight(c.mine ? .bold : .regular))
                .foregroundColor(c.mine ? Theme.textPrimary : Theme.textDim)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(ScoreBarView.namesMinScale)
            Self.soloLine(c)
                .lineLimit(1)
                .minimumScaleFactor(Self.lineMinScale)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.spoken)
        .accessibilityIdentifier("scoreBar.seat.\(c.position)")
        #if DEBUG
        .accessibilityValue("\(c.score)")  // as ScoreBarView's column: the fixture UI tests read the score
        .exposesValueOnMac()
        #endif
    }

    private var centre: some View {
        VStack(spacing: 0) {
            if let trump = model.trump {
                HStack(spacing: Theme.Space.s1) {
                    Text("Trump:")
                        .font(.caption2)
                        .foregroundColor(Theme.textDim)
                    Text(ScoreBarView.trumpText(trump))
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(ScoreBarView.trumpColor(trump))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            Text("Hand \(model.hand)\(model.hasScorecard ? " \u{203A}" : "")")
                .font(.caption2)
                .foregroundColor(Theme.textDim)
        }
        .frame(width: Self.centreWidth)
        .modifier(ScorecardEntry(on: model.hasScorecard, open: openScorecard, value: entryValue))
    }

    /// What VoiceOver reads after "Scorecard": the trump and the hand (the content bar's words).
    private var entryValue: String {
        let trump = model.trump.map { "Trump \(ScoreBarView.trumpText($0))" }
        return [trump, "Hand \(model.hand)"].compactMap { $0 }.joined(separator: ", ")
    }
}

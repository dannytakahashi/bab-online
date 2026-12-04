#if os(macOS)
import SwiftUI
import AppKit

/// The score in the Mac window's toolbar (principal slot): the store's score as
/// `ScoreToolbarContent`, and the scorecard a click on it opens: a popover under the item, its
/// arrow on it, that a click outside, Escape or its close button closes (owner 2026-12-04:
/// "it should also be closable by clicking outside of it"; it was a sheet only Escape closed).
struct ScoreToolbarItem: View {
    @EnvironmentObject var gameState: GameState
    /// The window's width (the item's room is what the toolbar's other items leave).
    let windowWidth: CGFloat
    @State private var showsScorecard = false

    var body: some View {
        ScoreToolbarContent(model: .from(gameState), width: ScoreToolbarContent.width(windowWidth: windowWidth),
                            openScorecard: { showsScorecard = true })
            .scorecardPopover(isPresented: $showsScorecard, gameState: gameState)
            // the game's end has its own Scorecard tab: the popover goes with the table
            .onChange(of: gameState.phase) { _, phase in if phase == .ended || phase == .none { showsScorecard = false } }
    }
}

/// The toolbar's score (owner 2026-12-04: "the header design isn't perfect (some misalignment,
/// think you can do better!)"): a scoreboard in the width the toolbar's capsule gives. A team
/// game: each side's score in its team's colour at its end of the capsule, over both lines; its
/// two lines toward the middle (the names; the bore level, bids and tricks); the trump and the
/// hand in the middle. Two lines that run across all the columns on shared baselines (names |
/// trump | names; bids and tricks | hand | bids and tricks), one type size for them (11 pt, the
/// bold score 17 pt), the two sides the mirror of each other about the middle column, which sits
/// at the item's centre. Get Your Bid: the three players (each its score, then its name over
/// "Bid n · Won m"), the trump and hand at the end. Names are fitted as the content bar's (both
/// names and the "/" always show); where the full bids-and-tricks line does not fit both sides
/// at full size, both drop the word "Tricks" (`DetailsForm.compact`), then shrink to 0.75. The
/// content bar's accessibility identifiers, so the tests find the score wherever it is.
struct ScoreToolbarContent: View {
    let model: ScoreToolbarModel
    let width: CGFloat
    var openScorecard: () -> Void = {}

    // MARK: Metrics

    /// The lines' type (the Mac's small system size) and the scores' (bold, digits of one width).
    static let textFont = NSFont.systemFont(ofSize: 11)
    static let strongFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let scoreFont = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .bold)
    /// The trump and hand column in an item `width` wide: 96 pt ("Trump High Joker" whole) from
    /// a 480 pt item, a fifth of a narrower one, at least 72 pt ("Trump 10♠"; a joker's words
    /// shrink there).
    static func centreWidth(_ width: CGFloat) -> CGFloat { min(96, max(72, (width / 5).rounded())) }
    /// Inside each end of the item (the capsule's own padding is outside it).
    static let edge: CGFloat = 6
    /// Between a score and its lines.
    static let scoreGap: CGFloat = 8
    /// Between a side's lines and the middle column.
    static let columnGap: CGFloat = 10
    /// Between the bore level and the bids.
    static let partGap: CGFloat = 6
    /// Between the two lines.
    static let lineGap: CGFloat = 1
    /// What the rest of the toolbar takes (points): the window controls, Exit, the window's
    /// title and subtitle, the trailing items (mic, Log / Chat, Ask, the tutorial).
    static let othersWidth: CGFloat = 560
    static let minWidth: CGFloat = 300, maxWidth: CGFloat = 560
    /// The item's tallest (points): two lines inside the toolbar's controls.
    static let maxHeight: CGFloat = 36
    /// A line shrinks to this before it cuts (the content bar's bids line's factor).
    static let lineMinScale: CGFloat = 0.75

    /// The item's room in a window `windowWidth` wide.
    static func width(windowWidth: CGFloat) -> CGFloat {
        min(maxWidth, max(minWidth, windowWidth - othersWidth))
    }

    /// `string`'s width in `font` (points).
    static func measure(_ string: String, _ font: NSFont = textFont) -> CGFloat {
        ceil((string as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The bids' target symbol's width at the lines' size.
    static let iconWidth: CGFloat = {
        let config = NSImage.SymbolConfiguration(pointSize: textFont.pointSize, weight: .regular)
        return ceil(NSImage(systemSymbolName: "target", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)?.size.width ?? textFont.pointSize * 1.2)
    }()

    /// A score as shown: "172", "-1,240".
    static func scoreText(_ score: Int) -> String { score.formatted(.number) }

    /// A side's tricks without the word: "0/2" (from "Tricks: 0/2").
    static func shortTricks(_ tricks: String) -> String {
        tricks.hasPrefix("Tricks: ") ? String(tricks.dropFirst("Tricks: ".count)) : tricks
    }

    /// The bids-and-tricks line's two forms: "◎ 2/0  Tricks: 0/2", and without the word.
    enum DetailsForm: Equatable { case full, compact }

    /// The bore level shown in the bids themselves: in the compact form, when the bids start
    /// with it ("2B/1": the level is the bid's own word), their "2B" in the level's colour stands
    /// for the separate level.
    static func levelInBids(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> String? {
        guard form == .compact, let level = s.level, let bids = s.bids, bids.hasPrefix(level) else { return nil }
        return level
    }

    /// The separate bore level the line shows (none where the bids carry it).
    static func separateLevel(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> String? {
        levelInBids(s, form: form) == nil ? s.level : nil
    }

    /// The bids and the tricks as one line's words after the target and any level in the bids
    /// ("2/0  Tricks: 0/2", compact "2/0  0/2"; the tricks alone before the bids).
    static func bidsAndTricksWords(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> String {
        let tricks = form == .full ? s.tricks : shortTricks(s.tricks)
        guard let bids = s.bids else { return tricks }
        let rest = levelInBids(s, form: form).map { String(bids.dropFirst($0.count)) } ?? bids
        return "\(rest)  \(tricks)"
    }

    /// The bids and the tricks as one Text, so the line shrinks as one: the target, the bids
    /// (their bore level in its colour in the compact form), the tricks.
    static func bidsAndTricks(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> Text {
        let words = Text(verbatim: bidsAndTricksWords(s, form: form))
        guard s.bids != nil else { return words }
        let level = levelInBids(s, form: form).map {
            Text(verbatim: $0).font(Font(strongFont)).foregroundColor(Theme.warning)
        } ?? Text(verbatim: "")
        return Text(Image(systemName: "target")) + Text(verbatim: " ") + level + words
    }

    /// A side's second line's width at full size.
    static func detailsWidth(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> CGFloat {
        let level = separateLevel(s, form: form).map { measure($0, strongFont) + partGap } ?? 0
        let inBids = levelInBids(s, form: form).map { measure($0, strongFont) } ?? 0
        let bids = s.bids == nil ? 0 : iconWidth + measure(" ")
        return level + bids + inBids + measure(bidsAndTricksWords(s, form: form))
    }

    /// Where a team game's parts go in `width`: each score's slot (the wider score's width, the
    /// same both sides), each side's lines' width, and the form both second lines take.
    struct TeamLayout: Equatable {
        var slot: CGFloat
        var lines: CGFloat
        var form: DetailsForm
    }

    static func teamLayout(_ m: ScoreToolbarModel, width: CGFloat) -> TeamLayout {
        let slot = max(measure(scoreText(m.mine.score), scoreFont), measure(scoreText(m.theirs.score), scoreFont))
        let lines = max(0, (width - centreWidth(width)) / 2 - edge - slot - scoreGap - columnGap)
        let full = max(detailsWidth(m.mine, form: .full), detailsWidth(m.theirs, form: .full))
        return TeamLayout(slot: slot, lines: lines, form: full <= lines ? .full : .compact)
    }

    /// Get Your Bid's: each player's column, score slot (the widest of the three) and lines.
    struct SoloLayout: Equatable {
        var column: CGFloat
        var slot: CGFloat
        var lines: CGFloat
        var compact: Bool
    }

    static func soloLayout(_ solo: [ScoreBarView.SoloColumn], width: CGFloat) -> SoloLayout {
        let n = CGFloat(max(1, solo.count))
        let column = (width - 2 * edge - centreWidth(width)) / n
        let slot = solo.map { measure(scoreText($0.score), scoreFont) }.max() ?? 0
        let lines = max(0, column - slot - scoreGap - columnGap)
        let full = solo.map { measure($0.line) }.max() ?? 0
        return SoloLayout(column: column, slot: slot, lines: lines, compact: full * lineMinScale > lines)
    }

    /// A Get Your Bid player's second line: "Bid 3 · Won 1", or "3 · 1" where that cannot fit.
    static func soloLine(_ c: ScoreBarView.SoloColumn, compact: Bool) -> String {
        compact ? "\(c.bid) \u{00B7} \(c.won)" : c.line
    }

    // MARK: Body

    /// The coordinate space the DEBUG layout probe reports in (`ScoreToolbarProbe`).
    static let space = "scoreToolbar"

    var body: some View {
        Group {
            if let solo = model.solo {
                soloBody(solo)
            } else {
                teamBody
            }
        }
        .frame(width: width, height: Self.maxHeight)
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        .onTapGesture { if model.hasScorecard { openScorecard() } }
        .help(model.hasScorecard ? "Click for the scorecard" : "")
    }

    private var teamBody: some View {
        let l = Self.teamLayout(model, width: width)
        return ZStack {
            VStack(spacing: Self.lineGap) {
                HStack(alignment: .firstTextBaseline, spacing: Self.columnGap) {
                    names(model.mine, width: l.lines, mine: true)
                        .frame(width: l.lines, alignment: .leading)
                        .probe("names.mine")
                    trumpLine.frame(width: Self.centreWidth(width)).probe("trump")
                    names(model.theirs, width: l.lines, mine: false)
                        .frame(width: l.lines, alignment: .trailing)
                        .probe("names.theirs")
                }
                HStack(alignment: .firstTextBaseline, spacing: Self.columnGap) {
                    Self.details(model.mine, form: l.form, mine: true)
                        .frame(width: l.lines, alignment: .leading)
                        .probe("details.mine")
                    handLine.frame(width: Self.centreWidth(width)).probe("hand")
                    Self.details(model.theirs, form: l.form, mine: false)
                        .frame(width: l.lines, alignment: .trailing)
                        .probe("details.theirs")
                }
            }
            HStack(spacing: 0) {
                score(model.mine, mine: true).frame(width: l.slot, alignment: .leading)
                Spacer(minLength: 0)
                score(model.theirs, mine: false).frame(width: l.slot, alignment: .trailing)
            }
            .padding(.horizontal, Self.edge)
            scorecardEntry.frame(width: Self.centreWidth(width))
        }
    }

    private func names(_ s: ScoreToolbarModel.Side, width: CGFloat, mine: Bool) -> some View {
        Text(verbatim: s.names.map { ScoreBarView.fittedNames($0, width: width, measure: { Self.measure($0) }) } ?? " ")
            .font(Font(Self.textFont))
            .foregroundColor(Theme.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(ScoreBarView.namesMinScale)
            .accessibilityLabel(ScoreBarView.namesAccessibilityLabel(s.names))
            .accessibilityIdentifier(mine ? "scoreBar.teamNames" : "scoreBar.oppNames")
    }

    private func score(_ s: ScoreToolbarModel.Side, mine: Bool) -> some View {
        Text(verbatim: Self.scoreText(s.score))
            .font(Font(Self.scoreFont))
            .foregroundColor(Theme.team(s.team))
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier(mine ? "scoreBar.teamScore" : "scoreBar.oppScore")
            .probe(mine ? "score.mine" : "score.theirs")
    }

    /// A side's second line: the bore level, then the bids behind the target and the tricks as
    /// one Text that shrinks as one (its full size's width is `detailsWidth`).
    static func details(_ s: ScoreToolbarModel.Side, form: DetailsForm, mine: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.partGap) {
            if let level = separateLevel(s, form: form) {
                Text(verbatim: level)
                    .font(Font(Self.strongFont))
                    .foregroundColor(Theme.warning)
                    .fixedSize()
                    .accessibilityLabel(ScoreBarView.multiplierAccessibilityLabel(level, names: s.names))
                    .accessibilityIdentifier(mine ? "scoreBar.teamMult" : "scoreBar.oppMult")
            }
            bidsAndTricks(s, form: form)
                .font(Font(Self.textFont))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(Self.lineMinScale)
                .accessibilityLabel([levelInBids(s, form: form).map { ScoreBarView.multiplierAccessibilityLabel($0, names: s.names) },
                                     s.bids.map(ScoreBarView.bidAccessibilityLabel), s.tricks].compactMap { $0 }.joined(separator: ", "))
        }
    }

    /// "Trump 9♣" ("No trump yet" at the draw).
    private var trumpLine: some View {
        Group {
            if let trump = model.trump {
                Text("Trump ").foregroundColor(Theme.textDim)
                    + Text(verbatim: ScoreBarView.trumpText(trump))
                    .font(Font(Self.strongFont)).foregroundColor(ScoreBarView.trumpColor(trump))
            } else {
                Text("No trump yet").foregroundColor(Theme.textDim)
            }
        }
        .font(Font(Self.textFont))
        .lineLimit(1)
        .minimumScaleFactor(Self.lineMinScale)
        .accessibilityHidden(model.hasScorecard)
    }

    /// "Hand 6 ›" (the "›" while a click opens the scorecard).
    private var handLine: some View {
        (Text("Hand ").foregroundColor(Theme.textDim)
            + Text(verbatim: "\(model.hand)").foregroundColor(Theme.textPrimary)
            + Text(verbatim: model.hasScorecard ? " \u{203A}" : "").foregroundColor(Theme.textDim))
            .font(Font(Self.textFont))
            .lineLimit(1)
            .accessibilityHidden(model.hasScorecard)
    }

    /// The middle column as VoiceOver's (and the UI tests') Scorecard button: one element over
    /// both lines, named "Scorecard", its value the trump and the hand.
    private var scorecardEntry: some View {
        Color.clear
            .frame(height: Self.maxHeight)
            .modifier(ScorecardEntry(on: model.hasScorecard, open: openScorecard, value: entryValue))
            .accessibilityHidden(!model.hasScorecard)
    }

    /// What VoiceOver reads after "Scorecard": the trump and the hand (the content bar's words).
    private var entryValue: String {
        let trump = model.trump.map { "Trump \(ScoreBarView.trumpText($0))" }
        return [trump, "Hand \(model.hand)"].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Get Your Bid

    private func soloBody(_ solo: [ScoreBarView.SoloColumn]) -> some View {
        let l = Self.soloLayout(solo, width: width)
        let lead = l.slot + Self.scoreGap
        return ZStack(alignment: .leading) {
            VStack(spacing: Self.lineGap) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(solo, id: \.position) { c in
                        Text(verbatim: c.name.isEmpty ? " " : c.name)
                            .font(Font(c.mine ? Self.strongFont : Self.textFont))
                            .foregroundColor(c.mine ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(ScoreBarView.namesMinScale)
                            .frame(width: l.lines, alignment: .leading)
                            .padding(.leading, lead)
                            .frame(width: l.column, alignment: .leading)
                            .probe("name.\(c.position)")
                    }
                    trumpLine.frame(width: Self.centreWidth(width)).probe("trump")
                }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(solo, id: \.position) { c in
                        Text(verbatim: Self.soloLine(c, compact: l.compact))
                            .font(Font(Self.textFont))
                            .foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(Self.lineMinScale)
                            .frame(width: l.lines, alignment: .leading)
                            .padding(.leading, lead)
                            .frame(width: l.column, alignment: .leading)
                            .probe("line.\(c.position)")
                    }
                    handLine.frame(width: Self.centreWidth(width)).probe("hand")
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(solo, id: \.position) { c in
                    Text(verbatim: Self.scoreText(c.score))
                        .font(Font(Self.scoreFont))
                        .foregroundColor(Theme.team(Positions.colour(c.position, seats: GybRules.seats)))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("scoreBar.seat.\(c.position).score")
                        .probe("score.\(c.position)")
                        .frame(width: l.column, alignment: .leading)
                        .frame(height: Self.maxHeight)
                        .contentShape(Rectangle())
                        // the player's column (score, name, line) as one element
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(c.spoken)
                        .accessibilityIdentifier("scoreBar.seat.\(c.position)")
                        #if DEBUG
                        .accessibilityValue("\(c.score)")  // as ScoreBarView's column: the fixture UI tests read the score
                        .exposesValueOnMac()
                        #endif
                }
                scorecardEntry.frame(width: Self.centreWidth(width))
            }
        }
        .padding(.horizontal, Self.edge)
    }
}

// MARK: - The layout probe (DEBUG): where the parts are, for the render tests

/// Each probed part's frame in the item (`ScoreToolbarContent.space`), and its first text
/// baseline as "<part>.baseline" (a zero-height rect on it): the render tests' measure of the
/// shared baselines and the mirror (ScoreToolbarRenderTests). DEBUG only.
struct ScoreToolbarProbe: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct ScoreToolbarProbeModifier: ViewModifier {
    let id: String

    func body(content: Content) -> some View {
        #if DEBUG
        content
            // a zero-height view on the content's first text baseline: its top is the baseline
            .background(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                Color.clear.frame(width: 0, height: 0)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ScoreToolbarProbe.self,
                                               value: [id + ".baseline": g.frame(in: .named(ScoreToolbarContent.space))])
                    })
            }
            .background(GeometryReader { g in
                Color.clear.preference(key: ScoreToolbarProbe.self, value: [id: g.frame(in: .named(ScoreToolbarContent.space))])
            })
        #else
        content
        #endif
    }
}

private extension View {
    func probe(_ id: String) -> some View { modifier(ScoreToolbarProbeModifier(id: id)) }
}
#endif

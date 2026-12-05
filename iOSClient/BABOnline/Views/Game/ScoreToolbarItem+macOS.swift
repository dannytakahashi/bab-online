#if os(macOS)
import SwiftUI
import AppKit

/// The score in the Mac window's toolbar (principal slot): the store's score as
/// `ScoreToolbarContent`, and the scorecard a click on it opens: a popover under the item, its
/// arrow on it, that a click outside or Escape closes (owner 2026-12-04: "it should also be
/// closable by clicking outside of it"; it was a sheet only Escape closed). A click on the score
/// while the popover is up closes it (the click's mouse-down closes the transient popover, and
/// `MacScorecardPopover.mayOpen` keeps its mouse-up from opening it again).
///
/// Where it sits follows the table pane (`MacScorePlacement`): AppKit centres the principal
/// item in the window, so the item is the score plus clear room after it (`trailingPad`), and
/// the score's centre lands over the felt's while the inspector is open. The toolbar's shared
/// glass would wrap that room too, so the item hides it and the score draws the same capsule
/// of glass round itself. Its tooltip is an AppKit one on the score (`ScoreToolTip`), not
/// SwiftUI's `.help`, which AppKit gives the whole toolbar item: "Click for the scorecard" showed
/// over the empty room above the inspector, where a click does nothing.
struct ScoreToolbarItem: View {
    @EnvironmentObject var gameState: GameState
    /// The score's width and its place (from the window's and the table pane's widths).
    let placement: MacScorePlacement
    @State private var showsScorecard = false

    var body: some View {
        let model = ScoreToolbarModel.from(gameState)
        ScoreToolbarContent(model: model, width: placement.width,
                            openScorecard: { if MacScorecardPopover.mayOpen() { showsScorecard = true } })
            .overlay { ScoreToolTip(text: model.hasScorecard ? "Click for the scorecard" : nil) }
            .glassEffect(.regular, in: .capsule)
            // anchored on the score itself, not the room after it: the arrow stays on the score
            .scorecardPopover(isPresented: $showsScorecard, gameState: gameState)
            // the game's end has its own Scorecard tab: the popover goes with the table
            .onChange(of: gameState.phase) { _, phase in if phase == .ended || phase == .none { showsScorecard = false } }
            .padding(.trailing, placement.trailingPad)
    }
}

/// The toolbar score's tooltip, over the score only: an NSView's own tooltip (its frame the
/// score's), invisible to clicks (they reach the score's tap), where SwiftUI's `.help` in a
/// toolbar item is the whole item's (the room after the score too).
struct ScoreToolTip: NSViewRepresentable {
    let text: String?

    final class TipView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TipView {
        let view = TipView()
        view.toolTip = text
        return view
    }

    func updateNSView(_ view: TipView, context: Context) {
        if view.toolTip != text { view.toolTip = text }
    }
}

/// The toolbar score's width and place (owner 2026-12-04, the chat / log inspector open: "the
/// table and players shift left to center (correct), but the top score bar does not - I think it
/// probably should?"). Pure, over the window's width and the table pane's (the window left of
/// the inspector and its separator; the whole window while it is closed).
///
/// AppKit centres the principal item (the score and `trailingPad`) in the window, so the item
/// reaches as far into the trailing side as the score starts from the leading edge: the score
/// keeps `sideRoom` from BOTH edges, the larger of what the toolbar's leading items take
/// (`leadingItems`) and its trailing items (`trailingItems`). The table shows no title or
/// subtitle in the toolbar (`MacWindowSubtitle.showsTitle`, 2026-12-05), so the leading side is
/// only the window controls and Exit.
///
/// - Its centre is the table pane's, as far as `sideRoom` allows: where the pane's centre is
///   nearer the edge than that it stops there; never right of the window's centre. Closed, the
///   pane is the window: centred in the window.
/// - Its width is the room either side of that centre, in ScoreToolbarContent's 400 to 560 pt
///   (`ScoreToolbarContent.width(room:)`): with the inspector closed exactly the window rule
///   (`windowWidth - othersWidth`, `othersWidth` = 2 x `sideRoom`).
struct MacScorePlacement: Equatable {
    /// The score's width (its forms: ScoreToolbarContent's type sizes and cuts).
    var width: CGFloat
    /// How far left of the window's centre the score's centre is (0 with the inspector closed).
    var shift: CGFloat

    /// The clear room after the score in the principal item.
    var trailingPad: CGFloat { 2 * shift }

    /// What the leading items take from the window's edge at the table, and a margin: the window
    /// controls and Exit end 136 pt in (MacScoreCentreUITests in the tart guest, 2026-12-05, at
    /// 960 to 1400 pt), so 150.
    static let leadingItems: CGFloat = 150
    /// What the trailing items take from the window's other edge, and a margin: Chat, Ask and the
    /// tutorial's switch start 127 pt in, 198 pt with my mic's pull-down (75 pt wide, while voice
    /// runs) before them (measured as above), so 210. The widest set is reserved always, so the
    /// score never moves or narrows when voice starts or stops.
    static let trailingItems: CGFloat = 210
    /// Where the score may start from either edge of the window (the item is centred, so the
    /// room after the score reaches as far into the trailing side as the score starts).
    static let sideRoom: CGFloat = max(leadingItems, trailingItems)

    static func of(windowWidth: CGFloat, tablePaneWidth: CGFloat) -> MacScorePlacement {
        let window = max(0, windowWidth)
        let pane = min(max(0, tablePaneWidth), window)
        let width = ScoreToolbarContent.width(room: 2 * (pane / 2 - sideRoom))
        let centre = min(window / 2, max(pane / 2, sideRoom + width / 2))
        return MacScorePlacement(width: width, shift: max(0, window / 2 - centre))
    }

    /// With the inspector open or not, in a window whose content (below the toolbar) is `content`.
    static func of(content: CGSize, inspectorOpen: Bool) -> MacScorePlacement {
        of(windowWidth: content.width, tablePaneWidth: MacInspectorState.tablePane(content: content, open: inspectorOpen).width)
    }
}

/// The toolbar's score (owner 2026-12-04: "the header design isn't perfect (some misalignment,
/// think you can do better!)"): a scoreboard in the width the toolbar's capsule gives. A team
/// game: each side's score in its team's colour at its end of the capsule, over both lines,
/// right-aligned on the left and left-aligned on the right so each sits `scoreGap` from its own
/// lines whatever the two scores' widths; its two lines toward the middle (the names; the bids
/// and tricks, the bore level in them or beside the score); the trump and the hand in the
/// middle. Two lines across all the columns on shared baselines (names | trump | names; bids
/// and tricks | hand | bids and tricks) in ONE type size for the whole item (`TypeScale`: the
/// largest of 13, 12 and 11 pt at which every part fits whole, the score 6 pt larger), never a
/// per-side shrink: the two sides are each other's mirror about the middle column, which sits
/// at the item's centre. Where nothing fits whole at 11 pt (long names, a narrow window), 11 pt
/// with each name cut at its end (both names and the "/" always show, a bot's 🤖 kept while
/// three letters fit behind it), then the bids-and-tricks line without the word "Tricks"
/// (`DetailsForm.compact`), then 10 pt. Get Your Bid: the three players (each its score, then
/// its name over "Bid 3 · Won 1"), the trump and hand at the end. The content bar's
/// accessibility identifiers, so the tests find the score wherever it is.
struct ScoreToolbarContent: View {
    let model: ScoreToolbarModel
    let width: CGFloat
    var openScorecard: () -> Void = {}

    // MARK: Type

    /// The item's one type scale: the lines' text (the system font at `size`), its emphasis
    /// (semibold: the trump card, the bore level, my name in Get Your Bid) and the scores (bold,
    /// digits of one width, `size` + 6). Measured with the NSFonts the views draw.
    struct TypeScale: Equatable {
        let size: CGFloat

        var text: NSFont { .systemFont(ofSize: size) }
        var strong: NSFont { .systemFont(ofSize: size, weight: .semibold) }
        var score: NSFont { .monospacedDigitSystemFont(ofSize: size + 6, weight: .bold) }

        /// `string`'s width in the lines' text (or its emphasis).
        func measure(_ string: String, strong: Bool = false) -> CGFloat {
            ScoreToolbarContent.measure(string, strong ? self.strong : text)
        }

        /// The bids' target symbol's width.
        var iconWidth: CGFloat {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            return ceil(NSImage(systemSymbolName: "target", accessibilityDescription: nil)?
                .withSymbolConfiguration(config)?.size.width ?? size * 1.2)
        }

        /// "Trump 9♣" ("No trump yet" with none) at this size.
        func trumpWidth(_ trump: Card?) -> CGFloat {
            trump.map { measure("Trump ") + measure(ScoreBarView.trumpText($0), strong: true) } ?? measure("No trump yet")
        }

        /// The trump and hand column: the widest of every suit's trump ("Trump 10♠"), "No trump
        /// yet", "Hand 13 ›" and this trump, so the middle never shrinks or cuts and its width
        /// changes only for a joker (the sides' texts stay put at their columns' outer edges).
        func centre(trump: Card?) -> CGFloat {
            ceil(max(measure("Trump ") + measure("10\u{2660}", strong: true), measure("No trump yet"),
                     measure("Hand 13 \u{203A}"), trumpWidth(trump))) + 2
        }
    }

    /// The sizes the item tries, largest first, for everything whole (the Mac's system size,
    /// then its small sizes).
    static let sizes: [CGFloat] = [13, 12, 11]
    /// Where nothing fits whole: names cut at `cutSize`, then the compact line, then `minSize`.
    static let cutSize: CGFloat = 11
    static let minSize: CGFloat = 10

    // MARK: Metrics

    /// Inside each end of the item (the capsule's own padding is outside it).
    static let edge: CGFloat = 4
    /// Between a score and its lines.
    static let scoreGap: CGFloat = 8
    /// Between a side's lines and the middle column (Get Your Bid: and the next player's score).
    static let columnGap: CGFloat = 8
    /// Between the bore level and the bids (where the bids do not carry it).
    static let partGap: CGFloat = 5
    /// Between the two lines.
    static let lineGap: CGFloat = 0
    /// What the rest of the toolbar takes (points), as much on each side so the score stays
    /// centred: `MacScorePlacement.sideRoom` on each (the larger of the leading items, the window
    /// controls and Exit, and the trailing ones, the mic, Chat, Ask and the tutorial). It was 560,
    /// then 600 while the table's toolbar showed the window's title and subtitle (AppKit kept them
    /// at least 160 pt, 296 pt for the leading side in all); the table hides them since 2026-12-05.
    static let othersWidth: CGFloat = 2 * MacScorePlacement.sideRoom
    /// The item's narrowest (the worst names and scores still fit, MacTableSizesTests) and widest.
    /// With the inspector open in a small window the narrowest has no room to be centred over the
    /// pane: it keeps `MacScorePlacement.sideRoom` from the edge, right of the pane's centre.
    static let minWidth: CGFloat = 400, maxWidth: CGFloat = 560
    /// The item's tallest (points): two lines inside the toolbar's controls.
    static let maxHeight: CGFloat = 36

    /// The item's room in a window `windowWidth` wide (the inspector closed).
    static func width(windowWidth: CGFloat) -> CGFloat {
        width(room: windowWidth - othersWidth)
    }

    /// The item's width where the toolbar leaves it `room` (MacScorePlacement).
    static func width(room: CGFloat) -> CGFloat {
        min(maxWidth, max(minWidth, room))
    }

    /// `string`'s width in `font` (points).
    static func measure(_ string: String, _ font: NSFont) -> CGFloat {
        string.isEmpty ? 0 : ceil((string as NSString).size(withAttributes: [.font: font]).width)
    }

    /// A score as shown: "172", "-1,240".
    static func scoreText(_ score: Int) -> String { score.formatted(.number) }

    // MARK: Names

    static let botPrefix = "\u{1F916} "
    /// Letters a cut bot's name keeps behind its 🤖 (else the 🤖 goes, for the letters).
    static let botMinLetters = 3

    /// A side's names in `width` at full size: the whole pair where it fits, else each name cut
    /// at its end into its share of the line (one that fits in half the line keeps all of it,
    /// the other the rest), so both names and the "/" always show.
    static func fittedNames(_ names: ScoreBarView.SideNames, width: CGFloat, measure: (String) -> CGFloat) -> String {
        let budget = max(0, width - 1)
        if measure(names.joined) <= budget { return names.joined }
        let room = max(0, budget - measure(names.separator))
        let wa = measure(names.first), wb = measure(names.second)
        let (ra, rb): (CGFloat, CGFloat) = wa <= room / 2 ? (wa, room - wa)
            : wb <= room / 2 ? (room - wb, wb)
            : (room / 2, room / 2)
        return cutName(names.first, to: ra, measure: measure) + names.separator + cutName(names.second, to: rb, measure: measure)
    }

    /// `name` whole if it fits `width`, else its longest start that fits with "…": a bot keeps
    /// its "🤖 " while `botMinLetters` letters fit behind it ("🤖 Sha…"), else drops it for the
    /// letters ("Sharon", "Shar…"); at least one letter, never the 🤖 alone ("🤖…").
    static func cutName(_ name: String, to width: CGFloat, measure: (String) -> CGFloat) -> String {
        if measure(name) <= width { return name }
        let isBot = name.hasPrefix(botPrefix)
        let letters = Array(isBot ? String(name.dropFirst(botPrefix.count)) : name)
        func cut(_ prefix: String, least: Int) -> String? {
            var k = letters.count - 1
            while k >= least {
                let head = String(letters[..<k]).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty, measure(prefix + head + "\u{2026}") <= width { return prefix + head + "\u{2026}" }
                k -= 1
            }
            return nil
        }
        if isBot {
            if let kept = cut(botPrefix, least: min(botMinLetters, letters.count)) { return kept }
            if measure(String(letters)) <= width { return String(letters) }
        }
        return cut("", least: 1) ?? String(letters.prefix(1)) + "\u{2026}"
    }

    // MARK: The bids-and-tricks line

    /// The line's two forms: "◎ 2/0  Tricks: 0/2", and without the word ("◎ 2/0  0/2").
    enum DetailsForm: Equatable { case full, compact }

    /// A side's tricks without the word: "0/2" (from "Tricks: 0/2").
    static func shortTricks(_ tricks: String) -> String {
        tricks.hasPrefix("Tricks: ") ? String(tricks.dropFirst("Tricks: ".count)) : tricks
    }

    /// The line's parts. The bore level is the bid's own word ("2B/1": the web's "Bids: 2B/1"),
    /// so where the bids carry it, it is that word in the level's colour (`inline`, in every
    /// form: never twice, never moving with the window's width); where they do not (no bids
    /// yet), it stands on its own beside the score (`separate`: first on the left, last on the
    /// right).
    struct DetailsParts: Equatable {
        var separate: String?
        var icon: Bool
        var before: String
        var inline: String?
        var after: String
    }

    static func parts(_ s: ScoreToolbarModel.Side, form: DetailsForm) -> DetailsParts {
        let tricks = form == .full ? s.tricks : shortTricks(s.tricks)
        guard let bids = s.bids else { return DetailsParts(separate: s.level, icon: false, before: tricks, inline: nil, after: "") }
        let words = bids.components(separatedBy: "/")
        if let level = s.level, let i = words.firstIndex(of: level) {
            return DetailsParts(separate: nil, icon: true, before: words[..<i].map { $0 + "/" }.joined(), inline: level,
                                after: words[(i + 1)...].map { "/" + $0 }.joined() + "  " + tricks)
        }
        return DetailsParts(separate: s.level, icon: true, before: "\(bids)  \(tricks)", inline: nil, after: "")
    }

    /// A side's second line's width in `scale`.
    static func detailsWidth(_ s: ScoreToolbarModel.Side, form: DetailsForm, scale t: TypeScale) -> CGFloat {
        let p = parts(s, form: form)
        var w = t.measure(p.before) + t.measure(p.after) + (p.icon ? t.iconWidth + t.measure(" ") : 0)
        if let level = p.inline { w += t.measure(level, strong: true) }
        if let level = p.separate { w += t.measure(level, strong: true) + partGap }
        return w
    }

    // MARK: Layout

    /// Where a team game's parts go: the type scale, each score's slot (the wider score's
    /// width, the same both sides), the middle column, each side's lines' width, the form both
    /// second lines take and the names as they show.
    struct TeamLayout: Equatable {
        var scale: TypeScale
        var slot: CGFloat
        var centre: CGFloat
        var lines: CGFloat
        var form: DetailsForm
        var namesMine: String
        var namesTheirs: String
        /// Every part whole at this size (no name cut, the full line).
        var whole: Bool
        /// The second line fits (in its form).
        var detailsFit: Bool
    }

    static func teamLayout(_ m: ScoreToolbarModel, width: CGFloat, size: CGFloat, form: DetailsForm) -> TeamLayout {
        let t = TypeScale(size: size)
        let slot = max(measure(scoreText(m.mine.score), t.score), measure(scoreText(m.theirs.score), t.score))
        let centre = t.centre(trump: m.trump)
        let lines = max(0, (width - centre) / 2 - edge - slot - scoreGap - columnGap)
        let fit = { (s: ScoreToolbarModel.Side) in s.names.map { fittedNames($0, width: lines, measure: { t.measure($0) }) } ?? "" }
        let namesWhole = [m.mine, m.theirs].allSatisfy { $0.names.map { t.measure($0.joined) <= lines - 1 } ?? true }
        let detailsFit = max(detailsWidth(m.mine, form: form, scale: t), detailsWidth(m.theirs, form: form, scale: t)) <= lines
        return TeamLayout(scale: t, slot: slot, centre: centre, lines: lines, form: form, namesMine: fit(m.mine),
                          namesTheirs: fit(m.theirs), whole: namesWhole && detailsFit && form == .full, detailsFit: detailsFit)
    }

    /// The largest size with everything whole; else 11 pt with the names cut, the full line,
    /// then the compact one; else 10 pt compact.
    static func teamLayout(_ m: ScoreToolbarModel, width: CGFloat) -> TeamLayout {
        for size in sizes {
            let l = teamLayout(m, width: width, size: size, form: .full)
            if l.whole { return l }
        }
        for form in [DetailsForm.full, .compact] {
            let l = teamLayout(m, width: width, size: cutSize, form: form)
            if l.detailsFit { return l }
        }
        return teamLayout(m, width: width, size: minSize, form: .compact)
    }

    /// A Get Your Bid player's second line: "Bid 3 · Won 1" ("Bid – · Won 0" before the bid),
    /// compact "◎ 3 · 1" (the target, as the team line's bids; "3 · 1" where even that cannot fit
    /// at 10 pt: four-digit scores and two-digit bids at the narrowest).
    static func soloWords(_ c: ScoreBarView.SoloColumn, compact: Bool) -> String {
        let bid = c.bid == "-" ? "\u{2013}" : c.bid
        return compact ? "\(bid) \u{00B7} \(c.won)" : "Bid \(bid) \u{00B7} Won \(c.won)"
    }

    static func soloLineWidth(_ c: ScoreBarView.SoloColumn, compact: Bool, icon: Bool = true, scale t: TypeScale) -> CGFloat {
        t.measure(soloWords(c, compact: compact)) + (compact && icon ? t.iconWidth + t.measure(" ") : 0)
    }

    /// Get Your Bid's: the type scale, each player's column, score slot (the widest of the
    /// three), middle column, lines, the line's form and the names as they show.
    struct SoloLayout: Equatable {
        var scale: TypeScale
        var column: CGFloat
        var slot: CGFloat
        var centre: CGFloat
        var lines: CGFloat
        var compact: Bool
        /// The compact line's target.
        var icon: Bool
        var names: [String]
        var whole: Bool
        var linesFit: Bool
    }

    static func soloLayout(_ solo: [ScoreBarView.SoloColumn], trump: Card?, width: CGFloat, size: CGFloat, compact: Bool,
                           icon: Bool = true) -> SoloLayout {
        let t = TypeScale(size: size)
        let n = CGFloat(max(1, solo.count))
        let centre = t.centre(trump: trump)
        let column = (width - 2 * edge - centre) / n
        let slot = solo.map { measure(scoreText($0.score), t.score) }.max() ?? 0
        let lines = max(0, column - slot - scoreGap - columnGap)
        let names = solo.map { c in cutName(c.name, to: lines - 1, measure: { t.measure($0, strong: c.mine) }) }
        let namesWhole = zip(solo, names).allSatisfy { $0.name == $1 }
        let linesFit = (solo.map { soloLineWidth($0, compact: compact, icon: icon, scale: t) }.max() ?? 0) <= lines
        return SoloLayout(scale: t, column: column, slot: slot, centre: centre, lines: lines, compact: compact, icon: icon, names: names,
                          whole: namesWhole && linesFit && !compact, linesFit: linesFit)
    }

    static func soloLayout(_ solo: [ScoreBarView.SoloColumn], trump: Card?, width: CGFloat) -> SoloLayout {
        for size in sizes {
            let l = soloLayout(solo, trump: trump, width: width, size: size, compact: false)
            if l.whole { return l }
        }
        for compact in [false, true] {
            let l = soloLayout(solo, trump: trump, width: width, size: cutSize, compact: compact)
            if l.linesFit { return l }
        }
        let l = soloLayout(solo, trump: trump, width: width, size: minSize, compact: true)
        return l.linesFit ? l : soloLayout(solo, trump: trump, width: width, size: minSize, compact: true, icon: false)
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
        // its tooltip is the toolbar item's (ScoreToolTip): `.help` here is the whole item's
    }

    private var teamBody: some View {
        let l = Self.teamLayout(model, width: width)
        let t = l.scale
        return ZStack {
            VStack(spacing: Self.lineGap) {
                HStack(alignment: .firstTextBaseline, spacing: Self.columnGap) {
                    names(l.namesMine, model.mine, t, mine: true)
                        .frame(width: l.lines, alignment: .leading).probe("column.mine")
                    trumpLine(t).frame(width: l.centre).probe("column.centre")
                    names(l.namesTheirs, model.theirs, t, mine: false)
                        .frame(width: l.lines, alignment: .trailing).probe("column.theirs")
                }
                HStack(alignment: .firstTextBaseline, spacing: Self.columnGap) {
                    Self.details(model.mine, form: l.form, mine: true, scale: t)
                        .frame(width: l.lines, alignment: .leading)
                    handLine(t).frame(width: l.centre)
                    Self.details(model.theirs, form: l.form, mine: false, scale: t)
                        .frame(width: l.lines, alignment: .trailing)
                }
            }
            HStack(spacing: 0) {
                // each score against its own lines: the gap to them the same both sides
                score(model.mine, t, mine: true).frame(width: l.slot, alignment: .trailing)
                Spacer(minLength: 0)
                score(model.theirs, t, mine: false).frame(width: l.slot, alignment: .leading)
            }
            .padding(.horizontal, Self.edge)
            scorecardEntry.frame(width: l.centre)
        }
    }

    private func names(_ text: String, _ s: ScoreToolbarModel.Side, _ t: TypeScale, mine: Bool) -> some View {
        Text(verbatim: text.isEmpty ? " " : text)
            .font(Font(t.text))
            .foregroundColor(Theme.textSecondary)
            .lineLimit(1)
            .accessibilityLabel(ScoreBarView.namesAccessibilityLabel(s.names))
            .accessibilityIdentifier(mine ? "scoreBar.teamNames" : "scoreBar.oppNames")
            .probe(mine ? "names.mine" : "names.theirs")
    }

    private func score(_ s: ScoreToolbarModel.Side, _ t: TypeScale, mine: Bool) -> some View {
        Text(verbatim: Self.scoreText(s.score))
            .font(Font(t.score))
            .foregroundColor(Theme.team(s.team))
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier(mine ? "scoreBar.teamScore" : "scoreBar.oppScore")
            .probe(mine ? "score.mine" : "score.theirs")
    }

    /// The bore level: semibold in the warning colour, read with its side's names.
    private static func level(_ level: String, _ s: ScoreToolbarModel.Side, _ t: TypeScale, mine: Bool) -> some View {
        Text(verbatim: level)
            .font(Font(t.strong))
            .foregroundColor(Theme.warning)
            .fixedSize()
            .accessibilityLabel(ScoreBarView.multiplierAccessibilityLabel(level, names: s.names))
            .accessibilityIdentifier(mine ? "scoreBar.teamMult" : "scoreBar.oppMult")
            .probe(mine ? "level.mine" : "level.theirs")
    }

    /// A side's second line (`parts`): the target, the bids (their bore level in its colour),
    /// the tricks; a bore level the bids do not carry beside the score (first on the left, last
    /// on the right). Its width at `scale` is `detailsWidth`.
    static func details(_ s: ScoreToolbarModel.Side, form: DetailsForm, mine: Bool, scale t: TypeScale) -> some View {
        let p = parts(s, form: form)
        let spoken = [s.bids.map(ScoreBarView.bidAccessibilityLabel), s.tricks].compactMap { $0 }.joined(separator: ", ")
        return HStack(alignment: .firstTextBaseline, spacing: partGap) {
            if mine, let separate = p.separate { level(separate, s, t, mine: mine) }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ((p.icon ? Text(Image(systemName: "target")) + Text(verbatim: " ") : Text(verbatim: "")) + Text(verbatim: p.before))
                    .accessibilityLabel(spoken)
                if let inline = p.inline { level(inline, s, t, mine: mine) }
                if !p.after.isEmpty { Text(verbatim: p.after).accessibilityHidden(true) }
            }
            .font(Font(t.text))
            .foregroundColor(Theme.textSecondary)
            .lineLimit(1)
            if !mine, let separate = p.separate { level(separate, s, t, mine: mine) }
        }
        .probe(mine ? "details.mine" : "details.theirs")
    }

    /// "Trump 9♣" ("No trump yet" at the draw).
    private func trumpLine(_ t: TypeScale) -> some View {
        Group {
            if let trump = model.trump {
                Text("Trump ").foregroundColor(Theme.textDim)
                    + Text(verbatim: ScoreBarView.trumpText(trump))
                    .font(Font(t.strong)).foregroundColor(ScoreBarView.trumpColor(trump))
            } else {
                Text("No trump yet").foregroundColor(Theme.textDim)
            }
        }
        .font(Font(t.text))
        .lineLimit(1)
        .accessibilityHidden(model.hasScorecard)
        .probe("trump")
    }

    /// "Hand 6 ›" (the "›" while a click opens the scorecard).
    private func handLine(_ t: TypeScale) -> some View {
        (Text("Hand ").foregroundColor(Theme.textDim)
            + Text(verbatim: "\(model.hand)").foregroundColor(Theme.textPrimary)
            + Text(verbatim: model.hasScorecard ? " \u{203A}" : "").foregroundColor(Theme.textDim))
            .font(Font(t.text))
            .lineLimit(1)
            .accessibilityHidden(model.hasScorecard)
            .probe("hand")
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
        let l = Self.soloLayout(solo, trump: model.trump, width: width)
        let t = l.scale
        let lead = l.slot + Self.scoreGap
        return ZStack(alignment: .leading) {
            VStack(spacing: Self.lineGap) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(solo.indices, id: \.self) { i in
                        let c = solo[i]
                        Text(verbatim: l.names[i].isEmpty ? " " : l.names[i])
                            .font(Font(c.mine ? t.strong : t.text))
                            .foregroundColor(c.mine ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .probe("name.\(c.position)")
                            .frame(width: l.lines, alignment: .leading)
                            .padding(.leading, lead)
                            .frame(width: l.column, alignment: .leading)
                    }
                    trumpLine(t).frame(width: l.centre)
                }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(solo, id: \.position) { c in
                        ((l.compact && l.icon ? Text(Image(systemName: "target")) + Text(verbatim: " ") : Text(verbatim: ""))
                            + Text(verbatim: Self.soloWords(c, compact: l.compact)))
                            .font(Font(t.text))
                            .foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                            .probe("line.\(c.position)")
                            .frame(width: l.lines, alignment: .leading)
                            .padding(.leading, lead)
                            .frame(width: l.column, alignment: .leading)
                    }
                    handLine(t).frame(width: l.centre)
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(solo, id: \.position) { c in
                    Text(verbatim: Self.scoreText(c.score))
                        .font(Font(t.score))
                        .foregroundColor(Theme.team(Positions.colour(c.position, seats: GybRules.seats)))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("scoreBar.seat.\(c.position).score")
                        .probe("score.\(c.position)")
                        // right-aligned in the widest score's slot: each `scoreGap` from its name
                        .frame(width: l.slot, alignment: .trailing)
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
                scorecardEntry.frame(width: l.centre)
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

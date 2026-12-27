import CoreText
import SwiftUI

// The layout of the games widget's large and extra large sizes (docs/claude/ios-widget.md, Looks):
// what is a poster or a row, and the sizes at which every name fits, found by measuring the words.
// LargeFace then builds one view. Trying sizes as views (ViewThatFits) costs more memory with
// every row than a widget extension has. Compiled into the app and the widget extension.

// MARK: - Measuring

/// How wide SwiftUI draws words in the system font.
final class GamesRuler {
    enum Weight: CGFloat { case regular = 0, medium = 0.23, semibold = 0.3, bold = 0.4, heavy = 0.56 }
    private struct Face: Hashable { let size: CGFloat, weight: Weight, mono: Bool }
    private struct Word: Hashable { let text: String, face: Face }

    /// The person's Bold Text setting: the system then draws each weight heavier.
    let bold: Bool
    /// The screen's pixels in a point: every Text is drawn on whole ones.
    let scale: CGFloat
    /// How many different measurements were made (the tests' budget).
    private(set) var measured = 0
    private var fonts: [Face: CTFont] = [:], widths: [Word: CGFloat] = [:]

    init(bold: Bool = false, scale: CGFloat = 2) {
        self.bold = bold
        self.scale = max(scale, 1)
    }

    /// One Text. `mono`: its digits are as wide as each other (.monospacedDigit()).
    func width(_ text: String, _ size: CGFloat, _ weight: Weight = .semibold, mono: Bool = false) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let face = Face(size: size, weight: !bold ? weight : weight == .regular ? .semibold : weight == .medium ? .bold : .heavy, mono: mono)
        let word = Word(text: text, face: face)
        if let known = widths[word] { return known }
        measured += 1
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(face)]))
        let width = (CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale).rounded(.up) / scale
        widths[word] = width
        return width
    }

    /// Names on one line as `Names` draws them: a Text for each name, each joint and the tail.
    func names(_ names: some Collection<String>, _ size: CGFloat, _ weight: Weight = .semibold, joint: String = "/", tail: String = "") -> CGFloat {
        names.reduce(width(joint, size, weight) * CGFloat(max(0, names.count - 1)) + width(tail, size, weight)) { $0 + width($1, size, weight) }
    }

    private func font(_ face: Face) -> CTFont {
        if let known = fonts[face] { return known }
        let base = CTFontCreateUIFontForLanguage(.system, face.size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, face.size, nil)
        var attributes: [CFString: Any] = [kCTFontTraitsAttribute: [kCTFontWeightTrait: face.weight.rawValue]]
        if face.mono { attributes[kCTFontFeatureSettingsAttribute] = [[kCTFontFeatureTypeIdentifierKey: kNumberSpacingType, kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector]] }
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attributes as CFDictionary), face.size, nil)
        fonts[face] = font
        return font
    }

    /// The widest of a game's scores.
    func scores(_ g: GamesGame, _ size: CGFloat, mono: Bool = false) -> CGFloat {
        g.sides.map { width(GamesWords.score($0.score), size, mono: mono) }.max() ?? 0
    }

    /// The largest size from `top` down to `low` at which `width` is at most `room`.
    func size(from top: CGFloat, to low: CGFloat, room: CGFloat, _ width: (CGFloat) -> CGFloat) -> CGFloat? {
        var size = top
        while size > low {
            let asked = width(size)
            if asked <= room { return size }
            size = min(size - 0.1, (size * room / asked * 10).rounded(.down) / 10)
        }
        return width(low) <= room ? low : nil
    }

    /// The same for lines of names under each other.
    func size(from top: CGFloat, to low: CGFloat, room: CGFloat, lines: [[String]]) -> CGFloat? {
        size(from: top, to: low, room: room) { size in lines.map { names($0, size) }.max() ?? 0 }
    }

    /// `names` with commas on at most `lines` lines, each whole; as many as fit, then "+2".
    func members(_ names: [String], from top: CGFloat, to low: CGFloat, room: CGFloat, lines: Int) -> GamesMembers {
        for count in stride(from: names.count, to: 0, by: -1) {
            let shown = names.prefix(count) + (count < names.count ? ["+\(names.count - count)"] : [])
            for size in low < top ? [top, (top + low) / 2, low] : [top] {
                if let lines = broken(shown, size, room, lines) { return GamesMembers(lines: lines, size: size) }
            }
        }
        // one name too long for a line of its own
        let rest = names.count > 1 ? ["+\(names.count - 1)"] : []
        return GamesMembers(lines: names.isEmpty ? [] : [[names[0]] + rest], size: low)
    }

    private func broken(_ names: some Collection<String>, _ size: CGFloat, _ room: CGFloat, _ most: Int) -> [[String]]? {
        var lines: [[String]] = [[]]
        for name in names {
            if self.names(lines[lines.count - 1] + [name], size, .regular, joint: ", ", tail: ",") > room, !lines[lines.count - 1].isEmpty { lines.append([]) }
            guard lines.count <= most, self.names([name], size, .regular, tail: ",") <= room else { return nil }
            lines[lines.count - 1].append(name)
        }
        return lines
    }
}

/// Who is in, line by line, at `size` points.
struct GamesMembers: Equatable {
    let lines: [[String]], size: CGFloat
}

/// A name's size in points and how many lines it takes.
struct GamesTitle: Equatable {
    let size: CGFloat, lines: Int
    /// It fits as it is.
    var whole = true

    var height: CGFloat { size * 1.2 * CGFloat(lines) }

    /// On one line, a long name else on two, else smaller; nil where it would be cut (`force`: cut,
    /// on two lines where there is room).
    static func fitting(_ name: String, from top: CGFloat, to low: CGFloat, room: CGFloat, height: CGFloat, ruler: GamesRuler, force: Bool) -> GamesTitle? {
        if ruler.width(name, top) <= room { return GamesTitle(size: top, lines: 1) }
        let half = GamesWords.half(name)
        if name.count > 16, half != name, let size = ruler.size(from: top, to: low, room: room, lines: [[half]]), size * 2.4 <= height { return GamesTitle(size: size, lines: 2) }
        if let size = ruler.size(from: top, to: low, room: room, lines: [[name]]) { return GamesTitle(size: size, lines: 1) }
        return force ? GamesTitle(size: low, lines: half != name && low * 2.4 <= height ? 2 : 1, whole: false) : nil
    }
}

extension GamesGame {
    /// "Hand 7".
    var handText: String? { hand.map { "Hand \($0)" } }
    /// The widest score, its digits as wide as each other.
    fileprivate var widest: String { sides.map { GamesWords.score($0.score) }.max { $0.count < $1.count } ?? "" }
}

/// The lines of the sides' names: one for each side, or one for each name (the first ends in the slash).
private struct SideNames {
    let joined: [[String]], single: [[String]]

    init(_ g: GamesGame, _ look: GamesLook) {
        joined = g.sides.map { $0.names.map(look.name) }
        single = joined.flatMap { side in side.enumerated().map { $0 < side.count - 1 ? [$1, ""] : [$1] } }
    }
}

// MARK: - Rows

/// How one row is drawn.
struct GamesRowPlan: Equatable {
    enum Hand: Equatable { case beside, under, none }
    /// Two teams' lines with the scores at the right, or three seats: a line each, columns of one
    /// width, or each as wide as its name.
    enum Form: Equatable { case lines, columns, natural }

    /// The names' or the title's size in points.
    var size: CGFloat
    /// Which sides take a line for each name.
    var broken: [Bool] = []
    var hand = Hand.none
    var form = Form.lines
    var titleLines = 1
    var members = GamesMembers(lines: [], size: 0)
    /// No name is cut.
    var whole = true
}

/// The rows of a large or extra large widget: all of one size and height.
struct GamesRows: Equatable {
    let s: GamesScale, size: GamesRowSize
    /// One column's width and one row's height.
    let width: CGFloat, height: CGFloat
    /// The widest score holds the column, so "Hand" lines up from game to game.
    let widest: String
    let plans: [GamesRowPlan]

    /// Names and scores share a line's height, so they line up whatever their sizes.
    static func line(_ s: GamesScale, _ size: GamesRowSize) -> CGFloat { max(s.line(size.head), size.line * s.t) }

    /// The largest rows in which every name is whole and every game has its hand, all beside the
    /// scores or all under them; else those in which the hand gives way to long names; else the
    /// smallest, where what is still too long is cut. A name too long for any row is cut in these
    /// and makes no other smaller; a pair on one line in normal text stays on one in larger.
    static func fitting(_ items: [GamesItem], lines: Int, width: CGFloat, height: CGFloat, foot: Bool, scales: [GamesScale], sizes: [GamesRowSize],
                        look: GamesLook, ruler: GamesRuler) -> GamesRows {
        let widest = items.compactMap { if case .game(let g) = $0 { return g.widest } else { return nil } }.max { $0.count < $1.count } ?? ""
        let tries = scales.flatMap { s in sizes.map { Fitter(s: s, size: $0, width: width, height: (height - (foot ? footHeight(s) : 0)) / CGFloat(lines), widest: widest, look: look, ruler: ruler) } }
            .sorted { $0.s.t * $0.size.head > $1.s.t * $1.size.head }
        let last = tries[tries.count - 1], tooLong = items.map { last.plan($0, .none, least: 0) == nil }
        let normal = scales.count < 2 ? nil : fitting(items, lines: lines, width: width, height: height, foot: foot, scales: [scales[scales.count - 1]], sizes: sizes, look: look, ruler: ruler).plans
        func plan(_ fitter: Fitter, _ n: Int, _ hand: GamesRowPlan.Hand, _ least: CGFloat) -> GamesRowPlan? {
            guard let plan = fitter.plan(items[n], hand, least: least) else { return tooLong[n] ? fitter.plan(items[n], .none, least: 0, force: true) : nil }
            return normal.map { zip(plan.broken, $0[n].broken).contains { $0 && !$1 } } == true ? nil : plan
        }
        for fitter in tries {
            for hand in [GamesRowPlan.Hand.beside, .under] {
                if let rows = fitter.rows(items, { plan(fitter, $0, hand, 0.85) }) { return rows }
            }
        }
        for fitter in tries {
            if let rows = fitter.rows(items, { plan(fitter, $0, .beside, 0.85) ?? plan(fitter, $0, .none, 0.7) }) { return rows }
        }
        return last.rows(items) { last.plan(items[$0], .beside, least: 0.85) ?? last.plan(items[$0], .none, least: 0) ?? last.plan(items[$0], .none, least: 0, force: true) }
            ?? GamesRows(s: last.s, size: last.size, width: width, height: last.height, widest: widest, plans: items.map { _ in GamesRowPlan(size: GamesScale.least, whole: false) })
    }

    /// What is counted and the time, under the rows.
    static func footHeight(_ s: GamesScale) -> CGFloat { s.line(14) + 5 * s.k }

    /// The rows at one size.
    private struct Fitter {
        let s: GamesScale, size: GamesRowSize, width: CGFloat, height: CGFloat, widest: String, look: GamesLook, ruler: GamesRuler

        private var gap: CGFloat { size.gap * s.k }
        /// What the row's words may fill.
        private var room: CGFloat { height - 8 * s.k }
        private var line: CGFloat { GamesRows.line(s, size) }

        func rows(_ items: [GamesItem], _ plan: (Int) -> GamesRowPlan?) -> GamesRows? {
            var plans: [GamesRowPlan] = []
            for n in items.indices {
                guard let plan = plan(n) else { return nil }
                plans.append(plan)
            }
            return GamesRows(s: s, size: size, width: width, height: height, widest: widest, plans: plans)
        }

        /// `least`: how small names may go, as a part of their size, and never under 11 pt.
        func plan(_ item: GamesItem, _ hand: GamesRowPlan.Hand, least: CGFloat, force: Bool = false) -> GamesRowPlan? {
            switch item {
            case .lobby(let l):
                let seats = CGFloat(l.seats) * size.suit * s.k + (CGFloat(l.seats - 1) + 1.4) * size.suitGap * s.k + ruler.width(l.countText, s.text(size.head), mono: true)
                guard var plan = titled(l.name, width - seats - (least > 0 ? 12 : GamesRows.beforeSeats) * s.k, least, force) else { return nil }
                plan.members = ruler.members(l.members.map(look.name), from: s.text(size.sub), to: s.low(size.sub), room: width, lines: 1)
                return plan
            case .tournament(let t):
                return titled(t.name, width - gap - size.cup * s.k * 1.1, least, force)
            case .game(let g):
                return g.sides.count == 2 ? teams(g, hand, least, force) : seats(g, hand, least, force)
            }
        }

        /// A title never gets smaller than the line under it.
        private func titled(_ name: String, _ room: CGFloat, _ least: CGFloat, _ force: Bool) -> GamesRowPlan? {
            let top = s.text(size.head), low = min(top, max(top * least, s.text(size.sub), GamesScale.least))
            let title = GamesTitle.fitting(name, from: top, to: low, room: room, height: self.room - size.lead * s.k - s.line(size.sub), ruler: ruler, force: force)
            guard let title, force || title.height + size.lead * s.k + s.line(size.sub) <= self.room else { return nil }
            return GamesRowPlan(size: title.size, titleLines: title.lines, whole: title.whole)
        }

        /// The widths beside the names, the height under them, and the names' sizes.
        private func around(_ g: GamesGame, _ hand: GamesRowPlan.Hand, _ least: CGFloat) -> (beside: CGFloat, height: CGFloat, top: CGFloat, low: CGFloat) {
            let top = s.text(size.head), text = g.handText ?? ""
            return (hand == .beside && !text.isEmpty ? ruler.width(text, s.text(size.sub), .regular, mono: true) + gap : 0,
                    room - (hand == .under && !text.isEmpty ? s.line(size.sub) : 0), top, min(top, max(top * least, GamesScale.least)))
        }

        private func teams(_ g: GamesGame, _ hand: GamesRowPlan.Hand, _ least: CGFloat, _ force: Bool) -> GamesRowPlan? {
            let a = around(g, hand, least), names = SideNames(g, look)
            let space = width - a.beside - gap - ruler.width(a.beside > 0 ? widest : g.widest, s.text(size.score), mono: true)
            if line * 2 <= a.height || force, let size = ruler.size(from: a.top, to: a.low, room: space, lines: names.joined) {
                return GamesRowPlan(size: size, broken: [false, false], hand: hand)
            }
            // a side too long for a line takes one for each name
            if var size = ruler.size(from: a.top, to: a.low, room: space, lines: names.single) {
                while true {
                    let broken = names.joined.map { ruler.names($0, size) > space }
                    if broken.reduce(0, { $0 + ($1 ? size * 2.4 : line) }) <= a.height { return GamesRowPlan(size: size, broken: broken, hand: hand) }
                    if size <= a.low { break }
                    size = max(a.low, size - 0.5)
                }
            }
            return force ? GamesRowPlan(size: a.low, broken: [false, false], hand: hand, whole: false) : nil
        }

        /// Get Your Bid: each name over its score, or where those do not fit a line for each.
        private func seats(_ g: GamesGame, _ hand: GamesRowPlan.Hand, _ least: CGFloat, _ force: Bool) -> GamesRowPlan? {
            let a = around(g, hand, least), names = SideNames(g, look).joined, count = CGFloat(names.count)
            let space = width - a.beside - gap * (count - 1), scores = g.sides.map { ruler.width(GamesWords.score($0.score), s.text(size.score)) }
            if line * 2 <= a.height || force {
                if scores.allSatisfy({ $0 <= space / count }), let size = ruler.size(from: a.top, to: a.low, room: space / count, lines: names) { return GamesRowPlan(size: size, hand: hand, form: .columns) }
                let natural = ruler.size(from: a.top, to: a.low, room: space) { size in zip(names, scores).reduce(0) { $0 + max(ruler.names($1.0, size), $1.1) } }
                if let natural { return GamesRowPlan(size: natural, hand: hand, form: .natural) }
            }
            // lines close together, the score a point larger than its name; before a name is cut also
            // where they take the space around the row
            let top = min(a.top, (force ? height : a.height) / count / GamesRows.closeLine), low = max(min(a.low, a.top * 0.8), GamesScale.least)
            if top >= low, let size = ruler.size(from: top, to: low, room: width - a.beside - gap, { size in
                (names.map { ruler.names($0, size) }.max() ?? 0) + ruler.width(a.beside > 0 ? widest : g.widest, size + 1, mono: true)
            }) { return GamesRowPlan(size: size, hand: hand, form: .lines) }
            return force ? GamesRowPlan(size: a.low, hand: hand, form: scores.allSatisfy { $0 <= space / count } ? .columns : .lines, whole: false) : nil
        }

    }

    /// Between a lobby's name and its suits, at the least.
    static let beforeSeats: CGFloat = 5
    /// The height of a seat's line, times its name's size.
    static let closeLine: CGFloat = 1.14
}

// MARK: - Posters

/// The sizes of one thing on, centred in its space, at the design's scale.
struct GamesPosterSize: Equatable {
    var suit: CGFloat, gap: CGFloat, count: CGFloat, cup: CGFloat
    var title: CGFloat, sub: CGFloat, foot: CGFloat, read: CGFloat = 13
    /// The sides' names on one line, and with a line each.
    var name: CGFloat, brokenName: CGFloat
    /// The scores' sizes, times those the posters try, and with three sides.
    var score: CGFloat, scoreOfThree: CGFloat
    /// Between sides next to each other.
    var between: CGFloat = 0
    /// The spaces between the parts, times medium's.
    var space: CGFloat
    /// The sides one under the other, a lobby's count under its suits.
    var tall = false

    /// Half of a large widget, a quarter of an extra large one.
    static let half = GamesPosterSize(suit: 38, gap: 16, count: 30, cup: 42, title: 25, sub: 17, foot: 14, name: 20, brokenName: 16, score: 1.2, scoreOfThree: 1.1, between: 18, space: 1.1)
    /// All of a large widget, half of an extra large one.
    static let large = GamesPosterSize(suit: 54, gap: 24, count: 84, cup: 92, title: 32, sub: 21, foot: 18, read: 16, name: 27, brokenName: 23, score: 1.9, scoreOfThree: 1.28, space: 1.6, tall: true)
    /// A third of an extra large widget.
    static let third = GamesPosterSize(suit: 36, gap: 15, count: 72, cup: 70, title: 25, sub: 18, foot: 16, name: 23, brokenName: 20, score: 1.55, scoreOfThree: 1.2, space: 1.5, tall: true)
    static let extraLarge = GamesPosterSize(suit: 76, gap: 34, count: 62, cup: 104, title: 46, sub: 30, foot: 24, read: 20, name: 38, brokenName: 33, score: 2.7, scoreOfThree: 2, between: 52, space: 2.2)
}

/// How one poster is drawn; sizes in points.
struct GamesPosterPlan: Equatable {
    var suit: CGFloat = 0, count: CGFloat = 0
    var title = GamesTitle(size: 0, lines: 1), members = GamesMembers(lines: [], size: 0)
    var name: CGFloat = 0, score: CGFloat = 0
    /// How many lines each side's names take, and how many are kept for them.
    var lines: [Int] = [], kept: [Int] = []
    /// Three names too long to stand side by side: a line for each seat.
    var list = false
    var height: CGFloat = 0
    /// No name is cut.
    var whole = true
    /// Nor would a smaller size help: what is cut is too long for any.
    var fits = true
}

/// A few things as posters. They try the same sizes together: two games' scores are of one size,
/// and level where they stand side by side.
struct GamesPosters: Equatable {
    let s: GamesScale, p: GamesPosterSize
    let plans: [GamesPosterPlan]

    /// `width` and `height`: one poster's space.
    static func fitting(_ items: [GamesItem], _ p: GamesPosterSize, width: CGFloat, height: (GamesScale) -> CGFloat, aged: Bool, scales: [GamesScale],
                        look: GamesLook, ruler: GamesRuler) -> GamesPosters {
        var smallest: GamesPosters?
        // a name too long for the smallest size is cut in any, and makes nothing else smaller
        var close = p
        close.between = min(p.between, 6)
        let low = scales[scales.count - 1], tooLong = Fitter(s: low, p: close, width: width, height: height(low), aged: aged, tooLong: [], look: look, ruler: ruler).namesTooLong(items)
        for (n, s) in scales.enumerated() {
            let fitter = Fitter(s: s, p: p, width: width, height: height(s), aged: aged, tooLong: tooLong, look: look, ruler: ruler)
            // larger words may not make the scores small
            let last = n == scales.count - 1, tries: [(Bool, ClosedRange<CGFloat>)] = [(false, (last ? 42 : 54)...60), (true, (last ? 28 : 44)...50)]
            for (broken, sizes) in tries {
                for size in stride(from: sizes.upperBound, through: sizes.lowerBound, by: -2) {
                    let plans = fitter.plans(items, broken: broken, size: size), all = GamesPosters(s: s, p: p, plans: plans)
                    if plans.allSatisfy({ $0.fits && $0.height <= fitter.height }) { return all }
                    smallest = all
                }
            }
        }
        // sides closer together, before a name is cut
        if !p.tall, close != p {
            return fitting(items, close, width: width, height: height, aged: aged, scales: scales, look: look, ruler: ruler)
        }
        return smallest ?? GamesPosters(s: scales[0], p: p, plans: [])
    }

    private struct Fitter {
        let s: GamesScale, p: GamesPosterSize, width: CGFloat, height: CGFloat, aged: Bool, tooLong: Set<String>, look: GamesLook, ruler: GamesRuler

        /// The names that are cut even at these sizes, a line each.
        func namesTooLong(_ items: [GamesItem]) -> Set<String> {
            let seats = items.compactMap { item -> GamesGame? in if case .game(let g) = item, g.sides.count > 2 { return g } else { return nil } }
            return Set(zip(items, plans(items, broken: true, size: 28)).flatMap { item, plan -> [String] in
                switch item {
                case .lobby(let l): return plan.whole ? [] : [l.name]
                case .tournament(let t): return plan.whole ? [] : [t.name]
                case .game(let g):
                    let room = plan.list ? listRoom(seats) : side(g)
                    return SideNames(g, look).single.filter { ruler.names($0, plan.name) > room }.map { $0[0] }
                }
            })
        }

        private func side(_ g: GamesGame) -> CGFloat {
            let count = CGFloat(g.sides.count)
            return p.tall ? width : (width - p.between * s.k * (count - 1)) / count
        }

        func plans(_ items: [GamesItem], broken: Bool, size: CGFloat) -> [GamesPosterPlan] {
            let games = items.compactMap { if case .game(let g) = $0 { return g } else { return nil } }
            let teams = names(games.filter { $0.sides.count == 2 }, broken), seats = names(games.filter { $0.sides.count > 2 }, broken)
            // names on two lines keep their height in every game, so that the scores are level
            let two = games.filter { $0.sides.count == 2 }.map { lines($0, teams.size) }
            let kept = (0..<2).map { i in (p.tall ? two.map { $0[i] } : two.flatMap { $0 }).max() ?? 1 }
            let scores = games.map { size * ($0.sides.count > 2 ? p.scoreOfThree : p.score) * s.k }
            return items.map { item in
                switch item {
                case .lobby(let l): return lobby(l, scores.min())
                case .tournament(let t):
                    return titled(t.name, p.cup * s.k * 1.2 + (12 + 3) * p.space * s.k + s.line(p.sub) + end)
                case .game(let g):
                    if g.sides.count == 2 { return game(g, teams, lines: lines(g, teams.size), kept: kept, size: size) }
                    return game(g, seats, lines: g.sides.map { _ in 1 }, kept: g.sides.map { _ in 1 }, size: size)
                }
            }
        }

        /// How many lines each team's names take.
        private func lines(_ g: GamesGame, _ size: CGFloat) -> [Int] {
            zip(g.sides, SideNames(g, look).joined).map { $0.names.count > 1 && ruler.names($1, size) > side(g) ? 2 : 1 }
        }

        /// The size of the names of all games with as many sides; with three, `list` where they
        /// do not fit next to each other.
        private func names(_ games: [GamesGame], _ broken: Bool) -> (size: CGFloat, list: Bool, whole: Bool) {
            guard let first = games.first else { return (0, false, true) }
            let teams = first.sides.count == 2, top = s.text(broken && teams ? p.brokenName : p.name)
            let low = max(GamesScale.least, top * (teams && !broken ? 0.85 : teams ? 0.6 : 0.5)), all = games.map { SideNames($0, look) }
            func lines(_ all: [[String]]) -> [[String]] { all.filter { tooLong.isDisjoint(with: $0) } }
            if let size = ruler.size(from: top, to: min(top, low), room: side(first), lines: lines(all.flatMap { broken && teams ? $0.single : $0.joined })) { return (size, false, true) }
            guard !teams, !p.tall else { return (min(top, low), false, false) }
            let size = ruler.size(from: top, to: GamesScale.least, room: listRoom(games), lines: lines(all.flatMap(\.joined)))
            return (size ?? GamesScale.least, true, size != nil)
        }

        private var listScore: CGFloat { 28 * p.score * s.k }
        private func listRoom(_ games: [GamesGame]) -> CGFloat { width - 8 * s.k * 2 - (games.map { ruler.scores($0, listScore) }.max() ?? 0) }

        private func game(_ g: GamesGame, _ names: (size: CGFloat, list: Bool, whole: Bool), lines: [Int], kept: [Int], size: CGFloat) -> GamesPosterPlan {
            let count = CGFloat(g.sides.count), three = g.sides.count > 2
            var plan = GamesPosterPlan(name: names.size, score: names.list ? listScore : size * (three ? p.scoreOfThree : p.score) * s.k, lines: lines, kept: kept, list: names.list)
            // three scores keep clear of the lines between them and of the widget's edge
            let share: CGFloat = p.tall ? 1 : three ? 0.86 : 0.94
            plan.fits = names.whole && (names.list || ruler.scores(g, plan.score) <= side(g) * share)
            plan.whole = plan.fits && tooLong.isDisjoint(with: g.sides.flatMap { $0.names.map(look.name) })
            let digits = plan.score * 0.86, foot = s.line(p.foot) + GamesPosters.footSpace(p, two: kept.contains(2)) * s.k
            if names.list {
                plan.height = max(digits, names.size * 1.2) * count + 8 * p.space * s.k * (count - 1) + foot
            } else if p.tall {
                plan.height = kept.reduce(0) { $0 + CGFloat($1) * names.size * 1.2 } + (digits + 3 * p.space * s.k) * count + GamesPosters.tallSpace(g) * 2 * s.k * (count - 1) + foot
            } else {
                plan.height = CGFloat(kept.max() ?? 1) * names.size * 1.2 + 3 * p.space * s.k + digits + foot
            }
            return plan
        }

        private var end: CGFloat { aged ? s.line(p.read) + 6 * p.space * s.k : 0 }

        /// A poster with a title, on two lines where there is room for them. `rest`: the height of the others.
        private func titled(_ name: String, _ rest: CGFloat) -> GamesPosterPlan {
            var plan = GamesPosterPlan()
            let top = s.text(p.title), low = min(top, max(top * 0.7, s.text(p.sub)))
            plan.title = GamesTitle.fitting(name, from: top, to: low, room: width, height: p.tall ? .infinity : height - rest, ruler: ruler, force: true) ?? GamesTitle(size: top, lines: 1)
            plan.height = rest + plan.title.height
            plan.whole = plan.title.whole
            plan.fits = plan.whole || tooLong.contains(name)
            return plan
        }

        /// `score`: the smallest score next to it, which its count is no larger than.
        private func lobby(_ l: GamesLobby, _ score: CGFloat?) -> GamesPosterPlan {
            let count = min(p.count * s.k, score ?? .infinity)
            let seats = CGFloat(l.seats), wide = (seats * p.suit + (seats - 1) * p.gap) * s.k
            let suit = p.suit * s.k * min(1, width / wide, max(0.7, count / (p.count * s.k)))
            let members = ruler.members(l.members.map(look.name), from: s.text(p.sub), to: s.low(p.sub), room: width, lines: p.tall ? 3 : 2)
            let top = p.tall ? suit + 14 * s.k + count * 0.86 : max(suit, count * 1.2)
            var plan = titled(l.name, top + (14 + 3) * p.space * s.k + CGFloat(members.lines.count) * members.size * 1.2 + end)
            (plan.suit, plan.count, plan.members) = (suit, count, members)
            return plan
        }
    }

    /// Over the hand, and over and under the line between a tall game's sides.
    static func footSpace(_ p: GamesPosterSize, two: Bool) -> CGFloat { (two ? 7 : 12) * p.space }
    static func tallSpace(_ g: GamesGame) -> CGFloat { g.sides.count > 2 ? 8 : 13 }
}

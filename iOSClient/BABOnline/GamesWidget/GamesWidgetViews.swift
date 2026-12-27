import SwiftUI
import WidgetKit

// The games widget's looks (docs/claude/ios-widget.md, Looks): a piece of the card table under its
// lamp. Seats are suits, filled when taken and hollow when open. One thing on sits centred in the
// light; several are rows, words at the left, seats or scores at the right. Compiled into the app
// (GamesWidgetTests draws every state) and the widget extension.

enum GamesFamily: CaseIterable {
    case small, medium, lock, inline

    init(_ family: WidgetFamily) {
        #if os(iOS)
        switch family {
        case .systemSmall: self = .small
        case .accessoryRectangular: self = .lock
        case .accessoryInline: self = .inline
        default: self = .medium
        }
        #else
        self = family == .systemSmall ? .small : .medium
        #endif
    }

    /// The content size the type sizes below are for (a 170 pt widget inside its margins).
    var design: CGSize {
        switch self {
        case .small: return CGSize(width: 138, height: 138)
        case .medium: return CGSize(width: 332, height: 138)
        case .lock, .inline: return CGSize(width: 172, height: 76)
        }
    }

    /// The sizes' factor in a frame of `size`: smaller screens have smaller widgets.
    func scale(in size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(size.width / design.width, size.height / design.height, 1.15)
    }

    /// Medium's rows: two with large words, else three.
    static func mediumRows(type: CGFloat) -> Int { type >= 1.2 ? 2 : mostRows }
    static let mostRows = 3

    /// How much Dynamic Type asks for. The frame decides how much of it is given (GamesFace).
    static func typeFactor(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: return 0.94
        case .small: return 0.97
        case .medium, .large: return 1
        case .xLarge: return 1.07
        case .xxLarge: return 1.14
        case .xxxLarge: return 1.21
        default: return 1.3
        }
    }
}

/// The colours, by how the system draws the widget. Tinted and clear widgets (`accented`) and the
/// Lock Screen (`vibrant`) keep only how solid a thing is, so there white carries the order.
struct GamesLook: Equatable {
    enum Mode: CaseIterable { case color, accented, vibrant }
    var mode = Mode.color

    init(_ mode: Mode = .color) { self.mode = mode }
    init(rendering mode: WidgetRenderingMode) {
        self.mode = mode == .accented ? .accented : mode == .vibrant ? .vibrant : .color
    }

    private func pick(_ color: ThemeColor, _ white: Double) -> Color { mode == .color ? color.color : .white.opacity(white) }

    var ink: Color { pick(Theme.Palette.Text.primary, 1) }
    var ink2: Color { pick(Theme.Palette.Text.secondary, 0.8) }
    /// An open seat's outline.
    var hollow: Color { pick(Theme.Palette.Text.dim, 0.7) }
    var line: Color { pick(Theme.Palette.Line.subtle, 0.2) }
    var gold: Color { pick(Theme.Palette.gold, 1) }

    static let suitNames = ["suit.spade", "suit.heart", "suit.diamond", "suit.club"]
    /// The four-colour deck on dark.
    static let suitColours = [Theme.Palette.Text.primary, Theme.Palette.Danger.text, Theme.Palette.Card.blueOnDark, Theme.Palette.Card.greenOnDark]
    func suit(_ i: Int) -> Color { pick(Self.suitColours[i % 4], 1) }

    /// Seats 1 and 3, seats 2 and 4, and Get Your Bid's third seat (Theme.team(3)).
    static let sideColours = [Theme.Palette.Team.a, Theme.Palette.Team.b, Theme.Palette.gold]
    func side(_ i: Int) -> Color { pick(Self.sideColours[min(i, 2)], 1) }

    /// Emoji turn into solid shapes in a tinted widget: a bot goes by its name alone there.
    func name(_ name: String) -> String { mode == .color ? name : GamesWords.plain(name) }
}

// MARK: - The table

/// What the system lays over a Home Screen widget's background from iOS 26: white, strongest at the
/// top (measured on a Home Screen: the felt came out 12.5 % lighter there and 5 % at the bottom).
/// The words are drawn above it.
enum GamesGlass {
    static let top = 0.125, bottom = 0.05

    static func white(at y: Double) -> Double { top + (bottom - top) * y }

    static var isDrawn: Bool { if #available(iOS 26.0, macOS 26.0, *) { return true } else { return false } }
}

/// The widget's background: at its lightest felt.base, where the words' colours keep 4.5:1. Under
/// the system's glass it is drawn darker, so that what is seen is about the same felt.
struct GamesFelt: View {
    var underGlass = GamesGlass.isDrawn

    /// The gradient's colours from the lamp outwards, and how far down the widget each lies.
    static let stops: [(colour: ThemeColor, at: CGFloat, y: Double)] = [
        (Theme.Palette.Felt.base, 0, 0.38), (Theme.Palette.Felt.base, 0.18, 0.38),
        (Theme.Palette.Felt.deep, 0.58, 0.5), (Theme.Palette.Felt.edge, 1, 0.75),
    ]

    /// Red, green and blue to draw so that `colour` is seen through the glass.
    static func drawn(_ colour: ThemeColor, y: Double, underGlass: Bool) -> [Double] {
        let white = underGlass ? GamesGlass.white(at: y) : 0
        return [colour.red, colour.green, colour.blue].map { max(0, ($0 - white) / (1 - white)) }
    }

    var body: some View {
        ZStack {
            EllipticalGradient(stops: Self.stops.map {
                let c = Self.drawn($0.colour, y: $0.y, underGlass: underGlass)
                return .init(color: Color(.sRGB, red: c[0], green: c[1], blue: c[2]), location: $0.at)
            }, center: UnitPoint(x: 0.5, y: 0.38), startRadiusFraction: 0, endRadiusFraction: 0.78)
            if !underGlass {
                // the lamp's warmth, faint enough to leave the contrast alone
                EllipticalGradient(colors: [Theme.Palette.gold.color.opacity(0.025), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.2), startRadiusFraction: 0, endRadiusFraction: 0.5)
            }
            Canvas(renderer: Self.nap)
        }
    }

    /// The cloth's nap: short fibres, the same every time.
    private static func nap(_ context: inout GraphicsContext, _ size: CGSize) {
        var seed: UInt64 = 0x5BAB
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(seed >> 40) / CGFloat(1 << 24)
        }
        var up = Path(), down = Path()
        for i in 0..<Int(size.width * size.height / 22) {
            let from = CGPoint(x: random() * size.width, y: random() * size.height)
            let angle = random() * .pi, length = 0.8 + random() * 1.4
            let to = CGPoint(x: from.x + cos(angle) * length, y: from.y + sin(angle) * length)
            if i % 2 == 0 { up.move(to: from); up.addLine(to: to) } else { down.move(to: from); down.addLine(to: to) }
        }
        context.stroke(up, with: .color(.white.opacity(0.03)), lineWidth: 0.5)
        context.stroke(down, with: .color(.black.opacity(0.16)), lineWidth: 0.5)
    }
}

// MARK: - Parts

/// The sizes of one face: `k` for what is drawn (the frame against the design), `t` for the words
/// (`k`, times as much of Dynamic Type as there is room for).
struct GamesScale: Equatable {
    let k: CGFloat, t: CGFloat

    /// No word is smaller than this.
    static let least: CGFloat = 11

    func text(_ size: CGFloat) -> CGFloat { max(Self.least, size * t) }
    /// As small as a name may go before it is cut.
    func low(_ size: CGFloat) -> CGFloat { min(text(size), max(Self.least, size * k * 0.85)) }
    /// A line of words.
    func line(_ size: CGFloat) -> CGFloat { text(size) * 1.2 }
    /// A big number's line: digits have no descenders, so less than the font's own height.
    func digits(_ size: CGFloat) -> CGFloat { size * k * 0.86 }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: text(size), weight: weight) }
    func number(_ size: CGFloat) -> Font { .system(size: size * k, weight: .semibold) }
}

/// `content` at the words' scale where it is narrow enough, else at the frame's.
private struct Growing<Content: View>: View {
    let s: GamesScale
    @ViewBuilder let content: (GamesScale) -> Content

    var body: some View {
        if s.t > s.k {
            ViewThatFits(in: .horizontal) {
                content(s)
                content(GamesScale(k: s.k, t: (s.k + s.t) / 2))
                content(GamesScale(k: s.k, t: s.k))
            }
        } else {
            content(s)
        }
    }
}

/// The table's seats as suits (three in Get Your Bid), filled when taken, and the count.
private struct Seats: View {
    let lobby: GamesLobby, look: GamesLook, size: CGFloat, gap: CGFloat
    /// nil: the suits alone.
    let count: Font?

    var body: some View {
        HStack(spacing: gap * 1.4) {
            HStack(spacing: gap) {
                ForEach(0..<lobby.seats, id: \.self) { i in
                    let taken = i < lobby.taken
                    Image(systemName: GamesLook.suitNames[i] + (taken ? ".fill" : ""))
                        .resizable().scaledToFit().fontWeight(taken ? .regular : .medium)
                        .frame(width: size, height: size)
                        .foregroundStyle(taken ? look.suit(i) : look.hollow)
                        .widgetAccentable(taken)
                }
            }
            if let count { Text(lobby.countText).font(count).monospacedDigit().foregroundStyle(look.ink).fixedSize() }
        }
    }
}

private extension View {
    /// Names take a tinted widget's accent colour on iOS. On the Mac they stay with the scores:
    /// there an accented group or a cut name in a greyed widget is drawn as dim as "Hand 7".
    func accentedNames() -> some View {
        #if os(macOS)
        self
        #else
        widgetAccentable()
        #endif
    }
}

private struct Suits: View {
    let look: GamesLook, size: CGFloat, gap: CGFloat

    var body: some View {
        HStack(spacing: gap) {
            ForEach(0..<4, id: \.self) { i in
                Image(systemName: GamesLook.suitNames[i] + ".fill").resizable().scaledToFit()
                    .frame(width: size, height: size).foregroundStyle(look.suit(i))
                    .widgetAccentable()
            }
        }
    }
}

/// The small widget's last line, as `Growing`; where it is too wide even at the frame's scale,
/// `content` draws it short (true).
private struct FootLine<Content: View>: View {
    let s: GamesScale
    @ViewBuilder let content: (GamesScale, Bool) -> Content

    var body: some View {
        let least = GamesScale(k: s.k, t: min(s.t, s.k))
        ViewThatFits(in: .horizontal) {
            if s.t > s.k {
                content(s, false)
                content(GamesScale(k: s.k, t: (s.k + s.t) / 2), false)
            }
            content(least, false)
            content(least, true)
        }
    }
}

/// Names on one line: a little smaller where they need it, then cut. Of a pair, the longer gives
/// way and the short one stays whole; the joints and `tail` are never cut.
private struct Names: View {
    let names: [String], joint: String, size: CGFloat, s: GamesScale
    var weight = Font.Weight.regular
    var tail = ""
    /// For a line that is used only where it fits.
    var whole = false

    var body: some View {
        let top = s.text(size), low = s.low(size)
        if whole || low >= top {
            row(top)
        } else {
            ViewThatFits(in: .horizontal) {
                row(top).fixedSize()
                row((top + low) / 2).fixedSize()
                row(low).fixedSize()
                row(low)
            }
        }
    }

    private func row(_ size: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                let after = i < names.count - 1 ? joint : tail
                Text(name).lineLimit(1).layoutPriority(names.count == 2 && name.count <= 8 ? 1 : 0)
                if !after.isEmpty { Text(after).fixedSize() }
            }
        }
        .font(.system(size: size, weight: weight))
    }
}

/// Who is in: one line when it fits whole, else two; past `limit` names "+2" closes the list.
private struct Members: View {
    let names: [String], size: CGFloat, s: GamesScale
    var limit = 4
    var lines = 2

    private var shown: [String] {
        names.count <= limit ? names : names.prefix(limit - 1) + ["+\(names.count - limit + 1)"]
    }

    var body: some View {
        let shown = shown, half = (shown.count + 1) / 2
        if shown.isEmpty {
            EmptyView()
        } else if lines == 1 || shown.count < 3 {
            Names(names: shown, joint: ", ", size: size, s: s)
        } else {
            ViewThatFits(in: .horizontal) {
                Names(names: shown, joint: ", ", size: size, s: s, whole: true).fixedSize()
                VStack(spacing: 1) {
                    Names(names: Array(shown[..<half]), joint: ", ", size: size, s: s, tail: ",")
                    Names(names: Array(shown[half...]), joint: ", ", size: size, s: s)
                }
            }
        }
    }
}

/// When the list was read, on one read a while ago.
private struct ReadAt: View {
    let date: Date

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "clock").imageScale(.small)
            Text(GamesWords.time(date)).monospacedDigit()
        }
        .fixedSize()
    }
}

private struct Watching: View {
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "eye.fill").imageScale(.small)
            Text("\(count)").monospacedDigit()
        }
        .fixedSize()
    }
}

/// Columns of one width, whose ideal is the widest one's: ViewThatFits then sees whether every
/// column fits its share.
private struct EqualColumns: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let width = proposal.width.map { ($0 - gaps) / CGFloat(max(1, subviews.count)) }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)) }
        let column = width ?? sizes.map(\.width).max() ?? 0
        return CGSize(width: column * CGFloat(subviews.count) + gaps, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = CGFloat(max(1, subviews.count))
        let width = (bounds.width - spacing * (count - 1)) / count
        for (i, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(i) * (width + spacing) + width / 2, y: bounds.midY), anchor: .center,
                       proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

// MARK: - The face

/// One state in one family, filling the frame it is given (the widget's content, inside the
/// system's margins). Dynamic Type grows the words as far as there is room for them; the suits and
/// the big scores keep the frame's size.
struct GamesFace: View {
    let state: GamesState
    let family: GamesFamily
    var look = GamesLook()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if family == .inline {
            InlineFace(state: state)
        } else {
            GeometryReader { geo in
                let k = family.scale(in: geo.size), scales = Self.types(GamesFamily.typeFactor(typeSize)).map { GamesScale(k: k, t: k * $0) }
                Group {
                    switch family {
                    case .small: SmallFace(state: state, look: look, scales: scales, width: geo.size.width)
                    case .medium: MediumFace(state: state, look: look, scales: scales, width: geo.size.width)
                    // small enough to grow as a whole
                    case .lock, .inline: ViewThatFits { ForEach(scales, id: \.t) { LockFace(state: state, look: look, s: GamesScale(k: $0.t, t: $0.t)) } }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: family == .lock ? .leading : .center)
            }
        }
    }

    /// The text sizes to try, largest first.
    static func types(_ asked: CGFloat) -> [CGFloat] {
        asked > 1 ? [asked, 1 + (asked - 1) * 2 / 3, 1 + (asked - 1) / 3, 1] : [asked]
    }
}

/// `content` with the largest words whose lines fit the frame's height, at the frame's width.
private struct Tallest<Content: View>: View {
    let scales: [GamesScale], width: CGFloat
    @ViewBuilder let content: (GamesScale) -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(scales, id: \.t) { content($0).frame(width: width) }
        }
    }
}

/// What a game tries, first to last (ViewThatFits): the words' size, then the scores', names on
/// one line, then a line each. The last is what stays when nothing fits.
private struct Fit: Identifiable {
    let id: Int
    let s: GamesScale, size: CGFloat, stacked: Bool

    static func list(_ scales: [GamesScale], _ sizes: [CGFloat], stacked: [CGFloat] = []) -> [Fit] {
        scales.enumerated().flatMap { n, s -> [(GamesScale, CGFloat, Bool)] in
            // larger words try fewer sizes: the last of them is only for the last resort
            let last = n == scales.count - 1, one = last ? sizes : Array(sizes.dropFirst()), two = last ? stacked : Array(stacked.dropFirst().dropLast())
            return one.map { (s, $0, false) } + two.map { (s, $0, true) }
        }
        .enumerated().map { Fit(id: $0, s: $1.0, size: $1.1, stacked: $1.2) }
    }
}

private extension GamesState {
    /// The words under the suits when there is no item to show.
    var notice: String {
        switch self {
        case .list: return GamesWords.nothing
        case .expired: return GamesWords.expired
        case .signedOut: return GamesWords.signedOut
        }
    }
    /// When an aged list was read.
    var agedAt: Date? { if case .list(_, let readAt, true) = self { return readAt } else { return nil } }
}

private extension View {
    /// Takes the width it is given but asks for none, so ViewThatFits does not count it: for a
    /// name that has the whole line whatever the score's size.
    func anyWidth(_ alignment: Alignment = .leading) -> some View {
        frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: alignment)
    }

    /// One spoken element (VoiceOver) in words.
    func spoken(_ words: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(words)
    }
}

/// The suits and a line: nothing on, too old, signed out.
private struct Notice: View {
    let state: GamesState, look: GamesLook, s: GamesScale, suit: CGFloat, gap: CGFloat, text: CGFloat
    var spacing: CGFloat = 14
    var alignment = HorizontalAlignment.center

    var body: some View {
        VStack(alignment: alignment, spacing: spacing * s.k) {
            Growing(s: s) { Suits(look: look, size: suit * $0.t, gap: gap * $0.t) }
            Text(state.notice).font(s.font(text, .medium)).foregroundStyle(look.ink2)
                .lineLimit(2).multilineTextAlignment(alignment == .center ? .center : .leading)
            if let readAt = state.agedAt {
                ReadAt(date: readAt).font(s.font(12, .medium)).foregroundStyle(look.ink2)
                    .padding(.top, -spacing * s.k * 0.6)
            }
        }
        .spoken(state.notice + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
    }
}

// MARK: - Small

private struct SmallFace: View {
    let state: GamesState, look: GamesLook, scales: [GamesScale], width: CGFloat

    var body: some View {
        let items = state.items
        if let first = items.first {
            let rest = GamesWords.rest(items.dropFirst())
            Group {
                switch first {
                case .lobby(let l):
                    let dense = l.members.count > 2 || state.agedAt != nil && rest != nil
                    framed(rest) { lobby(l, dense: dense, $0) }
                case .game(let g): if g.sides.count == 2 { teams(g, rest) } else { solo(g, rest) }
                case .tournament(let t): framed(rest) { tournament(t, $0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .spoken(GamesWords.spoken(first) + GamesWords.spokenEnd(rest: rest, readAt: state.agedAt))
        } else {
            Tallest(scales: scales, width: width) { Notice(state: state, look: look, s: $0, suit: 24, gap: 10, text: 14) }
        }
    }

    /// The item centred in the light, what else is on under it.
    private func framed(_ rest: String?, @ViewBuilder _ content: @escaping (GamesScale) -> some View) -> some View {
        Tallest(scales: scales, width: width) { s in
            VStack(spacing: 0) {
                content(s).frame(maxHeight: .infinity)
                if rest != nil || state.agedAt != nil {
                    FootLine(s: s) { s, short in
                        HStack(spacing: 10 * s.k) {
                            // short: "+1"
                            if let rest { Text(short ? String(rest.prefix { $0 != " " }) : rest).monospacedDigit() }
                            if let readAt = state.agedAt { ReadAt(date: readAt) }
                        }
                        .font(s.font(12, .medium)).lineLimit(1)
                    }
                    .foregroundStyle(look.ink2)
                }
            }
        }
    }

    private func lobby(_ l: GamesLobby, dense: Bool, _ s: GamesScale) -> some View {
        VStack(spacing: 0) {
            Growing(s: s) { Seats(lobby: l, look: look, size: 20 * $0.t, gap: 7 * $0.t, count: $0.font(17, .semibold)) }
            title(l.name, s).padding(.top, (dense ? 8 : 12) * s.k)
            Members(names: l.members.map(look.name), size: 14, s: s).foregroundStyle(look.ink2).padding(.top, 3 * s.k)
        }
    }

    private func title(_ name: String, _ s: GamesScale) -> some View {
        Text(name).font(s.font(17, .semibold)).foregroundStyle(look.ink)
            .lineLimit(2).minimumScaleFactor(s.low(17) / s.text(17)).multilineTextAlignment(.center)
    }

    private func tournament(_ t: GamesTournament, _ s: GamesScale) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "trophy.fill").font(.system(size: 28 * s.k)).foregroundStyle(look.gold).widgetAccentable()
            title(t.name, s).padding(.top, 11 * s.k)
            Text(GamesWords.phase(t)).font(s.font(14)).monospacedDigit().foregroundStyle(look.ink2)
                .lineLimit(1).minimumScaleFactor(s.low(14) / s.text(14)).padding(.top, 3 * s.k)
        }
    }

    /// Two teams, the names over their score, and a line under both for the rest. Names that fit
    /// on one line let the score be as big as the height allows; longer ones take a line each, the
    /// score beside the second; names too long even for that are cut only there.
    private func teams(_ g: GamesGame, _ rest: String?) -> some View {
        let digits = g.sides.map { GamesWords.score($0.score).count }.max() ?? 1
        return ViewThatFits {
            ForEach(Fit.list(scales, [44, 40, 36, 32], stacked: [40, 34, 28, digits < 4 ? 34 : digits == 4 ? 28 : 22])) {
                teams(g, rest, $0)
            }
        }
    }

    private func teams(_ g: GamesGame, _ rest: String?, _ fit: Fit) -> some View {
        let s = fit.s
        return VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { i in
                if i > 0 { Rectangle().fill(look.line).frame(height: 0.5).padding(.vertical, 3 * s.k) }
                Group {
                    if fit.stacked {
                        // the names over the score decide the size; beside it when both fit there
                        over(g.sides[i], i, fit).hidden().overlay {
                            ViewThatFits(in: .horizontal) {
                                beside(g.sides[i], i, fit)
                                over(g.sides[i], i, fit)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            nameLine(g.sides[i].names, i, s, whole: true)
                            number(g.sides[i].score, fit)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            foot(g, rest, s)
        }
    }

    private func nameLine(_ names: [String], _ i: Int, _ s: GamesScale, tail: String = "", whole: Bool = false) -> some View {
        Names(names: names.map(look.name), joint: "/", size: 15, s: s, weight: .semibold, tail: tail, whole: whole)
            .foregroundStyle(look.side(i)).accentedNames().frame(height: s.line(15))
    }

    private func number(_ score: Int, _ fit: Fit) -> some View {
        Text(GamesWords.score(score)).font(fit.s.number(fit.size)).monospacedDigit().foregroundStyle(look.ink)
            .fixedSize().frame(height: fit.s.digits(fit.size))
    }

    /// Both names at the left of the score.
    private func beside(_ side: GamesGame.Side, _ i: Int, _ fit: Fit) -> some View {
        HStack(spacing: 3 * fit.s.k) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(side.names.indices, id: \.self) { n in
                    nameLine([side.names[n]], i, fit.s, tail: n < side.names.count - 1 ? "/" : "")
                }
            }
            Spacer(minLength: 0)
            number(side.score, fit)
        }
    }

    /// The first name has the whole line, the second shares its line with the score.
    private func over(_ side: GamesGame.Side, _ i: Int, _ fit: Fit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if side.names.count > 1 { nameLine([side.names[0]], i, fit.s, tail: "/").anyWidth() }
            HStack(spacing: 3 * fit.s.k) {
                nameLine(side.names.count > 1 ? Array(side.names.dropFirst()) : side.names, i, fit.s)
                Spacer(minLength: 0)
                number(side.score, fit)
            }
        }
    }

    /// The line under the scores: the hand, and at the right the age, what else is on or who watches.
    private func foot(_ g: GamesGame, _ rest: String?, _ s: GamesScale) -> some View {
        FootLine(s: s) { s, short in
            HStack(spacing: 0) {
                // the age needs the room more than the hand does
                if let hand = g.hand, !short { Text("Hand \(hand)").fixedSize() }
                Spacer(minLength: 5 * s.k)
                if let readAt = state.agedAt { ReadAt(date: readAt) } else if let rest { Text(rest).fixedSize() } else if g.watching > 0 { Watching(count: g.watching) }
            }
            .font(s.font(12, .medium)).monospacedDigit()
        }
        .foregroundStyle(look.ink2).anyWidth().frame(height: s.line(12)).padding(.top, 3 * s.k)
    }

    /// Get Your Bid: a line for each seat.
    private func solo(_ g: GamesGame, _ rest: String?) -> some View {
        let digits = g.sides.map { GamesWords.score($0.score).count }.max() ?? 1
        return ViewThatFits {
            ForEach(Fit.list(scales, [34, 30, 26, 22, digits < 4 ? 26 : 22])) { solo(g, rest, $0) }
        }
    }

    private func solo(_ g: GamesGame, _ rest: String?, _ fit: Fit) -> some View {
        VStack(spacing: 0) {
            ForEach(g.sides.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(look.line).frame(height: 0.5) }
                HStack(spacing: 3 * fit.s.k) {
                    Names(names: g.sides[i].names.map(look.name), joint: "/", size: 16, s: fit.s, weight: .semibold)
                        .foregroundStyle(look.side(i)).accentedNames()
                    Spacer(minLength: 0)
                    number(g.sides[i].score, fit)
                }
                .frame(minHeight: fit.s.line(16), maxHeight: .infinity)
            }
            foot(g, rest, fit.s)
        }
    }
}

// MARK: - Medium

private struct MediumFace: View {
    let state: GamesState, look: GamesLook, scales: [GamesScale], width: CGFloat

    var body: some View {
        let items = state.items
        switch items.count {
        case 0:
            Tallest(scales: scales, width: width) { Notice(state: state, look: look, s: $0, suit: 30, gap: 16, text: 17, spacing: 16) }
        case 1:
            one(items[0]).frame(maxWidth: .infinity, maxHeight: .infinity)
                .spoken(GamesWords.spoken(items[0]) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        default:
            // large words get two rows; the rest are counted
            let count = GamesFamily.mediumRows(type: (scales.first?.t ?? 1) / (scales.first?.k ?? 1))
            Tallest(scales: scales, width: width) { rows(items, count, $0) }
        }
    }

    // MARK: One thing on

    @ViewBuilder private func one(_ item: GamesItem) -> some View {
        switch item {
        case .lobby(let l):
            Tallest(scales: scales, width: width) { s in
                VStack(spacing: 0) {
                    Growing(s: s) { Seats(lobby: l, look: look, size: 32 * $0.t, gap: 14 * $0.t, count: $0.font(26, .semibold)) }
                    title(l.name, s).padding(.top, 14 * s.k)
                    Members(names: l.members.map(look.name), size: 16, s: s, limit: 8).foregroundStyle(look.ink2).padding(.top, 3 * s.k)
                    aged(s)
                }
            }
        case .game(let g): game(g)
        case .tournament(let t):
            Tallest(scales: scales, width: width) { s in
                VStack(spacing: 0) {
                    Image(systemName: "trophy.fill").font(.system(size: 34 * s.k)).foregroundStyle(look.gold).widgetAccentable()
                    title(t.name, s).padding(.top, 12 * s.k)
                    Text(GamesWords.phase(t)).font(s.font(16)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1).padding(.top, 3 * s.k)
                    aged(s)
                }
            }
        }
    }

    private func title(_ name: String, _ s: GamesScale) -> some View {
        Text(name).font(s.font(22, .semibold)).foregroundStyle(look.ink).lineLimit(1).minimumScaleFactor(s.low(22) / s.text(22))
    }

    @ViewBuilder private func aged(_ s: GamesScale) -> some View {
        if let readAt = state.agedAt {
            ReadAt(date: readAt).font(s.font(13, .medium)).foregroundStyle(look.ink2).padding(.top, 6 * s.k)
        }
    }

    /// The sides across, big scores under the names; names too long for one line take a line each
    /// on every side alike.
    private func game(_ g: GamesGame) -> some View {
        ViewThatFits {
            ForEach(Fit.list(scales, [60, 54, 48, 42], stacked: [50, 44, 38, 32, g.sides.count == 2 ? 38 : 30])) { game(g, $0) }
        }
    }

    private func game(_ g: GamesGame, _ fit: Fit) -> some View {
        let s = fit.s, gap = 24 * s.k
        return VStack(spacing: 0) {
            EqualColumns(spacing: gap) {
                ForEach(g.sides.indices, id: \.self) { i in
                    let names = g.sides[i].names.map(look.name)
                    VStack(spacing: 3 * s.k) {
                        Group {
                            if fit.stacked {
                                VStack(spacing: 0) {
                                    ForEach(names.indices, id: \.self) { n in
                                        Names(names: [names[n]], joint: "/", size: 16, s: s, weight: .semibold, tail: n < names.count - 1 ? "/" : "")
                                            .anyWidth(.center).frame(height: s.line(16))
                                    }
                                }
                            } else {
                                Names(names: names, joint: "/", size: 18, s: s, weight: .semibold, whole: true)
                            }
                        }
                        .foregroundStyle(look.side(i)).accentedNames()
                        Text(GamesWords.score(g.sides[i].score)).font(s.number(fit.size)).monospacedDigit().foregroundStyle(look.ink)
                            .fixedSize().frame(height: s.digits(fit.size))
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if i > 0 { Rectangle().fill(look.line).frame(width: 0.5).padding(.vertical, 2).offset(x: -gap / 2) }
                    }
                }
            }
            HStack(spacing: 12 * s.k) {
                if let hand = g.hand { Text("Hand \(hand)").fixedSize() }
                if g.watching > 0 { Watching(count: g.watching) }
                if let readAt = state.agedAt { ReadAt(date: readAt) }
            }
            .font(s.font(14, .medium)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, (fit.stacked ? 7 : 12) * s.k)
        }
    }

    // MARK: Several

    /// At most `count` rows, each its own link; the rest are counted.
    private func rows(_ items: [GamesItem], _ count: Int, _ s: GamesScale) -> some View {
        let shown = Array(items.prefix(count)), big = shown.count < 3
        let rest = GamesWords.rest(items.dropFirst(count), full: true)
        let foot = rest != nil || state.agedAt != nil
        // the widest score holds the column, so "Hand" lines up from game to game
        let widest = shown.flatMap { item -> [String] in
            if case .game(let g) = item { return g.sides.map { GamesWords.score($0.score) } } else { return [] }
        }.max { $0.count < $1.count } ?? ""
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { n, item in
                if n > 0 { Rectangle().fill(look.line).frame(height: 0.5) }
                Link(destination: item.link.url) {
                    row(item, Row(s: s, big: big, tight: foot && !big), widest: widest)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .spoken(GamesWords.spoken(item))
                }
                .buttonStyle(.plain)
            }
            if foot {
                Growing(s: s) { s in
                    HStack(spacing: 8 * s.k) {
                        if let rest { Text(rest).monospacedDigit().lineLimit(1) }
                        Spacer(minLength: 0)
                        if let readAt = state.agedAt { ReadAt(date: readAt) }
                    }
                    .font(s.font(12, .medium))
                }
                .foregroundStyle(look.ink2).frame(height: s.line(12)).padding(.top, 2 * s.k)
                .spoken(String(GamesWords.spokenEnd(rest: rest, readAt: state.agedAt).dropFirst(2)))
            }
        }
    }

    private struct Row {
        let s: GamesScale, big: Bool, tight: Bool
        var head: CGFloat { big ? 17 : tight ? 14 : 15 }
        var sub: CGFloat { big ? 15 : 13 }
        var score: CGFloat { big ? 21 : tight ? 15 : 17 }
        /// Names and scores share a line's height, so they line up whatever their sizes.
        var line: CGFloat { max(s.line(head), (big ? 24 : tight ? 17 : 19) * s.t) }
        var gap: CGFloat { (big ? 12 : 10) * s.k }
    }

    private func head(_ name: String, _ r: Row) -> some View {
        Text(name).font(r.s.font(r.head, .semibold)).foregroundStyle(look.ink).lineLimit(1).minimumScaleFactor(r.s.low(r.head) / r.s.text(r.head))
    }

    private func hand(_ hand: Int, _ r: Row) -> some View {
        Text("Hand \(hand)").font(r.s.font(r.sub)).monospacedDigit().foregroundStyle(look.ink2).fixedSize()
    }

    @ViewBuilder private func row(_ item: GamesItem, _ r: Row, widest: String) -> some View {
        let s = r.s
        switch item {
        case .lobby(let l):
            // the seats share the name's line, so the names below have the whole width
            VStack(alignment: .leading, spacing: r.big ? 2 * s.k : 0) {
                HStack(spacing: 8 * s.k) {
                    head(l.name, r)
                    Spacer(minLength: 0)
                    Seats(lobby: l, look: look, size: (r.big ? 18 : 12) * s.k, gap: (r.big ? 6 : 3) * s.k, count: s.font(r.head, .semibold))
                }
                Members(names: l.members.map(look.name), size: r.sub, s: s, limit: 5, lines: 1).foregroundStyle(look.ink2)
            }
        case .game(let g) where g.sides.count > 2 && !r.big: soloAcross(g, r)
        case .game(let g):
            // the hand gives way to names that need its room
            ViewThatFits(in: .horizontal) {
                gameRow(g, r, widest: widest, hand: g.hand)
                gameRow(g, r, widest: widest, hand: nil)
            }
        case .tournament(let t):
            HStack(spacing: r.gap) {
                VStack(alignment: .leading, spacing: r.big ? 2 * s.k : 0) {
                    head(t.name, r)
                    Text(GamesWords.phase(t)).font(s.font(r.sub)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "trophy.fill").resizable().scaledToFit().frame(height: (r.big ? 24 : 18) * s.k)
                    .foregroundStyle(look.gold).widgetAccentable()
            }
        }
    }

    private func gameRow(_ g: GamesGame, _ r: Row, widest: String, hand: Int?) -> some View {
        // three seats' lines are smaller and closer together than two teams'
        let s = r.s, solo = g.sides.count > 2, height = solo ? s.line(15) : r.line
        return HStack(spacing: r.gap) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(g.sides.indices, id: \.self) { i in
                    Names(names: g.sides[i].names.map(look.name), joint: "/", size: solo ? 15 : r.head, s: s, weight: .semibold)
                        .foregroundStyle(look.side(i)).frame(height: height)
                }
            }
            .accentedNames()
            Spacer(minLength: 0)
            if let hand { self.hand(hand, r) }
            ZStack(alignment: .trailing) {
                Text(widest).hidden()
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(g.sides.indices, id: \.self) { i in Text(GamesWords.score(g.sides[i].score)).frame(height: height) }
                }
            }
            .font(s.font(solo ? 16 : r.score, .semibold)).monospacedDigit().foregroundStyle(look.ink).fixedSize()
        }
    }

    /// Get Your Bid in a short row: the seats side by side, each name over its score.
    private func soloAcross(_ g: GamesGame, _ r: Row) -> some View {
        HStack(spacing: r.gap) {
            ForEach(g.sides.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    Names(names: g.sides[i].names.map(look.name), joint: "/", size: r.head, s: r.s, weight: .semibold).foregroundStyle(look.side(i))
                        .accentedNames().frame(height: r.line)
                    Text(GamesWords.score(g.sides[i].score)).font(r.s.font(r.score, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                        .fixedSize().frame(height: r.line)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let hand = g.hand { self.hand(hand, r) }
        }
    }
}

// MARK: - Lock Screen

private struct LockFace: View {
    let state: GamesState, look: GamesLook, s: GamesScale
    private var k: CGFloat { s.k }

    var body: some View {
        let items = state.items
        if let first = items.first {
            let rest = GamesWords.rest(items.dropFirst())
            Group {
                switch first {
                case .lobby(let l):
                    VStack(alignment: .leading, spacing: 2 * k) {
                        Text(l.name).font(s.font(16, .semibold)).lineLimit(1)
                        Members(names: l.members.map(look.name), size: 14, s: s, limit: 3, lines: 1)
                        // the suits say the count again when the time needs its room
                        ViewThatFits(in: .horizontal) {
                            seats(l, rest, count: s.font(14, .semibold))
                            seats(l, rest, count: nil)
                        }
                        .padding(.top, 3 * k)
                    }
                case .game(let g):
                    // three seats fill the frame, unless the time needs a line
                    let solo = g.sides.count > 2, foot = !solo || state.agedAt != nil, dense = solo && foot
                    VStack(spacing: dense ? 0 : 1 * k) {
                        ForEach(g.sides.indices, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline, spacing: 3 * k) {
                                Names(names: g.sides[i].names.map(look.name), joint: "/", size: dense ? 14 : 16, s: s, weight: .semibold)
                                Spacer(minLength: 0)
                                Text(GamesWords.score(g.sides[i].score)).font(s.font(dense ? 15 : 18, .semibold)).monospacedDigit().fixedSize()
                            }
                        }
                        if foot {
                            HStack(spacing: 6 * k) {
                                if let hand = g.hand { Text("Hand \(hand)").monospacedDigit().fixedSize() }
                                Spacer(minLength: 0)
                                end(rest)
                            }
                            .font(s.font(13, .medium))
                        }
                    }
                case .tournament(let t):
                    VStack(alignment: .leading, spacing: 2 * k) {
                        HStack(spacing: 5 * k) {
                            Image(systemName: "trophy.fill").font(s.font(13)).widgetAccentable()
                            Text(t.name).lineLimit(1)
                        }
                        .font(s.font(16, .semibold))
                        Text(GamesWords.phase(t)).font(s.font(14)).monospacedDigit().lineLimit(1)
                        end(rest)
                    }
                }
            }
            .foregroundStyle(look.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .spoken(GamesWords.spoken(first) + GamesWords.spokenEnd(rest: rest, readAt: state.agedAt))
        } else {
            Notice(state: state, look: look, s: s, suit: 18, gap: 8, text: 15, spacing: 8, alignment: .leading)
        }
    }

    private func seats(_ l: GamesLobby, _ rest: String?, count: Font?) -> some View {
        HStack(spacing: 6 * k) {
            Seats(lobby: l, look: look, size: 14 * k, gap: 4 * k, count: count)
            Spacer(minLength: 0)
            end(rest)
        }
    }

    /// The age wins over what else is on: there is room for one.
    @ViewBuilder private func end(_ rest: String?) -> some View {
        if let readAt = state.agedAt {
            ReadAt(date: readAt).font(s.font(13, .medium))
        } else if let rest {
            Text(rest).font(s.font(13, .medium)).monospacedDigit().fixedSize()
        }
    }
}

/// The line above the clock: a symbol and one line, the longest that fits. The system draws it.
private struct InlineFace: View {
    let state: GamesState

    var body: some View {
        if let first = state.items.first {
            ViewThatFits {
                ForEach(lines(first), id: \.self) { Label($0, systemImage: symbol(first)) }
            }
            .spoken(GamesWords.spoken(first) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        } else {
            Label(state.notice, systemImage: symbol(nil))
        }
    }

    /// An aged item says when, while it fits.
    private func lines(_ item: GamesItem) -> [String] {
        let lines = GamesWords.inline(item)
        guard let readAt = state.agedAt else { return lines }
        return lines.map { "\($0), \(GamesWords.time(readAt))" } + lines
    }

    /// The clock says the list is aged also where the time does not fit.
    private func symbol(_ item: GamesItem?) -> String {
        if state.agedAt != nil { return "clock" }
        if case .tournament = item { return "trophy.fill" } else { return "suit.spade.fill" }
    }
}

// MARK: - Samples

/// The gallery's and the placeholder's content: made-up people.
enum GamesSample {
    static let list = GamesList(
        lobbies: [GamesLobby(id: "sample-lobby", name: "June's Game", members: ["June", "Walter"])],
        games: [GamesGame(id: "sample-game", hand: 7, watching: 1,
                          sides: [.init(names: ["Ada", "Felix"], score: 142), .init(names: ["Nora", "Hugo"], score: 97)])])

    static func state(at date: Date) -> GamesState { .list(list, readAt: date, aged: false) }
}

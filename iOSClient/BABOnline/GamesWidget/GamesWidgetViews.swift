import SwiftUI
import WidgetKit

// The games widget's looks (docs/claude/ios-widget.md, Looks): a piece of the card table under its
// lamp. Seats are suits, filled when taken and hollow when open. One thing on sits centred in the
// light (a poster), in large and extra large widgets also each of a few; more are rows, words at
// the left, seats or scores at the right. Compiled into the app (GamesWidgetTests draws every
// state) and the widget extension.

enum GamesFamily: CaseIterable {
    case small, medium, large, extraLarge, lock, inline

    init(_ family: WidgetFamily) {
        #if os(iOS)
        switch family {
        case .systemSmall: self = .small
        case .systemLarge: self = .large
        case .systemExtraLarge: self = .extraLarge
        case .accessoryRectangular: self = .lock
        case .accessoryInline: self = .inline
        default: self = .medium
        }
        #else
        switch family {
        case .systemSmall: self = .small
        case .systemLarge: self = .large
        case .systemExtraLarge: self = .extraLarge
        default: self = .medium
        }
        #endif
    }

    /// The content size the type sizes below are for (a Mac's widget inside its margins).
    var design: CGSize {
        switch self {
        case .small: return CGSize(width: 138, height: 138)
        case .medium: return CGSize(width: 332, height: 138)
        case .large: return CGSize(width: 332, height: 350)
        case .extraLarge: return CGSize(width: 720, height: 350)
        case .lock, .inline: return CGSize(width: 172, height: 76)
        }
    }

    /// The sizes' factor in a frame of `size`: smaller screens have smaller widgets.
    func scale(in size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(size.width / design.width, size.height / design.height, 1.15)
    }

    /// The most things shown at once, by how large the words are: the rest are counted.
    func rows(type: CGFloat) -> Int {
        let large = type >= 1.2
        switch self {
        case .small, .lock, .inline: return 1
        case .medium: return large ? 2 : 3
        case .large: return large ? 5 : 7
        case .extraLarge: return large ? 10 : 14
        }
    }
    /// Where a tap goes that hits no link of an item's own: the one item, or the app.
    func link(_ state: GamesState) -> GamesLink {
        rows(type: 1) > 1 && state.items.count > 1 ? .app : state.link
    }
    /// The most any family shows (GamesWidgetReloader).
    static let mostRows = allCases.map { $0.rows(type: 1) }.max() ?? 1

    /// Where `count` things are few enough for a poster each: how many each column holds. nil: rows.
    func posters(_ count: Int) -> [Int]? {
        switch (self, count) {
        case (_, 1): return [1]
        case (.large, 2): return [2]
        case (.extraLarge, 2): return [1, 1]
        case (.extraLarge, 3): return [1, 2]
        case (.extraLarge, 4): return [2, 2]
        default: return nil
        }
    }

    /// What `lines` rows under each other try, largest first; medium has one size for each number.
    func rowSizes(_ lines: Int, foot: Bool) -> [GamesRowSize] {
        if self == .medium { return [lines < 3 ? .big : foot ? .tight : .compact] }
        let sizes: [GamesRowSize] = [.huge, .roomy, .big, .middle, .compact]
        return Array(sizes.dropFirst(lines > 5 ? 4 : max(0, lines - 3)))
    }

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

/// The sizes of a row among several, at the design's scale.
struct GamesRowSize: Equatable {
    let head, sub, score, line, suit, suitGap, cup, gap, lead: CGFloat
    /// Get Your Bid's names with a line each; nil: side by side.
    var solo: CGFloat?

    var stacksThree: Bool { solo != nil }
    /// There is room for a lobby's name on two lines (not in medium).
    var wraps: Bool { solo != nil }
    var three: CGFloat { solo ?? head }

    static let tight = GamesRowSize(head: 14, sub: 13, score: 15, line: 17, suit: 12, suitGap: 3, cup: 18, gap: 10, lead: 0)
    static let compact = GamesRowSize(head: 15, sub: 13, score: 17, line: 19, suit: 12, suitGap: 3, cup: 18, gap: 10, lead: 0)
    static let big = GamesRowSize(head: 17, sub: 15, score: 21, line: 24, suit: 18, suitGap: 6, cup: 24, gap: 12, lead: 2, solo: 15)
    /// Between compact and big: a lobby's long name on two lines where five rows leave less room.
    static let middle = GamesRowSize(head: 16, sub: 14, score: 19, line: 21, suit: 15, suitGap: 4, cup: 21, gap: 11, lead: 1, solo: 14)
    static let roomy = GamesRowSize(head: 19, sub: 16, score: 26, line: 29, suit: 21, suitGap: 7, cup: 29, gap: 14, lead: 3, solo: 17)
    static let huge = GamesRowSize(head: 22, sub: 18, score: 32, line: 36, suit: 25, suitGap: 9, cup: 36, gap: 16, lead: 4, solo: 20)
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

/// Lines of one height, as high as the highest asks for; a view may span several.
private struct EqualLines: Layout {
    struct Span: LayoutValueKey { static let defaultValue = 1 }
    let count: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let line = proposal.height.map { $0 / CGFloat(count) }
        let sizes = subviews.map { view -> CGSize in
            let span = CGFloat(view[Span.self]), size = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: line.map { $0 * span }))
            return CGSize(width: size.width, height: size.height / span)
        }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: proposal.height ?? (sizes.map(\.height).max() ?? 0) * CGFloat(count))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let line = bounds.height / CGFloat(max(1, count))
        var y = bounds.minY
        for view in subviews {
            let height = line * CGFloat(view[Span.self])
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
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
                    case .medium, .large, .extraLarge: WideFace(state: state, family: family, look: look, scales: scales, width: geo.size.width)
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
    var read: CGFloat = 12
    var alignment = HorizontalAlignment.center

    var body: some View {
        VStack(alignment: alignment, spacing: spacing * s.k) {
            Growing(s: s) { Suits(look: look, size: suit * $0.t, gap: gap * $0.t) }
            Text(state.notice).font(s.font(text, .medium)).foregroundStyle(look.ink2)
                .lineLimit(2).multilineTextAlignment(alignment == .center ? .center : .leading)
            if let readAt = state.agedAt {
                ReadAt(date: readAt).font(s.font(read, .medium)).foregroundStyle(look.ink2)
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

// MARK: - Medium, large and extra large

/// The sizes of one thing on, centred in its space (a poster).
private struct Poster {
    var suit: CGFloat = 32, gap: CGFloat = 14, count: CGFloat = 26, cup: CGFloat = 34
    var title: CGFloat = 22, sub: CGFloat = 16, foot: CGFloat = 14, read: CGFloat = 13
    /// The sides' names on one line, and with a line each.
    var name: CGFloat = 18, stackedName: CGFloat = 16
    /// Three names side by side, where the longest needs it.
    var nameOfThree: CGFloat = 16
    /// The scores' sizes, times those a game tries (`Fit`), and with three sides.
    var score: CGFloat = 1, scoreOfThree: CGFloat = 1
    /// Between the sides.
    var between: CGFloat = 24
    /// The spaces between the parts, times medium's.
    var space: CGFloat = 1
    /// Tall: the sides one under the other, a lobby's count under its suits.
    var tall = false

    static let medium = Poster()
    /// Half of a large widget, a quarter of an extra large one.
    static let half = Poster(suit: 38, gap: 16, count: 30, cup: 42, title: 25, sub: 17, name: 20, score: 1.2, scoreOfThree: 1.1, between: 18, space: 1.1)
    /// The first of an extra large widget's odd number of things, two rows high.
    static let lead = Poster(suit: 44, gap: 20, count: 36, cup: 56, title: 29, sub: 20, foot: 16, name: 22, stackedName: 17, score: 1.3, scoreOfThree: 1.15, space: 1.3)
    static let large = Poster(suit: 54, gap: 24, count: 84, cup: 92, title: 32, sub: 21, foot: 18, read: 16, name: 27, stackedName: 23, nameOfThree: 23,
                              score: 1.9, scoreOfThree: 1.28, space: 1.6, tall: true)
    static let extraLarge = Poster(suit: 76, gap: 34, count: 62, cup: 104, title: 46, sub: 30, foot: 24, read: 20, name: 38, stackedName: 33, nameOfThree: 28,
                                   score: 2.7, scoreOfThree: 2, between: 52, space: 2.2)
}

private struct WideFace: View {
    let state: GamesState, family: GamesFamily, look: GamesLook, scales: [GamesScale], width: CGFloat

    private var k: CGFloat { scales.first?.k ?? 1 }
    /// Between extra large's two columns.
    private var columnGap: CGFloat { 36 * k }
    private var columnWidth: CGFloat { family == .extraLarge ? (width - columnGap) / 2 : width }

    var body: some View {
        let items = state.items
        if items.isEmpty {
            Tallest(scales: scales, width: width) { s in
                switch family {
                case .extraLarge: Notice(state: state, look: look, s: s, suit: 72, gap: 38, text: 34, spacing: 34, read: 22)
                case .large: Notice(state: state, look: look, s: s, suit: 54, gap: 26, text: 24, spacing: 26, read: 17)
                default: Notice(state: state, look: look, s: s, suit: 30, gap: 16, text: 17, spacing: 16)
                }
            }
        } else if let columns = family.posters(items.count) {
            posters(items, columns)
        } else {
            // large words get fewer rows; the rest are counted
            rows(items, family.rows(type: (scales.first?.t ?? 1) / k))
        }
    }

    // MARK: One thing on, or a few

    /// `columns`: how many posters each column holds.
    @ViewBuilder private func posters(_ items: [GamesItem], _ columns: [Int]) -> some View {
        if items.count == 1 {
            Group {
                if case .game(let g) = items[0] {
                    ViewThatFits { ForEach(fits([g])) { alone(items[0], $0) } }
                } else {
                    Tallest(scales: scales, width: width) { alone(items[0], Fit(id: 0, s: $0, size: 60, stacked: false)) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .spoken(GamesWords.spoken(items[0]) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        } else {
            several(items, columns)
        }
    }

    private func alone(_ item: GamesItem, _ fit: Fit) -> some View {
        poster(item, family == .medium ? .medium : family == .large ? .large : .extraLarge, fit, width, readAt: state.agedAt)
    }

    private func fits(_ games: [GamesGame]) -> [Fit] {
        Fit.list(scales, [60, 54, 48, 42], stacked: [50, 44, 38, 32, games.allSatisfy { $0.sides.count == 2 } ? 38 : 30])
    }

    /// The posters try the same sizes together, so that two games' scores are of one size.
    private func several(_ items: [GamesItem], _ columns: [Int]) -> some View {
        let games = items.compactMap { if case .game(let g) = $0 { return g } else { return nil } }
        return ViewThatFits {
            ForEach(games.isEmpty ? scales.enumerated().map { Fit(id: $0, s: $1, size: 60, stacked: false) } : fits(games)) { fit in
                VStack(spacing: 0) {
                    across(columns.count) { c in
                        let first = columns[..<c].reduce(0, +)
                        VStack(spacing: 0) {
                            ForEach(Array(items[first..<first + columns[c]].enumerated()), id: \.element.id) { n, item in
                                if n > 0 { line }
                                linked(item, .center) { poster(item, columns[c] == 1 ? .large : .half, fit, columnWidth, readAt: nil) }
                            }
                        }
                    }
                    foot(nil, fit.s)
                }
            }
        }
    }

    private var line: some View { Rectangle().fill(look.line).frame(height: 0.5) }

    /// Columns of one width with a line between them.
    private func across(_ count: Int, @ViewBuilder _ column: @escaping (Int) -> some View) -> some View {
        EqualColumns(spacing: columnGap) {
            ForEach(0..<count, id: \.self) { c in
                column(c).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        if c > 0 { Rectangle().fill(look.line).frame(width: 0.5).offset(x: -columnGap / 2) }
                    }
            }
        }
    }

    /// One of several things: its share of the space is its own link and one spoken element.
    private func linked(_ item: GamesItem, _ alignment: Alignment, @ViewBuilder _ content: () -> some View) -> some View {
        Link(destination: item.link.url) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .contentShape(Rectangle())
                .spoken(GamesWords.spoken(item))
        }
        .buttonStyle(.plain)
    }

    /// `width`: the poster's own, which only a game's scores may ask to be narrower than.
    @ViewBuilder private func poster(_ item: GamesItem, _ p: Poster, _ fit: Fit, _ width: CGFloat, readAt: Date?) -> some View {
        let s = fit.s
        switch item {
        case .game(let g):
            if fit.stacked && !p.tall && state.items.count > 1 {
                // the other game's names need a line each; these keep one line where they fit it
                Group { if g.sides.count > 2 { list(g, p, fit) } else { game(g, p, fit, readAt: readAt) } }.hidden().overlay {
                    ViewThatFits(in: .horizontal) {
                        game(g, p, fit, readAt: readAt, oneLine: true)
                        if g.sides.count > 2 { list(g, p, fit) } else { game(g, p, fit, readAt: readAt) }
                    }
                }
            } else {
                game(g, p, fit, readAt: readAt)
            }
        case .lobby(let l):
            VStack(spacing: 0) {
                if p.tall {
                    // as big as a game's score
                    Seats(lobby: l, look: look, size: p.suit * s.k, gap: p.gap * s.k, count: nil)
                    Text(l.countText).font(s.number(p.count)).monospacedDigit().foregroundStyle(look.ink)
                        .fixedSize().frame(height: s.digits(p.count)).padding(.top, 14 * s.k)
                } else {
                    Growing(s: s) { Seats(lobby: l, look: look, size: p.suit * $0.t, gap: p.gap * $0.t, count: $0.font(p.count, .semibold)) }
                }
                title(l.name, p, s).padding(.top, 14 * p.space * s.k)
                Members(names: l.members.map(look.name), size: p.sub, s: s, limit: 8).foregroundStyle(look.ink2).padding(.top, 3 * p.space * s.k)
                aged(readAt, p, s)
            }
            .frame(width: width).anyWidth(.center)
        case .tournament(let t):
            VStack(spacing: 0) {
                Image(systemName: "trophy.fill").font(.system(size: p.cup * s.k)).foregroundStyle(look.gold).widgetAccentable()
                title(t.name, p, s).padding(.top, 12 * p.space * s.k)
                Text(GamesWords.phase(t)).font(s.font(p.sub)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1).padding(.top, 3 * p.space * s.k)
                aged(readAt, p, s)
            }
            .frame(width: width).anyWidth(.center)
        }
    }

    private func title(_ name: String, _ p: Poster, _ s: GamesScale) -> some View {
        Text(name).font(s.font(p.title, .semibold)).foregroundStyle(look.ink)
            .lineLimit(p.tall ? 2 : 1).minimumScaleFactor(s.low(p.title) / s.text(p.title)).multilineTextAlignment(.center)
    }

    @ViewBuilder private func aged(_ readAt: Date?, _ p: Poster, _ s: GamesScale) -> some View {
        if let readAt {
            ReadAt(date: readAt).font(s.font(p.read, .medium)).foregroundStyle(look.ink2).padding(.top, 6 * p.space * s.k)
        }
    }

    /// The sides across (tall: one under the other), big scores under the names; names too long
    /// for one line take a line each on every side alike.
    private func game(_ g: GamesGame, _ p: Poster, _ fit: Fit, readAt: Date?, oneLine: Bool = false) -> some View {
        let s = fit.s, gap = p.between * s.k
        return VStack(spacing: 0) {
            if p.tall {
                VStack(spacing: 0) {
                    ForEach(g.sides.indices, id: \.self) { i in
                        if i > 0 { line.padding(.vertical, (g.sides.count > 2 ? 8 : 13) * s.k) }
                        side(g, i, p, fit, oneLine: oneLine)
                    }
                }
            } else {
                EqualColumns(spacing: gap) {
                    ForEach(g.sides.indices, id: \.self) { i in
                        side(g, i, p, fit, oneLine: oneLine)
                            .overlay(alignment: .leading) {
                                if i > 0 { Rectangle().fill(look.line).frame(width: 0.5).padding(.vertical, 2).offset(x: -gap / 2) }
                            }
                    }
                }
            }
            HStack(spacing: 12 * p.space * s.k) {
                if let hand = g.hand { Text("Hand \(hand)").fixedSize() }
                if g.watching > 0 { Watching(count: g.watching) }
                if let readAt { ReadAt(date: readAt) }
            }
            .font(s.font(p.foot, .medium)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, (fit.stacked ? 7 : 12) * p.space * s.k)
        }
    }

    /// Three names too long to stand side by side: a line for each seat.
    private func list(_ g: GamesGame, _ p: Poster, _ fit: Fit) -> some View {
        let s = fit.s
        return VStack(spacing: 0) {
            ForEach(g.sides.indices, id: \.self) { i in
                if i > 0 { line.padding(.vertical, 4 * s.k) }
                HStack(spacing: 8 * s.k) {
                    Names(names: g.sides[i].names.map(look.name), joint: "/", size: p.name, s: s, weight: .semibold)
                        .foregroundStyle(look.side(i)).accentedNames().anyWidth()
                    Text(GamesWords.score(g.sides[i].score)).font(s.number(34)).monospacedDigit().foregroundStyle(look.ink)
                        .fixedSize().frame(height: s.digits(34))
                }
            }
            if let hand = g.hand {
                Text("Hand \(hand)").font(s.font(p.foot, .medium)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, 5 * s.k)
            }
        }
    }

    private func side(_ g: GamesGame, _ i: Int, _ p: Poster, _ fit: Fit, oneLine: Bool) -> some View {
        let s = fit.s, names = g.sides[i].names.map(look.name), size = fit.size * (g.sides.count > 2 ? p.scoreOfThree : p.score)
        let small = g.sides.count > 2 ? p.nameOfThree : p.stackedName
        let longest = (g.sides.flatMap(\.names).map(look.name).max { $0.count < $1.count } ?? "") + (names.count > 1 ? "/" : "")
        return VStack(spacing: 3 * p.space * s.k) {
            Group {
                if oneLine {
                    Names(names: names, joint: "/", size: small, s: s, weight: .semibold, whole: true)
                        .frame(height: s.line(small) * CGFloat(names.count), alignment: .bottom)
                } else if fit.stacked {
                    VStack(spacing: 0) {
                        ForEach(names.indices, id: \.self) { n in
                            let name = [names[n]], tail = n < names.count - 1 ? "/" : ""
                            Group {
                                if family != .medium {
                                    // every name as small as the longest one needs
                                    ViewThatFits(in: .horizontal) {
                                        ForEach(Self.shrinks, id: \.self) { shrink in
                                            ZStack {
                                                Text(longest).font(s.font(small * shrink, .semibold)).lineLimit(1).hidden()
                                                Names(names: name, joint: "/", size: small * shrink, s: s, weight: .semibold, tail: tail, whole: true)
                                            }
                                        }
                                        Names(names: name, joint: "/", size: small * 0.65, s: s, weight: .semibold, tail: tail)
                                    }
                                } else {
                                    Names(names: name, joint: "/", size: small, s: s, weight: .semibold, tail: tail)
                                }
                            }
                            .anyWidth(.center).frame(height: s.line(small))
                        }
                    }
                } else {
                    Names(names: names, joint: "/", size: p.name, s: s, weight: .semibold, whole: true)
                }
            }
            .foregroundStyle(look.side(i)).accentedNames()
            Text(GamesWords.score(g.sides[i].score)).font(s.number(size)).monospacedDigit().foregroundStyle(look.ink)
                .fixedSize().frame(height: s.digits(size))
        }
        .frame(maxWidth: .infinity)
    }

    /// What else is on and when the list was read, under several things.
    @ViewBuilder private func foot(_ rest: String?, _ s: GamesScale) -> some View {
        if rest != nil || state.agedAt != nil {
            let size: CGFloat = family == .medium ? 12 : 14
            Growing(s: s) { s in
                HStack(spacing: 8 * s.k) {
                    if let rest { Text(rest).monospacedDigit().lineLimit(1) }
                    Spacer(minLength: 0)
                    if let readAt = state.agedAt { ReadAt(date: readAt) }
                }
                .font(s.font(size, .medium))
            }
            .foregroundStyle(look.ink2).frame(height: s.line(size)).padding(.top, (family == .medium ? 2 : 5) * s.k)
            .spoken(String(GamesWords.spokenEnd(rest: rest, readAt: state.agedAt).dropFirst(2)))
        }
    }

    // MARK: Several

    /// At most `count` rows, each its own link; the rest are counted.
    private func rows(_ items: [GamesItem], _ count: Int) -> some View {
        let shown = Array(items.prefix(count)), rest = GamesWords.rest(items.dropFirst(count), full: true)
        let columns = family == .extraLarge ? 2 : 1
        // extra large: the first half at the left, both columns' rows on the same lines; of an odd
        // number the first thing is a poster two rows high, while two rows are high enough
        let lines = columns == 1 ? shown.count : max(3, (shown.count + 1) / 2)
        let lead = columns == 2 && shown.count == 2 * lines - 1 && lines <= 5
        // the widest score holds the column, so "Hand" lines up from game to game
        let widest = shown.flatMap { item -> [String] in
            if case .game(let g) = item { return g.sides.map { GamesWords.score($0.score) } } else { return [] }
        }.max { $0.count < $1.count } ?? ""
        let sizes = Row.list(scales, family.rowSizes(lines, foot: rest != nil || state.agedAt != nil), tall: family != .medium && lines <= 4)
        return ViewThatFits(in: family == .medium ? .vertical : [.horizontal, .vertical]) {
            ForEach(sizes) { r in
                VStack(spacing: 0) {
                    across(columns) { c in
                        let first = c == 0 ? 0 : lead ? lines - 1 : lines
                        let mine = Array(shown.dropFirst(first).prefix(lead && c == 0 ? lines - 1 : lines))
                        if family == .medium {
                            // no higher than each needs, where large words fill the frame
                            VStack(spacing: 0) {
                                ForEach(Array(mine.enumerated()), id: \.element.id) { n, item in
                                    if n > 0 { line }
                                    linked(item, .leading) { row(item, r, widest: widest) }
                                }
                            }
                        } else {
                            EqualLines(count: lines) {
                                ForEach(Array(mine.enumerated()), id: \.element.id) { n, item in
                                    let big = lead && c == 0 && n == 0
                                    linked(item, big ? .center : .leading) {
                                        if big { leading(item) } else { sized(item, r, widest) }
                                    }
                                    .overlay(alignment: .top) { if n > 0 { line.offset(y: -0.25) } }
                                    .layoutValue(key: EqualLines.Span.self, value: big ? 2 : 1)
                                }
                            }
                        }
                    }
                    foot(rest, r.s)
                }
            }
        }
    }

    /// The poster above the rows takes the space it gets and asks for none.
    private func leading(_ item: GamesItem) -> some View {
        ViewThatFits {
            ForEach(fits([])) { poster(item, .lead, $0, columnWidth, readAt: nil) }
        }
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 0, idealHeight: 0, maxHeight: .infinity)
    }

    /// A row of a large widget: it asks for the width its names need when they are as small as they
    /// go, so that where that is too much all rows are drawn smaller.
    private func sized(_ item: GamesItem, _ r: Row, _ widest: String) -> some View {
        ZStack(alignment: .leading) {
            asked(item, r, widest).lineLimit(1).frame(minWidth: 0, maxWidth: .infinity).frame(height: 0).hidden()
            row(item, r, widest: widest).frame(width: columnWidth, alignment: .leading).anyWidth().padding(.vertical, 3 * r.s.k)
        }
    }

    @ViewBuilder private func asked(_ item: GamesItem, _ r: Row, _ widest: String) -> some View {
        let wraps = r.size.wraps, font = Font.system(size: wraps ? r.s.text(r.head) : r.s.low(r.head), weight: .semibold)
        switch item {
        case .lobby(let l):
            HStack(spacing: 8 * r.s.k) { Text(wraps && l.name.count > 16 ? GamesWords.half(l.name) : l.name).font(font); seats(l, r) }
        case .game(let g):
            HStack(spacing: r.gap) {
                VStack {
                    ForEach(g.sides.indices, id: \.self) { i in
                        let names = g.sides[i].names.map(look.name)
                        let line = r.stacks ? names.max { $0.count < $1.count } ?? "" : names.joined(separator: "/")
                        Text(line).font(r.s.font(r.head * (r.stacks ? Self.stacked[1] : r.least), .semibold))
                    }
                }
                Text(widest).font(r.s.font(r.score, .semibold)).monospacedDigit()
            }
        case .tournament(let t):
            HStack(spacing: r.gap) { Text(t.name).font(font); Color.clear.frame(width: r.cup * r.s.k, height: 1) }
        }
    }

    /// How far a game's names shrink, both sides alike, before one is cut (medium: `Names`), and
    /// their size with a line each.
    private static let shrinks: [CGFloat] = [1, 0.9, 0.8, 0.7], stacked: [CGFloat] = [0.8, 0.7, 0.62]

    /// One size of the rows.
    private struct Row: Identifiable {
        let id: Int, s: GamesScale, size: GamesRowSize
        /// How small its names may go, and whether two too long for a line may take one each.
        let least: CGFloat, stacks: Bool

        var head: CGFloat { size.head }
        var sub: CGFloat { size.sub }
        var score: CGFloat { size.score }
        var cup: CGFloat { size.cup }
        /// Names and scores share a line's height, so they line up whatever their sizes.
        var line: CGFloat { max(s.line(head), size.line * s.t) }
        var gap: CGFloat { size.gap * s.k }
        /// Between a row's two lines.
        var lead: CGFloat { size.lead * s.k }

        /// What a game's names try, first to last.
        struct Try: Identifiable { let id: Int, hand: Bool, shrink: CGFloat, stacked: Bool }
        var tries: [Try] {
            let one = [1, 0.92, 0.85].map { (true, $0, false) } + WideFace.shrinks.filter { $0 >= least }.map { (false, $0, false) }
            let two = stacks ? WideFace.stacked.flatMap { [(true, $0, true), (false, $0, true)] } : []
            return (one + two).enumerated().map { Try(id: $0, hand: $1.0, shrink: $1.1, stacked: $1.2) }
        }

        /// What the rows try, largest words first; `tall` rows have the height for names with a
        /// line each, before the sizes that are small for so few rows.
        static func list(_ scales: [GamesScale], _ sizes: [GamesRowSize], tall: Bool) -> [Row] {
            func rows(_ sizes: [GamesRowSize], least: CGFloat, stacks: Bool = false) -> [(GamesScale, GamesRowSize, CGFloat, Bool)] {
                scales.flatMap { s in sizes.map { (s, $0, least, stacks) } }.sorted { $0.0.t * $0.1.head > $1.0.t * $1.1.head }
            }
            let large = sizes.filter { $0.head >= GamesRowSize.big.head }
            return (tall ? rows(large, least: 0.8) + rows(large, least: 0.8, stacks: true) + rows([.middle, .compact], least: 0.7) : rows(sizes, least: 0.7))
                .enumerated().map { Row(id: $0, s: $1.0, size: $1.1, least: $1.2, stacks: $1.3) }
        }
    }

    private func seats(_ l: GamesLobby, _ r: Row) -> some View {
        Seats(lobby: l, look: look, size: r.size.suit * r.s.k, gap: r.size.suitGap * r.s.k, count: r.s.font(r.head, .semibold))
    }

    private func head(_ name: String, _ r: Row) -> some View {
        Text(name).font(r.s.font(r.head, .semibold)).foregroundStyle(look.ink).lineLimit(r.size.wraps && family != .medium ? 2 : 1).minimumScaleFactor(r.s.low(r.head) / r.s.text(r.head))
    }

    private func hand(_ hand: Int, _ r: Row) -> some View {
        Text("Hand \(hand)").font(r.s.font(r.sub)).monospacedDigit().foregroundStyle(look.ink2).fixedSize()
    }

    @ViewBuilder private func row(_ item: GamesItem, _ r: Row, widest: String) -> some View {
        let s = r.s
        switch item {
        case .lobby(let l):
            // the seats share the name's line, so the names below have the whole width
            VStack(alignment: .leading, spacing: r.lead) {
                HStack(spacing: 8 * s.k) {
                    head(l.name, r)
                    Spacer(minLength: 0)
                    seats(l, r)
                }
                members(l, r).foregroundStyle(look.ink2)
            }
        case .game(let g) where g.sides.count > 2 && !r.size.stacksThree: soloAcross(g, r)
        case .game(let g):
            // the hand gives way to names that need its room
            ViewThatFits(in: .horizontal) {
                if family == .medium {
                    gameRow(g, r, widest: widest, hand: g.hand)
                } else {
                    ForEach(r.tries) { gameRow(g, r, widest: widest, hand: $0.hand ? g.hand : nil, shrink: $0.shrink, stacked: $0.stacked) }
                }
                gameRow(g, r, widest: widest, hand: nil)
            }
        case .tournament(let t):
            HStack(spacing: r.gap) {
                VStack(alignment: .leading, spacing: r.lead) {
                    head(t.name, r)
                    Text(GamesWords.phase(t)).font(s.font(r.sub)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "trophy.fill").resizable().scaledToFit().frame(height: r.cup * s.k)
                    .foregroundStyle(look.gold).widgetAccentable()
            }
        }
    }

    /// Everyone in where they fit, else the first few.
    private func members(_ l: GamesLobby, _ r: Row) -> some View {
        let names = l.members.map(look.name)
        return ViewThatFits(in: .horizontal) {
            if family != .medium && names.count > 5 { Names(names: names, joint: ", ", size: r.sub, s: r.s, whole: true).fixedSize() }
            Members(names: names, size: r.sub, s: r.s, limit: 5, lines: 1)
        }
    }

    /// `shrink`: the names whole at this much of their size, for a row used only where it fits.
    private func gameRow(_ g: GamesGame, _ r: Row, widest: String, hand: Int?, shrink: CGFloat? = nil, stacked: Bool = false) -> some View {
        // three seats' lines are smaller and closer together than two teams'
        let s = r.s, solo = g.sides.count > 2, name = solo ? r.size.three : r.head, line = s.line(name * (shrink ?? 1))
        let height = solo ? s.line(name) : stacked ? line * 2 : r.line
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(g.sides.indices, id: \.self) { i in
                    let names = g.sides[i].names.map(look.name)
                    Group {
                        if stacked {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(names.indices, id: \.self) { n in
                                    Names(names: [names[n]], joint: "", size: name * (shrink ?? 1), s: s, weight: .semibold, tail: n < names.count - 1 ? "/" : "", whole: true)
                                        .frame(height: line)
                                }
                            }
                        } else {
                            Names(names: names, joint: "/", size: name * (shrink ?? 1), s: s, weight: .semibold, whole: shrink != nil)
                        }
                    }
                    .foregroundStyle(look.side(i)).frame(height: height)
                }
            }
            .accentedNames()
            Spacer(minLength: (family == .medium ? 2 : 1) * r.gap)
            if let hand { self.hand(hand, r).padding(.trailing, r.gap) }
            ZStack(alignment: .trailing) {
                Text(widest).hidden()
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(g.sides.indices, id: \.self) { i in Text(GamesWords.score(g.sides[i].score)).frame(height: height) }
                }
            }
            .font(s.font(solo ? name + 1 : r.score, .semibold)).monospacedDigit().foregroundStyle(look.ink).fixedSize()
        }
    }

    /// Get Your Bid in a short row: the seats side by side, each name over its score.
    private func soloAcross(_ g: GamesGame, _ r: Row) -> some View {
        ViewThatFits(in: .horizontal) {
            if family != .medium {
                // columns of one width where the names fit them, else each as wide as its name
                soloAcross(g, r, columns: true, shrink: 1)
                ForEach(Self.shrinks.dropFirst(), id: \.self) { soloAcross(g, r, columns: false, shrink: $0) }
            }
            soloAcross(g, r, columns: true, shrink: nil)
        }
    }

    private func soloAcross(_ g: GamesGame, _ r: Row, columns: Bool, shrink: CGFloat?) -> some View {
        let sides = ForEach(g.sides.indices, id: \.self) { i in
            VStack(alignment: .leading, spacing: 0) {
                Names(names: g.sides[i].names.map(look.name), joint: "/", size: r.head * (shrink ?? 1), s: r.s, weight: .semibold, whole: shrink != nil)
                    .foregroundStyle(look.side(i)).accentedNames().frame(height: r.line)
                Text(GamesWords.score(g.sides[i].score)).font(r.s.font(r.score, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                    .fixedSize().frame(height: r.line)
            }
            .frame(maxWidth: columns ? .infinity : nil, alignment: .leading)
        }
        return HStack(spacing: r.gap) {
            if columns && shrink != nil { EqualColumns(spacing: r.gap) { sides } } else { sides }
            if !columns { Spacer(minLength: 0) }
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

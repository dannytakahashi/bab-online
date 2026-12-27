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

    /// Between extra large's columns, at the design's scale.
    static let columnGap: CGFloat = 36

    /// Where `count` things are few enough for a poster each: what each column holds. nil: rows.
    func posters(_ count: Int) -> [Range<Int>]? {
        switch (self, count) {
        case (.large, 1), (.extraLarge, 1): return [0..<1]
        case (.large, 2): return [0..<2]
        case (.extraLarge, 2...3): return (0..<count).map { $0..<$0 + 1 }
        case (.extraLarge, 4): return [0..<2, 2..<4]
        default: return nil
        }
    }

    /// What each column of `count` rows holds: the first has the odd one.
    func columns(_ count: Int) -> [Range<Int>] {
        guard self == .extraLarge, count > 1 else { return [0..<count] }
        let half = (count + 1) / 2
        return [0..<half, half..<count]
    }

    /// What `lines` rows under each other try, largest first.
    func rowSizes(_ lines: Int) -> [GamesRowSize] {
        let sizes: [GamesRowSize] = [.huge, .roomy, .big, .middle, .compact]
        return Array(sizes.dropFirst(lines > 5 ? 4 : max(0, lines - 3)))
    }

    /// The posters of a few items in a large or extra large widget of `size`.
    func posters(_ items: [GamesItem], in size: CGSize, aged: Bool, scales: [GamesScale], look: GamesLook, ruler: GamesRuler) -> GamesPosters {
        let columns = posters(items.count) ?? [0..<items.count], across = CGFloat(columns.count), down = CGFloat(columns[0].count)
        let p: GamesPosterSize = down > 1 ? .half : columns.count == 3 ? .third : columns.count == 1 && self == .extraLarge ? .extraLarge : .large
        // alone, the time is among its own words; else at the foot, and lines keep clear of the words
        let alone = items.count == 1
        return GamesPosters.fitting(items, p, width: (size.width - Self.columnGap * (scales.first?.k ?? 1) * (across - 1)) / across,
                                    height: { (size.height - (aged && !alone ? GamesRows.footHeight($0) : 0)) / down - (down > 1 ? 8 * $0.k : 0) },
                                    aged: aged && alone, scales: scales, look: look, ruler: ruler)
    }

    /// The rows of many: as many as there is room for (large words have fewer); the rest are counted.
    func rows(_ items: [GamesItem], in size: CGSize, aged: Bool, scales: [GamesScale], look: GamesLook, ruler: GamesRuler) -> GamesRows {
        let k = scales.first?.k ?? 1, count = min(items.count, rows(type: (scales.first?.t ?? 1) / k)), columns = columns(count), across = CGFloat(columns.count)
        return GamesRows.fitting(Array(items.prefix(count)), lines: columns[0].count, width: (size.width - Self.columnGap * k * (across - 1)) / across, height: size.height,
                                 foot: aged || items.count > count, scales: scales, sizes: rowSizes(columns[0].count), look: look, ruler: ruler)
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

/// The sizes of a row in large and extra large, at the design's scale.
struct GamesRowSize: Equatable {
    let head, sub, score, line, suit, suitGap, cup, gap, lead: CGFloat

    static let compact = GamesRowSize(head: 15, sub: 13, score: 17, line: 19, suit: 12, suitGap: 3, cup: 18, gap: 10, lead: 0)
    static let middle = GamesRowSize(head: 16, sub: 14, score: 19, line: 21, suit: 15, suitGap: 4, cup: 21, gap: 11, lead: 1)
    static let big = GamesRowSize(head: 17, sub: 15, score: 21, line: 24, suit: 18, suitGap: 6, cup: 24, gap: 12, lead: 2)
    static let roomy = GamesRowSize(head: 19, sub: 16, score: 26, line: 29, suit: 21, suitGap: 7, cup: 29, gap: 14, lead: 3)
    static let huge = GamesRowSize(head: 22, sub: 18, score: 32, line: 36, suit: 25, suitGap: 9, cup: 36, gap: 16, lead: 4)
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

/// The line between two things. An iPad draws a widget on its Home Screen up to 15 % smaller than it
/// was laid out: half a point, one pixel, is then less than one, and is rounded away at one place in
/// eight. This is one pixel there too. The Mac draws widgets at their size.
struct Hairline: View {
    #if os(macOS)
    static let width: CGFloat = 0.5
    #else
    static let width: CGFloat = 0.6
    #endif
    let look: GamesLook
    var across = true

    var body: some View { Rectangle().fill(look.line).frame(width: across ? nil : Self.width, height: across ? Self.width : nil) }
}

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
    /// A big score: its digits as wide as they are, so "215" holds together (rows keep them equal, to line up).
    func number(_ size: CGFloat) -> Font { .system(size: size * k, weight: .semibold) }
}

extension GamesScale {
    /// The words' scale where `width` is within `room`, else one nearer the frame's.
    func fitting(_ room: CGFloat, _ width: (GamesScale) -> CGFloat) -> GamesScale {
        guard t > k else { return self }
        return [self, GamesScale(k: k, t: (k + t) / 2)].first { width($0) <= room } ?? GamesScale(k: k, t: k)
    }
}

/// The table's seats as suits (three in Get Your Bid), filled when taken, and the count.
private struct Seats: View {
    let lobby: GamesLobby, look: GamesLook, size: CGFloat, gap: CGFloat
    /// nil: the suits alone.
    let count: Font?

    static func width(_ lobby: GamesLobby, _ size: CGFloat, _ gap: CGFloat, count: CGFloat, _ ruler: GamesRuler) -> CGFloat {
        CGFloat(lobby.seats) * size + (CGFloat(lobby.seats - 1) + 1.4) * gap + ruler.width(lobby.countText, count, mono: true)
    }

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

extension GamesScale {
    /// The size of names on one line: a little smaller where `room` asks for it. At the smallest
    /// they are cut (Names).
    func names(_ names: [String], _ size: CGFloat, room: CGFloat, _ ruler: GamesRuler, _ weight: GamesRuler.Weight = .semibold, joint: String = "/", tail: String = "") -> CGFloat {
        let top = text(size), low = low(size)
        return [top, (top + low) / 2].first { ruler.names(names, $0, weight, joint: joint, tail: tail) <= room } ?? low
    }
}

/// Names on one line. Where they do not fit, the longer of a pair is cut and the short one stays
/// whole; the joints and `tail` are never cut.
struct Names: View {
    let names: [String]
    var joint = "/"
    /// In points.
    let size: CGFloat
    var weight = Font.Weight.regular
    var tail = ""

    var body: some View {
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
    let names: [String], size: CGFloat, s: GamesScale, room: CGFloat, ruler: GamesRuler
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
            line(shown)
        } else if ruler.names(shown, s.text(size), .regular, joint: ", ") <= room {
            Names(names: shown, joint: ", ", size: s.text(size))
        } else {
            VStack(spacing: 1) {
                line(Array(shown[..<half]), tail: ",")
                line(Array(shown[half...]))
            }
        }
    }

    private func line(_ names: [String], tail: String = "") -> some View {
        Names(names: names, joint: ", ", size: s.names(names, size, room: room, ruler, .regular, joint: ", ", tail: tail), tail: tail)
    }
}

/// When the list was read, on one read a while ago.
private struct ReadAt: View {
    let date: Date

    /// Set in medium weight at `size` points, as `Watching`.
    static func width(_ date: Date, _ size: CGFloat, _ ruler: GamesRuler) -> CGFloat { size + 3 + ruler.width(GamesWords.time(date), size, .medium, mono: true) }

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

    static func width(_ count: Int, _ size: CGFloat, _ ruler: GamesRuler) -> CGFloat { size * 1.28 + 4 + ruler.width("\(count)", size, .medium, mono: true) }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "eye.fill").imageScale(.small)
            Text("\(count)").monospacedDigit()
        }
        .fixedSize()
    }
}

/// What else is on and when the list was read, at the foot of several rows or posters.
private struct Foot: View {
    let rest: String?, readAt: Date?, size: CGFloat, s: GamesScale, room: CGFloat, ruler: GamesRuler

    var body: some View {
        let s = s.fitting(room) { s in
            let words = [rest.map { ruler.width($0, s.text(size), .medium, mono: true) }, readAt.map { ReadAt.width($0, s.text(size), ruler) }].compactMap { $0 }
            return words.reduce(0) { $0 + $1 + 8 * s.k }
        }
        HStack(spacing: 8 * s.k) {
            if let rest { Text(rest).monospacedDigit().lineLimit(1) }
            Spacer(minLength: 0)
            if let readAt { ReadAt(date: readAt) }
        }
        .font(s.font(size, .medium))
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
    @Environment(\.legibilityWeight) private var weight
    @Environment(\.displayScale) private var pixels

    var body: some View {
        if family == .inline {
            InlineFace(state: state)
        } else {
            GeometryReader { geo in
                let k = family.scale(in: geo.size), scales = Self.types(GamesFamily.typeFactor(typeSize)).map { GamesScale(k: k, t: k * $0) }
                let ruler = GamesRuler(bold: weight == .bold, scale: pixels)
                Group {
                    switch family {
                    case .small: SmallFace(state: state, look: look, scales: scales, frame: geo.size, ruler: ruler)
                    case .medium: MediumFace(state: state, look: look, scales: scales, width: geo.size.width, ruler: ruler)
                    case .large, .extraLarge: LargeFace(state: state, family: family, look: look, scales: scales, frame: geo.size, ruler: ruler)
                    // small enough to grow as a whole, while names keep their size
                    case .lock, .inline:
                        ViewThatFits {
                            ForEach(scales, id: \.t) {
                                LockFace(state: state, look: look, s: GamesScale(k: $0.t, t: $0.t), width: $0 == scales.last ? geo.size.width : .infinity, ruler: ruler)
                            }
                        }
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

/// `content` with the largest words whose lines fit the frame's height, at the frame's width. Every
/// size is built and kept (4 with large type), so `content` measures its own choices and tries none.
private struct Tallest<Content: View>: View {
    let scales: [GamesScale], width: CGFloat
    @ViewBuilder let content: (GamesScale) -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(scales, id: \.t) { content($0).frame(width: width) }
        }
    }
}

/// What a game tries, first to last: the words' size, then the scores', names on one line, then a
/// line each. The last is what stays when nothing fits.
private struct Fit {
    let s: GamesScale, size: CGFloat, stacked: Bool

    static func first(_ list: [Fit], where fits: (Fit) -> Bool) -> Fit { list.first(where: fits) ?? list[list.count - 1] }

    static func list(_ scales: [GamesScale], _ sizes: [CGFloat], stacked: [CGFloat] = []) -> [Fit] {
        scales.enumerated().flatMap { n, s -> [(GamesScale, CGFloat, Bool)] in
            // larger words try fewer sizes: the last of them is only for the last resort
            let last = n == scales.count - 1, one = last ? sizes : Array(sizes.dropFirst()), two = last ? stacked : Array(stacked.dropFirst().dropLast())
            return one.map { (s, $0, false) } + two.map { (s, $0, true) }
        }
        .map { Fit(s: $0.0, size: $0.1, stacked: $0.2) }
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
    /// One spoken element (VoiceOver) in words.
    func spoken(_ words: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(words)
    }
}

/// The suits and a line: nothing on, too old, signed out.
private struct Notice: View {
    let state: GamesState, look: GamesLook, s: GamesScale, width: CGFloat, suit: CGFloat, gap: CGFloat, text: CGFloat
    var spacing: CGFloat = 14
    var read: CGFloat = 12
    var alignment = HorizontalAlignment.center

    var body: some View {
        let t = s.fitting(width) { (4 * suit + 3 * gap) * $0.t }.t
        VStack(alignment: alignment, spacing: spacing * s.k) {
            Suits(look: look, size: suit * t, gap: gap * t)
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
    let state: GamesState, look: GamesLook, scales: [GamesScale], frame: CGSize, ruler: GamesRuler
    private var width: CGFloat { frame.width }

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
            Tallest(scales: scales, width: width) { Notice(state: state, look: look, s: $0, width: width, suit: 24, gap: 10, text: 14) }
        }
    }

    /// The item centred in the light, what else is on under it.
    private func framed(_ rest: String?, @ViewBuilder _ content: @escaping (GamesScale) -> some View) -> some View {
        Tallest(scales: scales, width: width) { s in
            VStack(spacing: 0) {
                content(s).frame(maxHeight: .infinity)
                if rest != nil || state.agedAt != nil {
                    footLine(s, { s in
                        (rest.map { ruler.width($0, s.text(12), .medium, mono: true) } ?? 0) + (rest != nil && state.agedAt != nil ? 10 * s.k : 0)
                            + (state.agedAt.map { ReadAt.width($0, s.text(12), ruler) } ?? 0)
                    }) { s, short in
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

    /// The last line at the largest scale at which it fits; `content` draws it short (true) where
    /// it is too wide even at the frame's.
    private func footLine(_ s: GamesScale, _ width: (GamesScale) -> CGFloat, @ViewBuilder _ content: (GamesScale, Bool) -> some View) -> some View {
        let s = s.fitting(self.width, width)
        return content(s, width(s) > self.width)
    }

    private func lobby(_ l: GamesLobby, dense: Bool, _ s: GamesScale) -> some View {
        let seats = s.fitting(width) { Seats.width(l, 20 * $0.t, 7 * $0.t, count: $0.text(17), ruler) }
        return VStack(spacing: 0) {
            Seats(lobby: l, look: look, size: 20 * seats.t, gap: 7 * seats.t, count: seats.font(17, .semibold))
            title(l.name, s).padding(.top, (dense ? 8 : 12) * s.k)
            Members(names: l.members.map(look.name), size: 14, s: s, room: width, ruler: ruler).foregroundStyle(look.ink2).padding(.top, 3 * s.k)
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
        let fit = Fit.first(Fit.list(scales, [44, 40, 36, 32], stacked: [40, 34, 28, digits < 4 ? 34 : digits == 4 ? 28 : 22])) { fit in
            let s = fit.s, line = s.line(15), around = Hairline.width + 6 * s.k + s.line(12) + 3 * s.k
            guard g.sides.reduce(around, { $0 + (fit.stacked ? stackedHeight($1, fit) : line + s.digits(fit.size)) }) <= frame.height else { return false }
            return g.sides.allSatisfy { side in
                let names = side.names.map(look.name)
                return fit.stacked ? ruler.names(names.suffix(1), s.text(15)) <= besideScore(side, fit) : max(ruler.names(names, s.text(15)), scoreWidth(side, fit)) <= width
            }
        }
        return teams(g, rest, fit)
    }

    private func scoreWidth(_ side: GamesGame.Side, _ fit: Fit) -> CGFloat { ruler.width(GamesWords.score(side.score), fit.size * fit.s.k) }
    /// What a name has next to its score.
    private func besideScore(_ side: GamesGame.Side, _ fit: Fit) -> CGFloat { width - scoreWidth(side, fit) - 6 * fit.s.k }
    /// The names over the score decide the height also where the score stands beside both.
    private func stackedHeight(_ side: GamesGame.Side, _ fit: Fit) -> CGFloat { (side.names.count > 1 ? fit.s.line(15) : 0) + max(fit.s.line(15), fit.s.digits(fit.size)) }

    private func teams(_ g: GamesGame, _ rest: String?, _ fit: Fit) -> some View {
        let s = fit.s
        return VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { i in
                let side = g.sides[i]
                if i > 0 { Hairline(look: look).padding(.vertical, 3 * s.k) }
                Group {
                    if fit.stacked {
                        stacked(side, i, fit).frame(height: stackedHeight(side, fit))
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            nameLine(side.names, i, s, room: width)
                            number(side.score, fit)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            foot(g, rest, s)
        }
    }

    private func nameLine(_ names: [String], _ i: Int, _ s: GamesScale, room: CGFloat, tail: String = "") -> some View {
        let names = names.map(look.name)
        return Names(names: names, size: s.names(names, 15, room: room, ruler, tail: tail), weight: .semibold, tail: tail)
            .foregroundStyle(look.side(i)).accentedNames().frame(height: s.line(15))
    }

    private func number(_ score: Int, _ fit: Fit) -> some View {
        Text(GamesWords.score(score)).font(fit.s.number(fit.size)).foregroundStyle(look.ink)
            .fixedSize().frame(height: fit.s.digits(fit.size))
    }

    /// A line for each name: both at the left of the score where they fit there, else the first has
    /// the whole line and the second shares its line with the score.
    @ViewBuilder private func stacked(_ side: GamesGame.Side, _ i: Int, _ fit: Fit) -> some View {
        let last = side.names.count - 1, s = fit.s, room = besideScore(side, fit)
        if side.names.indices.allSatisfy({ ruler.names([look.name(side.names[$0])], s.text(15), tail: $0 < last ? "/" : "") <= room }) {
            HStack(spacing: 3 * s.k) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(side.names.indices, id: \.self) { n in nameLine([side.names[n]], i, s, room: room, tail: n < last ? "/" : "") }
                }
                Spacer(minLength: 0)
                number(side.score, fit)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if last > 0 { nameLine([side.names[0]], i, s, room: width, tail: "/") }
                HStack(spacing: 3 * s.k) {
                    nameLine(last > 0 ? Array(side.names.dropFirst()) : side.names, i, s, room: room)
                    Spacer(minLength: 0)
                    number(side.score, fit)
                }
            }
        }
    }

    /// The line under the scores: the hand, and at the right the age, what else is on or who watches.
    private func foot(_ g: GamesGame, _ rest: String?, _ s: GamesScale) -> some View {
        footLine(s, { s in
            let size = s.text(12)
            return (g.hand.map { ruler.width("Hand \($0)", size, .medium, mono: true) } ?? 0) + 5 * s.k
                + (state.agedAt.map { ReadAt.width($0, size, ruler) } ?? rest.map { ruler.width($0, size, .medium, mono: true) } ?? (g.watching > 0 ? Watching.width(g.watching, size, ruler) : 0))
        }) { s, short in
            HStack(spacing: 0) {
                // the age needs the room more than the hand does
                if let hand = g.hand, !short { Text("Hand \(hand)").fixedSize() }
                Spacer(minLength: 5 * s.k)
                if let readAt = state.agedAt { ReadAt(date: readAt) } else if let rest { Text(rest).fixedSize() } else if g.watching > 0 { Watching(count: g.watching) }
            }
            .font(s.font(12, .medium)).monospacedDigit()
        }
        .foregroundStyle(look.ink2).frame(height: s.line(12)).padding(.top, 3 * s.k)
    }

    /// Get Your Bid: a line for each seat.
    private func solo(_ g: GamesGame, _ rest: String?) -> some View {
        let digits = g.sides.map { GamesWords.score($0.score).count }.max() ?? 1
        // the frame's height has room for all of these
        return solo(g, rest, Fit.first(Fit.list(scales, [34, 30, 26, 22, digits < 4 ? 26 : 22])) { fit in
            g.sides.allSatisfy { ruler.names($0.names.map(look.name), fit.s.text(16)) <= besideScore($0, fit) }
        })
    }

    private func solo(_ g: GamesGame, _ rest: String?, _ fit: Fit) -> some View {
        VStack(spacing: 0) {
            ForEach(g.sides.indices, id: \.self) { i in
                if i > 0 { Hairline(look: look) }
                let names = g.sides[i].names.map(look.name)
                HStack(spacing: 3 * fit.s.k) {
                    Names(names: names, size: fit.s.names(names, 16, room: besideScore(g.sides[i], fit), ruler), weight: .semibold)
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
    let state: GamesState, look: GamesLook, scales: [GamesScale], width: CGFloat, ruler: GamesRuler

    var body: some View {
        let items = state.items
        switch items.count {
        case 0:
            Tallest(scales: scales, width: width) { Notice(state: state, look: look, s: $0, width: width, suit: 30, gap: 16, text: 17, spacing: 16) }
        case 1:
            one(items[0]).frame(maxWidth: .infinity, maxHeight: .infinity)
                .spoken(GamesWords.spoken(items[0]) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        default:
            // large words get two rows; the rest are counted
            let count = GamesFamily.medium.rows(type: (scales.first?.t ?? 1) / (scales.first?.k ?? 1))
            Tallest(scales: scales, width: width) { rows(items, count, $0) }
        }
    }

    // MARK: One thing on

    @ViewBuilder private func one(_ item: GamesItem) -> some View {
        switch item {
        case .lobby(let l):
            Tallest(scales: scales, width: width) { s in
                let seats = s.fitting(width) { Seats.width(l, 32 * $0.t, 14 * $0.t, count: $0.text(26), ruler) }
                VStack(spacing: 0) {
                    Seats(lobby: l, look: look, size: 32 * seats.t, gap: 14 * seats.t, count: seats.font(26, .semibold))
                    title(l.name, s).padding(.top, 14 * s.k)
                    Members(names: l.members.map(look.name), size: 16, s: s, room: width, ruler: ruler, limit: 8).foregroundStyle(look.ink2).padding(.top, 3 * s.k)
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
        // the frame's height has room for all of these
        game(g, Fit.first(Fit.list(scales, [60, 54, 48, 42], stacked: [50, 44, 38, 32, g.sides.count == 2 ? 38 : 30])) { fit in
            let s = fit.s, column = column(g, s), size = s.text(14)
            let foot = [g.hand.map { ruler.width("Hand \($0)", size, .medium, mono: true) }, g.watching > 0 ? Watching.width(g.watching, size, ruler) : nil, state.agedAt.map { ReadAt.width($0, size, ruler) }].compactMap { $0 }
            return ruler.scores(g, fit.size * s.k) <= column && foot.reduce(-12 * s.k, { $0 + $1 + 12 * s.k }) <= width
                && (fit.stacked || g.sides.allSatisfy { ruler.names($0.names.map(look.name), s.text(18)) <= column })
        })
    }

    private static let between: CGFloat = 24
    private func column(_ g: GamesGame, _ s: GamesScale) -> CGFloat { (width - Self.between * s.k * CGFloat(g.sides.count - 1)) / CGFloat(g.sides.count) }

    private func game(_ g: GamesGame, _ fit: Fit) -> some View {
        let s = fit.s, gap = Self.between * s.k, column = column(g, s)
        return VStack(spacing: 0) {
            HStack(spacing: gap) {
                ForEach(g.sides.indices, id: \.self) { i in
                    let names = g.sides[i].names.map(look.name)
                    VStack(spacing: 3 * s.k) {
                        Group {
                            if fit.stacked {
                                VStack(spacing: 0) {
                                    ForEach(names.indices, id: \.self) { n in
                                        let tail = n < names.count - 1 ? "/" : ""
                                        Names(names: [names[n]], size: s.names([names[n]], 16, room: column, ruler, tail: tail), weight: .semibold, tail: tail)
                                            .frame(height: s.line(16))
                                    }
                                }
                            } else {
                                Names(names: names, size: s.text(18), weight: .semibold)
                            }
                        }
                        .foregroundStyle(look.side(i)).accentedNames()
                        Text(GamesWords.score(g.sides[i].score)).font(s.number(fit.size)).foregroundStyle(look.ink)
                            .fixedSize().frame(height: s.digits(fit.size))
                    }
                    .frame(width: column)
                    .overlay(alignment: .leading) {
                        if i > 0 { Hairline(look: look, across: false).padding(.vertical, 2).offset(x: -gap / 2) }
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
                if n > 0 { Hairline(look: look) }
                Link(destination: item.link.url) {
                    row(item, Row(s: s, big: big, tight: foot && !big), widest: widest)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .spoken(GamesWords.spoken(item))
                }
                .buttonStyle(.plain)
            }
            if foot {
                Foot(rest: rest, readAt: state.agedAt, size: 12, s: s, room: width, ruler: ruler)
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
                Members(names: l.members.map(look.name), size: r.sub, s: s, room: width, ruler: ruler, limit: 5, lines: 1).foregroundStyle(look.ink2)
            }
        case .game(let g) where g.sides.count > 2 && !r.big: soloAcross(g, r)
        case .game(let g):
            // the hand gives way to names that need its room
            let solo = g.sides.count > 2, head: CGFloat = solo ? 15 : r.head, score: CGFloat = solo ? 16 : r.score
            let room = width - 2 * r.gap - max(ruler.width(widest, s.text(score), mono: true), ruler.scores(g, s.text(score), mono: true)), beside = room - handWidth(g, r)
            let hand = g.sides.allSatisfy { ruler.names($0.names.map(look.name), s.text(head)) <= beside }
            gameRow(g, r, widest: widest, head: head, score: score, room: hand ? beside : room, hand: hand ? g.hand : nil)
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

    /// The hand and the space before it.
    private func handWidth(_ g: GamesGame, _ r: Row) -> CGFloat { g.hand.map { ruler.width("Hand \($0)", r.s.text(r.sub), .regular, mono: true) + r.gap } ?? 0 }

    private func gameRow(_ g: GamesGame, _ r: Row, widest: String, head: CGFloat, score: CGFloat, room: CGFloat, hand: Int?) -> some View {
        // three seats' lines are smaller and closer together than two teams'
        let s = r.s, solo = g.sides.count > 2, height = solo ? s.line(15) : r.line
        return HStack(spacing: r.gap) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(g.sides.indices, id: \.self) { i in
                    let names = g.sides[i].names.map(look.name)
                    Names(names: names, size: s.names(names, head, room: room, ruler), weight: .semibold)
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
            .font(s.font(score, .semibold)).monospacedDigit().foregroundStyle(look.ink).fixedSize()
        }
    }

    /// Get Your Bid in a short row: the seats side by side, each name over its score.
    private func soloAcross(_ g: GamesGame, _ r: Row) -> some View {
        let count = CGFloat(g.sides.count), room = (width - handWidth(g, r) - r.gap * (count - 1)) / count
        return HStack(spacing: r.gap) {
            ForEach(g.sides.indices, id: \.self) { i in
                let names = g.sides[i].names.map(look.name)
                VStack(alignment: .leading, spacing: 0) {
                    Names(names: names, size: r.s.names(names, r.head, room: room, ruler), weight: .semibold).foregroundStyle(look.side(i))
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

// MARK: - Large and extra large

/// Its layout is measured first (GamesLayout.swift), then built once.
struct LargeFace: View {
    let state: GamesState, family: GamesFamily, look: GamesLook, scales: [GamesScale], frame: CGSize, ruler: GamesRuler

    private var k: CGFloat { scales.first?.k ?? 1 }
    private var gap: CGFloat { GamesFamily.columnGap * k }
    func width(_ columns: Int) -> CGFloat { (frame.width - gap * CGFloat(columns - 1)) / CGFloat(columns) }

    var body: some View {
        let items = state.items
        if items.isEmpty {
            Tallest(scales: scales, width: frame.width) { s in
                if family == .extraLarge {
                    Notice(state: state, look: look, s: s, width: frame.width, suit: 72, gap: 38, text: 34, spacing: 34, read: 22)
                } else {
                    Notice(state: state, look: look, s: s, width: frame.width, suit: 54, gap: 26, text: 24, spacing: 26, read: 17)
                }
            }
        } else if items.count == 1 {
            let plan = family.posters(items, in: frame, aged: state.agedAt != nil, scales: scales, look: look, ruler: ruler)
            poster(items[0], plan, 0, width: frame.width, readAt: state.agedAt)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .spoken(GamesWords.spoken(items[0]) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        } else if let columns = family.posters(items.count) {
            let plan = family.posters(items, in: frame, aged: state.agedAt != nil, scales: scales, look: look, ruler: ruler)
            VStack(spacing: 0) {
                across(items, columns, .center, height: frame.height - (state.agedAt != nil ? GamesRows.footHeight(plan.s) : 0)) { poster(items[$0], plan, $0, width: width(columns.count), readAt: nil) }
                foot(nil, plan.s)
            }
        } else {
            let plan = family.rows(items, in: frame, aged: state.agedAt != nil, scales: scales, look: look, ruler: ruler), columns = family.columns(plan.plans.count)
            // the shorter of two short columns shares its whole height; in long ones the rows stay level
            let spread = columns.count > 1 && columns[1].count < columns[0].count && columns[0].count < 5
            VStack(spacing: 0) {
                across(items, columns, .leading, height: plan.height * CGFloat(columns[0].count), spread: spread) { row(items[$0], plan, plan.plans[$0]) }
                foot(GamesWords.rest(items.dropFirst(plan.plans.count), full: true), plan.s)
            }
        }
    }

    // MARK: Parts

    /// An item's share of its column, down to whole pixels, so that the lines are all as thick.
    static func share(_ height: CGFloat, _ count: Int, pixels: CGFloat) -> CGFloat { (height / CGFloat(count) * pixels).rounded(.down) / pixels }

    /// Columns with a line between them; each item is a link and one spoken element. `height`: the
    /// columns'; `spread`: a shorter column shares all of it, else its items are as high as the first's.
    private func across(_ items: [GamesItem], _ columns: [Range<Int>], _ alignment: Alignment, height: CGFloat, spread: Bool = false, @ViewBuilder _ content: @escaping (Int) -> some View) -> some View {
        HStack(alignment: .top, spacing: gap) {
            ForEach(columns, id: \.lowerBound) { column in
                let share = Self.share(height, spread ? column.count : columns[0].count, pixels: ruler.scale)
                VStack(spacing: 0) {
                    ForEach(column, id: \.self) { n in
                        Link(destination: items[n].link.url) {
                            content(n)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                                .contentShape(Rectangle())
                                .spoken(GamesWords.spoken(items[n]))
                        }
                        .buttonStyle(.plain)
                        .frame(height: share)
                        .overlay(alignment: .top) { if n > column.lowerBound { Hairline(look: look) } }
                    }
                }
                .frame(width: width(columns.count))
                .overlay(alignment: .leading) {
                    if column.lowerBound > 0 { Hairline(look: look, across: false).offset(x: -gap / 2) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// What else is on and when the list was read.
    @ViewBuilder private func foot(_ rest: String?, _ s: GamesScale) -> some View {
        if rest != nil || state.agedAt != nil {
            Foot(rest: rest, readAt: state.agedAt, size: 14, s: s, room: frame.width, ruler: ruler)
                .foregroundStyle(look.ink2).frame(height: GamesRows.footHeight(s), alignment: .bottom)
                .spoken(String(GamesWords.spokenEnd(rest: rest, readAt: state.agedAt).dropFirst(2)))
        }
    }

    /// A side's names in its colour: one line, or a line each.
    private func side(_ g: GamesGame, _ i: Int, _ size: CGFloat, lines: Int, _ alignment: HorizontalAlignment) -> some View {
        let all = g.sides[i].names.map(look.name)
        return VStack(alignment: alignment, spacing: 0) {
            if lines > 1 {
                ForEach(all.indices, id: \.self) { n in Names(names: [all[n]], size: size, weight: .semibold, tail: n < all.count - 1 ? "/" : "").frame(height: size * 1.2) }
            } else {
                Names(names: all, size: size, weight: .semibold)
            }
        }
        .foregroundStyle(look.side(i)).accentedNames()
    }

    private func members(_ m: GamesMembers, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            ForEach(m.lines.indices, id: \.self) { n in
                Names(names: m.lines[n], joint: ", ", size: m.size, tail: n < m.lines.count - 1 ? "," : "").frame(height: m.size * 1.2)
            }
        }
        .foregroundStyle(look.ink2)
    }

    private func title(_ name: String, _ size: CGFloat, lines: Int) -> some View {
        Text(name).font(.system(size: size, weight: .semibold)).foregroundStyle(look.ink).lineLimit(lines)
    }

    private func score(_ score: Int, _ size: CGFloat) -> some View {
        Text(GamesWords.score(score)).font(.system(size: size, weight: .semibold)).foregroundStyle(look.ink).fixedSize()
    }

    // MARK: Posters

    @ViewBuilder func poster(_ item: GamesItem, _ all: GamesPosters, _ n: Int, width: CGFloat, readAt: Date?) -> some View {
        let s = all.s, p = all.p, plan = all.plans[n]
        switch item {
        case .game(let g): game(g, all, plan, width: width, readAt: readAt)
        case .lobby(let l):
            VStack(spacing: 0) {
                if p.tall {
                    // as big as a game's score
                    Seats(lobby: l, look: look, size: plan.suit, gap: plan.suit * p.gap / p.suit, count: nil)
                    Text(l.countText).font(.system(size: plan.count, weight: .semibold)).foregroundStyle(look.ink)
                        .fixedSize().frame(height: plan.count * 0.86).padding(.top, 14 * s.k)
                } else {
                    Seats(lobby: l, look: look, size: plan.suit, gap: plan.suit * p.gap / p.suit, count: .system(size: plan.count, weight: .semibold))
                }
                title(l.name, plan.title.size, lines: plan.title.lines).multilineTextAlignment(.center).padding(.top, 14 * p.space * s.k)
                members(plan.members, .center).padding(.top, 3 * p.space * s.k)
                aged(readAt, all)
            }
            .frame(width: width)
        case .tournament(let t):
            VStack(spacing: 0) {
                Image(systemName: "trophy.fill").font(.system(size: p.cup * s.k)).foregroundStyle(look.gold).widgetAccentable()
                title(t.name, plan.title.size, lines: plan.title.lines).multilineTextAlignment(.center).padding(.top, 12 * p.space * s.k)
                Text(GamesWords.phase(t)).font(s.font(p.sub)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1).padding(.top, 3 * p.space * s.k)
                aged(readAt, all)
            }
            .frame(width: width)
        }
    }

    @ViewBuilder private func aged(_ readAt: Date?, _ all: GamesPosters) -> some View {
        if let readAt {
            ReadAt(date: readAt).font(all.s.font(all.p.read, .medium)).foregroundStyle(look.ink2).padding(.top, 6 * all.p.space * all.s.k)
        }
    }

    /// Big scores under the names, the sides one under the other (tall) or next to each other.
    private func game(_ g: GamesGame, _ all: GamesPosters, _ plan: GamesPosterPlan, width: CGFloat, readAt: Date?) -> some View {
        let s = all.s, p = all.p, count = CGFloat(g.sides.count), between = p.between * s.k
        return VStack(spacing: 0) {
            if plan.list {
                ForEach(g.sides.indices, id: \.self) { i in
                    if i > 0 { Hairline(look: look).padding(.vertical, 4 * p.space * s.k) }
                    HStack(spacing: 8 * s.k) {
                        side(g, i, plan.name, lines: 1, .leading)
                        Spacer(minLength: 0)
                        score(g.sides[i].score, plan.score).frame(height: plan.score * 0.86)
                    }
                }
            } else if p.tall {
                ForEach(g.sides.indices, id: \.self) { i in
                    if i > 0 { Hairline(look: look).padding(.vertical, GamesPosters.tallSpace(g) * s.k) }
                    big(g, i, plan, kept: plan.kept[i], space: 3 * p.space * s.k)
                }
            } else {
                HStack(spacing: between) {
                    ForEach(g.sides.indices, id: \.self) { i in
                        big(g, i, plan, kept: plan.kept.max() ?? 1, space: 3 * p.space * s.k)
                            .frame(width: (width - between * (count - 1)) / count)
                            .overlay(alignment: .leading) {
                                if i > 0 { Hairline(look: look, across: false).padding(.vertical, 2).offset(x: -between / 2) }
                            }
                    }
                }
            }
            HStack(spacing: 12 * p.space * s.k) {
                if let hand = g.handText { Text(hand).fixedSize() }
                if g.watching > 0 { Watching(count: g.watching) }
                if let readAt { ReadAt(date: readAt) }
            }
            .font(s.font(p.foot, .medium)).monospacedDigit().foregroundStyle(look.ink2)
            .padding(.top, GamesPosters.footSpace(p, two: plan.kept.contains(2)) * s.k)
        }
        .frame(width: width)
    }

    /// A side's names over its score. `kept` lines of height, the names at the foot of them.
    private func big(_ g: GamesGame, _ i: Int, _ plan: GamesPosterPlan, kept: Int, space: CGFloat) -> some View {
        VStack(spacing: space) {
            side(g, i, plan.name, lines: plan.lines[i], .center).frame(height: plan.name * 1.2 * CGFloat(kept), alignment: .bottom)
            score(g.sides[i].score, plan.score).frame(height: plan.score * 0.86)
        }
    }

    // MARK: Rows

    @ViewBuilder func row(_ item: GamesItem, _ all: GamesRows, _ plan: GamesRowPlan) -> some View {
        let s = all.s, size = all.size
        switch item {
        case .lobby(let l):
            // the seats share the name's line, so the names below have the whole width
            VStack(alignment: .leading, spacing: size.lead * s.k) {
                HStack(spacing: 0) {
                    title(l.name, plan.size, lines: plan.titleLines)
                    Spacer(minLength: GamesRows.beforeSeats * s.k)
                    Seats(lobby: l, look: look, size: size.suit * s.k, gap: size.suitGap * s.k, count: s.font(size.head, .semibold))
                }
                members(plan.members, .leading)
            }
        case .tournament(let t):
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: size.lead * s.k) {
                    title(t.name, plan.size, lines: plan.titleLines)
                    Text(GamesWords.phase(t)).font(s.font(size.sub)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1)
                }
                Spacer(minLength: size.gap * s.k)
                Image(systemName: "trophy.fill").resizable().scaledToFit().frame(height: size.cup * s.k)
                    .foregroundStyle(look.gold).widgetAccentable()
            }
        case .game(let g):
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if plan.form == .lines { lines(g, all, plan) } else { columns(g, all, plan) }
                }
                if plan.hand == .under, g.hand != nil {
                    hand(g, all).frame(maxWidth: .infinity, alignment: .trailing).frame(height: s.line(size.sub))
                }
            }
        }
    }

    @ViewBuilder private func hand(_ g: GamesGame, _ all: GamesRows) -> some View {
        if let hand = g.handText { Text(hand).font(all.s.font(all.size.sub)).monospacedDigit().foregroundStyle(look.ink2).fixedSize() }
    }

    /// The sides' names under each other, their scores at the right.
    @ViewBuilder private func lines(_ g: GamesGame, _ all: GamesRows, _ plan: GamesRowPlan) -> some View {
        let teams = g.sides.count == 2
        let heights = g.sides.indices.map { !teams ? plan.size * GamesRows.closeLine : plan.broken[$0] ? plan.size * 2.4 : GamesRows.line(all.s, all.size) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(g.sides.indices, id: \.self) { i in side(g, i, plan.size, lines: teams && plan.broken[i] ? 2 : 1, .leading).frame(height: heights[i]) }
        }
        Spacer(minLength: all.size.gap * all.s.k)
        if plan.hand == .beside { hand(g, all).padding(.trailing, all.size.gap * all.s.k) }
        ZStack(alignment: .trailing) {
            if plan.hand == .beside { Text(all.widest).hidden() }
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(g.sides.indices, id: \.self) { i in Text(GamesWords.score(g.sides[i].score)).frame(height: heights[i]) }
            }
        }
        .font(.system(size: teams ? all.s.text(all.size.score) : plan.size + 1, weight: .semibold)).monospacedDigit().foregroundStyle(look.ink).fixedSize()
    }

    /// Get Your Bid: the seats side by side, each name over its score.
    @ViewBuilder private func columns(_ g: GamesGame, _ all: GamesRows, _ plan: GamesRowPlan) -> some View {
        let height = GamesRows.line(all.s, all.size), gap = all.size.gap * all.s.k
        ForEach(g.sides.indices, id: \.self) { i in
            VStack(alignment: .leading, spacing: 0) {
                side(g, i, plan.size, lines: 1, .leading).frame(height: height)
                score(g.sides[i].score, all.s.text(all.size.score)).frame(height: height)
            }
            .fixedSize(horizontal: plan.form == .natural, vertical: false)
            .frame(maxWidth: plan.form == .columns ? .infinity : nil, alignment: .leading)
            if i < g.sides.count - 1 || plan.hand == .beside && g.hand != nil {
                Spacer(minLength: gap).frame(maxWidth: plan.form == .columns ? gap : nil)
            }
        }
        if plan.hand == .beside { hand(g, all) }
    }
}

// MARK: - Lock Screen

private struct LockFace: View {
    /// `width`: what names have to fit; no end to it while a smaller scale is still to be tried.
    let state: GamesState, look: GamesLook, s: GamesScale, width: CGFloat, ruler: GamesRuler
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
                        Members(names: l.members.map(look.name), size: 14, s: s, room: width, ruler: ruler, limit: 3, lines: 1)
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
                            let names = g.sides[i].names.map(look.name), room = width - 6 * k - ruler.width(GamesWords.score(g.sides[i].score), s.text(dense ? 15 : 18), mono: true)
                            HStack(alignment: .firstTextBaseline, spacing: 3 * k) {
                                Names(names: names, size: s.names(names, dense ? 14 : 16, room: room, ruler), weight: .semibold)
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
            Notice(state: state, look: look, s: s, width: width, suit: 18, gap: 8, text: 15, spacing: 8, alignment: .leading)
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

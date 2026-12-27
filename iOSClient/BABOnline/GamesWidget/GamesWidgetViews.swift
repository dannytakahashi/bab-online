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

/// The widget's background. Never lighter than felt.base, where the words' colours keep 4.5:1.
struct GamesFelt: View {
    var body: some View {
        ZStack {
            EllipticalGradient(stops: [.init(color: Theme.Palette.Felt.base.color, location: 0),
                                       .init(color: Theme.Palette.Felt.base.color, location: 0.18),
                                       .init(color: Theme.Palette.Felt.deep.color, location: 0.58),
                                       .init(color: Theme.Palette.Felt.edge.color, location: 1)],
                               center: UnitPoint(x: 0.5, y: 0.38), startRadiusFraction: 0, endRadiusFraction: 0.78)
            // the lamp's warmth, faint enough to leave the contrast alone
            EllipticalGradient(colors: [Theme.Palette.gold.color.opacity(0.025), .clear],
                               center: UnitPoint(x: 0.5, y: 0.2), startRadiusFraction: 0, endRadiusFraction: 0.5)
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

private struct Suits: View {
    let look: GamesLook, size: CGFloat, gap: CGFloat

    var body: some View {
        HStack(spacing: gap) {
            ForEach(0..<4, id: \.self) { i in
                Image(systemName: GamesLook.suitNames[i] + ".fill").resizable().scaledToFit()
                    .frame(width: size, height: size).foregroundStyle(look.suit(i))
            }
        }
        .widgetAccentable()
    }
}

/// Names on one line. Of a pair, the longer gives way and the short one stays whole.
private struct Names: View {
    let names: [String], joint: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                Text(name).lineLimit(1).layoutPriority(names.count == 2 && name.count <= 8 ? 1 : 0)
                if i < names.count - 1 { Text(joint).fixedSize() }
            }
        }
    }
}

/// Who is in: one line when it fits whole, else two; past `limit` names "+2" closes the list.
private struct Members: View {
    let names: [String]
    var limit = 4
    var lines = 2

    private var shown: [String] {
        names.count <= limit ? names : names.prefix(limit - 1) + ["+\(names.count - limit + 1)"]
    }

    var body: some View {
        let shown = shown, half = (shown.count + 1) / 2
        if lines == 1 || shown.count < 3 {
            Names(names: shown, joint: ", ")
        } else {
            ViewThatFits(in: .horizontal) {
                Names(names: shown, joint: ", ").fixedSize()
                VStack(spacing: 1) {
                    Names(names: Array(shown[..<half]), joint: ", ")
                    Names(names: Array(shown[half...]), joint: ", ")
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
/// system's margins). Dynamic Type grows the text as far as everything still fits.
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
                let scale = family.scale(in: geo.size), asked = GamesFamily.typeFactor(typeSize)
                Group {
                    if asked > 1 {
                        ViewThatFits {
                            page(scale * asked)
                            page(scale * (1 + asked) / 2)
                            page(scale)
                        }
                    } else {
                        page(scale * asked)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: family == .lock ? .leading : .center)
            }
        }
    }

    @ViewBuilder private func page(_ k: CGFloat) -> some View {
        switch family {
        case .small: SmallFace(state: state, look: look, k: k)
        case .medium: MediumFace(state: state, look: look, k: k)
        case .lock, .inline: LockFace(state: state, look: look, k: k)
        }
    }
}

/// The score sizes a game tries, largest first (ViewThatFits): names on one line, then a line
/// each. The last is what stays when nothing fits.
private struct Fit: Identifiable {
    let id: Int
    let size: CGFloat, stacked: Bool

    static func list(_ sizes: [CGFloat], stacked: [CGFloat] = []) -> [Fit] {
        (sizes.map { ($0, false) } + stacked.map { ($0, true) }).enumerated().map { Fit(id: $0, size: $1.0, stacked: $1.1) }
    }
}

private extension Font {
    /// `size` points at the page's scale.
    static func at(_ size: CGFloat, _ k: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size * k, weight: weight)
    }
}

/// A big number's line: digits have no descenders, so less than the font's own height.
private func line(_ size: CGFloat, _ k: CGFloat) -> CGFloat { size * k * 0.86 }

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
    let state: GamesState, look: GamesLook, k: CGFloat, suit: CGFloat, gap: CGFloat, text: CGFloat
    var spacing: CGFloat = 14
    var alignment = HorizontalAlignment.center

    var body: some View {
        VStack(alignment: alignment, spacing: spacing * k) {
            Suits(look: look, size: suit * k, gap: gap * k)
            Text(state.notice).font(.at(text, k, .medium)).foregroundStyle(look.ink2)
                .lineLimit(2).multilineTextAlignment(alignment == .center ? .center : .leading)
            if let readAt = state.agedAt {
                ReadAt(date: readAt).font(.at(12, k, .medium)).foregroundStyle(look.ink2)
                    .padding(.top, -spacing * k * 0.6)
            }
        }
        .spoken(state.notice + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
    }
}

// MARK: - Small

private struct SmallFace: View {
    let state: GamesState, look: GamesLook, k: CGFloat

    var body: some View {
        let items = state.items
        if let first = items.first {
            let rest = GamesWords.rest(items.dropFirst())
            Group {
                switch first {
                case .lobby(let l): framed(rest) { lobby(l, dense: l.members.count > 2 || state.agedAt != nil && rest != nil) }
                case .game(let g): if g.sides.count == 2 { teams(g, rest) } else { solo(g, rest) }
                case .tournament(let t): framed(rest) { tournament(t) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .spoken(GamesWords.spoken(first) + GamesWords.spokenEnd(rest: rest, readAt: state.agedAt))
        } else {
            Notice(state: state, look: look, k: k, suit: 24, gap: 10, text: 14)
        }
    }

    /// The item centred in the light, what else is on under it.
    private func framed(_ rest: String?, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content().frame(maxHeight: .infinity)
            if rest != nil || state.agedAt != nil {
                HStack(spacing: 10 * k) {
                    if let rest { Text(rest).monospacedDigit() }
                    if let readAt = state.agedAt { ReadAt(date: readAt) }
                }
                .font(.at(12, k, .medium)).foregroundStyle(look.ink2).lineLimit(1)
            }
        }
    }

    private func lobby(_ l: GamesLobby, dense: Bool) -> some View {
        VStack(spacing: 0) {
            Seats(lobby: l, look: look, size: 20 * k, gap: 7 * k, count: .at(17, k, .semibold))
            Text(l.name).font(.at(17, k, .semibold)).foregroundStyle(look.ink)
                .lineLimit(2).multilineTextAlignment(.center).padding(.top, (dense ? 8 : 12) * k)
            Members(names: l.members.map(look.name))
                .font(.at(14, k)).foregroundStyle(look.ink2).padding(.top, 3 * k)
        }
    }

    private func tournament(_ t: GamesTournament) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "trophy.fill").font(.at(28, k)).foregroundStyle(look.gold).widgetAccentable()
            Text(t.name).font(.at(17, k, .semibold)).foregroundStyle(look.ink)
                .lineLimit(2).multilineTextAlignment(.center).padding(.top, 11 * k)
            Text(GamesWords.phase(t)).font(.at(14, k)).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1).padding(.top, 3 * k)
        }
    }

    /// Two teams, the names over their score. Names that fit on one line let the score be as big
    /// as the height allows; longer ones take a line each, the score beside the second; names too
    /// long even for that are cut only there.
    private func teams(_ g: GamesGame, _ rest: String?) -> some View {
        let digits = g.sides.map { GamesWords.score($0.score).count }.max() ?? 1
        return ViewThatFits {
            ForEach(Fit.list([46, 42, 38, 34], stacked: [40, 34, 28, digits < 4 ? 34 : digits == 4 ? 28 : 22])) {
                teams(g, rest, size: $0.size, stacked: $0.stacked)
            }
        }
    }

    private func teams(_ g: GamesGame, _ rest: String?, size: CGFloat, stacked: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { i in
                if i > 0 { Rectangle().fill(look.line).frame(height: 0.5).padding(.vertical, 5 * k) }
                Group {
                    if stacked {
                        // the names over the score decide the size; beside it when both fit there
                        over(g.sides[i], i, size).hidden().overlay {
                            ViewThatFits(in: .horizontal) {
                                beside(g.sides[i], i, size)
                                over(g.sides[i], i, size)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            nameLine(g.sides[i].names, i)
                            HStack(alignment: .lastTextBaseline, spacing: 6 * k) {
                                number(g.sides[i].score, size)
                                Spacer(minLength: 0)
                                corner(g, rest, i).font(.at(12, k, .medium)).monospacedDigit().foregroundStyle(look.ink2)
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            if stacked || state.agedAt != nil { foot(g, stacked ? rest : nil) }
        }
    }

    private func nameLine(_ names: [String], _ i: Int, joint: String = "/") -> some View {
        Names(names: names.map(look.name), joint: joint).font(.at(15, k, .semibold)).foregroundStyle(look.side(i)).widgetAccentable()
    }

    private func number(_ score: Int, _ size: CGFloat) -> some View {
        Text(GamesWords.score(score)).font(.at(size, k, .semibold)).monospacedDigit().foregroundStyle(look.ink)
            .fixedSize().frame(height: line(size, k))
    }

    /// Both names at the left of the score.
    private func beside(_ side: GamesGame.Side, _ i: Int, _ size: CGFloat) -> some View {
        HStack(spacing: 3 * k) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(side.names.indices, id: \.self) { n in
                    nameLine([side.names[n] + (n < side.names.count - 1 ? "/" : "")], i)
                }
            }
            Spacer(minLength: 0)
            number(side.score, size)
        }
    }

    /// The first name has the whole line, the second shares its line with the score.
    private func over(_ side: GamesGame.Side, _ i: Int, _ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if side.names.count > 1 { nameLine([side.names[0] + "/"], i).anyWidth() }
            HStack(alignment: .lastTextBaseline, spacing: 3 * k) {
                nameLine(side.names.count > 1 ? Array(side.names.dropFirst()) : side.names, i)
                Spacer(minLength: 0)
                number(side.score, size)
            }
        }
    }

    /// Beside the first score what else is on (or who watches), beside the second the hand.
    @ViewBuilder private func corner(_ g: GamesGame, _ rest: String?, _ i: Int) -> some View {
        if i == 1 {
            // an aged list has the hand and the time under the scores
            if let hand = g.hand, state.agedAt == nil { Text("Hand \(hand)").fixedSize() }
        } else if let rest {
            Text(rest).fixedSize()
        } else if g.watching > 0 {
            Watching(count: g.watching)
        }
    }

    private func foot(_ g: GamesGame, _ rest: String?) -> some View {
        HStack(spacing: 6 * k) {
            if let hand = g.hand { Text("Hand \(hand)").fixedSize() }
            Spacer(minLength: 0)
            if let readAt = state.agedAt { ReadAt(date: readAt) } else if let rest { Text(rest).fixedSize() } else if g.watching > 0 { Watching(count: g.watching) }
        }
        .font(.at(12, k, .medium)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, 2 * k)
    }

    /// Get Your Bid: a line for each seat.
    private func solo(_ g: GamesGame, _ rest: String?) -> some View {
        let digits = g.sides.map { GamesWords.score($0.score).count }.max() ?? 1
        return ViewThatFits {
            ForEach(Fit.list([34, 30, 26, 22, digits < 4 ? 26 : 22])) { solo(g, rest, size: $0.size) }
        }
    }

    private func solo(_ g: GamesGame, _ rest: String?, size: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(g.sides.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(look.line).frame(height: 0.5) }
                HStack(spacing: 3 * k) {
                    Names(names: g.sides[i].names.map(look.name), joint: "/")
                        .font(.at(16, k, .semibold)).foregroundStyle(look.side(i)).widgetAccentable()
                    Spacer(minLength: 0)
                    Text(GamesWords.score(g.sides[i].score)).font(.at(size, k, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                        .fixedSize().frame(height: line(size, k))
                }
                .frame(maxHeight: .infinity)
            }
            foot(g, rest)
        }
    }
}

// MARK: - Medium

private struct MediumFace: View {
    let state: GamesState, look: GamesLook, k: CGFloat

    var body: some View {
        let items = state.items
        switch items.count {
        case 0: Notice(state: state, look: look, k: k, suit: 30, gap: 16, text: 17, spacing: 16)
        case 1:
            one(items[0]).frame(maxWidth: .infinity, maxHeight: .infinity)
                .spoken(GamesWords.spoken(items[0]) + GamesWords.spokenEnd(rest: nil, readAt: state.agedAt))
        default: rows(items)
        }
    }

    // MARK: One thing on

    @ViewBuilder private func one(_ item: GamesItem) -> some View {
        switch item {
        case .lobby(let l):
            VStack(spacing: 0) {
                Seats(lobby: l, look: look, size: 32 * k, gap: 14 * k, count: .at(26, k, .semibold))
                Text(l.name).font(.at(22, k, .semibold)).foregroundStyle(look.ink).lineLimit(1).padding(.top, 14 * k)
                Members(names: l.members.map(look.name), limit: 8).font(.at(16, k)).foregroundStyle(look.ink2).padding(.top, 3 * k)
                aged
            }
        case .game(let g): game(g)
        case .tournament(let t):
            VStack(spacing: 0) {
                Image(systemName: "trophy.fill").font(.at(34, k)).foregroundStyle(look.gold).widgetAccentable()
                Text(t.name).font(.at(22, k, .semibold)).foregroundStyle(look.ink).lineLimit(1).padding(.top, 12 * k)
                Text(GamesWords.phase(t)).font(.at(16, k)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, 3 * k)
                aged
            }
        }
    }

    @ViewBuilder private var aged: some View {
        if let readAt = state.agedAt {
            ReadAt(date: readAt).font(.at(13, k, .medium)).foregroundStyle(look.ink2).padding(.top, 6 * k)
        }
    }

    /// The sides across, big scores under the names; names too long for one line take a line each
    /// on every side alike.
    private func game(_ g: GamesGame) -> some View {
        ViewThatFits {
            ForEach(Fit.list([60, 54, 48, 42], stacked: [50, 44, 38, 32, g.sides.count == 2 ? 38 : 30])) {
                game(g, size: $0.size, stacked: $0.stacked)
            }
        }
    }

    private func game(_ g: GamesGame, size: CGFloat, stacked: Bool) -> some View {
        let gap = 24 * k
        return VStack(spacing: 0) {
            EqualColumns(spacing: gap) {
                ForEach(g.sides.indices, id: \.self) { i in
                    let names = g.sides[i].names.map(look.name)
                    VStack(spacing: 3 * k) {
                        Group {
                            if stacked {
                                VStack(spacing: 0) {
                                    ForEach(names.indices, id: \.self) { n in
                                        Text(names[n] + (n < names.count - 1 ? "/" : "")).lineLimit(1).anyWidth(.center)
                                    }
                                }
                            } else {
                                Names(names: names, joint: "/")
                            }
                        }
                        .font(.at(stacked ? 16 : 18, k, .semibold)).foregroundStyle(look.side(i)).widgetAccentable()
                        Text(GamesWords.score(g.sides[i].score)).font(.at(size, k, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                            .fixedSize().frame(height: line(size, k))
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if i > 0 { Rectangle().fill(look.line).frame(width: 0.5).padding(.vertical, 2).offset(x: -gap / 2) }
                    }
                }
            }
            HStack(spacing: 12 * k) {
                if let hand = g.hand { Text("Hand \(hand)").fixedSize() }
                if g.watching > 0 { Watching(count: g.watching) }
                if let readAt = state.agedAt { ReadAt(date: readAt) }
            }
            .font(.at(14, k, .medium)).monospacedDigit().foregroundStyle(look.ink2).padding(.top, (stacked ? 7 : 12) * k)
        }
    }

    // MARK: Several

    /// At most three rows, each its own link; the rest are counted.
    private func rows(_ items: [GamesItem]) -> some View {
        let shown = Array(items.prefix(3)), big = shown.count < 3
        let rest = GamesWords.rest(items.dropFirst(3), full: true)
        let foot = rest != nil || state.agedAt != nil
        // the widest score holds the column, so "Hand" lines up from game to game
        let widest = shown.flatMap { item -> [String] in
            if case .game(let g) = item { return g.sides.map { GamesWords.score($0.score) } } else { return [] }
        }.max { $0.count < $1.count } ?? ""
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { n, item in
                if n > 0 { Rectangle().fill(look.line).frame(height: 0.5) }
                Link(destination: item.link.url) {
                    row(item, Row(k: k, big: big, tight: foot && !big), widest: widest)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .spoken(GamesWords.spoken(item))
                }
                .buttonStyle(.plain)
            }
            if foot {
                HStack(spacing: 8 * k) {
                    if let rest { Text(rest).monospacedDigit().lineLimit(1) }
                    Spacer(minLength: 0)
                    if let readAt = state.agedAt { ReadAt(date: readAt) }
                }
                .font(.at(12, k, .medium)).foregroundStyle(look.ink2).padding(.top, 2 * k)
                .spoken(String(GamesWords.spokenEnd(rest: rest, readAt: state.agedAt).dropFirst(2)))
            }
        }
    }

    private struct Row {
        let k: CGFloat, big: Bool, tight: Bool
        var headSize: CGFloat { big ? 17 : tight ? 14 : 15 }
        var head: Font { Font.at(headSize, k, .semibold) }
        var sub: Font { Font.at(big ? 15 : 13, k) }
        var scoreSize: CGFloat { big ? 21 : tight ? 15 : 17 }
        /// Names and scores share a line's height, so they line up whatever their sizes.
        var lineHeight: CGFloat { (big ? 24 : tight ? 17 : 19) * k }
        var gap: CGFloat { (big ? 12 : 10) * k }
    }

    @ViewBuilder private func row(_ item: GamesItem, _ r: Row, widest: String) -> some View {
        switch item {
        case .lobby(let l):
            // the seats share the name's line, so the names below have the whole width
            VStack(alignment: .leading, spacing: r.big ? 2 * k : 0) {
                HStack(spacing: 8 * k) {
                    Text(l.name).font(r.head).foregroundStyle(look.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    Seats(lobby: l, look: look, size: (r.big ? 18 : 12) * k, gap: (r.big ? 6 : 3) * k, count: r.head)
                }
                Members(names: l.members.map(look.name), limit: 5, lines: 1).font(r.sub).foregroundStyle(look.ink2)
            }
        case .game(let g) where g.sides.count > 2 && !r.big: soloAcross(g, r)
        case .game(let g):
            // three seats' lines are closer together than two teams'
            let height = g.sides.count > 2 ? 18 * k : r.lineHeight
            // the hand gives way to names that need its room
            ViewThatFits(in: .horizontal) {
                gameRow(g, r, widest: widest, height: height, hand: g.hand)
                gameRow(g, r, widest: widest, height: height, hand: nil)
            }
        case .tournament(let t):
            HStack(spacing: r.gap) {
                VStack(alignment: .leading, spacing: r.big ? 2 * k : 0) {
                    Text(t.name).font(r.head).foregroundStyle(look.ink).lineLimit(1)
                    Text(GamesWords.phase(t)).font(r.sub).monospacedDigit().foregroundStyle(look.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "trophy.fill").resizable().scaledToFit().frame(height: (r.big ? 24 : 18) * k)
                    .foregroundStyle(look.gold).widgetAccentable()
            }
        }
    }

    private func gameRow(_ g: GamesGame, _ r: Row, widest: String, height: CGFloat, hand: Int?) -> some View {
        let solo = g.sides.count > 2
        return HStack(spacing: r.gap) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(g.sides.indices, id: \.self) { i in
                    Names(names: g.sides[i].names.map(look.name), joint: "/").foregroundStyle(look.side(i)).frame(height: height)
                }
            }
            .font(solo ? .at(15, k, .semibold) : r.head).widgetAccentable()
            Spacer(minLength: 0)
            if let hand { Text("Hand \(hand)").font(r.sub).monospacedDigit().foregroundStyle(look.ink2).fixedSize() }
            ZStack(alignment: .trailing) {
                Text(widest).hidden()
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(g.sides.indices, id: \.self) { i in Text(GamesWords.score(g.sides[i].score)).frame(height: height) }
                }
            }
            .font(.at(solo ? 16 : r.scoreSize, k, .semibold)).monospacedDigit().foregroundStyle(look.ink).fixedSize()
        }
    }

    /// Get Your Bid in a short row: the seats side by side, each name over its score.
    private func soloAcross(_ g: GamesGame, _ r: Row) -> some View {
        HStack(spacing: r.gap) {
            ForEach(g.sides.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    Names(names: g.sides[i].names.map(look.name), joint: "/").font(r.head).foregroundStyle(look.side(i))
                        .widgetAccentable().frame(height: r.lineHeight)
                    Text(GamesWords.score(g.sides[i].score)).font(.at(r.scoreSize, k, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                        .fixedSize().frame(height: r.lineHeight)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let hand = g.hand { Text("Hand \(hand)").font(r.sub).monospacedDigit().foregroundStyle(look.ink2).fixedSize() }
        }
    }
}

// MARK: - Lock Screen

private struct LockFace: View {
    let state: GamesState, look: GamesLook, k: CGFloat

    var body: some View {
        let items = state.items
        if let first = items.first {
            let rest = GamesWords.rest(items.dropFirst())
            Group {
                switch first {
                case .lobby(let l):
                    VStack(alignment: .leading, spacing: 2 * k) {
                        Text(l.name).font(.at(16, k, .semibold)).lineLimit(1)
                        Members(names: l.members.map(look.name), limit: 3, lines: 1).font(.at(14, k))
                        // the suits say the count again when the time needs its room
                        ViewThatFits(in: .horizontal) {
                            seats(l, rest, count: .at(14, k, .semibold))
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
                                Names(names: g.sides[i].names.map(look.name), joint: "/").font(.at(dense ? 14 : 16, k, .semibold))
                                Spacer(minLength: 0)
                                Text(GamesWords.score(g.sides[i].score)).font(.at(dense ? 15 : 18, k, .semibold)).monospacedDigit().fixedSize()
                            }
                        }
                        if foot {
                            HStack(spacing: 6 * k) {
                                if let hand = g.hand { Text("Hand \(hand)").monospacedDigit().fixedSize() }
                                Spacer(minLength: 0)
                                end(rest)
                            }
                            .font(.at(13, k, .medium))
                        }
                    }
                case .tournament(let t):
                    VStack(alignment: .leading, spacing: 2 * k) {
                        HStack(spacing: 5 * k) {
                            Image(systemName: "trophy.fill").font(.at(13, k)).widgetAccentable()
                            Text(t.name).lineLimit(1)
                        }
                        .font(.at(16, k, .semibold))
                        Text(GamesWords.phase(t)).font(.at(14, k)).monospacedDigit().lineLimit(1)
                        end(rest)
                    }
                }
            }
            .foregroundStyle(look.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .spoken(GamesWords.spoken(first) + GamesWords.spokenEnd(rest: rest, readAt: state.agedAt))
        } else {
            Notice(state: state, look: look, k: k, suit: 18, gap: 8, text: 15, spacing: 8, alignment: .leading)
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
            ReadAt(date: readAt).font(.at(13, k, .medium))
        } else if let rest {
            Text(rest).font(.at(13, k, .medium)).monospacedDigit().fixedSize()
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

import SwiftUI
import SpriteKit

/// Semantic roles over the generated design tokens (Generated/Theme.swift, from
/// client/tokens/tokens.json; roadmap item 29). Views and SpriteKit nodes use these
/// roles, never a literal color, font size or a one-off spacing: change tokens.json
/// and run `npm run tokens`. Every text-on-surface pair a role is used for is a
/// tokens.json `contrast` pair (WCAG AA), checked by tokens.test.js and ThemeTests.
extension Theme {
    // MARK: Surfaces (the web's night card room)

    /// Screen background (sign-in, main room, lobbies).
    static let background = Palette.Surface.s0.color
    /// Panels, rows, sheets, the score bar.
    static let surface = Palette.Surface.s1.color
    /// Raised rows and idle chips on a panel.
    static let surfaceLight = Palette.Surface.s2.color
    /// Hovered rows, disabled and secondary buttons.
    static let surfaceRaised = Palette.Surface.s3.color
    /// The table felt.
    static let felt = Palette.Felt.base.color
    /// The modal dimmer (game end, draw, results).
    static let scrim = Palette.scrim.color

    // MARK: Text

    static let textPrimary = Palette.Text.primary.color
    static let textSecondary = Palette.Text.secondary.color
    static let textDim = Palette.Text.dim.color
    /// Text on a light fill (the chat bubble, a warning button).
    static let textOnLight = Palette.Text.onLight.color

    // MARK: Brand and status

    static let primary = Palette.Primary.base.color
    static let success = Palette.success.color
    static let warning = Palette.warning.color
    static let gold = Palette.gold.color
    /// Error and "defeat" text.
    static let error = Palette.Danger.text.color
    /// A destructive / "cancel ready" fill (text.primary on it).
    static let danger = Palette.Danger.solid.color

    // MARK: Lines and inputs

    static let inputBackground = Palette.Surface.s0.color
    static let inputBorder = Palette.Line.strong.color
    static let divider = Palette.Line.subtle.color

    // MARK: Buttons (fill and its text, a contrast pair each)

    /// The primary button (the web's kit Button): primary.base under text.onPrimary.
    static let buttonBackground = Palette.Primary.base.color
    static let buttonForeground = Palette.Text.onPrimary.color
    static let buttonDisabled = Palette.Surface.s3.color
    static let buttonDisabledForeground = Palette.Text.dim.color
    /// The secondary button (the web's kit secondary): surface.s3, a strong edge, text.primary.
    static let buttonSecondary = Palette.Surface.s3.color
    static let buttonSecondaryForeground = Palette.Text.primary.color
    static let buttonSecondaryBorder = Palette.Line.strong.color
    /// The text on a danger fill.
    static let dangerForeground = Palette.Text.primary.color
    /// The text on a warning fill.
    static let warningForeground = Palette.Text.onLight.color

    // MARK: Sign-in, register and the boot splash (the web's auth screens, screens.css)

    /// The auth screens and the splash: the web's `.auth-vignette` (the table's lit felt under
    /// the lamp, falling off to the room's dark), `.auth-card` (an elevated kit panel at
    /// surface.s1@0.92), `.field__label`, the focused input's edge and the splash phrase.
    enum Auth {
        /// The vignette's stops, centre out: felt.light@0.95 at 0, felt.base at 0.38,
        /// felt.deep at 0.66, surface.s0 at 1 (radial-gradient(ellipse 62% 58% at 50% 36%)).
        static let vignetteStops: [Gradient.Stop] = [
            .init(color: Palette.Felt.light.opacity(0.95).color, location: 0),
            .init(color: Palette.Felt.base.color, location: 0.38),
            .init(color: Palette.Felt.deep.color, location: 0.66),
            .init(color: Palette.Surface.s0.color, location: 1),
        ]
        /// The room behind the vignette and the launch screen's colour (LaunchBackground).
        static let room = Palette.Surface.s0.color
        static let cardFill = Palette.Surface.s1.opacity(0.92).color
        static let cardEdge = Palette.Line.subtle.color
        static let fieldLabel = Palette.Text.secondary.color
        static let fieldFill = Palette.Surface.s0.color
        static let fieldEdge = Palette.Line.strong.color
        /// A focused input's edge (the web's `.kit-input:focus`: team.a).
        static let fieldFocus = Palette.Team.a.color
        static let dividerLine = Palette.Line.strong.color
        static let dividerText = Palette.Text.dim.color
        /// The terms link (the web's `.auth-terms a`: team.a).
        static let link = Palette.Team.a.color
        /// The logo's cream plaque: the web's radial-gradient(ellipse 60% 110%).
        static let plaqueStops: [Gradient.Stop] = [
            .init(color: Palette.Card.backPaper.color, location: 0),
            .init(color: Palette.Plaque.paper.color, location: 0.72),
            .init(color: Palette.Plaque.edge.color, location: 1),
        ]
        static let plaqueMid = Palette.Plaque.paper.color
        static let plaqueShadow = ThemeColor(0x000000, alpha: 0.5).color
        /// Its rules, the corner suits and the drawing's shadow.
        static let plaqueGold = Palette.Plaque.rule.opacity(0.75).color
        static let plaqueForest = Palette.Felt.base.opacity(0.30).color
        static let plaqueSuit = Palette.Felt.base.opacity(0.34).color
        static let plaqueInkShadow = ThemeColor(0x000000, alpha: 0.16).color
        /// The Minecraft-style phrase on it (`.auth-splash`): felt green with a cream halo.
        static let phrase = Palette.Felt.base.color
        static let phraseHalo = Palette.Card.backPaper.color
        /// The splash's cards: the game's faces (CardTextureGenerator.renderStandardCard).
        static let cardFace = Palette.Card.face.color
        static let cardBorder = Palette.Card.border.color
        static let cardShadow = Palette.Card.shadow.color
    }

    // MARK: Medals (tournament standings, leaderboard)

    static let medalGold = Palette.gold.color
    static let medalSilver = Palette.Medal.silver.color
    static let medalBronze = Palette.Medal.bronze.color

    /// 1st, 2nd, 3rd in medal colors, anything else nil.
    static func medal(rank: Int) -> Color? {
        switch rank {
        case 1: return medalGold
        case 2: return medalSilver
        case 3: return medalBronze
        default: return nil
        }
    }

    // MARK: Teams (absolute, as on the web: team 1 = seats 1 and 3 = team A)

    static let teamA = Palette.Team.a.color
    static let teamB = Palette.Team.b.color

    /// Team 1 is A, team 2 is B; 3 is a Get Your Bid table's third seat (gold: the web's
    /// `.is-team-c`, `--gold`, no new token), `Positions.colour(_:seats:)`.
    static func team(_ teamNumber: Int) -> Color { teamNumber == 3 ? gold : teamNumber == 2 ? teamB : teamA }

    /// The team color of a seat (1...4).
    static func team(forPosition position: Int) -> Color { team(Positions.getTeamNumber(position)) }

    // MARK: Cards (the drawn faces of CardTextureGenerator and the draw phase)

    /// A four-colour deck (owner, 2026-11-20: older players mix up spades and clubs):
    /// spades black, hearts red, diamonds blue, clubs green. The web draws the same deck
    /// (cardFaces.js CARD_INK) and Android too; always on, no setting.
    enum CardInk {
        static let red = Palette.Card.red
        static let black = Palette.Card.black
        static let blue = Palette.Card.blue
        static let green = Palette.Card.green
        static let joker = Palette.Card.joker

        /// The ink of a suit's pips and index on a white face.
        static func ink(_ suit: Suit) -> ThemeColor {
            switch suit {
            case .spades: return black
            case .hearts: return red
            case .diamonds: return blue
            case .clubs: return green
            case .joker: return joker
            }
        }
    }

    /// The card back (CardTextureGenerator.renderCardBack): the web's lattice (cardFaces.js
    /// drawBack) in one ink, card.backRed or card.backBlue, by hand as the web's
    /// backFrameForHand (CardBackColour): the draw for deal and hand 1 red, hand 2 blue, ...
    enum CardBack {
        /// The red ink (the draw for deal and odd hands): the panel, the trellis' ink line and
        /// the medallion's moat.
        static let ink = Palette.Card.backRed
        /// The blue ink (even hands), in the same places.
        static let blueInk = Palette.Card.backBlue
        /// The ink of a back of `colour`.
        static func ink(_ colour: CardBackColour) -> ThemeColor { colour == .blue ? blueInk : ink }
        /// The cream card, the margin, the rules, beads, trellis lines, dots and lozenges.
        static let paper = Palette.Card.backPaper
        /// The card's grey edge, as the faces'.
        static let edge = Palette.Card.border
    }

    /// The jokers (CardTextureGenerator.renderJoker): the web's faithful joker (cardFaces.js
    /// drawJokerFace, JOKER_INK), the old pixel-art sprite's colours. tokens.json has no tokens
    /// for them (the web keeps them in JOKER_INK too), so these values must match JOKER_INK.
    /// The word is card red (HI) or card black (LO): `CardInk`.
    enum JokerInk {
        /// The sprite's dark slate edge.
        static let outline = ThemeColor(0x4d5766)
        /// The light-blue inner border and centre panel.
        static let frame = ThemeColor(0xc7d7ec)
        /// The panel's corner flourishes (the face's white).
        static let flourish = Palette.Card.face
        /// The double-bar dollar glyph.
        static let glyph = ThemeColor(0x000000)
        /// The white patch behind the corner word, where the inner border passes.
        static let wordPatch = Palette.Card.face
    }

    /// Suit glyphs on a dark surface (trump in the score bar, the lobby's empty state), in the
    /// four-colour deck's lighter inks: hearts danger.text, diamonds blue, clubs green, spades
    /// primary text.
    static func suitOnDark(_ suit: Suit) -> Color {
        switch suit {
        case .hearts: return Palette.Danger.text.color
        case .diamonds: return Palette.Card.blueOnDark.color
        case .clubs: return Palette.Card.greenOnDark.color
        case .spades: return Palette.Text.primary.color
        case .joker: return Palette.gold.color
        }
    }

    /// A scorecard row's trump, on dark, in the four-colour deck's inks as the web's
    /// (Scorecard.js `.is-<suit>`): the HI joker red, LO the text colour.
    static func trumpOnDark(_ hand: Scorecard.HandLabel) -> Color {
        guard let suit = hand.suit else { return textPrimary }
        return suit == .joker ? (hand.hi ? suitOnDark(.hearts) : textPrimary) : suitOnDark(suit)
    }

    /// A seat's avatar badge drawn in SwiftUI (SeatBadgeChip on the watching pill's avatar):
    /// `SK.badge*`'s colours.
    enum Badge {
        static let fill = Palette.Surface.s0.opacity(0.92).color
        static let edge = Palette.Line.strong.color
        static let bulb = Palette.gold.color
        static let cap = Palette.Primary.base.color
    }

    // MARK: SpriteKit (PlatformColor)

    enum SK {
        /// The scene behind the felt and the felt itself.
        static let sceneBackground = Palette.Felt.edge.uiColor
        static let felt = Palette.Felt.base.uiColor
        /// Seat avatar circle and its edge.
        static let avatarFill = Palette.Surface.s2.uiColor
        static let avatarStroke = Palette.Line.strong.uiColor
        static let label = Palette.Text.primary.uiColor
        /// The turn ring (gold, as the web's) and the speaking ring (success).
        static let turnGlow = Palette.gold.opacity(0.5).uiColor
        /// My /help answer's card: a gold ring round it (the web's .is-suggested, the lightbulb's colour).
        static let suggestedRing = Palette.gold.uiColor
        static let speakingFill = Palette.success.opacity(0.4).uiColor
        static let speakingStroke = Palette.success.opacity(0.7).uiColor
        /// The bid bubble: the seat plate glass (surface.s2@0.86) with a team-neutral edge.
        static let bidBubbleFill = Palette.Surface.s2.opacity(0.86).uiColor
        static let bidBubbleStroke = Palette.Primary.base.uiColor
        /// Chat bubbles: a seat's is light (text.onLight on text.primary), a spectator's success-tinted.
        static let chatFill = Palette.Text.primary.opacity(0.92).uiColor
        static let chatText = Palette.Text.onLight.uiColor
        static let spectatorChatFill = Palette.Felt.light.opacity(0.95).uiColor
        static let spectatorChatText = Palette.Text.primary.uiColor
        static let teamA = Palette.Team.a.uiColor
        static let teamB = Palette.Team.b.uiColor
        /// Seat pips (the web's .hud-pips): the box (surface.s0@0.85), an empty slot's edge
        /// (text.primary@0.55), a won slot in the seat's team color, past the bid gold, and a
        /// bore seat's outline in the bore chip's red (danger.solid).
        static let pipBox = Palette.Surface.s0.opacity(0.85).uiColor
        static let pipEmpty = Palette.Text.primary.opacity(0.55).uiColor
        static let pipOver = Palette.gold.uiColor
        static let pipBore = Palette.Danger.solid.uiColor
        /// The dealer button: gold (the web's dealer ring token) with dark ink.
        static let dealerFill = Palette.gold.uiColor
        static let dealerEdge = Palette.Surface.s0.opacity(0.85).uiColor
        static let dealerInk = Palette.Surface.s0.uiColor
        /// A seat's avatar badge (SeatBadgeNode): a dark disc (surface.s0, the line.strong edge
        /// the avatars have) with the lightbulb in gold (the /help row's, the ask button's) or the
        /// graduation cap in primary (the tutorial switch's on colour).
        static let badgeFill = Palette.Surface.s0.opacity(0.92).uiColor
        static let badgeEdge = Palette.Line.strong.uiColor
        static let badgeBulb = Palette.gold.uiColor
        static let badgeCap = Palette.Primary.base.uiColor
        /// The trick history's bid border (the web's TrickManager piles): danger.text until the
        /// team has its bid total, then success; an unwon bid slot is surface.s3.
        static let pileSafe = Palette.success.uiColor
        static let pileDanger = Palette.Danger.text.uiColor
        static let pileSlot = Palette.Surface.s3.opacity(0.9).uiColor

        static func team(_ teamNumber: Int) -> PlatformColor { teamNumber == 3 ? Palette.gold.uiColor : teamNumber == 2 ? teamB : teamA }

        /// A font for SKLabelNode.fontName by weight. SpriteKit loads fonts by name and the
        /// system font has no public one (its ".SFUI" name falls back to Times), so this is
        /// the first family of tokens.json font.ui that UIKit knows by name: Helvetica Neue.
        static func fontName(_ weight: PlatformFont.Weight) -> String { fontNames[weight] ?? resolveFontName(weight) }

        private static let fontNames: [PlatformFont.Weight: String] = Dictionary(
            uniqueKeysWithValues: [PlatformFont.Weight.regular, .medium, .semibold, .bold].map { ($0, resolveFontName($0)) })

        private static func resolveFontName(_ weight: PlatformFont.Weight) -> String {
            let suffix = weight >= .bold ? "-Bold" : weight >= .medium ? "-Medium" : ""
            for family in Theme.fontStack where !PlatformFont.fontNames(forFamilyName: family).isEmpty {
                let name = family.replacingOccurrences(of: " ", with: "") + suffix
                if PlatformFont(name: name, size: 12) != nil { return name }
            }
            return weight >= .medium ? "HelveticaNeue-Bold" : "HelveticaNeue"
        }
    }

    // MARK: Type

    /// A token type size as a system font that follows Dynamic Type (scaled relative to `style`).
    static func font(_ size: CGFloat, weight: Font.Weight = Weight.regular, design: Font.Design = .default,
                     relativeTo style: Font.TextStyle = .body) -> Font {
        let scaled = Theme.scaled(size, relativeTo: style)
        return .system(size: scaled, weight: weight, design: design)
    }
}

extension View {
    /// A tokens.json elevation (e1...e3) as SwiftUI shadows (CSS blur is about twice SwiftUI's radius).
    func elevation(_ layers: [Theme.ShadowLayer]) -> some View {
        layers.reduce(AnyView(self)) { view, l in
            AnyView(view.shadow(color: l.color.color, radius: l.blur / 2, x: l.x, y: l.y))
        }
    }

    /// The secondary button look (fill, edge, text) at a radius.
    func secondaryButtonStyle(radius: CGFloat = Theme.Radius.sm) -> some View {
        foregroundColor(Theme.buttonSecondaryForeground)
            .background(Theme.buttonSecondary)
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.buttonSecondaryBorder, lineWidth: 1))
            .cornerRadius(radius)
    }

    /// A token type size that re-scales live with Dynamic Type (@ScaledMetric).
    func themeFont(_ size: CGFloat, weight: Font.Weight = Theme.Weight.regular, design: Font.Design = .default,
                   relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ThemeFontModifier(size: size, weight: weight, design: design, style: style))
    }
}

private struct ThemeFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}


import SwiftUI

/// The web's sign-in / register look (client/src/ui/screens/SignIn.js, Register.js;
/// styles/screens.css "Sign in / register"), natively: the night card room behind
/// (`AuthVignette`), the logo on its cream plaque with the Minecraft-style phrase (`AuthLogo`),
/// an elevated kit panel (`AuthCard`), labelled 16 pt fields (`AuthField`), 44 pt kit
/// buttons (`AuthButtonStyle`) and the "New user?" rule (`AuthDivider`). The boot splash
/// (SplashView) ends on the same vignette, so the hand-off to these screens only
/// changes what stands on it.

// MARK: - Phrases

/// The phrases on the logo's plaque: the web's `SPLASH_PHRASES` (SignIn.js), in its order. Kept in
/// sync by `AuthSplashTests.testPhrasesMatchTheWeb`, which reads the web file from the checkout.
enum SplashPhrases {
    static let all: [String] = [
        "he sends a boy!",
        "i got my bid...",
        "out of boolats!",
        "heartless!",
        "this one is mandatory.",
        "i bid on that one.",
        "you need to get my one.",
        "surely...",
        "no guts, no glory!",
        "the locusts descend!",
        "eat fast, kick ass!",
        "5...what's trump?",
        "this is a man's game!",
        "you should be dealing already!",
        "i did it frank's way, that bastard!",
        "alls we gotta do...",
        "coulda bored!",
    ]

    /// One at random, as the web picks one per sign-in screen.
    static func random() -> String {
        #if DEBUG
        if let i = UIFixture.phraseIndex, all.indices.contains(i) { return all[i] }
        #endif
        return all.randomElement() ?? ""
    }
}

// MARK: - Background

/// The page behind the auth card and the end of the boot splash: the table's lit felt
/// under the lamp, falling off to the room's dark (the web's `.auth-vignette`:
/// radial-gradient(ellipse 62% 58% at 50% 36%, ...)). No animation; decorative.
struct AuthVignette: View {
    var body: some View {
        GeometryReader { g in
            // the CSS ellipse's radii are 62% of the width and 58% of the height: a unit
            // circle gradient stretched to them
            let rx = max(g.size.width * 0.62, 1), ry = max(g.size.height * 0.58, 1)
            ZStack {
                Theme.Auth.room
                RadialGradient(stops: Theme.Auth.vignetteStops, center: .center, startRadius: 0, endRadius: rx)
                    .frame(width: rx * 2, height: rx * 2)
                    .scaleEffect(x: 1, y: ry / rx)
                    .position(x: g.size.width / 2, y: g.size.height * 0.36)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// MARK: - Logo

/// Where everything stands on the cream plaque, from its width alone, so it scales as a
/// whole (owner 2026-12-01, "cream plaque"; the same proportions as the web's). The logo
/// frame is the original bitmap logo's 723 x 337, with the vector lettering and the
/// hand-drawn jokers at their places in it.
struct AuthPlaqueLayout: Equatable {
    let width: CGFloat

    /// The plaque is drawn in points at this width, its largest.
    static let designWidth: CGFloat = 440
    private static let logoPart: CGFloat = 0.80, padTop: CGFloat = 0.055, padBottom: CGFloat = 0.075
    private static let logoSize = CGSize(width: 723, height: 337)
    /// The lettering's asset and, in it, its glyph box's margin and the ONLINE EDITION line.
    private static let letteringSize = CGSize(width: 467, height: 283)
    private static let letteringMargin: CGFloat = 8
    private static let editionInLettering = CGRect(x: 112, y: 206, width: 348, height: 54.5)
    /// The lettering's glyph box in the logo frame: the old bitmap letters'.
    private static let lettersX: CGFloat = 52, lettersY: CGFloat = 31, lettersWidth: CGFloat = 450
    private static let letteringGlyphWidth: CGFloat = 466.72 - 16

    static let aspect: CGFloat = 1 / (padTop + logoPart * logoSize.height / logoSize.width * 0.95 + padBottom)

    /// Points per design point.
    var unit: CGFloat { width / Self.designWidth }
    var height: CGFloat { width / Self.aspect }
    var cornerRadius: CGFloat { 22 * unit }
    var logo: CGRect {
        let w = width * Self.logoPart
        return CGRect(x: (width - w) / 2, y: width * Self.padTop, width: w, height: w * Self.logoSize.height / Self.logoSize.width)
    }
    private var letteringScale: CGFloat { Self.lettersWidth / Self.letteringGlyphWidth * logo.width / Self.logoSize.width }
    var lettering: CGRect {
        let k = logo.width / Self.logoSize.width, s = letteringScale
        return CGRect(x: logo.minX + Self.lettersX * k - Self.letteringMargin * s,
                      y: logo.minY + Self.lettersY * k - Self.letteringMargin * s,
                      width: Self.letteringSize.width * s, height: Self.letteringSize.height * s)
    }
    /// The ONLINE EDITION line, which the phrase never covers.
    var edition: CGRect {
        let e = Self.editionInLettering, s = letteringScale
        return CGRect(x: lettering.minX + e.minX * s, y: lettering.minY + e.minY * s, width: e.width * s, height: e.height * s)
    }
    /// The inside of the forest rule, with a little air.
    var inner: CGRect { CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: 14.5 * unit, dy: 14.5 * unit) }

    /// The phrase's font size and its centre.
    struct Phrase: Equatable {
        let fontSize: CGFloat, center: CGPoint
    }

    static let phraseDegrees: Double = -15
    /// A long phrase shrinks to not less than this.
    static let phraseMinScale: CGFloat = 0.61

    /// A phrase set on one line: its width, and how far its first letter reaches below the
    /// line box's middle (a "y" there is what comes nearest the rule).
    struct PhraseInk: Equatable {
        let length: CGFloat, startDepth: CGFloat
    }

    /// The phrase at 0.80 / 0.86 of the logo frame, 0.058 of its width; a long one shrinks
    /// and shifts left until it stays inside the inner rule and clear of ONLINE EDITION.
    /// `measure` gives its ink at a font size.
    func phrase(measure: (CGFloat) -> PhraseInk) -> Phrase {
        let nominal = CGPoint(x: logo.minX + logo.width * 0.80, y: logo.minY + logo.height * 0.86)
        let full = logo.width * 0.058
        var fit = Phrase(fontSize: full, center: nominal)
        var scale: CGFloat = 1
        while scale > Self.phraseMinScale - 0.005 {
            let size = full * scale, ink = measure(size)
            // it only shifts left, and only as far as its right end needs
            let x = min(nominal.x, inner.maxX - Self.reach(ink, fontSize: size).right)
            fit = Phrase(fontSize: size, center: CGPoint(x: x, y: nominal.y))
            if clears(fit, ink: ink) { break }
            scale -= 0.01
        }
        return fit
    }

    /// Whether the phrase stays inside the inner rule and off ONLINE EDITION.
    func clears(_ phrase: Phrase, ink: PhraseInk) -> Bool {
        let c = phrase.center, r = Self.reach(ink, fontSize: phrase.fontSize)
        guard c.x - r.left >= inner.minX, c.x + r.right <= inner.maxX + 0.01,
              c.y - r.up >= inner.minY, c.y + r.down <= inner.maxY else { return false }
        // in the phrase's own axes: ONLINE EDITION is above its line, or before its start
        let a = Self.angle
        func along(_ p: CGPoint) -> CGFloat { (p.x - c.x) * cos(a) - (p.y - c.y) * sin(a) }
        func above(_ p: CGPoint) -> CGFloat { -(p.x - c.x) * sin(a) - (p.y - c.y) * cos(a) }
        let gap = 1.5 * unit
        return above(CGPoint(x: edition.maxX, y: edition.maxY)) >= Self.inkUp * phrase.fontSize + gap
            || along(CGPoint(x: edition.maxX, y: edition.minY)) <= -ink.length / 2 - gap
    }

    private static let angle = CGFloat(-phraseDegrees * .pi / 180)
    /// The letters' reach above and below the line box's middle, per point of font size.
    private static let inkUp: CGFloat = 0.41, inkDown: CGFloat = 0.57

    /// How far a phrase reaches from its centre, turned.
    private static func reach(_ ink: PhraseInk, fontSize: CGFloat) -> (left: CGFloat, right: CGFloat, up: CGFloat, down: CGFloat) {
        let half = ink.length / 2, up = inkUp * fontSize, down = inkDown * fontSize
        return (half * cos(angle) + up * sin(angle), half * cos(angle) + down * sin(angle),
                half * sin(angle) + up * cos(angle), half * sin(angle) + ink.startDepth * cos(angle))
    }

    /// The plaque's printed face (the web's `PLAQUE_FONT`): the corner suits'.
    static let face = "Georgia"
    /// The phrase's bold italic of it, one font for measuring and drawing.
    static func phraseFont(size: CGFloat) -> CTFont {
        CTFontCreateWithName("Georgia-BoldItalic" as CFString, size, nil)
    }

    static func phraseInk(_ text: String, size: CGFloat) -> PhraseInk {
        let font = phraseFont(size: size)
        func line(_ s: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
            ]))
        }
        let middle = (CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
        let first = CTLineGetBoundsWithOptions(line(String(text.prefix(1))), .useGlyphPathBounds)
        return PhraseInk(length: CGFloat(CTLineGetTypographicBounds(line(text), nil, nil, nil)), startDepth: middle - first.minY)
    }
}

/// The logo on its cream plaque: the vector lettering (Misc.xcassets `logo-lettering`) and
/// the two jokers a relative of the owner drew (`logo-jokers`: the web's assets/logo-jokers.png,
/// never redrawn), inside a gold and a forest rule with a faint suit in each corner.
struct AuthPlaque: View {
    let width: CGFloat

    static let aspect = AuthPlaqueLayout.aspect

    var body: some View {
        let layout = AuthPlaqueLayout(width: width), u = layout.unit
        let shape = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .circular)
        ZStack(alignment: .topLeading) {
            shape.fill(Theme.Auth.plaqueMid)
                .shadow(color: Theme.Auth.plaqueShadow, radius: 17 * u, y: 14 * u)
            AuthPlaqueSheen(size: CGSize(width: width, height: layout.height)).clipShape(shape)
            RoundedRectangle(cornerRadius: 15 * u, style: .circular)
                .strokeBorder(Theme.Auth.plaqueGold, lineWidth: max(0.75, 1.5 * u))
                .padding(8 * u)
            RoundedRectangle(cornerRadius: 12 * u, style: .circular)
                .strokeBorder(Theme.Auth.plaqueForest, lineWidth: max(0.5, u))
                .padding(12 * u)
            suit("\u{2660}", .topLeading)
            suit("\u{2665}", .topTrailing)
            suit("\u{2666}", .bottomLeading)
            suit("\u{2663}", .bottomTrailing)
            ZStack(alignment: .topLeading) {
                // the cut-out is the logo frame's right side at its full height, whatever its resolution
                Image("logo-jokers")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: layout.logo.width, height: layout.logo.height, alignment: .trailing)
                    .offset(x: layout.logo.minX, y: layout.logo.minY)
                Image("logo-lettering")
                    .resizable()
                    .frame(width: layout.lettering.width, height: layout.lettering.height)
                    .offset(x: layout.lettering.minX, y: layout.lettering.minY)
            }
            .frame(width: width, height: layout.height, alignment: .topLeading)
            .compositingGroup()  // one shadow for the drawing, none of the letters on the cards
            .shadow(color: Theme.Auth.plaqueInkShadow, radius: 1.5 * u, y: 2 * u)
        }
        .frame(width: width, height: layout.height)
        .contentShape(.accessibility, shape)  // the plaque's edge, not its gradient's
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("BAB Online")
        .accessibilityAddTraits(.isImage)
    }

    private func suit(_ glyph: String, _ corner: Alignment) -> some View {
        Text(glyph + "\u{FE0E}")  // as text, never the emoji form
            .font(.custom(AuthPlaqueLayout.face, fixedSize: width * 0.036))
            .foregroundStyle(Theme.Auth.plaqueSuit)
            .padding(.horizontal, width * 0.052)
            .padding(.vertical, width * 0.052 * 0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
    }

    /// The plaque's width on a page of `size` (no keyboard): the sign-in card's, at most 440,
    /// and at most a third of a short page's height, so the form stays near.
    static func width(for size: CGSize, accessibilityType: Bool = false) -> CGFloat {
        let card = min(size.width - AuthMetrics.pageMargin * 2, AuthMetrics.cardMaxWidth(accessibilityType: accessibilityType))
        return max(160, min(card, AuthPlaqueLayout.designWidth, size.height / 3 * aspect))
    }
}

/// The plaque's cream: radial-gradient(ellipse 60% 110% at 50% 50%, ...).
private struct AuthPlaqueSheen: View {
    let size: CGSize

    var body: some View {
        // a unit circle gradient stretched to the CSS ellipse's radii
        let rx = size.width * 0.6, ry = size.height * 1.1
        RadialGradient(stops: Theme.Auth.plaqueStops, center: .center, startRadius: 0, endRadius: rx)
            .frame(width: rx * 2, height: rx * 2)
            .scaleEffect(x: 1, y: ry / rx)
            .frame(width: size.width, height: size.height)
    }
}

enum AuthMetrics {
    static let pageMargin: CGFloat = Theme.Space.s4
    /// The auth card: 360 pt, wider at accessibility type sizes, so the fields keep their words.
    static func cardMaxWidth(accessibilityType: Bool) -> CGFloat { accessibilityType ? 520 : 360 }
}

/// The plaque with the phrase, which plays in once (none under Reduce Motion), as the web's
/// `.auth-logo-wrap` + `.auth-splash`. The phrase is decorative (hidden from VoiceOver).
struct AuthLogo: View {
    let width: CGFloat
    var phrase: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while the boot splash stands over this screen (ContentView): the phrase waits
    /// for the hand-off, so it plays in where it can be seen.
    @Environment(\.bootSplashShowing) private var splashShowing
    @State private var phraseIn = false

    var body: some View {
        AuthPlaque(width: width)
            .accessibilityIdentifier("auth.logo")
            .overlay(alignment: .topLeading) {
                if let phrase { phraseView(phrase) }
            }
            // where the boot splash puts its logo, so its last frame is this screen's logo
            // (measured only while the splash stands over this screen)
            .background {
                if splashShowing {
                    GeometryReader { g in
                        Color.clear.preference(key: AuthLogoFrameKey.self, value: g.frame(in: .global))
                    }
                }
            }
    }

    private func phraseView(_ text: String) -> some View {
        let layout = AuthPlaqueLayout(width: width)
        let fit = layout.phrase { AuthPlaqueLayout.phraseInk(text, size: $0) }
        return Text(text)
            .font(Font(AuthPlaqueLayout.phraseFont(size: fit.fontSize)))
            .foregroundStyle(Theme.Auth.phrase)
            .shadow(color: Theme.Auth.phraseHalo, radius: 0, y: layout.unit)
            .shadow(color: Theme.Auth.phraseHalo, radius: 2 * layout.unit)
            .lineLimit(1)
            .fixedSize()
            .rotationEffect(.degrees(AuthPlaqueLayout.phraseDegrees))
            .scaleEffect(phraseIn || reduceMotion ? 1 : 0.85)
            .opacity(phraseIn || reduceMotion ? 1 : 0)
            .position(fit.center)
            .frame(width: width, height: layout.height, alignment: .topLeading)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onAppear { if !splashShowing { playPhrase() } }
            .onChange(of: splashShowing) { _, showing in if !showing { playPhrase() } }
    }

    private func playPhrase() {
        guard !reduceMotion, !phraseIn else { return }
        withAnimation(Theme.Motion.emphasizedAnimation(Theme.Motion.slow).delay(AuthTiming.phraseDelay)) {
            phraseIn = true
        }
    }
}

enum AuthTiming {
    /// The phrase plays in once the boot splash has mostly cleared (or the screen change has).
    static let phraseDelay: TimeInterval = 0.2
}

/// The sign-in / register logo's frame in global coordinates, for the boot splash
/// (ContentView passes it to SplashView's `logoTarget`). nil where no auth logo is drawn.
struct AuthLogoFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

private struct BootSplashShowingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the boot splash stands over the screen (ContentView sets it).
    var bootSplashShowing: Bool {
        get { self[BootSplashShowingKey.self] }
        set { self[BootSplashShowingKey.self] = newValue }
    }
}

extension Theme.Motion {
    /// The tokens' emphasized curve (motion.emphasized, the web's --ease-emphasized).
    static func emphasizedAnimation(_ duration: TimeInterval) -> Animation {
        .timingCurve(emphasized[0], emphasized[1], emphasized[2], emphasized[3], duration: duration)
    }
}

// MARK: - Card

/// The web's `.auth-card`: a kit panel (surface.s1@0.92, line.subtle edge, radius lg,
/// elevation 3), 24 pt padding, 12 pt between rows, 360 pt wide (wider at accessibility
/// type sizes, so the fields keep their words).
struct AuthCard<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The boot splash ends on this screen without its card (ContentView), so the card is
    /// what the hand-off brings in.
    @Environment(\.bootSplashShowing) private var splashShowing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: Theme.Space.s3) { content }
            .padding(Theme.Space.s6)
            .frame(maxWidth: AuthMetrics.cardMaxWidth(accessibilityType: typeSize.isAccessibilitySize))
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(Theme.Auth.cardFill)
                    .elevation(Theme.Elevation.e3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .stroke(Theme.Auth.cardEdge, lineWidth: 1)
            }
            .opacity(splashShowing ? 0 : 1)
            .animation(.easeOut(duration: SplashTimeline.handOff), value: splashShowing)
    }
}

// MARK: - Fields

/// A labelled kit input (the web's `authField`): the label above in text.secondary 14 pt
/// medium, the input at least 44 pt tall, 16 pt text, surface.s0, a line.strong edge that
/// turns team.a while focused. The input carries the label as its accessibility label
/// (SwiftUI does not expose a TextField's title to VoiceOver when it has a prompt), so
/// VoiceOver reads it once, the visible label being hidden from it; the identifier is the
/// label too, which the live UI tests find the fields by. On the Mac the input is AppKit's own
/// field (`MacAuthTextField`), so AutoFill's text reaches `text` (owner 2026-12-04: 1Password's
/// fill did not fill); Return there runs `onReturn`, which iOS leaves to the caller's `onSubmit`.
struct AuthField<Focus: Hashable>: View {
    let label: String
    @Binding var text: String
    var secure = false
    let contentType: PlatformTextContentType
    #if os(macOS)
    /// The screen's focus, kept by the screen and the field alone (`MacAuthTextField`: its
    /// `focused` and `onFocus`). Not a FocusState: SwiftUI's `.focused` follows AppKit's first
    /// responder, so AppKit's own pick (the first key view when the window becomes key) became
    /// the screen's focus (unit test 2026-12-04: Username picked, the sign-in's Password lost).
    let focus: Binding<Focus?>
    #else
    let focus: FocusState<Focus?>.Binding
    #endif
    let field: Focus
    /// macOS: Return in the field (SwiftUI's `onSubmit` never reaches an AppKit field). iOS
    /// ignores it: there the caller's `onSubmit` runs, as before.
    var onReturn: (() -> Void)?
    /// macOS: AutoFill replaced the field's text with no typing (MacAuthTextField's `onFilled`;
    /// the sign-in moves on to an empty Password). iOS ignores it.
    var onFilled: (() -> Void)?
    /// macOS: Esc in the field (the register goes back to the sign-in; the field editor would
    /// otherwise take Esc for completion). iOS ignores it.
    var onEscape: (() -> Void)?

    private var isFocused: Bool { focus.wrappedValue == field }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            Text(label)
                .themeFont(Theme.TypeScale.sm, weight: Theme.Weight.medium, relativeTo: .subheadline)
                .foregroundStyle(Theme.Auth.fieldLabel)
                .accessibilityHidden(true)
            #if os(macOS)
            // the system field alone: its bezel and focus ring are the only box and ring (owner
            // 2026-12-03: the kit's fill and edge round it read as "a field within a field"); an
            // AppKit field, so AutoFill's text reaches the binding (MacAuthTextField). It names
            // itself (accessibility label and identifier `label`); the screen's focus moves the
            // cursor (`focused`) and the person's click or key reports back (`onFocus`); no
            // `.focused`, which would let AppKit's own first-responder pick rewrite it
            MacAuthTextField(label: label, text: $text, secure: secure, contentType: contentType,
                             focused: isFocused, onFocus: { focus.wrappedValue = field }, onReturn: onReturn,
                             onFilled: onFilled, onEscape: onEscape)
                // SwiftUI sets a hosted control's size from the environment (regular otherwise)
                .controlSize(.extraLarge)
            #else
            input
                .themeFont(Theme.TypeScale.md, relativeTo: .body)
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.Auth.fieldFocus)
                .textContentType(contentType)
                .focused(focus, equals: field)
                .padding(.horizontal, Theme.Space.s3)
                .padding(.vertical, Theme.Space.s2)
                .frame(minHeight: Theme.hitTarget)
                .background(Theme.Auth.fieldFill, in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .stroke(isFocused ? Theme.Auth.fieldFocus : Theme.Auth.fieldEdge, lineWidth: 1)
                }
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier(label)
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    #if !os(macOS)
    @ViewBuilder private var input: some View {
        if secure {
            SecureField(label, text: $text, prompt: Text(""))
        } else {
            TextField(label, text: $text, prompt: Text(""))
                .noAutocapitalization()
                .autocorrectionDisabled()
        }
    }
    #endif
}

// MARK: - Buttons

/// The web's kit buttons on the auth card: full width, at least 44 pt, radius md, 16 pt
/// semibold; primary (primary.base under text.onPrimary), secondary (surface.s3, a
/// line.strong edge, text.primary) and ghost (text.secondary, 14 pt). Pressed at 97%, as
/// `.kit-btn`; disabled at 45%, except the primary, whose fill alone dims (to 70%).
struct AuthButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        AuthButtonBody(kind: kind, label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct AuthButtonBody<Label: View>: View {
    let kind: AuthButtonStyle.Kind
    let label: Label
    let pressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .themeFont(kind == .ghost ? Theme.TypeScale.sm : Theme.TypeScale.md, weight: Theme.Weight.semibold,
                       relativeTo: kind == .ghost ? .subheadline : .body)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .ghost ? Theme.Space.s3 : Theme.Space.s5)
            .padding(.vertical, Theme.Space.s2)
            .frame(maxWidth: .infinity, minHeight: Theme.hitTarget)
            .background(background, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(Theme.buttonSecondaryBorder, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .opacity(isEnabled || kind == .primary ? 1 : Self.disabledOpacity)
            .scaleEffect(pressed && isEnabled ? 0.97 : 1)
            .animation(.easeOut(duration: Theme.Motion.fast), value: pressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return Theme.buttonForeground
        case .secondary: return Theme.buttonSecondaryForeground
        case .ghost: return Theme.textSecondary
        }
    }

    /// The kit's disabled secondary / ghost button (`.kit-btn:disabled`).
    static var disabledOpacity: Double { 0.45 }
    /// A disabled primary keeps reading as the main action (the web's Sign In is never
    /// dimmed: it toasts on empty fields): only its fill dims, to 70%, and the label stays
    /// text.onPrimary at full strength (4.8:1 on that fill over the card; 8.3:1 enabled).
    static var disabledPrimaryFill: Double { 0.7 }

    private var background: Color {
        switch kind {
        case .primary: return isEnabled ? Theme.buttonBackground : Theme.buttonBackground.opacity(Self.disabledPrimaryFill)
        case .secondary: return Theme.buttonSecondary
        case .ghost: return .clear
        }
    }
}

// MARK: - Divider

/// The web's `.auth-divider`: a line.strong rule either side of a dim 12 pt caption.
struct AuthDivider: View {
    let text: String

    var body: some View {
        HStack(spacing: Theme.Space.s3) {
            rule
            Text(text)
                .themeFont(Theme.TypeScale.xs, relativeTo: .caption)
                .foregroundStyle(Theme.Auth.dividerText)
                .fixedSize()
            rule
        }
        .padding(.vertical, Theme.Space.s1)
    }

    private var rule: some View {
        Rectangle().fill(Theme.Auth.dividerLine).frame(height: 1).accessibilityHidden(true)
    }
}

// MARK: - Screen

/// Equal side margins for the auth column: the side with the smaller safe-area inset gets
/// the difference as padding, so the logo and the card stand on the screen's centre (where
/// the lamp and the splash's hand are) and not on the safe area's. The open Duo keeps its
/// status bar on one long edge, which would otherwise push the column off the lamp.
struct AuthCentring: Equatable {
    let leading: CGFloat
    let trailing: CGFloat

    var extraLeading: CGFloat { max(0, trailing - leading) }
    var extraTrailing: CGFloat { max(0, leading - trailing) }

    /// The page the plaque is sized for: the safe area less the extra margin.
    func page(_ size: CGSize) -> CGSize {
        CGSize(width: max(0, size.width - extraLeading - extraTrailing), height: size.height)
    }
}

/// The scrolling page the two auth screens share: the vignette, then the logo and the card
/// centred, scrolling on short heights (the keyboard, landscape) with the keyboard
/// dismissed by a drag.
struct AuthScreen<Card: View>: View {
    var phrase: String?
    @ViewBuilder let card: Card
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The page without the keyboard, so typing never resizes the plaque.
    @State private var page: CGSize?

    var body: some View {
        ZStack {
            AuthVignette()
            GeometryReader { g in
                let centre = AuthCentring(leading: g.safeAreaInsets.leading, trailing: g.safeAreaInsets.trailing)
                ScrollView {
                    VStack(spacing: Theme.Space.s4) {
                        Spacer(minLength: Theme.Space.s4)
                        AuthLogo(width: AuthPlaque.width(for: centre.page(page ?? g.size), accessibilityType: typeSize.isAccessibilitySize),
                                 phrase: phrase)
                        // its ideal height: the page grows and scrolls rather than squeezing a line
                        card.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Theme.Space.s4)
                    }
                    .padding(.horizontal, AuthMetrics.pageMargin)
                    // the column on the screen's centre, under the lamp, when one side keeps a
                    // wider safe area than the other (the open Duo's status bar edge)
                    .padding(.leading, centre.extraLeading)
                    .padding(.trailing, centre.extraTrailing)
                    .frame(maxWidth: .infinity, minHeight: g.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { page = g.size }
                    .onChange(of: g.size) { _, size in page = size }
            }
            .ignoresSafeArea(.keyboard)
        }
    }
}

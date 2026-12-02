import XCTest
import SwiftUI
import UIKit
@testable import BAB_Online

/// Build 13: the boot splash and the web-styled sign-in / register (SplashView.swift,
/// Views/Auth/AuthChrome.swift).
final class AuthSplashTests: XCTestCase {
    /// The phrases by the sign-in's logo are the web's SPLASH_PHRASES (client/src/ui/screens/
    /// SignIn.js, read from the checkout), in the same order.
    func testPhrasesMatchTheWeb() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("client/src/ui/screens/SignIn.js"), encoding: .utf8)
        let web = try Self.phrases(inJS: source)
        XCTAssertGreaterThanOrEqual(web.count, 10, "SPLASH_PHRASES not found in SignIn.js")
        XCTAssertEqual(SplashPhrases.all, web, "update SplashPhrases.all (AuthChrome.swift) to the web's SPLASH_PHRASES")
    }

    /// The parser reads both quote styles and their escapes.
    func testPhraseParser() throws {
        let js = "x = 1;\nexport const SPLASH_PHRASES = [\n  'a!',\n  \"it's\",\n  'don\\'t', // note\n];\nconst y = ['no'];"
        XCTAssertEqual(try Self.phrases(inJS: js), ["a!", "it's", "don't"])
    }

    /// The string literals of `export const SPLASH_PHRASES = [ ... ];`.
    static func phrases(inJS source: String) throws -> [String] {
        let start = try XCTUnwrap(source.range(of: "SPLASH_PHRASES = ["), "no SPLASH_PHRASES array")
        let end = try XCTUnwrap(source.range(of: "];", range: start.upperBound..<source.endIndex))
        let body = source[start.upperBound..<end.lowerBound]
        var out: [String] = [], current = "", quote: Character?, escaped = false
        for ch in body {
            if let q = quote {
                if escaped { current.append(ch); escaped = false } else if ch == "\\" { escaped = true } else if ch == q {
                    out.append(current); current = ""; quote = nil
                } else { current.append(ch) }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            }
        }
        return out
    }

    func testRandomPhraseIsOneOfThem() {
        for _ in 0..<20 { XCTAssertTrue(SplashPhrases.all.contains(SplashPhrases.random())) }
    }

    /// The launch screen is the splash's first frame: the room (surface.s0) with the lamp off,
    /// no card and no logo, so nothing flashes when SwiftUI takes over.
    func testLaunchScreenIsTheSplashsFirstFrame() throws {
        let launch = try XCTUnwrap(UIColor(named: "LaunchBackground"))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(launch.getRed(&r, green: &g, blue: &b, alpha: &a))
        let room = Theme.Palette.Surface.s0
        XCTAssertEqual(Double(r), room.red, accuracy: 0.5 / 255)
        XCTAssertEqual(Double(g), room.green, accuracy: 0.5 / 255)
        XCTAssertEqual(Double(b), room.blue, accuracy: 0.5 / 255)
        XCTAssertEqual(a, 1)
        for reduceMotion in [false, true] {
            let tl = SplashTimeline(reduceMotion: reduceMotion)
            XCTAssertEqual(tl.lamp(0), 0)
            XCTAssertEqual(tl.logo(0), 0)
            XCTAssertEqual(tl.handOpacity(0), 0)
        }
    }

    /// Never slower than the old splash (1.5 s + a 0.4 s fade), the lamp and the logo in
    /// place by the hand-off and the hand put away, and Reduce Motion is only fades (no hand)
    /// and quicker.
    func testSplashTiming() {
        let full = SplashTimeline(reduceMotion: false), reduced = SplashTimeline(reduceMotion: true)
        XCTAssertLessThanOrEqual(full.total, 1.9)
        XCTAssertLessThan(reduced.total, full.total)
        for tl in [full, reduced] {
            XCTAssertEqual(tl.lamp(tl.finish), 1)
            XCTAssertEqual(tl.logo(tl.finish), 1)
            // the hand never cross-fades over the sign-in's form
            XCTAssertEqual(tl.handOpacity(tl.finish), 0, "the hand is gone by the hand-off")
        }
        let lastCard = SplashTimeline.dealStart + Double(SplashTimeline.cardCount - 1) * SplashTimeline.dealStagger + SplashTimeline.dealFlight
        XCTAssertLessThan(lastCard, SplashTimeline.gatherStart, "the hand is down before it is gathered")
        XCTAssertLessThanOrEqual(SplashTimeline.gatherStart + SplashTimeline.gatherDuration, SplashTimeline.finish)
        XCTAssertLessThan(SplashTimeline.logoStart + SplashTimeline.logoDuration, SplashTimeline.finish)
        // the whole hand is up between the deal and the gathering
        XCTAssertEqual(full.handOpacity(lastCard), 1)
        XCTAssertEqual(full.gather(lastCard), 0)
        XCTAssertEqual(full.gather(full.finish), 1)
        for t in stride(from: 0.0, through: reduced.finish, by: 0.05) {
            XCTAssertEqual(reduced.handOpacity(t), 0, "Reduce Motion shows no hand")
            for i in 0..<SplashTimeline.cardCount { XCTAssertEqual(reduced.card(i, t), 1, "Reduce Motion moved a card") }
        }
        // the deal is staggered: the first card is down before the last one leaves
        XCTAssertGreaterThan(full.card(0, 0.4), full.card(3, 0.4))
    }

    /// The splash's logo stands exactly on the sign-in logo's frame (global, as measured under
    /// the splash), whatever the splash's own origin; without one, at the sign-in's size.
    func testSplashLogoIsTheSignInsLogo() {
        let target = CGRect(x: 52.5, y: 118.25, width: 270, height: 270 / AuthPlaque.aspect)
        let full = SplashLayout(container: CGRect(x: 0, y: 0, width: 375, height: 667), logoTarget: target)
        XCTAssertEqual(full.logo, target)
        // a canvas whose origin is not the window's (an iPad window, a Duo pose)
        let offset = SplashLayout(container: CGRect(x: 10, y: -20, width: 375, height: 667), logoTarget: target)
        XCTAssertEqual(offset.logo, target.offsetBy(dx: -10, dy: 20))
        XCTAssertGreaterThan(full.fanY - full.cardHeight / 2, target.maxY, "the hand is below the logo")
        let none = SplashLayout(container: CGRect(x: 0, y: 0, width: 375, height: 667), logoTarget: nil)
        XCTAssertEqual(none.logo.width, AuthPlaque.width(for: CGSize(width: 375, height: 667)), accuracy: 0.01)
        XCTAssertEqual(none.logo.midX, 187.5, accuracy: 0.01)
        XCTAssertEqual(SplashLayout(container: CGRect(x: 0, y: 0, width: 375, height: 667), logoTarget: .zero).logo, none.logo)
    }

    /// The hand fans out under the logo's centre, not the canvas's: on the open Duo the
    /// sign-in's logo stood 41 pt left of the screen's centre and the hand did not follow.
    func testTheHandIsUnderTheLogo() {
        let target = CGRect(x: 238, y: 54, width: 360, height: 360 / AuthPlaque.aspect)
        let layout = SplashLayout(container: CGRect(x: 0, y: 0, width: 951, height: 669), logoTarget: target)
        XCTAssertEqual(layout.fanX, target.midX, accuracy: 0.01)
        XCTAssertNotEqual(layout.fanX, 951 / 2, "an off-centre logo keeps its hand under it")
        let none = SplashLayout(container: CGRect(x: 0, y: 0, width: 375, height: 667), logoTarget: nil)
        XCTAssertEqual(none.fanX, 187.5, accuracy: 0.01)
    }

    /// The auth column's extra margin: the side with the smaller safe-area inset takes the
    /// difference, so the column's centre is the screen's.
    func testTheAuthColumnIsOnTheScreensCentre() {
        let duo = AuthCentring(leading: 0, trailing: 82)
        XCTAssertEqual(duo.extraLeading, 82)
        XCTAssertEqual(duo.extraTrailing, 0)
        XCTAssertEqual(duo.page(CGSize(width: 869, height: 669)).width, 787)
        // safe area 0...869 of a 951 screen: the padded column spans 82...869, centred on 475.5
        XCTAssertEqual((duo.extraLeading + 869) / 2, 951 / 2, accuracy: 0.01)
        let flipped = AuthCentring(leading: 59, trailing: 0)
        XCTAssertEqual(flipped.extraLeading, 0)
        XCTAssertEqual(flipped.extraTrailing, 59)
        let phone = AuthCentring(leading: 59, trailing: 59)
        XCTAssertEqual(phone.extraLeading, 0)
        XCTAssertEqual(phone.extraTrailing, 0)
        XCTAssertEqual(phone.page(CGSize(width: 726, height: 390)), CGSize(width: 726, height: 390))
        XCTAssertEqual(AuthCentring(leading: 0, trailing: 0).page(CGSize(width: 375, height: 667)).width, 375)
    }

    /// Only the auth screens are laid out under the splash (the main room joins it on
    /// appearing, a game starts voice: they still come in at the hand-off).
    func testScreensUnderTheSplash() {
        XCTAssertTrue(ContentView.drawsUnderSplash(.signIn))
        XCTAssertTrue(ContentView.drawsUnderSplash(.register))
        for screen in [AppState.Screen.mainRoom, .gameLobby, .tournamentLobby, .game] {
            XCTAssertFalse(ContentView.drawsUnderSplash(screen), "\(screen)")
        }
    }

    /// The emphasized curve: CSS cubic-bezier(0.2, 0.8, 0.2, 1), monotonic, fast out of the gate.
    func testEmphasizedCurve() {
        XCTAssertEqual(SplashTimeline.emphasized(0), 0)
        XCTAssertEqual(SplashTimeline.emphasized(1), 1)
        XCTAssertGreaterThan(SplashTimeline.emphasized(0.3), 0.75)
        var last = 0.0
        for p in stride(from: 0.0, through: 1.0, by: 0.01) {
            let y = SplashTimeline.emphasized(p)
            XCTAssertGreaterThanOrEqual(y + 1e-9, last)
            last = y
        }
        // linear when the control points sit on the diagonal
        XCTAssertEqual(SplashTimeline.cubicBezier(0.37, x1: 1.0 / 3, y1: 1.0 / 3, x2: 2.0 / 3, y2: 2.0 / 3), 0.37, accuracy: 1e-6)
    }

    /// The plaque is as wide as the sign-in card, at most 440, and at most a third of a short page.
    func testPlaqueWidth() {
        XCTAssertEqual(AuthPlaque.width(for: CGSize(width: 375, height: 667)), 343, accuracy: 0.01)    // SE: the card's
        XCTAssertEqual(AuthPlaque.width(for: CGSize(width: 320, height: 568)), 288, accuracy: 0.01)
        XCTAssertEqual(AuthPlaque.width(for: CGSize(width: 402, height: 780)), 360)                    // the card's 360
        XCTAssertEqual(AuthPlaque.width(for: CGSize(width: 1032, height: 1376)), 360)                  // iPad
        XCTAssertEqual(AuthPlaque.width(for: CGSize(width: 1032, height: 1376), accessibilityType: true), 440)
        for size in [CGSize(width: 874, height: 370), CGSize(width: 667, height: 355), CGSize(width: 568, height: 320)] {
            let w = AuthPlaque.width(for: size)
            XCTAssertLessThanOrEqual(w / AuthPlaque.aspect, size.height / 3 + 0.01, "a third of a landscape phone at most")
            XCTAssertGreaterThan(w, 200)
        }
    }

    /// The owner's geometry: the logo frame 0.80 of the width, the padding, the height, and
    /// the vector letters where the old bitmap's stood (x 52...502, y 31...298 of 723 x 337).
    func testPlaqueGeometry() {
        let p = AuthPlaqueLayout(width: 440)
        XCTAssertEqual(p.logo.width, 352, accuracy: 0.01)
        XCTAssertEqual(p.logo.midX, 220, accuracy: 0.01)
        XCTAssertEqual(p.logo.minY, 24.2, accuracy: 0.01)
        XCTAssertEqual(p.logo.width / p.logo.height, 723.0 / 337.0, accuracy: 0.001)
        XCTAssertEqual(p.height, 24.2 + 0.95 * p.logo.height + 33, accuracy: 0.01)
        let k = p.logo.width / 723, s = 450 / (466.72 - 16) * k
        XCTAssertEqual(p.lettering.minX + 8 * s, p.logo.minX + 52 * k, accuracy: 0.01)
        XCTAssertEqual(p.lettering.minY + 8 * s, p.logo.minY + 31 * k, accuracy: 0.01)
        XCTAssertEqual(p.lettering.minX + 458.72 * s, p.logo.minX + 502 * k, accuracy: 0.01)
        XCTAssertTrue(p.lettering.contains(p.edition))
        // it scales as a whole
        let half = AuthPlaqueLayout(width: 220)
        XCTAssertEqual(half.height, p.height / 2, accuracy: 0.01)
        XCTAssertEqual(half.edition.maxX, p.edition.maxX / 2, accuracy: 0.01)
    }

    /// The cap as the screen draws it: phones are portrait-locked here, so no UI test reaches a short page.
    @MainActor
    func testPlaqueOnShortPages() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (size, capped) in [(CGSize(width: 874, height: 402), true), (CGSize(width: 667, height: 375), true),
                               (CGSize(width: 568, height: 320), true), (CGSize(width: 375, height: 667), false)] {
            var plaque: CGRect?
            let page = AuthScreen(phrase: SplashPhrases.all[14]) { Color.clear.frame(height: 300) }
                .environment(\.bootSplashShowing, true)  // the logo reports its frame under the splash
                .onPreferenceChange(AuthLogoFrameKey.self) { plaque = $0 }
                .ignoresSafeArea()
            let host = UIHostingController(rootView: page)
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            let deadline = Date().addingTimeInterval(3)
            while plaque == nil || plaque?.height == 0, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            let frame = try XCTUnwrap(plaque, "no plaque at \(size)")
            XCTAssertEqual(frame.height, capped ? size.height / 3 : 343 / AuthPlaque.aspect, accuracy: 0.5, "\(size): \(frame)")
            XCTAssertEqual(frame.width / frame.height, AuthPlaque.aspect, accuracy: 0.01, "\(size): scaled as a whole")
            XCTAssertEqual(frame.midX, size.width / 2, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(size): \(frame)")
        }
    }

    /// Every phrase, at every plaque width, stays inside the inner rule, off ONLINE EDITION
    /// and not below about 0.62 of its size; a short one stands where the owner put it.
    func testEveryPhraseFits() {
        for width in stride(from: CGFloat(160), through: 440, by: 4) {
            let p = AuthPlaqueLayout(width: width)
            for text in SplashPhrases.all {
                let fit = p.phrase { AuthPlaqueLayout.phraseInk(text, size: $0) }
                XCTAssertTrue(p.clears(fit, ink: AuthPlaqueLayout.phraseInk(text, size: fit.fontSize)), "\(text) at \(width)")
                XCTAssertGreaterThanOrEqual(fit.fontSize, p.logo.width * 0.058 * 0.605, "\(text) at \(width)")
                XCTAssertLessThanOrEqual(fit.center.x, p.logo.minX + p.logo.width * 0.80 + 0.01, "only shifts left")
                XCTAssertEqual(fit.center.y, p.logo.minY + p.logo.height * 0.86, accuracy: 0.01)
            }
        }
        // a first letter that hangs below the line is what comes nearest the rule
        XCTAssertGreaterThan(AuthPlaqueLayout.phraseInk("you", size: 20).startDepth, AuthPlaqueLayout.phraseInk("i", size: 20).startDepth + 3)
        let p = AuthPlaqueLayout(width: 440)
        let short = p.phrase { AuthPlaqueLayout.phraseInk("out of boolats!", size: $0) }
        XCTAssertEqual(short.fontSize, 352 * 0.058, accuracy: 0.01)
        XCTAssertEqual(short.center.x, p.logo.minX + 352 * 0.80, accuracy: 0.01)
    }

    /// The same, judged by the drawn letters instead of the fit's own numbers: each phrase's
    /// outlines stay inside the forest rule and touch no pixel of the lettering or the jokers.
    func testPhraseOutlines() throws {
        XCTAssertEqual(CTFontCopyPostScriptName(AuthPlaqueLayout.phraseFont(size: 12)) as String, "Georgia-BoldItalic", "the web's face")
        for width in [CGFloat(160), 206, 288, 343, 360, 440] {
            let p = AuthPlaqueLayout(width: width), full = p.logo.width * 0.058
            let art = try art(p)
            let rule = CGPath(roundedRect: CGRect(x: 0, y: 0, width: p.width, height: p.height).insetBy(dx: 13 * p.unit, dy: 13 * p.unit),
                              cornerWidth: 11 * p.unit, cornerHeight: 11 * p.unit, transform: nil)
            for text in SplashPhrases.all {
                let fit = p.phrase { AuthPlaqueLayout.phraseInk(text, size: $0) }
                XCTAssertEqual(faults(text, fit, rule: rule, art: art, in: p), [], "\(text) at \(width)")
            }
            // the check sees what it should: an unfitted long phrase, and one over ONLINE EDITION
            let long = AuthPlaqueLayout.Phrase(fontSize: full, center: CGPoint(x: p.logo.minX + p.logo.width * 0.80, y: p.logo.minY + p.logo.height * 0.86))
            XCTAssertTrue(faults(SplashPhrases.all[14], long, rule: rule, art: art, in: p).contains("rule"))
            let over = AuthPlaqueLayout.Phrase(fontSize: full, center: CGPoint(x: p.edition.midX, y: p.edition.midY))
            XCTAssertEqual(faults("surely...", over, rule: rule, art: art, in: p), ["art"])
        }
    }

    private static let artScale: CGFloat = 2

    private func bitmap(_ p: AuthPlaqueLayout, _ draw: (CGContext) -> Void) throws -> [UInt8] {
        let w = Int(p.width * Self.artScale), h = Int(p.height * Self.artScale)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let c = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: Self.artScale, y: -Self.artScale)
            draw(c)
        }
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }

    /// The lettering and the jokers on the plaque, as alpha.
    private func art(_ p: AuthPlaqueLayout) throws -> [UInt8] {
        let letters = try XCTUnwrap(UIImage(named: "logo-lettering")), jokers = try XCTUnwrap(UIImage(named: "logo-jokers"))
        let w = p.logo.height * jokers.size.width / jokers.size.height
        return try bitmap(p) { c in
            UIGraphicsPushContext(c)
            jokers.draw(in: CGRect(x: p.logo.maxX - w, y: p.logo.minY, width: w, height: p.logo.height))
            letters.draw(in: p.lettering)
            UIGraphicsPopContext()
        }
    }

    /// The phrase's turned glyph outlines, where the plaque draws them.
    private func outline(_ text: String, _ fit: AuthPlaqueLayout.Phrase) -> CGPath {
        let font = AuthPlaqueLayout.phraseFont(size: fit.fontSize)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), middle = (CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &at)
            for i in 0..<n {
                if let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) { path.addPath(g, transform: .init(translationX: at[i].x, y: at[i].y)) }
            }
        }
        // the line box's middle to the centre, y down, turned
        let place = CGAffineTransform(translationX: -width / 2, y: -middle)
            .concatenating(.init(scaleX: 1, y: -1))
            .concatenating(.init(rotationAngle: AuthPlaqueLayout.phraseDegrees * .pi / 180))
            .concatenating(.init(translationX: fit.center.x, y: fit.center.y))
        let placed = CGMutablePath()
        placed.addPath(path, transform: place)
        return placed
    }

    private func faults(_ text: String, _ fit: AuthPlaqueLayout.Phrase, rule: CGPath, art: [UInt8], in p: AuthPlaqueLayout) -> [String] {
        let letters = outline(text, fit)
        var out: [String] = []
        if !letters.subtracting(rule).isEmpty { out.append("rule") }
        let ink = (try? bitmap(p) { $0.addPath(letters); $0.fillPath() }) ?? []
        if ink.isEmpty || zip(ink, art).contains(where: { $0 > 128 && $1 > 128 }) { out.append("art") }
        return out
    }

    /// The fit refuses what it should: a phrase over ONLINE EDITION or past the rule.
    func testPhraseClearance() {
        let p = AuthPlaqueLayout(width: 440), size: CGFloat = 20
        let ink = AuthPlaqueLayout.PhraseInk(length: 120, startDepth: 8)
        let y = p.logo.minY + p.logo.height * 0.86
        XCTAssertTrue(p.clears(.init(fontSize: size, center: CGPoint(x: 325, y: y)), ink: ink))
        XCTAssertFalse(p.clears(.init(fontSize: size, center: CGPoint(x: 260, y: y)), ink: ink), "over ONLINE EDITION")
        XCTAssertFalse(p.clears(.init(fontSize: size, center: CGPoint(x: 400, y: y)), ink: ink), "past the rule")
        XCTAssertFalse(p.clears(.init(fontSize: size, center: CGPoint(x: 325, y: p.height - 20)), ink: ink), "below the rule")
    }

    /// The plaque's art: the vector lettering and the jokers' cut-out, in the boxes the layout
    /// draws them in (a sharper cut-out may replace the file).
    func testPlaqueAssets() throws {
        let letters = try XCTUnwrap(UIImage(named: "logo-lettering"))
        XCTAssertEqual(letters.size.width, 467, accuracy: 0.5)
        XCTAssertEqual(letters.size.height, 283, accuracy: 0.5)
        let jokers = try XCTUnwrap(UIImage(named: "logo-jokers"))
        XCTAssertEqual(jokers.size.width / jokers.size.height, 281.0 / 337.0, accuracy: 0.01)
        // one drawing: the web's own file
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("iOSClient/BABOnline/Resources/Misc.xcassets/logo-jokers.imageset/logo-jokers.png")),
                       try Data(contentsOf: root.appendingPathComponent("client/assets/logo-jokers.png")), "copy client/assets/logo-jokers.png here")
    }
}

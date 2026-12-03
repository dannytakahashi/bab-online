import XCTest
import SwiftUI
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
}

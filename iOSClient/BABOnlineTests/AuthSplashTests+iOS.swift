#if os(iOS)
import XCTest
import SwiftUI
import UIKit
@testable import BAB_Online

/// AuthSplashTests' UIKit half: the launch colour, the plaque drawn in a UIWindow and the
/// plaque's art (UIImage). The rest of the suite is AuthSplashTests.swift.
extension AuthSplashTests {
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
#endif

import XCTest
import SwiftUI
@testable import BAB_Online

/// The fixed-size table chrome keeps Latin line heights when the preferred languages include
/// a tall script (`Text.latinLines()`; measured 2026-12-02 with `-AppleLanguages (en,th)` on
/// the iPhone 17: a caption line 17.3 pt instead of 14.3, the score bar 91 pt against its
/// 84 pt cap, the HSI badge 22.3 pt in its 20 pt slot, the presence banner 132 pt with no
/// spot on the iPad 13 in landscape).
///
/// The height itself cannot be measured here: it follows the process's preferred languages
/// (the unit plan pins `(en)`), and a `typesettingLanguage` set on a container never reaches
/// the Texts inside it. So this reads the checkout: every `Text(...)` in these views carries
/// `.latinLines()` itself, so a Text added later without it fails here.
@MainActor
final class TallScriptLinesTests: XCTestCase {
    private static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.ios.appendingPathComponent(path), encoding: .utf8)
    }

    /// Each `Text(` call (comments left out) and whether its call ends in `.latinLines()`,
    /// directly or as part of a parenthesised `(Text(...) + Text(...)).latinLines()`.
    static func textCalls(in code: String) -> [(line: String, ok: Bool)] {
        var found: [(String, Bool)] = []
        for raw in code.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") { continue }
            let chars = Array(line)
            var i = 0
            while i + 5 <= chars.count {
                let isCall = String(chars[i..<i + 5]) == "Text("
                    && (i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber || chars[i - 1] == "_"))
                guard isCall else { i += 1; continue }
                var depth = 0, j = i + 4
                repeat {
                    if chars[j] == "(" { depth += 1 } else if chars[j] == ")" { depth -= 1 }
                    j += 1
                } while depth > 0 && j < chars.count
                let rest = String(chars[j...])
                let ok = rest.hasPrefix(".latinLines()")
                    || ((rest.hasPrefix(" + Text(") || rest.hasPrefix(")")) && rest.contains(").latinLines()"))
                found.append((line, ok))
                i = j
            }
        }
        return found
    }

    func testEveryTextInTheFixedChromeKeepsLatinLines() throws {
        let files = [
            "BABOnline/Views/Game/ScoreBarView.swift",
            "BABOnline/Views/Game/DisconnectBannerView.swift",
        ]
        for file in files {
            let calls = Self.textCalls(in: try source(file))
            XCTAssertGreaterThan(calls.count, 4, file)
            for call in calls where !call.ok {
                XCTFail("\(file): a Text without .latinLines(): \(call.line)")
            }
        }
        // the HSI badge (in GameContainerView, whose other views are not fixed chrome)
        let container = try source("BABOnline/Views/Game/GameContainerView.swift")
        let start = try XCTUnwrap(container.range(of: "struct HSIBadge: View {"))
        let end = try XCTUnwrap(container.range(of: "\n}\n", range: start.upperBound..<container.endIndex))
        let badge = Self.textCalls(in: String(container[start.lowerBound..<end.upperBound]))
        XCTAssertEqual(badge.count, 3)
        for call in badge where !call.ok {
            XCTFail("HSIBadge: a Text without .latinLines(): \(call.line)")
        }
    }

    /// The scanner itself: a bare Text fails, the helper passes on the call's own line (on the
    /// next line it is not seen: write it on the same line), a joined Text passes only when the
    /// group carries it, and names ending in "Text(" are not Text calls.
    func testTheScannerTellsTheCasesApart() {
        let code = """
        Text("a").latinLines()
        Text("b")
            .latinLines()
        (Text("c \\(n)") + Text("d")).latinLines()
        Text("e") + Text("f")
        // Text("in a comment")
        static func tricksText(_ won: Int) -> String
        private var levelText: Text { Text(level).latinLines().font(.caption2) }
        """
        let calls = Self.textCalls(in: code)
        XCTAssertEqual(calls.map(\.ok), [true, false, true, true, false, false, true])
    }

    /// The helper keeps a caption2 line at the font's own (Latin) line height whatever the
    /// preferred languages: under the pinned (en) a plain Text is that height too; run with
    /// `-AppleLanguages (en,th)` (a scratch copy of the plan) the plain line was 16.3 pt and
    /// the helper's 13.3 on the iPhone 17 (2026-12-02), and this still passes.
    func testTheHelperGivesACaptionItsLatinHeight() {
        let size = CGSize(width: 300, height: 100)
        let plain = UIHostingController(rootView: Text("Tricks: 2/7").font(.caption2)).sizeThatFits(in: size)
        let latin = UIHostingController(rootView: Text("Tricks: 2/7").latinLines().font(.caption2)).sizeThatFits(in: size)
        XCTAssertLessThanOrEqual(latin.height, plain.height + 0.5, "never taller than a plain line")
        #if canImport(UIKit)
        // the point size, not UIFont.lineHeight, which follows the languages too (16.1 under
        // (en,th)): a Latin line is about 1.2 x the size (13.3 pt for 11), a Thai one 1.48 x
        let pointSize = UIFont.preferredFont(forTextStyle: .caption2).pointSize
        XCTAssertLessThanOrEqual(latin.height, pointSize * 1.3, "a Latin caption2 line")
        #endif
    }
}

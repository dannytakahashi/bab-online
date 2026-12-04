#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The toolbar's score (`ScoreToolbarContent`) as the Mac draws it, over a dark glass-like
/// capsule in the toolbar's dark ground, at the item's narrowest, middle and widest (300, 430
/// and 560 pt) for the owner's game (2026-12-04 screenshot), a bore, 20-character names, a
/// spectator, the draw and Get Your Bid. The PNGs (one per case and width, and `sheet.png`
/// with them all) go to `BAB_SCORE_SHEET` (a directory, through the runner's
/// `TEST_RUNNER_BAB_SCORE_SHEET`), else the temporary folder.
@MainActor
final class ScoreToolbarRenderTests: XCTestCase {
    static let widths: [CGFloat] = [300, 430, 560]

    // MARK: - The cases

    static func side(_ a: String, _ b: String, score: Int, team: Int, level: String? = nil,
                     bids: String?, tricks: String) -> ScoreToolbarModel.Side {
        ScoreToolbarModel.Side(names: ScoreBarView.SideNames(first: a, second: b), score: score, team: team,
                               level: level, bids: bids, tricks: tricks)
    }

    static let nineOfClubs = Card.from(["suit": "clubs", "rank": "9"])

    struct Case { let name: String; let title: String; let model: ScoreToolbarModel }

    static var cases: [Case] {
        let owner = ScoreToolbarModel(
            mine: side("Zach", "🤖 Zach", score: 172, team: 1, bids: "2/0", tricks: ScoreBarView.tricksText(0, of: 2)),
            theirs: side("🤖 Sharon", "🤖 Mike", score: 65, team: 2, bids: "1/1", tricks: ScoreBarView.tricksText(0, of: 2)),
            solo: nil, trump: nineOfClubs, hand: 6, hasScorecard: true)
        var bore = owner
        bore.theirs.level = "2B"
        bore.theirs.bids = "2B/1"
        bore.theirs.tricks = ScoreBarView.tricksText(1, of: 6)
        bore.theirs.score = -240
        var long = owner
        long.mine.names = ScoreBarView.SideNames(first: "Bartholomew_Higgins3", second: "Christopher_Columbus")
        long.theirs.names = ScoreBarView.SideNames(first: "Maximilianus_Augusto", second: "Wilhelmina_Fairweath")
        long.mine.score = -1240
        long.theirs.score = 1180
        long.mine.bids = "13/12"
        long.mine.tricks = ScoreBarView.tricksText(12, of: 13)
        long.theirs.bids = "11/12"
        long.theirs.tricks = ScoreBarView.tricksText(10, of: 13)
        long.hand = 13
        long.trump = Card.from(["suit": "joker", "rank": "HI"])
        // a spectator: seats 1 and 3 on the left, team 1's colour, no own side
        let spectator = ScoreToolbarModel(
            mine: side("ivy", "hal", score: 88, team: 1, bids: "3/2", tricks: ScoreBarView.tricksText(4, of: 5)),
            theirs: side("kim", "🤖 Mary", score: 120, team: 2, bids: "1/2", tricks: ScoreBarView.tricksText(2, of: 3)),
            solo: nil, trump: Card.from(["suit": "hearts", "rank": "Q"]), hand: 8, hasScorecard: true)
        // the draw: no trump, no bids, nothing scored, no scorecard yet
        let draw = ScoreToolbarModel(
            mine: side("Zach", "🤖 Zach", score: 0, team: 1, bids: nil, tricks: ScoreBarView.tricksText(0, of: nil)),
            theirs: side("🤖 Sharon", "🤖 Mike", score: 0, team: 2, bids: nil, tricks: ScoreBarView.tricksText(0, of: nil)),
            solo: nil, trump: nil, hand: 12, hasScorecard: false)
        let gyb = ScoreToolbarModel(
            mine: side("", "", score: 0, team: 1, bids: nil, tricks: ""), theirs: side("", "", score: 0, team: 2, bids: nil, tricks: ""),
            solo: [ScoreBarView.SoloColumn(position: 2, name: "Zach", score: 26, bid: "3", won: 1, mine: true),
                   ScoreBarView.SoloColumn(position: 3, name: "🤖 Sharon", score: 13, bid: "-", won: 0, mine: false),
                   ScoreBarView.SoloColumn(position: 1, name: "🤖 Mike", score: 0, bid: "1", won: 2, mine: false)],
            trump: Card.from(["suit": "spades", "rank": "A"]), hand: 5, hasScorecard: true)
        return [Case(name: "default", title: "The owner's game (screenshot 2026-12-04)", model: owner),
                Case(name: "bore", title: "Their side on a 2B bore, below zero", model: bore),
                Case(name: "long", title: "20-character names, 4-digit scores, the high joker", model: long),
                Case(name: "spectator", title: "A spectator (seats 1 and 3 on the left)", model: spectator),
                Case(name: "draw", title: "The draw: no trump, no bids, no scorecard", model: draw),
                Case(name: "gyb", title: "Get Your Bid: three players", model: gyb)]
    }

    // MARK: - Drawing

    /// The item in the toolbar: the toolbar's dark ground, the system's glass capsule around the
    /// item's frame, the item inside.
    struct ToolbarSample<Content: View>: View {
        let width: CGFloat
        let content: Content

        var body: some View {
            content
                .frame(width: width, height: 36)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(LinearGradient(colors: [Color(white: 0.36, opacity: 0.55), Color(white: 0.24, opacity: 0.55)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
                        .padding(.horizontal, -12)
                )
                .padding(.horizontal, 28)
                .padding(.vertical, 10)
                .background(LinearGradient(colors: [Color(red: 0.13, green: 0.16, blue: 0.15), Color(red: 0.09, green: 0.12, blue: 0.11)],
                                           startPoint: .top, endPoint: .bottom))
                .environment(\.colorScheme, .dark)
        }
    }

    static func sample(_ model: ScoreToolbarModel, width: CGFloat) -> some View {
        ToolbarSample(width: width, content: ScoreToolbarContent(model: model, width: width))
    }

    private func png<V: View>(_ view: V) throws -> Data {
        let r = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        r.scale = 2
        let image = try XCTUnwrap(r.cgImage)
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    static var outputDirectory: URL {
        let env = ProcessInfo.processInfo.environment
        let path = env["BAB_SCORE_SHEET"] ?? env["TEST_RUNNER_BAB_SCORE_SHEET"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("score-toolbar")
        return URL(fileURLWithPath: path)
    }

    // MARK: - Alignment, measured

    final class Probe { var parts: [String: CGRect] = [:] }

    /// The item's parts as laid out in a window (the DEBUG probe `ScoreToolbarProbe`).
    private func parts(_ model: ScoreToolbarModel, width: CGFloat) -> [String: CGRect] {
        let probe = Probe()
        let w = TestWindow(size: CGSize(width: width + 40, height: 80))
        w.host(ScoreToolbarContent(model: model, width: width)
            .onPreferenceChange(ScoreToolbarProbe.self) { v in MainActor.assumeIsolated { probe.parts = v } }
            .environment(\.colorScheme, .dark))
        w.show()
        defer { w.hide() }
        let deadline = Date().addingTimeInterval(3)
        while probe.parts.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return probe.parts
    }

    private func baseline(_ p: [String: CGRect], _ id: String, _ tag: String, file: StaticString = #filePath, line: UInt = #line) -> CGFloat {
        guard let r = p[id + ".baseline"] else { XCTFail("\(tag): no \(id)", file: file, line: line); return .nan }
        return r.minY
    }

    private func assertSame(_ values: [CGFloat], _ what: String, accuracy: CGFloat = 0.5, file: StaticString = #filePath, line: UInt = #line) {
        guard let lo = values.min(), let hi = values.max() else { return }
        XCTAssertLessThanOrEqual(hi - lo, accuracy, "\(what): \(values)", file: file, line: line)
    }

    /// Both lines share their baselines across every column, the scores theirs, the two sides
    /// mirror each other about the middle column at the item's centre, and everything is inside
    /// the item: every case at every width.
    func testTheLinesShareBaselinesAndTheSidesMirror() throws {
        for c in Self.cases {
            for width in Self.widths {
                let tag = "\(c.name) at \(Int(width)) pt"
                let p = parts(c.model, width: width)
                XCTAssertFalse(p.isEmpty, "\(tag): the layout probe (DEBUG)")
                for (id, r) in p where !id.hasSuffix(".baseline") {
                    XCTAssertGreaterThanOrEqual(r.minX, -0.5, "\(tag): \(id) \(r)")
                    XCTAssertLessThanOrEqual(r.maxX, width + 0.5, "\(tag): \(id) \(r)")
                    XCTAssertGreaterThanOrEqual(r.minY, -0.5, "\(tag): \(id) \(r)")
                    XCTAssertLessThanOrEqual(r.maxY, ScoreToolbarContent.maxHeight + 0.5, "\(tag): \(id) \(r)")
                }
                let trump = try XCTUnwrap(p["trump"], tag), hand = try XCTUnwrap(p["hand"], tag)
                if let solo = c.model.solo {
                    let ids = solo.map(\.position)
                    assertSame(ids.map { baseline(p, "name.\($0)", tag) } + [baseline(p, "trump", tag)], "\(tag): line 1's baselines")
                    assertSame(ids.map { baseline(p, "line.\($0)", tag) } + [baseline(p, "hand", tag)], "\(tag): line 2's baselines")
                    assertSame(ids.map { baseline(p, "score.\($0)", tag) }, "\(tag): the scores' baselines")
                    // the three columns the same width, one after another, the middle column last
                    let lefts = ids.map { p["name.\($0)"]!.minX }
                    assertSame(zip(lefts.dropFirst(), lefts).map { $0 - $1 }, "\(tag): the columns' steps")
                    XCTAssertEqual(trump.maxX, width - ScoreToolbarContent.edge, accuracy: 0.5, tag)
                    for id in ids { XCTAssertEqual(p["score.\(id)"]!.minX, p["name.\(id)"]!.minX, accuracy: 0.5, "\(tag): seat \(id)'s score at its column's start") }
                } else {
                    let row1 = [baseline(p, "names.mine", tag), baseline(p, "trump", tag), baseline(p, "names.theirs", tag)]
                    let row2 = [baseline(p, "details.mine", tag), baseline(p, "hand", tag), baseline(p, "details.theirs", tag)]
                    assertSame(row1, "\(tag): line 1's baselines (names | trump | names)")
                    assertSame(row2, "\(tag): line 2's baselines (bids and tricks | hand | bids and tricks)")
                    assertSame([baseline(p, "score.mine", tag), baseline(p, "score.theirs", tag)], "\(tag): the scores' baselines")
                    XCTAssertGreaterThan(row2[0] - row1[0], 10, "\(tag): two lines")
                    // the middle column at the centre, the sides each other's mirror about it
                    XCTAssertEqual(trump.midX, width / 2, accuracy: 0.5, "\(tag): the trump at the centre")
                    XCTAssertEqual(hand.midX, width / 2, accuracy: 0.5, "\(tag): the hand at the centre")
                    for part in ["names", "details"] {
                        let l = p["\(part).mine"]!, r = p["\(part).theirs"]!
                        XCTAssertEqual(l.minX, width - r.maxX, accuracy: 0.5, "\(tag): \(part) mirrored")
                        XCTAssertEqual(l.width, r.width, accuracy: 0.5, "\(tag): \(part) the same width")
                    }
                    let sl = p["score.mine"]!, sr = p["score.theirs"]!
                    XCTAssertEqual(sl.minX, width - sr.maxX, accuracy: 0.5, "\(tag): the scores at the two ends")
                    // the score vertically centred on the two lines
                    XCTAssertEqual(sl.midY, ScoreToolbarContent.maxHeight / 2, accuracy: 1.5, "\(tag): the score centred")
                    XCTAssertLessThanOrEqual(sl.maxX + ScoreToolbarContent.scoreGap - 0.5, p["names.mine"]!.minX, "\(tag): the score clear of its lines")
                }
            }
        }
    }

    /// Where the full second line fits both sides it is used; else both drop the word.
    func testBothSidesTakeTheSameForm() {
        let owner = Self.cases[0].model, long = Self.cases[2].model
        XCTAssertEqual(ScoreToolbarContent.teamLayout(owner, width: 560).form, .full)
        XCTAssertEqual(ScoreToolbarContent.teamLayout(owner, width: 430).form, .full)
        XCTAssertEqual(ScoreToolbarContent.teamLayout(long, width: 300).form, .compact)
        XCTAssertEqual(ScoreToolbarContent.shortTricks("Tricks: 0/2"), "0/2")
        XCTAssertEqual(ScoreToolbarContent.shortTricks("Tricks: 3"), "3")
    }

    /// Every case at every width as its own PNG, and the sheet of them all.
    func testRenderTheToolbarScore() throws {
        let dir = Self.outputDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for c in Self.cases {
            for w in Self.widths {
                try png(Self.sample(c.model, width: w)).write(to: dir.appendingPathComponent("\(c.name)-\(Int(w)).png"))
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.cases, id: \.name) { c in
                VStack(alignment: .leading, spacing: 6) {
                    Text(c.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(Self.widths, id: \.self) { w in
                            VStack(alignment: .leading, spacing: 2) {
                                Self.sample(c.model, width: w)
                                Text("\(Int(w)) pt").font(.system(size: 10)).foregroundStyle(.gray)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(Color(white: 0.93))
        let data = try png(sheet)
        XCTAssertGreaterThan(data.count, 50_000)
        try data.write(to: dir.appendingPathComponent("sheet.png"))
        print("[ScoreToolbar] renders -> \(dir.path)")
    }
}
#endif

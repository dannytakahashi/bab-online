#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The toolbar's score (`ScoreToolbarContent`) as the Mac draws it, over a dark glass-like
/// capsule in the toolbar's dark ground, at the item's narrowest (400 pt: the smallest window,
/// 960 pt, less the toolbar's other items), a middle and its widest (430 and 560 pt) for the owner's game (2026-12-04 screenshot), a bore, 20-character names, a
/// spectator, the draw and Get Your Bid. The PNGs (one per case and width, and `sheet.png`
/// with them all) go to `BAB_SCORE_SHEET` (a directory, through the runner's
/// `TEST_RUNNER_BAB_SCORE_SHEET`), else the temporary folder.
@MainActor
final class ScoreToolbarRenderTests: XCTestCase {
    static let widths: [CGFloat] = [400, 430, 560]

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

    private func assertEqual(_ a: CGFloat, _ b: CGFloat, _ what: String, accuracy: CGFloat = 0.5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a, b, accuracy: accuracy, what, file: file, line: line)
    }

    /// Measured on the drawn texts themselves (each probe sits on its Text, inside its column's
    /// frame): both lines share their baselines across every column, the scores theirs; one type
    /// size (every text of a line the same height, each drawn whole: its width the string's at
    /// the layout's size, so nothing shrank or was cut); each score `scoreGap` from its own
    /// lines on both sides whatever the two scores' widths; the columns each other's mirror about
    /// the middle column at the item's centre; everything inside the item. Every case, every width.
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
                let trumpWords = c.model.trump.map { ScoreBarView.trumpText($0) }
                if let solo = c.model.solo {
                    let l = ScoreToolbarContent.soloLayout(solo, trump: c.model.trump, width: width)
                    let ids = solo.map(\.position)
                    assertSame(ids.map { baseline(p, "name.\($0)", tag) } + [baseline(p, "trump", tag)], "\(tag): line 1's baselines")
                    assertSame(ids.map { baseline(p, "line.\($0)", tag) } + [baseline(p, "hand", tag)], "\(tag): line 2's baselines")
                    assertSame(ids.map { baseline(p, "score.\($0)", tag) }, "\(tag): the scores' baselines")
                    assertSame(ids.map { p["line.\($0)"]!.height } + [hand.height], "\(tag): line 2 one size")
                    // the three columns the same width, one after another, the middle column last
                    let lefts = ids.map { p["name.\($0)"]!.minX }
                    assertSame(zip(lefts.dropFirst(), lefts).map { $0 - $1 }, "\(tag): the columns' steps")
                    assertEqual(trump.midX, width - ScoreToolbarContent.edge - l.centre / 2, "\(tag): the trump in the last column")
                    for (i, c) in solo.enumerated() {
                        let id = c.position, name = p["name.\(id)"]!, score = p["score.\(id)"]!
                        assertEqual(name.minX - score.maxX, ScoreToolbarContent.scoreGap, "\(tag): seat \(id)'s score against its name")
                        assertEqual(name.width, l.scale.measure(l.names[i], strong: c.mine), "\(tag): seat \(id)'s name whole", accuracy: 1.5)
                        XCTAssertLessThanOrEqual(name.width, l.lines + 0.5, "\(tag): seat \(id)'s name in its column")
                        XCTAssertLessThanOrEqual(p["line.\(id)"]!.width, l.lines + 0.5, "\(tag): seat \(id)'s line in its column")
                        assertEqual(p["line.\(id)"]!.width, ScoreToolbarContent.soloLineWidth(c, compact: l.compact, icon: l.icon, scale: l.scale),
                                    "\(tag): seat \(id)'s line whole", accuracy: 2)
                    }
                } else {
                    let l = ScoreToolbarContent.teamLayout(c.model, width: width)
                    let t = l.scale
                    let row1 = [baseline(p, "names.mine", tag), baseline(p, "trump", tag), baseline(p, "names.theirs", tag)]
                    let row2 = [baseline(p, "details.mine", tag), baseline(p, "hand", tag), baseline(p, "details.theirs", tag)]
                    assertSame(row1, "\(tag): line 1's baselines (names | trump | names)")
                    assertSame(row2, "\(tag): line 2's baselines (bids and tricks | hand | bids and tricks)")
                    assertSame([baseline(p, "score.mine", tag), baseline(p, "score.theirs", tag)], "\(tag): the scores' baselines")
                    XCTAssertGreaterThan(row2[0] - row1[0], 10, "\(tag): two lines")
                    // one type size: every text of a line the same height, each one whole
                    let nl = p["names.mine"]!, nr = p["names.theirs"]!, dl = p["details.mine"]!, dr = p["details.theirs"]!
                    assertSame([nl.height, trump.height, nr.height], "\(tag): line 1 one size")
                    assertSame([dl.height, hand.height, dr.height], "\(tag): line 2 one size")
                    assertEqual(nl.width, t.measure(l.namesMine), "\(tag): my names whole at \(t.size) pt", accuracy: 1.5)
                    assertEqual(nr.width, t.measure(l.namesTheirs), "\(tag): their names whole at \(t.size) pt", accuracy: 1.5)
                    assertEqual(dl.width, ScoreToolbarContent.detailsWidth(c.model.mine, form: l.form, scale: t), "\(tag): my second line whole", accuracy: 2)
                    assertEqual(dr.width, ScoreToolbarContent.detailsWidth(c.model.theirs, form: l.form, scale: t), "\(tag): their second line whole", accuracy: 2)
                    if let trumpWords {
                        assertEqual(trump.width, ceil(t.measure("Trump ") + t.measure(trumpWords, strong: true)), "\(tag): the trump whole", accuracy: 2)
                    }
                    XCTAssertLessThanOrEqual(trump.width, l.centre + 0.5, "\(tag): the trump in its column")
                    // the middle column at the centre, the columns each other's mirror about it
                    assertEqual(trump.midX, width / 2, "\(tag): the trump at the centre")
                    assertEqual(hand.midX, width / 2, "\(tag): the hand at the centre")
                    let cl = p["column.mine"]!, cr = p["column.theirs"]!
                    assertEqual(cl.minX, width - cr.maxX, "\(tag): the columns mirrored")
                    assertEqual(cl.width, cr.width, "\(tag): the columns the same width")
                    // each side's texts start at its column's outer edge and stay inside it
                    for (part, r) in [("names", nl), ("details", dl)] {
                        assertEqual(r.minX, cl.minX, "\(tag): my \(part) at my column's start")
                        XCTAssertLessThanOrEqual(r.maxX, cl.maxX + 0.5, "\(tag): my \(part) inside my column")
                    }
                    for (part, r) in [("names", nr), ("details", dr)] {
                        assertEqual(r.maxX, cr.maxX, "\(tag): their \(part) at their column's end")
                        XCTAssertGreaterThanOrEqual(r.minX, cr.minX - 0.5, "\(tag): their \(part) inside their column")
                    }
                    // each score the same gap from its own lines, whatever the two scores' widths
                    let sl = p["score.mine"]!, sr = p["score.theirs"]!
                    assertEqual(nl.minX - sl.maxX, ScoreToolbarContent.scoreGap, "\(tag): my score against my lines")
                    assertEqual(sr.minX - nr.maxX, ScoreToolbarContent.scoreGap, "\(tag): their score against their lines")
                    assertEqual(nl.minX - sl.maxX, sr.minX - nr.maxX, "\(tag): the scores' gaps mirrored")
                    // the score vertically centred on the two lines
                    assertEqual(sl.midY, ScoreToolbarContent.maxHeight / 2, "\(tag): the score centred", accuracy: 1.5)
                    // a bore level in the bids sits in its side's line
                    for (side, line, id) in [(c.model.mine, dl, "level.mine"), (c.model.theirs, dr, "level.theirs")] where side.level != nil {
                        let level = try XCTUnwrap(p[id], "\(tag): \(id)")
                        XCTAssertTrue(line.insetBy(dx: -0.5, dy: -0.5).contains(level), "\(tag): \(id) \(level) in its line \(line)")
                    }
                }
            }
        }
    }

    /// The type steps down only as far as it must: the owner's game whole at every width (13 pt
    /// at 560); 20-character names at 11 pt, cut at their ends (both names and the "/" show),
    /// 10 pt only at the narrowest; both sides always the same size.
    func testOneTypeSizeForTheWholeItem() {
        let owner = Self.cases[0].model, long = Self.cases[2].model
        for w in Self.widths {
            let l = ScoreToolbarContent.teamLayout(owner, width: w)
            XCTAssertTrue(l.whole, "the owner's game whole at \(w) pt (\(l.scale.size) pt)")
            XCTAssertEqual(l.form, .full)
            XCTAssertEqual(l.namesTheirs, "\u{1F916} Sharon/\u{1F916} Mike", "at \(w) pt")
            let ll = ScoreToolbarContent.teamLayout(long, width: w)
            // cut at 11 pt; only the narrowest item (four-digit scores, two-digit bids) takes 10
            XCTAssertEqual(ll.scale.size, w > ScoreToolbarContent.minWidth ? ScoreToolbarContent.cutSize : ScoreToolbarContent.minSize,
                           "long names are cut, not shrunk (\(w) pt)")
            XCTAssertTrue(ll.namesMine.contains("/") && ll.namesMine.contains("\u{2026}"), ll.namesMine)
            XCTAssertTrue(ll.detailsFit, "at \(w) pt")
        }
        XCTAssertEqual(ScoreToolbarContent.teamLayout(owner, width: 560).scale.size, 13)
        XCTAssertEqual(ScoreToolbarContent.shortTricks("Tricks: 0/2"), "0/2")
        XCTAssertEqual(ScoreToolbarContent.shortTricks("Tricks: 3"), "3")
    }

    /// A bot's name is cut after at least one letter, keeping its 🤖 while three letters fit.
    func testABotsNameKeepsALetter() {
        let t = ScoreToolbarContent.TypeScale(size: 11)
        let m = { (s: String) in t.measure(s) }
        let name = "\u{1F916} Sharon"
        for width in stride(from: CGFloat(4), through: m(name) + 2, by: 1) {
            let cut = ScoreToolbarContent.cutName(name, to: width, measure: m)
            XCTAssertNotEqual(cut, "\u{1F916}\u{2026}", "at \(width) pt")
            XCTAssertTrue(cut.contains("S"), "at \(width) pt: \(cut)")
            if cut.hasPrefix("\u{1F916}") && cut != name { XCTAssertTrue(cut.contains("Sha"), "at \(width) pt: \(cut)") }
        }
        XCTAssertEqual(ScoreToolbarContent.cutName(name, to: m(name), measure: m), name)
        XCTAssertEqual(ScoreToolbarContent.cutName(name, to: m("Sharon"), measure: m), "Sharon")
    }

    /// The bore level is the bid's own word in the bids, in its colour, in every form and at
    /// every width; it stands on its own only where the bids do not carry it, beside the score
    /// (first on my side, last on theirs).
    func testTheBoreLevelIsShownOnceBesideItsBids() throws {
        var side = ScoreToolbarModel.Side(names: nil, score: -240, team: 2, level: "2B", bids: "2B/1", tricks: "Tricks: 1/6")
        for form in [ScoreToolbarContent.DetailsForm.full, .compact] {
            let p = ScoreToolbarContent.parts(side, form: form)
            XCTAssertNil(p.separate)
            XCTAssertEqual(p.inline, "2B")
            XCTAssertEqual(p.before, "")
            XCTAssertEqual(p.after, form == .full ? "/1  Tricks: 1/6" : "/1  1/6")
        }
        side.bids = "1/2B"
        XCTAssertEqual(ScoreToolbarContent.parts(side, form: .full),
                       .init(separate: nil, icon: true, before: "1/", inline: "2B", after: "  Tricks: 1/6"))
        side.bids = nil
        XCTAssertEqual(ScoreToolbarContent.parts(side, form: .full),
                       .init(separate: "2B", icon: false, before: "Tricks: 1/6", inline: nil, after: ""))
        // drawn: beside the score on both sides
        var m = Self.cases[0].model
        m.mine.level = "B"; m.mine.bids = nil
        m.theirs.level = "2B"; m.theirs.bids = nil
        let p = parts(m, width: 560)
        let lm = try XCTUnwrap(p["level.mine"]), lt = try XCTUnwrap(p["level.theirs"])
        let dm = try XCTUnwrap(p["details.mine"]), dt = try XCTUnwrap(p["details.theirs"])
        XCTAssertEqual(lm.minX, dm.minX, accuracy: 0.5, "my level first, by my score")
        XCTAssertEqual(lt.maxX, dt.maxX, accuracy: 0.5, "their level last, by their score")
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

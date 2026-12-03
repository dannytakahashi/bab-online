import XCTest
import SwiftUI
@testable import BAB_Online

/// `ListRowShown` / `onShownOnMac` (Views/Components/ListRowShown.swift): the game history's
/// next page when the end of its list is on screen. The rule on both platforms; on the Mac, a real List
/// in an off-screen window, whose rows past its bottom edge are laid out (and `onAppear`) early.
@MainActor
final class ListRowShownTests: XCTestCase {
    func testTheRule() {
        let list = CGRect(x: 0, y: 100, width: 400, height: 400)
        XCTAssertTrue(ListRowShown.isShown(CGRect(x: 0, y: 120, width: 400, height: 60), in: list))
        XCTAssertTrue(ListRowShown.isShown(CGRect(x: 0, y: 460, width: 400, height: 60), in: list), "half in at the bottom")
        XCTAssertTrue(ListRowShown.isShown(CGRect(x: 0, y: 60, width: 400, height: 60), in: list), "half in at the top")
        XCTAssertTrue(ListRowShown.isShown(CGRect(x: 0, y: 499, width: 400, height: 60), in: list), "1 pt in")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: 499.5, width: 400, height: 60), in: list), "half a point in")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: 500, width: 400, height: 60), in: list), "just under")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: 1102, width: 400, height: 60), in: list), "laid out far below")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: -30, width: 400, height: 60), in: list), "scrolled off the top")
        XCTAssertFalse(ListRowShown.isShown(.null, in: list), "a row not laid out")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: 120, width: 400, height: 60), in: .null), "a list not measured")
        XCTAssertFalse(ListRowShown.isShown(CGRect(x: 0, y: 120, width: 400, height: 60), in: .zero), "an empty list")
    }

    #if os(macOS)
    private final class Log {
        var appeared = Set<Int>()
        var shown: [Int] = []
    }

    private struct Rows: View {
        let log: Log
        let count: Int
        @State private var viewport: CGRect = .null
        var body: some View {
            List {
                ForEach(0..<count, id: \.self) { i in
                    Text("row \(i)").frame(height: 60)
                        .onAppear { log.appeared.insert(i) }
                        .onShownOnMac(in: viewport) { log.shown.append(i) }
                }
            }
            .listViewport($viewport)
        }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The Mac's List runs `onAppear` for rows well past its bottom edge (the bug: the game
    /// history's last row "appeared" at once and paged); `onShownOnMac` runs only for the rows
    /// in sight, and for the last row once it is scrolled to.
    func testOnTheMacOnlyTheRowsInSightAndTheLastOnceScrolledTo() throws {
        let log = Log()
        let w = TestWindow(size: CGSize(width: 400, height: 400))
        w.host(Rows(log: log, count: 40))
        w.show()
        defer { w.hide() }
        spin(1.5)
        let inSight = Set(log.shown)
        XCTAssertFalse(inSight.isEmpty, "the first rows are shown")
        XCTAssertLessThanOrEqual(inSight.max() ?? 99, 6, "only rows inside 400 pt of 60 pt rows: \(log.shown.sorted())")
        XCTAssertGreaterThan(log.appeared.max() ?? 0, inSight.max() ?? 0,
                             "the control: the List lays out (onAppear) rows past its edge: appeared \(log.appeared.sorted())")
        XCTAssertFalse(log.shown.contains(39))

        func scrollViews(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrollViews) }
        let scroll = try XCTUnwrap(scrollViews(w.rootView).first, "the List's scroll view")
        // a little: the rows already laid out move into sight and run then
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        spin(1)
        XCTAssertTrue(log.shown.contains(9), "row 9 scrolled into sight: \(log.shown)")
        XCTAssertFalse(log.shown.contains(39))
        // to the end (the List's table view: its document height is an estimate until its rows
        // are laid out)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView, "the List's table view")
        for _ in 0..<3 {
            table.scrollRowToVisible(table.numberOfRows - 1)
            spin(0.5)
        }
        XCTAssertTrue(log.shown.contains(39), "the last row once scrolled to: \(log.shown)")
        XCTAssertEqual(log.shown.filter { $0 == 39 }.count, 1, "once while it stays in sight")
    }

    /// SpokenSlider (the voice panel's volume on the Mac): steps of 5% inside 0...200%, VoiceOver
    /// speaks the shown words (the value description), and the value stays the number (what
    /// XCUITest's slider calls read on an AppKit slider).
    func testTheVoiceVolumeSliderSpeaksItsPercent() {
        XCTAssertEqual(SpokenSlider.stepped(1.02, range: VoiceVolume.range, step: VoiceVolume.step), 1.0, accuracy: 1e-9)
        XCTAssertEqual(SpokenSlider.stepped(1.03, range: VoiceVolume.range, step: VoiceVolume.step), 1.05, accuracy: 1e-9)
        XCTAssertEqual(SpokenSlider.stepped(-0.4, range: VoiceVolume.range, step: VoiceVolume.step), 0)
        XCTAssertEqual(SpokenSlider.stepped(2.6, range: VoiceVolume.range, step: VoiceVolume.step), 2)
        XCTAssertEqual(SpokenSlider.stepped(.nan, range: VoiceVolume.range, step: VoiceVolume.step), 0)
        let slider = SpokenValueSlider(value: 1.5, minValue: 0, maxValue: 2, target: nil, action: nil)
        slider.spokenValue = VoiceVolume.percentText(1.5)
        XCTAssertEqual(slider.accessibilityValueDescription(), "150%")
        // the value is the slider's number (an NSSlider answers it through its cell): never the words
        let value = slider.accessibilityValue() ?? slider.cell?.accessibilityValue()
        XCTAssertEqual((value as? NSNumber)?.doubleValue, 1.5, "\(String(describing: value))")
        XCTAssertNil(value as? String)
    }
    #endif
}

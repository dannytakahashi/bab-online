import XCTest
@testable import BAB_Online

/// The iPad's own column of controls (SideColumnRules, SideColumn+iOS.swift): which windows get it,
/// and that the table fits beside it with the log docked or closed. The screens: SideColumnUITests.
@MainActor
final class SideColumnTests: XCTestCase {
    /// Full-screen iPads in landscape: the mini, 9.7", 10.2", 11", 13".
    static let landscapes = [CGSize(width: 1133, height: 744), CGSize(width: 1024, height: 768), CGSize(width: 1080, height: 810),
                             CGSize(width: 1180, height: 820), CGSize(width: 1210, height: 834), CGSize(width: 1376, height: 1032)]

    func testAWideIPadWindowOnly() {
        for w in Self.landscapes {
            XCTAssertTrue(SideColumnRules.fits(w, device: .pad), "\(w)")
            XCTAssertFalse(SideColumnRules.fits(CGSize(width: w.height, height: w.width), device: .pad), "\(w) in portrait")
            XCTAssertFalse(SideColumnRules.fits(w, device: .phone), "the open Duo has the system's bar")
        }
        // Split View halves and a small Stage Manager window keep the header and the corner buttons
        for w in [CGSize(width: 585, height: 820), CGSize(width: 683, height: 1032), CGSize(width: 960, height: 700)] {
            XCTAssertFalse(SideColumnRules.fits(w, device: .pad), "\(w)")
        }
    }

    /// Beside the column with the log docked, and with it closed: a full table, nothing over
    /// anything, my hand at most a zoom step smaller than with the corner buttons on the whole window
    /// (only the 10.2" iPad's docked table gives one up).
    func testTheTableFitsBesideTheColumn() {
        for w in Self.landscapes {
            for topBar in [CGFloat(70), 84] {
                for bottomBar in [CGFloat(0), 45] {
                    let whole = TableLayout(size: w, chrome: TableLayoutTests.chrome(TableLayoutTests.insets(32, 0, 20, 0), topBar: topBar, bottomBar: bottomBar))
                    let docked = TableLayout(size: CGSize(width: w.width - SideColumnRules.width - SideColumnRules.log, height: w.height),
                                             chrome: TableLayoutTests.chrome(TableLayoutTests.insets(32, 0, 20, 0), topBar: topBar, corner: .zero, bottomBar: bottomBar))
                    let closed = TableLayout(size: w, chrome: TableLayoutTests.chrome(TableLayoutTests.insets(32, 0, 20, SideColumnRules.width), topBar: topBar,
                                                                                     corner: .zero, bottomBar: bottomBar))
                    for (name, L) in [("docked", docked), ("closed", closed)] {
                        let tag = "\(w) \(name) topBar \(topBar) bottomBar \(bottomBar)"
                        XCTAssertFalse(L.isDegraded, tag)
                        for spectator in [false, true] where spectator || bottomBar == 0 {
                            let p = TableLayoutTests.problems(L, spectator: spectator)
                            XCTAssertTrue(p.isEmpty, "\(tag) spectator \(spectator): \(p)")
                        }
                        XCTAssertGreaterThanOrEqual(L.handScale * L.zoom, whole.handScale * whole.zoom - TableLayout.zoomStep - 0.001, "\(tag): a smaller hand (\(L.zoom) for \(whole.zoom))")
                    }
                }
            }
        }
    }
}

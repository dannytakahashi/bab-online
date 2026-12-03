import XCTest
@testable import BAB_Online

/// The table size (Mac, plan §3.6): a ceiling on the automatic zoom, 1.0 ... 1.4 in 0.05 steps,
/// nil automatic (Platform/TableZoomCeiling.swift).
final class TableZoomCeilingTests: XCTestCase {
    private let step = TableLayout.zoomStep

    func testTheRangeIsOneToTheCapInZoomSteps() {
        XCTAssertEqual(TableZoomCeiling.maxSteps, 8, "1.0 ... 1.4 in 0.05 steps")
        XCTAssertNil(TableZoomCeiling(nil).value)
        XCTAssertEqual(TableZoomCeiling(1.0).value, 1.0)
        XCTAssertEqual(TableZoomCeiling(1.2).value!, 1.2, accuracy: 1e-9)
        // off the grid: the nearest step
        XCTAssertEqual(TableZoomCeiling(1.12).value!, 1.1, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeiling(1.13).value!, 1.15, accuracy: 1e-9)
        // clamped below; the cap (and above it) is automatic: the automatic zoom never passes it
        XCTAssertEqual(TableZoomCeiling(0.5).value, 1.0)
        XCTAssertTrue(TableZoomCeiling(TableLayout.maxZoom).isAutomatic)
        XCTAssertTrue(TableZoomCeiling(3).isAutomatic)
        XCTAssertTrue(TableZoomCeiling(.nan).isAutomatic)
        XCTAssertTrue(TableZoomCeiling(.infinity).isAutomatic)
    }

    func testTheZoomIsTheSmallerOfAutomaticAndTheCeiling() {
        XCTAssertEqual(TableZoomCeiling.automatic.effective(auto: 1.35), 1.35)
        XCTAssertEqual(TableZoomCeiling(1.2).effective(auto: 1.35), 1.2, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeiling(1.2).effective(auto: 1.05), 1.05, "a small window keeps its own zoom")
        XCTAssertEqual(TableZoomCeiling(1.0).effective(auto: 1.4), 1.0)
    }

    func testSmallerStepsDownFromTheSizeShown() {
        // automatic at a 1.15 table: 1.10
        XCTAssertEqual(TableZoomCeiling.automatic.smaller(shown: 1.15).value!, 1.1, accuracy: 1e-9)
        // a ceiling above what a small window shows: one step under what is shown
        XCTAssertEqual(TableZoomCeiling(1.3).smaller(shown: 1.1).value!, 1.05, accuracy: 1e-9)
        // the ceiling itself is what shows on a big window
        XCTAssertEqual(TableZoomCeiling(1.3).smaller(shown: 1.4).value!, 1.25, accuracy: 1e-9)
        // away from the table: from the ceiling, or from the cap when automatic
        XCTAssertEqual(TableZoomCeiling(1.3).smaller(shown: nil).value!, 1.25, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeiling.automatic.smaller(shown: nil).value!, 1.35, accuracy: 1e-9)
        // never under 1.0
        XCTAssertEqual(TableZoomCeiling(1.0).smaller(shown: 1.0), TableZoomCeiling(1.0))
        XCTAssertFalse(TableZoomCeiling(1.0).canShrink(shown: nil))
        XCTAssertFalse(TableZoomCeiling.automatic.canShrink(shown: 1.0), "a table at 1.0 cannot get smaller")
        XCTAssertTrue(TableZoomCeiling.automatic.canShrink(shown: 1.05))
    }

    func testLargerStepsUpToAutomatic() {
        XCTAssertEqual(TableZoomCeiling(1.0).larger().value!, 1.05, accuracy: 1e-9)
        XCTAssertTrue(TableZoomCeiling(1.35).larger().isAutomatic, "the cap is automatic")
        XCTAssertFalse(TableZoomCeiling.automatic.canEnlarge, "automatic is already the largest")
        XCTAssertTrue(TableZoomCeiling(1.2).canEnlarge)
        // every step from 1.0 reaches automatic in 8 presses
        var c = TableZoomCeiling(1.0)
        for _ in 0..<TableZoomCeiling.maxSteps { c = c.larger() }
        XCTAssertTrue(c.isAutomatic)
    }

    func testActualSizeIsAutomatic() {
        XCTAssertFalse(TableZoomCeiling.automatic.canReset)
        XCTAssertTrue(TableZoomCeiling(1.2).canReset)
    }

    func testItIsSavedAndLoaded() throws {
        let suite = "TableZoomCeilingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(TableZoomCeiling.load(from: defaults).isAutomatic, "nothing saved: automatic")
        TableZoomCeiling(1.15).save(to: defaults)
        XCTAssertEqual(defaults.double(forKey: TableZoomCeiling.defaultsKey), 1.15, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeiling.load(from: defaults), TableZoomCeiling(1.15))
        TableZoomCeiling.automatic.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: TableZoomCeiling.defaultsKey), "automatic is no value")
        // a value saved off the grid (by hand) loads on it
        defaults.set(1.27, forKey: TableZoomCeiling.defaultsKey)
        XCTAssertEqual(TableZoomCeiling.load(from: defaults).value!, 1.25, accuracy: 1e-9)
    }

    @MainActor
    func testTheStoreSavesEachChange() throws {
        let suite = "TableZoomCeilingTests.store.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TableZoomCeilingStore(defaults: defaults)
        XCTAssertTrue(store.ceiling.isAutomatic)
        store.smaller(shown: 1.2)
        XCTAssertEqual(store.ceiling.value!, 1.15, accuracy: 1e-9)
        store.smaller(shown: 1.15)
        store.larger()
        XCTAssertEqual(store.ceiling.value!, 1.15, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeilingStore(defaults: defaults).ceiling, store.ceiling, "a new launch reads it back")
        store.actualSize()
        XCTAssertTrue(TableZoomCeilingStore(defaults: defaults).ceiling.isAutomatic)
    }
}

#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// Choose Avatar on the Mac (AvatarPickerSheet+macOS): the native sheet's keyboard and Choose
/// rules, its size and structure (read from the checkout where a view's wiring is not reachable
/// from a test), and the sheet drawn to `mac-avatar-picker.png` in `BAB_SETTINGS_SHEET`.
@MainActor
final class MacAvatarPickerTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheArrowKeysMoveTheSelectionOverTheGrid() {
        let cols = AvatarPickerMac.columns
        XCTAssertEqual(AvatarPickerMac.moved(nil, .right), 1, "nothing selected: the first picture")
        XCTAssertEqual(AvatarPickerMac.moved(31, .right), 32)
        XCTAssertEqual(AvatarPickerMac.moved(31, .left), 30)
        XCTAssertEqual(AvatarPickerMac.moved(31, .down), 31 + cols)
        XCTAssertEqual(AvatarPickerMac.moved(31, .up), 31 - cols)
        XCTAssertEqual(AvatarPickerMac.moved(1, .left), 1, "stops at the first")
        XCTAssertEqual(AvatarPickerMac.moved(82, .right), 82, "stops at the last")
        XCTAssertEqual(AvatarPickerMac.moved(3, .up), 3, "no row above")
        XCTAssertEqual(AvatarPickerMac.moved(80, .down), 80, "no picture below in the last, short row")
        XCTAssertEqual(AvatarPickerMac.moved(75, .down), 82)
        XCTAssertEqual(AvatarPickerMac.moved(31, nil), 31)
        XCTAssertEqual(AvatarPickerMac.moved(99, .left), 1, "out of range starts over")
    }

    func testChooseNeedsAnotherPicture() {
        XCTAssertFalse(AvatarPickerMac.canChoose(nil, current: 31), "nothing selected")
        XCTAssertFalse(AvatarPickerMac.canChoose(31, current: 31), "already my picture")
        XCTAssertTrue(AvatarPickerMac.canChoose(33, current: 31))
        XCTAssertTrue(AvatarPickerMac.canChoose(1, current: nil), "a custom picture: any stock one")
        XCTAssertFalse(AvatarPickerMac.canChoose(0, current: nil))
        XCTAssertFalse(AvatarPickerMac.canChoose(ProfilePicture.stockCount + 1, current: nil))
    }

    func testTheSheetsSizeAndWords() {
        XCTAssertEqual(AvatarPickerMac.width, 556, "seven 64 pt cells, 8 pt apart, 10 pt inset, 20 pt margins")
        XCTAssertGreaterThan(AvatarPickerMac.gridHeight, 4 * (AvatarPickerMac.cell + AvatarPickerMac.spacing),
                             "more than four rows, so the half row says it scrolls")
        XCTAssertEqual(AvatarPickerMac.title, "Choose Avatar", "the sheet's title is its command's")
        XCTAssertEqual(AccountPaneCopy.chooseAvatar, "Choose Avatar\u{2026}")
        XCTAssertEqual(AccountPaneCopy.choosePhoto, "Choose Photo\u{2026}")
    }

    /// A native Mac sheet: the system's buttons and keys, no iOS chrome (navigation bar, felt,
    /// xmark), and the iOS sheet keeps its body.
    func testThePickerIsANativeSheetOnTheMacOnly() throws {
        let mac = try source("BABOnline/Views/Profile/AvatarPickerSheet+macOS.swift")
        for needed in [".keyboardShortcut(.cancelAction)", ".keyboardShortcut(.defaultAction)", "\"avatarPicker.close\"",
                       "\"avatarPicker.choose\"", ".onMoveCommand", ".focusable()", "selectedContentBackgroundColor",
                       ".frame(width: AvatarPickerMac.width)", ".isSelected"] {
            XCTAssertTrue(mac.contains(needed), "the Mac sheet has \(needed)")
        }
        for banned in ["NavigationStack", "Theme.background", "SheetCloseButton", ".navigationTitle", "List {"] {
            XCTAssertFalse(mac.contains(banned), "no \(banned) in the Mac sheet")
        }
        let shared = try source("BABOnline/Views/Profile/OwnProfileSections.swift")
        XCTAssertTrue(shared.contains("AvatarPickerMacSheet(current: current)"), "the Mac shows its own sheet")
        XCTAssertTrue(shared.contains("\"Select Profile Picture\""), "iOS keeps its title")
        XCTAssertTrue(shared.contains("SheetCloseButton(identifier: \"avatarPicker.close\")"), "iOS keeps its close button")
    }

    /// The sheet with my picture (31) selected, laid out and drawn.
    func testThePickerRenders() throws {
        let graph = AppGraph()
        let size = CGSize(width: AvatarPickerMac.width, height: 520)
        let window = TestWindow(size: size)
        defer { window.hide() }
        window.host(AvatarPickerMacSheet(current: 31).inject(graph).background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        window.show()
        window.layout()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let image = window.snapshot()
        XCTAssertEqual(image.width, Int(size.width * window.scale))
        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let png = try XCTUnwrap(PlatformImage(cgImage: image, scale: window.scale).pngData())
        let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-avatar-picker.png")
        try png.write(to: url)
        print("[AvatarPicker] -> \(url.path)")
    }
}
#endif

#if os(macOS)
import XCTest
import CoreGraphics
@testable import BAB_Online

/// The Mac's card art for the owner's look (Mac PR3): all 54 faces and both backs rendered as
/// the Mac app renders them (`CardTextureGenerator`'s faces at `Platform.displayScale`, the backs
/// at the textures' `pixelSize()`), laid out on one contact sheet: a row per suit (2 to A), then
/// HI, LO and the red and blue backs. The owner OKed this sheet (2026-12-02); the Mac's faces are
/// pinned by `CardArtTests.testStandardFacesAreUnchanged` (macOS 27.2). The sheet goes to `BAB_CONTACT_SHEET` (a path, through the test runner's
/// `TEST_RUNNER_BAB_CONTACT_SHEET`), else to the temporary folder.
final class MacCardContactSheetTests: XCTestCase {
    func testContactSheetHasEveryFaceAndBothBacks() throws {
        let faces = CardTextureGenerator.allCards.map { CardTextureGenerator.renderFaceForTesting($0) }
        let backSize = CardTextureGenerator.pixelSize()
        let backs = [CardBackColour.red, .blue].map { CardTextureGenerator.renderBackForTesting(pixelSize: backSize, colour: $0) }
        XCTAssertEqual(faces.count, 54)
        XCTAssertEqual(backs.count, 2)

        let tiles = try (faces + backs).map { try XCTUnwrap($0.cgImageValue) }
        // every face at the textures' size (the app's render scale and the table's largest zoom)
        for tile in tiles {
            XCTAssertEqual(CGFloat(tile.width), backSize.width, accuracy: 1)
            XCTAssertEqual(CGFloat(tile.height), backSize.height, accuracy: 1)
        }

        let w = Int(backSize.width), h = Int(backSize.height), gap = 16, columns = 13, rows = 5
        let width = columns * w + (columns + 1) * gap, height = rows * h + (rows + 1) * gap
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // the felt behind the cards, so the white faces' edges show
        ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.33, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (i, tile) in tiles.enumerated() {
            // rows 0...3: the suits' 13 cards; row 4: HI, LO, the red back, the blue back
            let row = min(i / columns, 4), column = i < 52 ? i % columns : i - 52
            let x = gap + column * (w + gap)
            let yFromTop = gap + row * (h + gap)
            ctx.draw(tile, in: CGRect(x: x, y: height - yFromTop - h, width: w, height: h))
        }
        let sheet = try XCTUnwrap(ctx.makeImage())
        let png = try XCTUnwrap(PlatformImage(cgImage: sheet, scale: 1).pngData())
        XCTAssertGreaterThan(png.count, 10_000)

        let env = ProcessInfo.processInfo.environment["BAB_CONTACT_SHEET"]
        let url = URL(fileURLWithPath: env ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("mac-card-contact-sheet.png"))
        try png.write(to: url)
        print("[ContactSheet] \(width) x \(height) px, render scale \(Platform.displayScale), card \(w) x \(h) px -> \(url.path)")
    }
}
#endif

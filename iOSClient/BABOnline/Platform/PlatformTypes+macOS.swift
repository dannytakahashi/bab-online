#if os(macOS)
import AppKit
import SwiftUI
import SpriteKit

// The macOS half of PlatformTypes.swift: the same names and signatures as the iOS half, on
// AppKit (iOSClient/CLAUDE.md, "iOS project": the platform rules). Plus the few UIKit calls
// shared code makes that AppKit spells differently (pngData, jpegData, rounded rects, font
// family members, a CGImage without a size).

typealias PlatformImage = NSImage
/// SpriteKit's SKColor.
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformBezierPath = NSBezierPath
/// An SF Symbol's weight (PlatformImage.tintedSymbol).
typealias PlatformSymbolWeight = NSFont.Weight

extension DeviceClass {
    /// Always `.mac` (the native macOS app; never Catalyst or Designed for iPad).
    static var current: DeviceClass { .mac }
}

enum Platform {
    /// The scale bitmaps are rendered for: the densest attached display, at least 2, so a
    /// window moved between a 1x and a 2x display stays sharp (rendered once, at the densest).
    /// Off the main thread (the card prewarm) NSScreen cannot be read: 2, the Retina scale.
    static var displayScale: CGFloat {
        guard Thread.isMainThread else { return 2 }
        return MainActor.assumeIsolated {
            max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        }
    }

    /// The key window's content width (inside the title bar and toolbar; the main window, or
    /// the first visible one, without a key one); nil without a window or before it has a size.
    @MainActor
    static func keyWindowSafeWidth() -> CGFloat? {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible) else {
            return nil
        }
        let width = window.contentLayoutRect.width
        return width > 0 ? width : nil
    }
}

extension PlatformColor {
    /// A token's sRGB components (Generated/Theme.swift `uiColor`), never reinterpreted in a
    /// calibrated space.
    static func token(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> PlatformColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

extension PlatformImage {
    /// The bitmap (the image's best CGImage).
    var cgImageValue: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    /// `cgImage`'s pixels as an image of `scale` pixels per point (UIImage(cgImage:scale:orientation: .up)).
    convenience init(cgImage: CGImage, scale: CGFloat) {
        let k = scale > 0 ? scale : 1
        self.init(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / k, height: CGFloat(cgImage.height) / k))
    }

    /// `cgImage`'s pixels at one pixel per point (UIImage(cgImage:)).
    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, scale: 1)
    }

    /// The SF Symbol `name` at `pointSize` / `weight`, drawn in `colour` (nil when the system
    /// has no such symbol). Drawn upright in a flipped context too (NSImage's drawing handler).
    static func tintedSymbol(_ name: String, pointSize: CGFloat, weight: PlatformSymbolWeight,
                             colour: PlatformColor) -> PlatformImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        return NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            colour.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// PNG data of the bitmap (UIImage.pngData()).
    func pngData() -> Data? {
        guard let cg = cgImageValue else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    /// JPEG data of the bitmap at `compressionQuality` 0...1 (UIImage.jpegData(compressionQuality:)).
    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let cg = cgImageValue else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}

extension PlatformBezierPath {
    /// A rounded rectangle (UIBezierPath(roundedRect:cornerRadius:)).
    convenience init(roundedRect rect: CGRect, cornerRadius: CGFloat) {
        self.init(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}

extension SKTexture {
    /// A texture of `image`'s pixels sized in points, as iOS's `SKTexture(image:)` of a UIImage:
    /// `size()` is the image's point size and `cgImage()` keeps every pixel (a 40 pt avatar at
    /// 2x and zoom 1.4 is 112 px). `SKTexture(cgImage:)` alone is sized in pixels, which drew
    /// every sprite sized from its texture (the fans' backs, the avatars) at 2.8x on the Mac
    /// (AssetEfficiencyTests, SeatExtrasTests); the image itself when it has no bitmap.
    static func make(_ image: PlatformImage) -> SKTexture {
        if let cg = image.cgImageValue { return SKTexture(image: NSImage(cgImage: cg, size: image.size)) }
        return SKTexture(image: image)
    }
}

extension PlatformFont {
    /// The text style's font. macOS has no Dynamic Type, so `typeSize` changes nothing (the
    /// Mac's text-size lever is the table size).
    static func preferred(_ style: Font.TextStyle, typeSize: DynamicTypeSize) -> PlatformFont {
        NSFont.preferredFont(forTextStyle: style.appKit)
    }

    /// The PostScript names of the installed members of `family` (UIFont.fontNames(forFamilyName:)).
    static func fontNames(forFamilyName family: String) -> [String] {
        (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { $0.first as? String }
    }
}

extension Theme {
    /// `size` unchanged: macOS has no Dynamic Type (`@ScaledMetric` does nothing there either).
    static func scaled(_ size: CGFloat, relativeTo style: Font.TextStyle) -> CGFloat {
        size
    }
}

private extension Font.TextStyle {
    var appKit: NSFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}
#endif

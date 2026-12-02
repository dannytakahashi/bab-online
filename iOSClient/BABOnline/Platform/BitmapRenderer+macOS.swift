#if os(macOS)
import AppKit

// The macOS half of BitmapRenderer: an 8-bit sRGB CGBitmapContext with UIGraphicsImageRenderer's
// geometry (top-left origin, y down, in points), and that context made the thread's current,
// flipped NSGraphicsContext while the closure runs, so the closures that draw in the current
// context rather than the CGContext (PlatformBezierPath's addClip / fill, NSString.draw,
// PlatformImage.draw(in:)) land in the same bitmap the right way up.

extension BitmapRenderer {
    /// A bitmap of `pixelSize` pixels at scale 1 (one image point = one pixel), 8-bit sRGB
    /// (`standardRange` changes nothing here: the macOS bitmap is always 8-bit sRGB), with alpha
    /// unless `opaque`.
    static func image(pixelSize: CGSize, opaque: Bool = false, standardRange: Bool = true,
                      _ draw: (CGContext) -> Void) -> PlatformImage {
        render(size: pixelSize, scale: 1, opaque: opaque, draw)
    }

    /// A bitmap of `size` points at `scale` pixels per point, 8-bit sRGB, with alpha.
    static func image(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> PlatformImage {
        render(size: size, scale: scale, opaque: false, draw)
    }

    /// A bitmap of `size` points at the display scale (`Platform.displayScale`), with alpha.
    static func screenImage(size: CGSize, _ draw: (CGContext) -> Void) -> PlatformImage {
        render(size: size, scale: Platform.displayScale, opaque: false, draw)
    }

    private static func render(size: CGSize, scale: CGFloat, opaque: Bool,
                               _ draw: (CGContext) -> Void) -> PlatformImage {
        let k = scale > 0 ? scale : 1
        let width = max(1, Int((size.width * k).rounded(.up)))
        let height = max(1, Int((size.height * k).rounded(.up)))
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: alpha.rawValue) else {
            return NSImage(size: size)
        }
        // UIGraphicsImageRenderer's context: the origin at the top left, y down, in points
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: k, y: -k)
        // deterministic text (no LCD font smoothing)
        ctx.setShouldSmoothFonts(false)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cgImage, scale: k)
    }
}
#endif

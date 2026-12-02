import SwiftUI
import SpriteKit
@testable import BAB_Online

// The hosting and bitmap helpers the shared suites use on both platforms (plan §2.20, Mac
// PR2b); the window is TestWindow (+iOS / +macOS, one API). On iOS each is exactly the UIKit
// code the suites ran before (UIHostingController, UIGraphicsImageRenderer), so the iOS runs are
// unchanged.

/// SwiftUI sizing without a window (iOS: UIHostingController's sizeThatFits).
@MainActor
enum TestHosting {
    static func sizeThatFits<V: View>(_ v: V, in size: CGSize) -> CGSize {
        #if os(iOS)
        UIHostingController(rootView: v).sizeThatFits(in: size)
        #else
        NSHostingController(rootView: v).sizeThatFits(in: size)
        #endif
    }

    /// The view's height at `width` (unbounded height).
    static func fit<V: View>(_ v: V, width: CGFloat) -> CGSize {
        sizeThatFits(v, in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
    }
}

/// Bitmaps for the suites' fakes and pixel reads.
enum TestImage {
    /// `size` points of one colour (iOS: UIGraphicsImageRenderer's default format, as before).
    static func solid(_ color: PlatformColor, size: CGSize) -> PlatformImage {
        #if os(iOS)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        #else
        let scale = Platform.displayScale
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return PlatformImage(cgImage: ctx.makeImage()!, scale: scale)
        #endif
    }

    /// The image's pixels per point (iOS: UIImage.scale).
    static func scale(of image: PlatformImage) -> CGFloat {
        #if os(iOS)
        image.scale
        #else
        guard let cg = image.cgImageValue, image.size.width > 0 else { return 1 }
        return CGFloat(cg.width) / image.size.width
        #endif
    }
}

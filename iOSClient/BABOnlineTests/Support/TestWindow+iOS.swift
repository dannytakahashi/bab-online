#if os(iOS)
import UIKit
import SwiftUI

// The iOS half of TestWindow (the macOS half: TestWindow+macOS.swift, the same API): a UIWindow
// in the app's first window scene, exactly the code the suites ran before it.

typealias TestPlatformView = UIView

/// A window to put an SKView or a SwiftUI view in, so SpriteKit ticks and SwiftUI lays out.
@MainActor
final class TestWindow {
    let window: UIWindow

    init(size: CGSize) {
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        if let ws = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { window.windowScene = ws }
    }

    /// The window's bounds, the frame an SKView filling it takes.
    var bounds: CGRect { window.bounds }

    /// Points to pixels in this window.
    var scale: CGFloat { window.screen.scale }

    /// The root view controller's view, or the window.
    var rootView: TestPlatformView { window.rootViewController?.view ?? window }

    /// Adds `view` (an SKView) to the window.
    func add(_ view: TestPlatformView) {
        window.addSubview(view)
    }

    /// Makes `root` the window's root view controller (a UIHostingController); its view.
    @discardableResult
    func host<V: View>(_ root: V) -> TestPlatformView {
        let vc = UIHostingController(rootView: root)
        window.rootViewController = vc
        return vc.view
    }

    func show() { window.isHidden = false }

    func hide() { window.isHidden = true }

    /// Lays the window's views out now.
    func layout() { window.layoutIfNeeded() }

    /// The window as pixels at the screen's scale (drawHierarchy after screen updates).
    func snapshot(standardRange: Bool = false) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        if standardRange { format.preferredRange = .standard }
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return image.cgImage!
    }
}

/// The app notifications the shared suites post (the macOS half has the Mac's).
enum TestAppNotifications {
    static let didEnterBackground = UIApplication.didEnterBackgroundNotification
    static let willResignActive = UIApplication.willResignActiveNotification
    static let didBecomeActive = UIApplication.didBecomeActiveNotification
}
#endif

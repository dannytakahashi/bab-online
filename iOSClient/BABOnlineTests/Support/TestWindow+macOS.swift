#if os(macOS)
import AppKit
import SwiftUI
import SpriteKit
import Metal

// The macOS half of TestWindow (TestWindow+iOS.swift has the same API): a borderless NSWindow
// placed far off every screen, never made key or main, so a hosted test run takes no focus and
// shows nothing. Off every screen an SKView gets no display link and SpriteKit never ticks, so
// the window drives each SKView's scene with an SKRenderer at 60 Hz (actions, update, the
// scene's own speed) while the scene stays presented in its SKView (its `view`, `didMove(to:)`
// and size as in the app).

typealias TestPlatformView = NSView

/// A window to put an SKView or a SwiftUI view in, so SpriteKit ticks and SwiftUI lays out.
@MainActor
final class TestWindow {
    let window: NSWindow
    /// Off every screen: borderless windows are not constrained to a screen.
    static let offscreenOrigin = CGPoint(x: -30_000, y: -30_000)
    private var ticker: Timer?
    private var renderers: [ObjectIdentifier: SKRenderer] = [:]
    private static let device = MTLCreateSystemDefaultDevice()

    init(size: CGSize) {
        window = NSWindow(contentRect: CGRect(origin: Self.offscreenOrigin, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.contentView = FlippedView(frame: CGRect(origin: .zero, size: size))
    }

    /// The content's bounds (origin zero), the frame an SKView filling it takes.
    var bounds: CGRect { CGRect(origin: .zero, size: window.contentLayoutRect.size) }

    /// Points to pixels in this window.
    var scale: CGFloat { window.backingScaleFactor }

    /// The hosting controller's view, or the content view.
    var rootView: TestPlatformView { window.contentViewController?.view ?? window.contentView! }

    /// Adds `view` (an SKView) to the content view.
    func add(_ view: TestPlatformView) {
        window.contentView?.addSubview(view)
    }

    /// Makes `root` the window's content (an NSHostingController at the window's size); its view.
    @discardableResult
    func host<V: View>(_ root: V) -> TestPlatformView {
        let size = window.contentLayoutRect.size
        let vc = NSHostingController(rootView: root)
        vc.view.frame = CGRect(origin: .zero, size: size)
        window.contentViewController = vc
        window.setContentSize(size)
        window.setFrameOrigin(Self.offscreenOrigin)
        return vc.view
    }

    /// Orders the window in off screen (never key) and starts ticking its scenes.
    func show() {
        window.orderFrontRegardless()
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func hide() {
        ticker?.invalidate()
        ticker = nil
        renderers = [:]
        window.orderOut(nil)
    }

    /// Lays the window's views out now.
    func layout() {
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentViewController?.view.layoutSubtreeIfNeeded()
    }

    /// The content as pixels at the window's scale (the content view's cached display: the
    /// SwiftUI layers; an SKView's Metal content is not in it).
    func snapshot(standardRange: Bool = false) -> CGImage {
        let view = rootView
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let k = scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * k),
                                   pixelsHigh: Int(view.bounds.height * k), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                   bitsPerPixel: 0)!
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage!
    }

    /// One frame for every SKView's scene in the window.
    private func tick() {
        guard let device = Self.device, let content = window.contentView else { return }
        func views(_ v: NSView) -> [SKView] { ((v as? SKView).map { [$0] } ?? []) + v.subviews.flatMap(views) }
        let now = CACurrentMediaTime()
        for view in views(content) {
            guard let scene = view.scene, !view.isPaused else { continue }
            let key = ObjectIdentifier(view)
            let renderer = renderers[key] ?? SKRenderer(device: device)
            renderers[key] = renderer
            if renderer.scene !== scene { renderer.scene = scene }
            // the renderer resizes a `.resizeFill` scene to its own viewport, zero until it
            // renders; the SKView keeps the size, so the scene's mode is `.fill` for the update
            let mode = scene.scaleMode
            scene.scaleMode = .fill
            renderer.update(atTime: now)
            scene.scaleMode = mode
        }
    }

    /// A content view whose y axis runs down, as UIKit's does (an SKView's frame is the same).
    final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}

/// The app notifications the shared suites post (TestAppNotifications+iOS has iOS's): another
/// app in front, the app hidden, the window minimized. None of them is the Mac going away.
enum TestAppNotifications {
    static let didResignActive = NSApplication.didResignActiveNotification
    static let didHide = NSApplication.didHideNotification
    static let didMiniaturize = NSWindow.didMiniaturizeNotification
}
#endif

import XCTest
#if os(macOS)
import ObjectiveC

/// macOS: the UI tests' taps and presses are mouse clicks.
///
/// The macOS 27 SDK gives XCUIElement and XCUICoordinate iOS's `tap()`, `doubleTap()` and
/// `press(forDuration:…)`, but on the Mac they are touch events ("Event is touch-exclusive"):
/// testmanagerd plays them through a virtual touchscreen digitizer (Recap), and in a VM (the
/// tart guest, a GitHub runner) creating that digitizer fails (`io_hideventsystem_create_
/// virtual_service :0`), so every tap timed out after 5 s ("Timed out after waiting 5.0s for
/// Recap playback") and never reached the app: no sheet opened, no menu, no field took the
/// keyboard. The Mac's own calls, `click()`, `doubleClick()` and `click(forDuration:thenDragTo:)`,
/// are mouse events and work there (2026-12-02, in the tart guest).
///
/// So, once per test process, the touch calls are pointed at the mouse calls (the Objective-C
/// methods' implementations replaced; a same-named Swift extension would only shadow the
/// SDK's methods and is ambiguous), and every test keeps its iOS-shaped `tap()`:
/// - `tap()` -> `click()`, `doubleTap()` -> `doubleClick()`;
/// - `press(forDuration: d)` -> a click held for `d` in place
///   (`click(forDuration: d, thenDragTo:)` its own element / coordinate);
/// - `press(forDuration:thenDragTo:)` (and the velocity form) -> the `click(forDuration:…)` drag.
/// The swipes are scroll events on the Mac already and are left alone. iOS: nothing (this file
/// compiles to nothing there). Installed by `MacUIGuard.require()` once a class may run.
enum MacInput {
    static func install() { _ = installed }

    private static let installed: Bool = {
        let element: AnyClass = XCUIElement.self
        replace(element, #selector(XCUIElement.tap), with: { (e: XCUIElement) in
            MainActor.assumeIsolated { e.click() }
        } as @convention(block) (XCUIElement) -> Void)
        replace(element, #selector(XCUIElement.doubleTap), with: { (e: XCUIElement) in
            MainActor.assumeIsolated { e.doubleClick() }
        } as @convention(block) (XCUIElement) -> Void)
        replace(element, #selector(XCUIElement.press(forDuration:)), with: { (e: XCUIElement, d: TimeInterval) in
            MainActor.assumeIsolated { e.click(forDuration: d, thenDragTo: e) }
        } as @convention(block) (XCUIElement, TimeInterval) -> Void)
        replace(element, #selector(XCUIElement.press(forDuration:thenDragTo:)), with: { (e: XCUIElement, d: TimeInterval, to: XCUIElement) in
            MainActor.assumeIsolated { e.click(forDuration: d, thenDragTo: to) }
        } as @convention(block) (XCUIElement, TimeInterval, XCUIElement) -> Void)
        replace(element, #selector(XCUIElement.press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)),
                with: { (e: XCUIElement, d: TimeInterval, to: XCUIElement, v: XCUIGestureVelocity, hold: TimeInterval) in
            MainActor.assumeIsolated { e.click(forDuration: d, thenDragTo: to, withVelocity: v, thenHoldForDuration: hold) }
        } as @convention(block) (XCUIElement, TimeInterval, XCUIElement, XCUIGestureVelocity, TimeInterval) -> Void)

        let coordinate: AnyClass = XCUICoordinate.self
        replace(coordinate, #selector(XCUICoordinate.tap), with: { (c: XCUICoordinate) in
            MainActor.assumeIsolated { c.click() }
        } as @convention(block) (XCUICoordinate) -> Void)
        replace(coordinate, #selector(XCUICoordinate.doubleTap), with: { (c: XCUICoordinate) in
            MainActor.assumeIsolated { c.doubleClick() }
        } as @convention(block) (XCUICoordinate) -> Void)
        replace(coordinate, #selector(XCUICoordinate.press(forDuration:)), with: { (c: XCUICoordinate, d: TimeInterval) in
            MainActor.assumeIsolated { c.click(forDuration: d, thenDragTo: c) }
        } as @convention(block) (XCUICoordinate, TimeInterval) -> Void)
        replace(coordinate, #selector(XCUICoordinate.press(forDuration:thenDragTo:)), with: { (c: XCUICoordinate, d: TimeInterval, to: XCUICoordinate) in
            MainActor.assumeIsolated { c.click(forDuration: d, thenDragTo: to) }
        } as @convention(block) (XCUICoordinate, TimeInterval, XCUICoordinate) -> Void)
        replace(coordinate, #selector(XCUICoordinate.press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)),
                with: { (c: XCUICoordinate, d: TimeInterval, to: XCUICoordinate, v: XCUIGestureVelocity, hold: TimeInterval) in
            MainActor.assumeIsolated { c.click(forDuration: d, thenDragTo: to, withVelocity: v, thenHoldForDuration: hold) }
        } as @convention(block) (XCUICoordinate, TimeInterval, XCUICoordinate, XCUIGestureVelocity, TimeInterval) -> Void)
        return true
    }()

    /// Points `selector`'s implementation on `cls` at `block` (self first, then the arguments).
    /// A selector the SDK lacks is a failure, never a silent touch event.
    private static func replace(_ cls: AnyClass, _ selector: Selector, with block: Any) {
        guard let method = class_getInstanceMethod(cls, selector) else {
            preconditionFailure("MacInput: \(cls) has no \(selector)")
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
#endif

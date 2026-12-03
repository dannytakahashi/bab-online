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
/// A tap first brings an element scrolled out of its list into view (`bringIntoView`), as iOS's
/// tap does. The swipes are scroll events on the Mac already and are left alone. iOS: nothing (this file
/// compiles to nothing there). Installed by `MacUIGuard.require()` once a class may run.
enum MacInput {
    static func install() { _ = installed }

    private static let installed: Bool = {
        let element: AnyClass = XCUIElement.self
        replace(element, #selector(XCUIElement.tap), with: { (e: XCUIElement) in
            MainActor.assumeIsolated { step("tap") { bringIntoView(e); e.click() } }
        } as @convention(block) (XCUIElement) -> Void)
        replace(element, #selector(XCUIElement.doubleTap), with: { (e: XCUIElement) in
            MainActor.assumeIsolated { step("doubleTap") { bringIntoView(e); e.doubleClick() } }
        } as @convention(block) (XCUIElement) -> Void)
        replace(element, #selector(XCUIElement.press(forDuration:)), with: { (e: XCUIElement, d: TimeInterval) in
            MainActor.assumeIsolated { step("press") { e.click(forDuration: d, thenDragTo: e) } }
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
            MainActor.assumeIsolated { step("tap") { c.click() } }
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

    /// Runs a tap or press inside an activity named for the test code that called it ("tap from
    /// AdminPanelUITests.openPanel(_:)"). XCTest files a failure at the first frame in the test
    /// bundle, which is this file's block (every failed click read "MacInput.swift:32" in f1 /
    /// f2), so the activity is what tells, in the result bundle, which step it was.
    private static func step(_ what: String, _ body: () -> Void) {
        XCTContext.runActivity(named: "\(what) from \(caller())") { _ in body() }
    }

    /// The first test-bundle frame on the stack outside MacInput, demangled.
    private static func caller() -> String {
        for line in Thread.callStackSymbols.dropFirst(2) {
            // "4   BABOnlineUITests   0x0000000102a3c   $s16BABOnlineUITests...Tf4_n + 123"
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 4, parts[1] == "BABOnlineUITests" else { continue }
            let name = demangle(String(parts[3]))
            if name.contains("MacInput") || name.hasPrefix("@objc") || name.contains("thunk") { continue }
            return name
        }
        return "an unknown caller"
    }

    private typealias SwiftDemangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?,
                                                      UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let swiftDemangle: SwiftDemangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle")
        .map { unsafeBitCast($0, to: SwiftDemangle.self) }

    private static func demangle(_ symbol: String) -> String {
        guard let swiftDemangle, let out = symbol.withCString({ swiftDemangle($0, strlen($0), nil, nil, 0) }) else { return symbol }
        defer { free(out) }
        // "BABOnlineUITests.AdminPanelUITests.openPanel(...) -> ()": drop the module and the result
        var name = String(cString: out)
        if name.hasPrefix("BABOnlineUITests.") { name.removeFirst("BABOnlineUITests.".count) }
        if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
        return name
    }

    /// An element that exists but is scrolled out of its list is brought into view first, as
    /// iOS's `tap()` does: on the Mac a List row outside the visible part has no frame
    /// (`{{0, 1200}, {0, 0}}`) and `click()` fails at once ("Unable to find hit point ...
    /// invalid frame for element and/or containing scroll view"). Scrolls the scroll view that
    /// holds it (`Fixture.scroll`: by a known amount, a laid-out element straight to the view's
    /// middle), toward it when its frame says which way, else down then up; at most 20 steps each
    /// way (none in a scroll view under 20 pt tall, none for an element already laid out in the
    /// window). Frames come from snapshots, so an element that leaves the tree meanwhile ends
    /// this quietly; one that does not exist is left to `click()` (it waits, then fails).
    private static func bringIntoView(_ e: XCUIElement) {
        guard let snap = try? e.firstMatch.snapshot(), !e.isHittable else { return }
        let app = XCUIApplication()
        let view = Fixture.scrollView(app, holding: e)
        // a scroll view with no room (a sheet that did not size to its list) cannot show it
        guard let v = (try? view.snapshot())?.frame, v.height >= 20 else { return }
        // laid out in the window and not under the scroll view's edges (a bar pinned under the
        // list, `safeAreaInset`, that XCUITest calls not hittable): the click reaches it as it is
        let f = snap.frame
        let window = app.windows.firstMatch.frame
        if f.width > 2, f.height > 2, window.contains(f), v.contains(f) || !v.intersects(f) { return }
        let laidOut = f.width > 2 && f.height > 2 && f.minY.isFinite
        let ways: [Bool] = laidOut ? [f.midY > v.midY] : [true, false]
        for up in ways {
            for _ in 0..<20 {
                Fixture.scroll(app, up: up, toward: e)
                guard (try? e.firstMatch.snapshot()) != nil else { return }
                if e.isHittable { return }
            }
        }
    }

    /// Points `selector`'s implementation on `cls` at `block` (self first, then the arguments).
    /// A selector the SDK lacks is a failure, never a silent touch event.
    private static func replace(_ cls: AnyClass, _ selector: Selector, with block: Any) {
        guard let method = class_getInstanceMethod(cls, selector) else {
            preconditionFailure("MacInput: \(cls) has no \(selector)")
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
/// macOS: `buttons` and `switches` find the Mac's kinds of those controls.
///
/// On the Mac SwiftUI gives a `Menu` (New Game, a row's More menu, Sort) an AXMenuButton and a
/// `.menu` Picker an AXPopUpButton, not a button, and a `Toggle` an AXCheckBox, not a switch
/// (2026-12-02, the tart guest, macOS 27.2), so `app.buttons["admin.player.menu.kim"]` and
/// `app.switches["settings.sound"]` found nothing. Once per test process the two queries'
/// getters on XCUIElement and XCUIElementQuery return the descendants of those types instead:
/// - `buttons`: button, menu button, pop-up button;
/// - `switches`: switch, checkbox.
/// And `query["words"]` (the subscript) also matches a static text whose value IS those words: on
/// the Mac a SwiftUI Text's words are its value, its label empty, so `app.staticTexts["Ready 1/3"]`
/// found nothing. It matches as before by identifier, label, title or placeholder; only exact
/// matches, so the subscript never finds a word inside a longer element (a main-room card's
/// combined ", " parts are `Fixture.cardWords`, opt-in). As on iOS, the subscript is the query's
/// `element`: reading a property of it fails when several elements match.
/// The query keeps its iOS shape (subscript by identifier, `matching`, `firstMatch`, counts), so
/// a test's "exactly one button labelled X" or "no switch Y" holds over every kind of control
/// the person could press there. Menu items are not added (the menu bar holds a "Copy", a
/// "Delete" ... at all times): `Fixture.menuItem` reads those. iOS: nothing.
enum MacQueries {
    static func install() { _ = installed }

    private static let installed: Bool = {
        let buttonTypes: [XCUIElement.ElementType] = [.button, .menuButton, .popUpButton]
        let switchTypes: [XCUIElement.ElementType] = [.switch, .checkBox]
        for cls: AnyClass in [XCUIElement.self, XCUIElementQuery.self] {
            replace(cls, #selector(getter: XCUIElement.buttons), types: buttonTypes)
            replace(cls, #selector(getter: XCUIElement.switches), types: switchTypes)
        }
        // query["words"]: also a static text whose words are exactly its value
        let subscriptSelector = NSSelectorFromString("objectForKeyedSubscript:")
        guard let method = class_getInstanceMethod(XCUIElementQuery.self, subscriptSelector) else {
            preconditionFailure("MacQueries: XCUIElementQuery has no objectForKeyedSubscript:")
        }
        let staticText = XCUIElement.ElementType.staticText.rawValue
        let block: @convention(block) (XCUIElementQuery, NSString) -> XCUIElement = { query, key in
            MainActor.assumeIsolated {
                let k = key as String
                return query.matching(NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@ OR placeholderValue == %@ OR (elementType == %lu AND value == %@)",
                                                  k, k, k, k, staticText, k)).element
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
        return true
    }()

    private static func replace(_ cls: AnyClass, _ selector: Selector, types: [XCUIElement.ElementType]) {
        guard let method = class_getInstanceMethod(cls, selector) else {
            preconditionFailure("MacQueries: \(cls) has no \(selector)")
        }
        let predicate = NSPredicate(format: "elementType IN %@", types.map { $0.rawValue })
        let block: @convention(block) (NSObject) -> XCUIElementQuery = { provider in
            MainActor.assumeIsolated {
                if let e = provider as? XCUIElement {
                    return e.descendants(matching: .any).matching(predicate)
                }
                return (provider as! XCUIElementQuery).descendants(matching: .any).matching(predicate)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
#endif

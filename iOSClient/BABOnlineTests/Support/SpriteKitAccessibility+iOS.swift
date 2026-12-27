#if os(iOS)
import SpriteKit
import SwiftUI
import XCTest

/// Accessibility switched on for a unit test. SwiftUI builds no accessibility elements while the
/// simulator's switch is off, and the switch is whatever the last run left (a UI test run turns it
/// on, and off again when it ends), so a test that reads elements turns it on itself.
@MainActor
enum TestAccessibility {
    private typealias Get = @convention(c) () -> Bool
    private typealias Set = @convention(c) (Bool) -> Void

    /// UI automation's switch (what XCUITest turns on), on until `test` ends: the simulator saves it.
    /// Skips the test where SwiftUI still builds no elements.
    static func switchOn(for test: XCTestCase) throws {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let get = dlsym(library, "_AXSAutomationEnabled"), let set = dlsym(library, "_AXSSetAutomationEnabled") else {
            throw XCTSkip("libAccessibility has no automation switch: accessibility cannot be turned on for this test")
        }
        let isOn = unsafeBitCast(get, to: Get.self), turn = unsafeBitCast(set, to: Set.self)
        if !isOn() {
            turn(true)
            test.addTeardownBlock { turn(false) }
        }
        guard wait(10, until: { _ in true }) else {
            throw XCTSkip("SwiftUI builds no accessibility elements on this simulator, even with the automation switch on")
        }
    }

    /// Reads a small SwiftUI view's elements until it has some and `done` answers true.
    static func wait(_ seconds: TimeInterval, until done: ([NSObject]) -> Bool) -> Bool {
        let host = UIHostingController(rootView: Text("x"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let end = Date() + seconds
        repeat {
            let elements = (host.view.accessibilityElements ?? []).compactMap { $0 as? NSObject }
            elements.forEach { _ = $0.accessibilityLabel }
            if !elements.isEmpty, done(elements) { return true }
            RunLoop.main.run(until: Date() + 0.05)
        } while Date() < end
        return false
    }
}

/// SpriteKit as VoiceOver sees it. While accessibility is on, iOS loads its SpriteKit accessibility
/// bundle, which replaces some of SKNode's and SKLabelNode's accessibility properties for the rest
/// of the process. A unit test runs without it until some test reads a SwiftUI view's elements
/// (GamesWidgetTests does), so what these properties answer depended on the order of the tests:
/// a test of them loads the bundle first.
@MainActor
enum SpriteKitAccessibility {
    /// A plain label is an element only once the bundle is loaded.
    private static var isLoaded: Bool { SKLabelNode(text: "x").isAccessibilityElement }

    static func load(for test: XCTestCase) throws {
        guard !isLoaded else { return }
        try TestAccessibility.switchOn(for: test)
        // the bundles load a moment after the first element is read
        guard TestAccessibility.wait(30, until: { _ in isLoaded }) else {
            throw XCTSkip("SpriteKit's accessibility bundle did not load on this simulator")
        }
    }

    /// Where VoiceOver stops under `node`: an element is one stop, and what is inside it is not read.
    static func stops(in node: SKNode) -> [SKNode] {
        if node.accessibilityElementsHidden { return [] }
        if node.isAccessibilityElement { return [node] }
        return node.children.flatMap(stops)
    }
}
#endif

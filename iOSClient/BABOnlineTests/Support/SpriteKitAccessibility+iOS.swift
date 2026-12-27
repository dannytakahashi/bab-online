#if os(iOS)
import SpriteKit
import SwiftUI
import XCTest

/// SpriteKit as VoiceOver sees it. While accessibility is on, iOS loads its SpriteKit accessibility
/// bundle, which replaces some of SKNode's and SKLabelNode's accessibility properties for the rest
/// of the process. A unit test runs without it until some test reads a SwiftUI view's elements
/// (GamesWidgetTests does), so what these properties answer depended on the order of the tests:
/// a test of them loads the bundle first.
@MainActor
enum SpriteKitAccessibility {
    /// A plain label is an element only once the bundle is loaded.
    private static var isLoaded: Bool { SKLabelNode(text: "x").isAccessibilityElement }

    static func load(file: StaticString = #filePath, line: UInt = #line) throws {
        guard !isLoaded else { return }
        let host = UIHostingController(rootView: Text("x"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        // reading a SwiftUI element turns accessibility on; the bundles load a moment later
        let end = Date() + 30
        while !isLoaded, Date() < end {
            for case let element as NSObject in host.view.accessibilityElements ?? [] { _ = element.accessibilityLabel }
            RunLoop.main.run(until: Date() + 0.05)
        }
        try XCTUnwrap(isLoaded ? true : nil, "SpriteKit's accessibility bundle did not load", file: file, line: line)
    }

    /// Where VoiceOver stops under `node`: an element is one stop, and what is inside it is not read.
    static func stops(in node: SKNode) -> [SKNode] {
        if node.accessibilityElementsHidden { return [] }
        if node.isAccessibilityElement { return [node] }
        return node.children.flatMap(stops)
    }
}
#endif

#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// The trays slide in without moving the list beside them (owner 2026-12-06: in the Players window
/// "the list of names is briefly pushed off to the left, then snaps back"). Measured in the VM
/// (MacTrayShiftUITests samples every tray's list through its opening): beside AppKit's animated
/// `.inspector` a SwiftUI `List` kept its old width while its centre moved, so it slid left by
/// half the tray and jumped back. Every Mac tray is now a MacTray (SwiftUI lays out the list and
/// the tray; the list keeps its leading edge). The unit-test host never presents an inspector (an
/// NSHostingController window in it never opened one), so the views are read here and the motion
/// is the UI test's.
final class MacTrayShiftTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("BABOnline")

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func swiftFiles() throws -> [URL] {
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: nil))
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// Each tray, its file and its call: every one checked in MacTrayShiftUITests.
    static let trays: [String: String] = [
        "PlayersWindow+macOS.swift": ".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)",
        "LeaderboardTable+macOS.swift": ".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)",
        "AdminPlayersTable+macOS.swift": ".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)",
        "MainRoomView.swift": ".macTray(isPresented: inspectorShown, width: MacTrayRules.chatWidth)",
        "MacChatInspector.swift": ".macTray(isPresented: Binding(get: { !closed }, set: { closed = !$0 }), width: MacTrayRules.chatWidth)",
    ]

    func testEveryTrayIsAMacTrayAndNoneIsAnInspector() throws {
        var found: Set<String> = []
        for url in try swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            let name = url.lastPathComponent
            XCTAssertFalse(text.contains(".inspector(isPresented:"), "\(name): an `.inspector` slides a List beside it left as it opens")
            if text.contains(".macTray(isPresented:") { found.insert(name) }
        }
        XCTAssertEqual(found, Set(Self.trays.keys), "the trays checked here and in MacTrayShiftUITests")
        for (file, call) in Self.trays {
            let url = try XCTUnwrap(try swiftFiles().first { $0.lastPathComponent == file })
            XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains(call), "\(file): \(call)")
        }
    }

    /// The tray: the content and, while presented, a divider and the tray sliding in from the
    /// trailing edge, clipped to the window.
    func testTheTrayIsTheContentThenADividerAndTheTray() throws {
        let tray = try source("Views/Components/MacTray+macOS.swift")
        for piece in ["HStack(spacing: 0)", "if isPresented", "Divider()", ".frame(width: width)",
                      ".transition(.move(edge: .trailing))", ".clipped()",
                      ".animation(MacTrayRules.animation(reduceMotion: reduceMotion), value: isPresented)"] {
            XCTAssertTrue(tray.contains(piece), piece)
        }
        // the Players window keeps its title, toolbar search field and toggle, with no NavigationStack
        let players = try source("Views/MainRoom/PlayersWindow+macOS.swift")
        for piece in [".searchable(text: text, placement: .toolbar", ".navigationTitle(PlayersWindowRules.title)",
                      "MacProfileInspectorToggle(isPresented: $showsProfile)", "List(selection: $selection)"] {
            XCTAssertTrue(players.contains(piece), piece)
        }
        XCTAssertFalse(players.contains("NavigationStack {"))
    }

    /// The slide is the system inspector's pace, and none with Reduce Motion; the widths are the
    /// inspectors' ideals.
    func testTheTraySlidesAndRespectsReduceMotion() {
        XCTAssertEqual(MacTrayRules.duration, 0.25)
        XCTAssertNotNil(MacTrayRules.animation(reduceMotion: false))
        XCTAssertNil(MacTrayRules.animation(reduceMotion: true))
        XCTAssertEqual(MacTrayRules.chatWidth, 300, "the chat inspector's ideal width")
        XCTAssertEqual(MacProfileLayout.inspectorIdeal, 320)
        XCTAssertEqual(PlayersWindowRules.defaultSize.width, 520 + MacProfileLayout.inspectorIdeal)
    }
}
#endif

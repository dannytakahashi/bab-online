#if os(macOS)
import XCTest

/// The trays (a window's trailing `.inspector`) slide in without moving the list beside them
/// (owner 2026-12-06: in the Players window "the list of names is briefly pushed off to the left,
/// then snaps back"). Measured in the VM (MacTrayShiftUITests, which samples every tray's list
/// through its opening): an `.inspector` inside a NavigationStack slides the stack's content
/// left at its old width while the tray comes in, then snaps it narrower; on the window's root
/// (the Stats window's Leaderboard, the Admin window's Players, the main room and lobby chats)
/// the list keeps its leading edge and only narrows. The unit-test host never presents an
/// inspector (an NSHostingController window in it never opened one), so this reads the views:
/// no Mac view that hosts a tray wraps it in a NavigationStack.
final class MacTrayShiftTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("BABOnline")

    private func swiftFiles() throws -> [URL] {
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: nil))
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// The Mac's trays, file by file: every one found, so a new tray is checked too.
    static let trays: Set<String> = ["PlayersWindow+macOS.swift", "LeaderboardTable+macOS.swift", "AdminPlayersTable+macOS.swift",
                                     "MainRoomView.swift", "MacChatInspector.swift"]

    func testNoTrayIsInsideANavigationStack() throws {
        var found: Set<String> = []
        for url in try swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains(".inspector(isPresented:") else { continue }
            found.insert(url.lastPathComponent)
            // the Mac half of the file: iOS code never presents an inspector
            XCTAssertFalse(text.contains("NavigationStack {") || text.contains("NavigationStack(path:"),
                           "\(url.lastPathComponent): a tray inside a NavigationStack slides the list left while it opens")
        }
        XCTAssertEqual(found, Self.trays, "the trays checked here and in MacTrayShiftUITests")
    }

    /// The screens with a chat tray are hosted without a NavigationStack on the Mac either.
    func testTheMacScreenHostHasNoNavigationStack() throws {
        let host = try String(contentsOf: Self.root.appendingPathComponent("Views/Components/VerticalBarHost+macOS.swift"), encoding: .utf8)
        XCTAssertFalse(host.contains("NavigationStack"))
    }

    /// The Players window shows its list on the window's root (it had a NavigationStack until
    /// 2026-12-06), and keeps its search field, title and toggle.
    func testThePlayersWindowsTrayIsOnTheWindowsRoot() throws {
        let text = try String(contentsOf: Self.root.appendingPathComponent("Views/MainRoom/PlayersWindow+macOS.swift"), encoding: .utf8)
        let body = try XCTUnwrap(text.components(separatedBy: "var body: some View {").dropFirst().first)
        let start = body.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        XCTAssertEqual(start.first, "list", "the list is the body's root")
        for piece in [".searchable(text: text, placement: .toolbar", ".navigationTitle(PlayersWindowRules.title)",
                      ".inspector(isPresented: $showsProfile)", "MacProfileInspectorToggle(isPresented: $showsProfile)"] {
            XCTAssertTrue(text.contains(piece), piece)
        }
    }
}
#endif

#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// The trays slide in without moving the list beside them (owner 2026-12-06: in the Players window
/// "the list of names is briefly pushed off to the left, then snaps back"). Measured in the VM
/// (MacTrayShiftUITests samples every tray's list through its opening): beside AppKit's animated
/// `.inspector` a SwiftUI `List` kept its old width while its centre moved, so it slid left by
/// half the tray and jumped back; a `Table` or a `Form` beside it narrows in place. So a window
/// whose content is a `List` (the Players window, the main room's game list) has a MacTray, and
/// `.inspector` stays only beside Tables and Forms. The unit-test host never presents an
/// inspector (an NSHostingController window in it never opened one), so the views are read here
/// and the motion is the UI test's.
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

    /// Every `.inspector` left is beside a Table (the Leaderboard, the Admin window's Players) or
    /// a lobby's Form (the lobbies' chat, `macChatInspector`); a new one fails here until it is
    /// checked in MacTrayShiftUITests and listed.
    static let systemInspectors: [String: String] = [
        "LeaderboardTable+macOS.swift": "Table(",
        "AdminPlayersTable+macOS.swift": "Table(",
        "MacChatInspector.swift": "",
    ]

    func testEveryInspectorIsBesideATableOrAForm() throws {
        var found: Set<String> = []
        for url in try swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains(".inspector(isPresented:") else { continue }
            let name = url.lastPathComponent
            found.insert(name)
            XCTAssertFalse(text.contains("List(selection:") || text.contains(" List {"), "\(name): a List beside `.inspector` slides left as it opens")
            if let table = Self.systemInspectors[name], !table.isEmpty {
                XCTAssertTrue(text.contains(table), "\(name): its content is a Table")
            }
        }
        XCTAssertEqual(found, Set(Self.systemInspectors.keys))
        // the lobbies' chat inspector sits beside the lobbies' Forms
        for lobby in ["Views/GameLobby/GameLobbyView.swift", "Views/Tournament/TournamentLobbyView.swift"] {
            XCTAssertTrue(try source(lobby).contains(".macChatInspector("), lobby)
        }
        XCTAssertTrue(try source("Views/GameLobby/GameLobbyForm+macOS.swift").contains(".formStyle(.grouped)"))
    }

    /// The two List windows: the Players window's profile and the main room's chat are MacTrays.
    func testTheListWindowsHaveATray() throws {
        let players = try source("Views/MainRoom/PlayersWindow+macOS.swift")
        XCTAssertTrue(players.contains(".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)"))
        XCTAssertTrue(players.contains("List(selection: $selection)"))
        let room = try source("Views/MainRoom/MainRoomView.swift")
        XCTAssertTrue(room.contains(".macTray(isPresented: inspectorShown, width: MacTrayRules.mainRoomChatWidth)"))
        XCTAssertTrue(try source("Views/MainRoom/MacLobbyList+macOS.swift").contains("List(selection: $selection)"))
        // the Players window keeps its title, toolbar search field and toggle
        for piece in [".searchable(text: text, placement: .toolbar", ".navigationTitle(PlayersWindowRules.title)",
                      "MacProfileInspectorToggle(isPresented: $showsProfile)"] {
            XCTAssertTrue(players.contains(piece), piece)
        }
    }

    /// The slide is the system inspector's pace, and none with Reduce Motion.
    func testTheTraySlidesAndRespectsReduceMotion() {
        XCTAssertEqual(MacTrayRules.duration, 0.25)
        XCTAssertNotNil(MacTrayRules.animation(reduceMotion: false))
        XCTAssertNil(MacTrayRules.animation(reduceMotion: true))
        XCTAssertEqual(MacTrayRules.mainRoomChatWidth, 300, "the chat inspector's ideal width")
        XCTAssertEqual(MacProfileLayout.inspectorIdeal, 320)
        // the Players window's default still fits the list's 520 beside the tray
        XCTAssertEqual(PlayersWindowRules.defaultSize.width, 520 + MacProfileLayout.inspectorIdeal)
    }
}
#endif

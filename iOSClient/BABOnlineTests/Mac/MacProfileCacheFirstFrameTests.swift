#if os(macOS)
import XCTest
import SwiftUI
@testable import BAB_Online

/// The Players window's profile inspector (the tray that slides in from the right) shows a
/// profile seen before on its FIRST frame (owner 2026-12-06: "they should feel instant"), not the
/// spinner. The inspector is laid out once in an offscreen window and drawn into a bitmap with no
/// answer delivered: whatever it shows then came from the cache (ImageRenderer cannot draw the
/// Mac's Form: every state rendered the same placeholder).
@MainActor
final class MacProfileCacheFirstFrameTests: XCTestCase {
    private func reply(_ name: String, games: Int) -> [String: Any] {
        ["success": true, "scope": StatsScope.standard.rawValue,
         "profile": ["username": name, "profilePic": 5,
                     "stats": ["gamesPlayed": games, "wins": games / 2, "losses": games - games / 2, "totalPoints": games * 210]] as [String: Any]]
    }

    /// A ProfileState that answered kim's profile with `games` games (nil: never asked).
    private func profiles(games: Int?) -> (ProfileState, sent: () -> [String]) {
        let s = ProfileState()
        var sent: [String] = []
        s.sendPlayer = { sent.append("\($0):\($1.rawValue)") }
        if let games {
            s.prefetch(["kim"], scope: .standard)  // the games the inspector opens on
            s.applyPlayer(response: reply("kim", games: games))
        }
        return (s, { sent })
    }

    /// No saved choice, whatever this machine's own defaults hold.
    private let defaults = UserDefaults(suiteName: "first-frame-\(UUID().uuidString)")!

    private func firstFrame(_ s: ProfileState) throws -> Data {
        let view = MacProfileInspector(subject: .player("kim"), entry: .playersWindow)
            .environmentObject(s)
            .environmentObject(SafetyState())
            .environmentObject(AuthState())
            .environmentObject(LeaderboardState(send: { _ in }, defaults: defaults))
            .environmentObject(RecordsState())
            .frame(width: MacProfileLayout.inspectorIdeal, height: 640)
            .environment(\.colorScheme, .dark)
        let rect = NSRect(x: -4000, y: -4000, width: MacProfileLayout.inspectorIdeal, height: 640)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        let host = NSHostingView(rootView: view)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testTheInspectorShowsTheCachedProfileOnItsFirstFrame() throws {
        let (empty, _) = profiles(games: nil)
        let (cached, sent) = profiles(games: 42)
        let (other, _) = profiles(games: 97)

        let spinner = try firstFrame(empty)
        let page = try firstFrame(cached)
        XCTAssertNotEqual(page, spinner, "a profile seen before is not the spinner on its first frame")
        XCTAssertNotEqual(page, try firstFrame(other), "the first frame draws the cached numbers themselves")
        XCTAssertEqual(page, try firstFrame(cached), "the same cached answer draws the same first frame")
        // no answer came after the prefetch's: the page drawn is the cache's (a check may be on its way)
        XCTAssertEqual(sent().first, "kim:\(StatsScope.standard.rawValue)")
        XCTAssertEqual(cached.cached("kim")?.stats[.standard]?.gamesPlayed, 42)

        // what that frame is built from
        let preview = try XCTUnwrap(cached.preview("kim"))
        XCTAssertEqual(preview.loads[.standard]?.stats?.gamesPlayed, 42)
        XCTAssertEqual(preview.loads[.standard]?.isLoading, false)
        XCTAssertNil(empty.preview("kim"))
    }
}
#endif

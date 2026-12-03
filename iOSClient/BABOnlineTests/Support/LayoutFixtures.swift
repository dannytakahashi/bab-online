import XCTest
@testable import BAB_Online

// Layout fixtures that suites running on every platform share with the iOS-only suites that
// first defined them (PolishTests, SceneLayoutTests, SeatRowTests, SeatExtrasTests), moved here
// unchanged so those shared suites build without them.

@MainActor
enum PolishLayoutFixtures {
    /// The devices the polish pass checks, with their measured (or the device's) insets and chrome.
    static let devices: [(String, CGSize, TableInsets)] = [
        ("iPhone 17e", CGSize(width: 390, height: 844), TableLayoutTests.insets(47, 0, 34, 0)),
        ("iPhone SE size",CGSize(width: 375, height: 667), TableLayoutTests.insets(20, 0, 0, 0)),
        ("iPhone Pro Max", CGSize(width: 440, height: 956), TableLayoutTests.insets(62, 0, 34, 0)),
        ("iPad 13 portrait", CGSize(width: 1032, height: 1376), TableLayoutTests.insets(24, 0, 20, 0)),
        ("iPad 13 landscape", CGSize(width: 1376, height: 1032), TableLayoutTests.insets(24, 0, 20, 0)),
        ("Duo closed", CGSize(width: 466, height: 678), TableLayoutTests.insets(0, 0, 34, 84)),
        ("Duo open", CGSize(width: 669, height: 951), TableLayoutTests.insets(24, 0, 20, 0)),
        ("Duo open landscape", CGSize(width: 951, height: 669), TableLayoutTests.insets(0, 59, 21, 59)),
        ("Duo open landscape, log docked", CGSize(width: 546, height: 669), TableLayoutTests.insets(0, 0, 34, 0)),
    ]

    static func chrome(_ ins: TableInsets, bottomBar: CGFloat = 0, topBar: CGFloat = 75.5) -> TableChrome {
        TableChrome(safeArea: ins, topBar: topBar, cornerButton: CGSize(width: 80, height: 50.5), bottomBar: bottomBar)
    }
}

@MainActor
enum SceneLayoutFixtures {
    static var configs: [(CGSize, TableChrome)] {
        var out: [(CGSize, TableChrome)] = []
        for (size, ins) in TableLayoutTests.listedSizes {
            for topBar in [CGFloat(70), 84] { out.append((size, TableLayoutTests.chrome(ins, topBar: topBar))) }
        }
        return out + measured
    }

    /// The chrome measured in fixture mode (docs/ios-table-store.md table): the closed Duo and the iPad Air.
    static let measured: [(CGSize, TableChrome)] = [
        (CGSize(width: 466, height: 678), TableLayoutTests.chrome(TableLayoutTests.insets(0, 0, 34, 84), topBar: 75.333,
                                                                 corner: CGSize(width: 79.667, height: 50.333))),
        (CGSize(width: 820, height: 1180), TableLayoutTests.chrome(TableLayoutTests.insets(32, 0, 20, 0), topBar: 75.5,
                                                                  corner: CGSize(width: 80, height: 50.5))),
        (CGSize(width: 1180, height: 820), TableLayoutTests.chrome(TableLayoutTests.insets(32, 0, 20, 0), topBar: 75.5,
                                                                  corner: CGSize(width: 80, height: 50.5))),
    ]
}

@MainActor
enum SeatRowFixtures {
    typealias Mode = TableLayout.SeatRow.Mode

    /// (name, size, chrome, the form the row takes)
    static let devices: [(String, CGSize, TableChrome, Mode)] = {
        let ch = PolishLayoutFixtures.chrome
        let i = TableLayoutTests.insets
        return [
            ("iPhone SE size", CGSize(width: 375, height: 667), ch(i(20, 0, 0, 0), 0, 75.5), .compact),
            ("iPhone 17e", CGSize(width: 390, height: 844), ch(i(47, 0, 34, 0), 0, 75.5), .compact),
            ("iPhone Pro Max", CGSize(width: 440, height: 956), ch(i(62, 0, 34, 0), 0, 75.5), .compact),
            ("iPad 13 portrait", CGSize(width: 1032, height: 1376), ch(i(24, 0, 20, 0), 0, 75.5), .row),
            ("iPad 13 landscape", CGSize(width: 1376, height: 1032), ch(i(24, 0, 20, 0), 0, 75.5), .row),
            ("Duo closed (measured)", SceneLayoutFixtures.measured[0].0, SceneLayoutFixtures.measured[0].1, .compact),
            ("Duo open", CGSize(width: 669, height: 951), ch(i(24, 0, 20, 0), 0, 75.5), .row),
            ("Duo open landscape", CGSize(width: 951, height: 669), ch(i(0, 59, 21, 59), 0, 75.5), .row),
            ("Duo open landscape, log docked", CGSize(width: 546, height: 669), ch(i(0, 0, 34, 0), 0, 75.5), .row),
            ("Duo book, table page", CGSize(width: 455.5, height: 669), ch(i(0, 0, 34, 0), 0, 75.5), .compact),
            ("Duo book, other landscape", CGSize(width: 455.5, height: 669), ch(i(0, 84, 34, 0), 0, 75.5), .compact),
            ("iPad Slide Over, short", CGSize(width: 320, height: 700), ch(.zero, 0, 70), .narrow),
        ]
    }()

    static var configs: [(String, TableLayout)] {
        var out: [(String, TableLayout)] = []
        for (name, size, chrome, _) in devices {
            out.append((name, TableLayout(size: size, chrome: chrome)))
            // a lazy owner's pill (Spectating / Exit) raises my seat, and my chat bubble with it
            for bottomBar in [CGFloat(44), 45, 50] {
                var lazy = chrome
                lazy.bottomBar = bottomBar
                out.append(("\(name) bottomBar \(bottomBar)", TableLayout(size: size, chrome: lazy)))
            }
        }
        for (device, size, ins) in PolishLayoutFixtures.devices {
            for topBar in [CGFloat(70), 75.5, 84] {
                for bottomBar in [CGFloat(0), 45] {   // a lazy seat's pill
                    out.append(("\(device) topBar \(topBar) bottomBar \(bottomBar)",
                                TableLayout(size: size, chrome: PolishLayoutFixtures.chrome(ins, bottomBar: bottomBar, topBar: topBar))))
                }
            }
        }
        for (size, ins) in TableLayoutTests.listedSizes {
            for topBar in [CGFloat(70), 84] {
                for bottomBar in [CGFloat(0), 45] {
                    out.append(("\(size) \(ins) topBar \(topBar) bottomBar \(bottomBar)",
                                TableLayout(size: size, chrome: TableLayoutTests.chrome(ins, topBar: topBar, bottomBar: bottomBar))))
                }
            }
        }
        for (size, chrome) in SceneLayoutFixtures.measured { out.append(("measured \(size)", TableLayout(size: size, chrome: chrome))) }
        for (fold, size, ins, topBar) in TableLayoutTests.reachableFolds {
            out.append(("\(size) fold \(fold) topBar \(topBar)", TableLayout(size: size, chrome: TableLayoutTests.chrome(ins, topBar: topBar, fold: fold))))
        }
        return out
    }
}

@MainActor
enum SeatExtrasFixtures {
    /// (name, size, chrome, the fan scale seated, spectating; nil: no room for every seat's fan at any scale).
    static let devices: [(String, CGSize, TableChrome, CGFloat?, CGFloat?)] = {
        let ch = PolishLayoutFixtures.chrome
        let i = TableLayoutTests.insets
        return [
            ("iPhone SE size", CGSize(width: 375, height: 667), ch(i(20, 0, 0, 0), 0, 75.5), 0.62, 0.62),
            ("iPhone 17e", CGSize(width: 390, height: 844), ch(i(47, 0, 34, 0), 0, 75.5), 0.62, 0.62),
            // measured in fixture mode (the [Layout] line, Xcode 27.2 simulators, 2026-11-16): the
            // score bar 70.7 mid-trick / 80.3 bidding, Exit and the log 67.7 x 50.3, a spectator's
            // pill 42.3. With the pill the side seats rise to the corner buttons' level, so their
            // fans sit beside the avatar on the table's side (before: no fans on a 390 pt phone)
            ("iPhone 17e / 16e / 14 (measured)", CGSize(width: 390, height: 844),
             TableChrome(safeArea: i(47, 0, 34, 0), topBar: 70.667, cornerButton: CGSize(width: 67.667, height: 50.333)), 0.62, 0.62),
            ("iPhone 17e bidding (measured)", CGSize(width: 390, height: 844),
             TableChrome(safeArea: i(47, 0, 34, 0), topBar: 80.333, cornerButton: CGSize(width: 67.667, height: 50.333)), 0.62, 0.62),
            ("iPhone 17e with the spectator's pill (measured)", CGSize(width: 390, height: 844),
             TableChrome(safeArea: i(47, 0, 34, 0), topBar: 70.667, cornerButton: CGSize(width: 67.667, height: 50.333), bottomBar: 42.333), 0.62, 0.62),
            ("iPhone 17e bidding with the pill (measured)", CGSize(width: 390, height: 844),
             TableChrome(safeArea: i(47, 0, 34, 0), topBar: 80.333, cornerButton: CGSize(width: 67.667, height: 50.333), bottomBar: 42.333), 0.62, 0.62),
            // the SE (2x): the side seats always sit level with the corner buttons (before: no fans)
            ("iPhone SE (measured)", CGSize(width: 375, height: 667),
             TableChrome(safeArea: i(20, 0, 0, 0), topBar: 71, cornerButton: CGSize(width: 68, height: 50.5)), 0.62, 0.62),
            ("iPhone SE bidding (measured)", CGSize(width: 375, height: 667),
             TableChrome(safeArea: i(20, 0, 0, 0), topBar: 81, cornerButton: CGSize(width: 68, height: 50.5)), 0.62, 0.62),
            ("iPhone SE with the spectator's pill (measured)", CGSize(width: 375, height: 667),
             TableChrome(safeArea: i(20, 0, 0, 0), topBar: 71, cornerButton: CGSize(width: 68, height: 50.5), bottomBar: 42.5), 0.62, 0.62),
            ("iPhone 17 Pro", CGSize(width: 402, height: 874), ch(i(62, 0, 34, 0), 0, 75.5), 0.62, 0.62),
            ("iPhone Pro Max", CGSize(width: 440, height: 956), ch(i(62, 0, 34, 0), 0, 75.5), 0.62, 0.62),
            ("iPad 13 portrait", CGSize(width: 1032, height: 1376), ch(i(24, 0, 20, 0), 0, 75.5), 1.3, 1),
            ("iPad 13 landscape", CGSize(width: 1376, height: 1032), ch(i(24, 0, 20, 0), 0, 75.5), 1.3, 1),
            ("iPad Air 11 portrait (measured)", SceneLayoutFixtures.measured[1].0, SceneLayoutFixtures.measured[1].1, 1, 1),
            ("iPad Air 11 landscape (measured)", SceneLayoutFixtures.measured[2].0, SceneLayoutFixtures.measured[2].1, 1.3, 1),
            ("Duo closed (measured)", SceneLayoutFixtures.measured[0].0, SceneLayoutFixtures.measured[0].1, 0.62, 0.62),
            // the closed Duo as the app runs today (iOS 27.1+, live probe 2026-11-16): Leave and the
            // log in the vertical bar, so no corner buttons and a 70 pt score bar; the seats sit
            // higher and the top seat's beside-the-avatar spot touches the left seat's only one
            ("Duo closed, vertical bar (probed)", CGSize(width: 466, height: 678), TableChrome(safeArea: i(0, 0, 34, 84), topBar: 70), 0.62, 0.62),
            ("Duo open, corner buttons", CGSize(width: 669, height: 951),
             TableChrome(safeArea: i(82, 0, 34, 0), topBar: 75.5, cornerButton: CGSize(width: 80, height: 50.5)), 1.3, 1),
            ("Duo open landscape, vertical bar", CGSize(width: 951, height: 669), TableChrome(safeArea: i(0, 0, 34, 84), topBar: 70), 1.3, 1),
            ("Duo open landscape, log docked, vertical bar", CGSize(width: 546, height: 669), TableChrome(safeArea: i(0, 0, 34, 0), topBar: 70), 1, 1),
            ("Duo open", CGSize(width: 669, height: 951), TableChrome(safeArea: i(82, 0, 34, 0), topBar: 75.5), 1.3, 1),
            ("Duo open landscape", CGSize(width: 951, height: 669), TableChrome(safeArea: i(0, 0, 34, 84), topBar: 75.5), 1.3, 1),
            ("Duo open landscape, log docked", CGSize(width: 546, height: 669), TableChrome(safeArea: i(0, 0, 34, 0), topBar: 75.5), 1, 1),
        ]
    }()

    static let phone = (CGSize(width: 390, height: 844), PolishLayoutFixtures.chrome(TableLayoutTests.insets(47, 0, 34, 0), bottomBar: 0, topBar: 75.5))
}

#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import Carbon
@testable import BAB_Online

/// The Mac's main-room list (audit item 2, 2026-12-04; `MacLobbyList`): a system List whose
/// selection, arrow keys and Return / double click are AppKit's own. Real NSEvent mouse and key
/// events in an offscreen TestWindow (mouse events posted to the app's queue and dispatched by
/// `NSApp.sendEvent`, as AppKit delivers them, so `NSApp.currentEvent` is each click's; key events
/// sent to the window, which a test window never makes key). The rows are the app's rule rows
/// (`MainRoomRow`) with a name and the app's row button (`MacLobbyRowButton`).
@MainActor
final class MacLobbyListTests: XCTestCase {
    private var window: TestWindow!

    override func tearDown() {
        window?.hide()
        window = nil
        super.tearDown()
    }

    private final class Model: ObservableObject {
        @Published var rows: [MainRoomRow]
        @Published var selection: MainRoomRowID?
        @Published var canSend = true
        /// Every action sent (Return, a double click, a menu).
        var performed: [LobbyRowAction] = []
        /// When each went out (systemUptime).
        var performedAt: [TimeInterval] = []
        /// The rows' buttons' sends, by row id.
        var buttons: [String] = []
        var buttonAt: [TimeInterval] = []

        init(rows: [MainRoomRow]) { self.rows = rows }
    }

    private struct Harness: View {
        @ObservedObject var model: Model
        var body: some View {
            MacLobbyList(rows: model.rows, canSend: model.canSend, selection: $model.selection,
                         perform: { action in
                             model.performed.append(action)
                             model.performedAt.append(ProcessInfo.processInfo.systemUptime)
                         }) { row in
                HStack {
                    Text("Row \(row.id.raw)")
                    Spacer()
                    if let action = row.action {
                        MacLobbyRowButton(title: action.title) {
                            model.buttons.append(row.id.raw)
                            model.buttonAt.append(ProcessInfo.processInfo.systemUptime)
                        }
                    }
                }
                .frame(height: 40)
            }
            .frame(width: 500, height: 400)
        }
    }

    /// Three waiting lobbies (l1 open, l2 Full: no action, l3 open), a game in progress (g1) and a
    /// tournament (t1) in its lobby phase.
    private static func rows() -> [MainRoomRow] {
        [MainRoomRow(id: .lobby("l1"), action: .join(lobbyId: "l1"), members: nil),
         MainRoomRow(id: .lobby("l2"), action: nil, members: nil),
         MainRoomRow(id: .lobby("l3"), action: .rejoin(lobbyId: "l3"), members: nil),
         MainRoomRow(id: .game("g1"), action: .spectate(gameId: "g1"), members: nil),
         MainRoomRow(id: .tournament("t1"), action: .joinTournament(id: "t1"), members: nil)]
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Dispatches the queued events (as NSApp.run does) for `seconds`.
    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        }
    }

    private func show(_ model: Model) -> NSView {
        window = TestWindow(size: CGSize(width: 500, height: 400))
        let host = window.host(Harness(model: model))
        window.show()
        window.layout()
        spin(0.3)
        return host
    }

    private func tables(_ v: NSView) -> [NSTableView] {
        ((v as? NSTableView).map { [$0] } ?? []) + v.subviews.flatMap(tables)
    }

    private func table(_ host: NSView) throws -> NSTableView {
        try XCTUnwrap(tables(host).first, "the List is an AppKit table")
    }

    /// The table rows that hold list rows (the harness's rows are 40 pt; a section heading is
    /// shorter), top to bottom.
    private func contentRows(_ table: NSTableView) -> [Int] {
        (0..<table.numberOfRows).filter { table.rect(ofRow: $0).height >= 40 }
    }

    /// A point in the window: list row `index` (of `contentRows`), at `x` from its leading edge
    /// (negative: from its trailing edge).
    private func point(_ index: Int, x: CGFloat, in host: NSView) throws -> CGPoint {
        let table = try table(host)
        let rows = contentRows(table)
        XCTAssertGreaterThan(rows.count, index)
        let rect = table.rect(ofRow: rows[index])
        let p = CGPoint(x: x >= 0 ? rect.minX + x : rect.maxX + x, y: rect.midY)
        return table.convert(p, to: nil)
    }

    /// One click run at `inWindow`: `count` clicks, counted 1, 2, ..., each down / up pair
    /// dispatched for 20 ms.
    private func clicks(_ count: Int, at inWindow: CGPoint) throws {
        for i in 0..<count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: i + 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(e, atStart: false)
                pump(0.02)
            }
        }
    }

    private func key(_ keyCode: UInt16, _ characters: String) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.window.windowNumber, context: nil,
                                                   characters: characters, charactersIgnoringModifiers: characters,
                                                   isARepeat: false, keyCode: keyCode))
            window.window.sendEvent(e)
        }
        pump(0.05)
    }

    private func down() throws { try key(UInt16(kVK_DownArrow), String(UnicodeScalar(NSDownArrowFunctionKey)!)) }
    private func up() throws { try key(UInt16(kVK_UpArrow), String(UnicodeScalar(NSUpArrowFunctionKey)!)) }
    private func returnKey() throws { try key(UInt16(kVK_Return), "\r") }

    /// The click's first responder: in the app's key window a click on the list makes it first
    /// responder; a test window is never key, so the test does it where the click did not.
    private func giveTheListTheKeys(_ host: NSView) throws {
        let table = try table(host)
        if window.window.firstResponder !== table { window.window.makeFirstResponder(table) }
        XCTAssertTrue(window.window.firstResponder === table)
    }

    /// Past the double-click interval.
    private func settle() { pump(max(0.6, NSEvent.doubleClickInterval + 0.2)) }

    private let nameX: CGFloat = 40
    private let buttonX: CGFloat = -40

    // MARK: - Selection: a click and the arrow keys

    func testAClickSelectsTheRowAndSendsNothing() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(1, at: try point(0, x: nameX, in: host))
        XCTAssertEqual(model.selection, .lobby("l1"), "a click selects at once")
        settle()
        XCTAssertEqual(model.performed, [], "a click only selects")
        XCTAssertEqual(model.buttons, [])
    }

    func testTheArrowKeysMoveTheSelection() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(1, at: try point(0, x: nameX, in: host))
        settle()
        try giveTheListTheKeys(host)
        try down()
        XCTAssertEqual(model.selection, .lobby("l2"))
        try down()
        XCTAssertEqual(model.selection, .lobby("l3"))
        try down()
        XCTAssertEqual(model.selection, .game("g1"), "past the In Progress heading")
        try up()
        XCTAssertEqual(model.selection, .lobby("l3"))
        XCTAssertEqual(model.performed, [], "moving sends nothing")
    }

    // MARK: - Return and the double click: the row's action, once, at once

    func testReturnRunsTheSelectedRowsAction() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(1, at: try point(0, x: nameX, in: host))
        settle()
        try giveTheListTheKeys(host)
        try returnKey()
        XCTAssertEqual(model.performed, [.join(lobbyId: "l1")], "Return joins")
        try down()
        try down()
        try down()
        try returnKey()
        XCTAssertEqual(model.performed, [.join(lobbyId: "l1"), .spectate(gameId: "g1")], "a game: Spectate")
        settle()
        XCTAssertEqual(model.performed.count, 2, "once each")
    }

    func testReturnOnAFullLobbyDoesNothing() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(1, at: try point(1, x: nameX, in: host))
        settle()
        XCTAssertEqual(model.selection, .lobby("l2"))
        try giveTheListTheKeys(host)
        try returnKey()
        settle()
        XCTAssertEqual(model.performed, [])
    }

    func testADoubleClickRunsTheRowsActionOnceAndAtOnce() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        let start = ProcessInfo.processInfo.systemUptime
        try clicks(2, at: try point(2, x: nameX, in: host))
        pump(0.05)
        XCTAssertEqual(model.performed, [.rejoin(lobbyId: "l3")], "the double click's second click rejoins")
        if let sent = model.performedAt.first {
            XCTAssertLessThan(sent - start, 0.25, "on the second click, never after a recognizer's wait")
        }
        settle()
        XCTAssertEqual(model.performed.count, 1, "once")
        XCTAssertEqual(model.buttons, [], "and never the row's button too")
        XCTAssertEqual(model.selection, .lobby("l3"))
    }

    func testATripleClickRunsTheRowsActionOnce() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(3, at: try point(0, x: nameX, in: host))
        settle()
        XCTAssertEqual(model.performed, [.join(lobbyId: "l1")])
    }

    func testNothingRunsWhileTheSessionWaits() throws {
        let model = Model(rows: Self.rows())
        model.canSend = false
        let host = show(model)
        try clicks(2, at: try point(0, x: nameX, in: host))
        settle()
        XCTAssertEqual(model.selection, .lobby("l1"), "the list still selects")
        try giveTheListTheKeys(host)
        try returnKey()
        try clicks(1, at: try point(0, x: buttonX, in: host))
        settle()
        XCTAssertEqual(model.performed, [], "no double click or Return send")
        XCTAssertEqual(model.buttons, [], "the button is disabled")
    }

    // MARK: - The row's own button: one click, at once, once per run

    func testAClickOnTheButtonSendsAtOnce() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        let start = ProcessInfo.processInfo.systemUptime
        try clicks(1, at: try point(0, x: buttonX, in: host))
        XCTAssertEqual(model.buttons, ["l1"], "Join on the click itself")
        if let sent = model.buttonAt.first { XCTAssertLessThan(sent - start, 0.25) }
        settle()
        XCTAssertEqual(model.buttons, ["l1"])
        XCTAssertEqual(model.performed, [], "never the row's double-click action too")
    }

    func testADoubleClickOnTheButtonSendsOnce() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(2, at: try point(0, x: buttonX, in: host))
        settle()
        XCTAssertEqual(model.buttons.count + model.performed.count, 1,
                       "one join (button \(model.buttons), list \(model.performed))")
        XCTAssertEqual(model.buttons, ["l1"], "the button's own first click")
    }

    // MARK: - The selection follows the list

    func testARowThatLeavesTheListIsNoLongerSelected() throws {
        let model = Model(rows: Self.rows())
        let host = show(model)
        try clicks(1, at: try point(3, x: nameX, in: host))
        settle()
        XCTAssertEqual(model.selection, .game("g1"))
        model.rows = Self.rows().filter { $0.id != .game("g1") }
        spin(0.2)
        XCTAssertNil(model.selection)
        model.selection = .lobby("l1")
        model.rows = Self.rows()
        spin(0.2)
        XCTAssertEqual(model.selection, .lobby("l1"), "a list update keeps a row still there")
    }

    // MARK: - The app's list

    /// The brightest pixel (0...1 luma) in the right `width` points of `row` of the list: a row
    /// button's title (white when enabled, dimmed when disabled). SwiftUI's bordered buttons in a
    /// List are neither NSButtons nor in an offscreen window's accessibility tree, so the
    /// enabled look is read off the picture.
    private func brightestTitle(inRow row: Int, width: CGFloat, of table: NSTableView, _ image: CGImage) -> Double {
        let root = window.rootView
        var r = root.convert(table.rect(ofRow: row), from: table)
        r = CGRect(x: r.maxX - width, y: r.minY, width: width, height: r.height)
        if !root.isFlipped { r.origin.y = root.bounds.height - r.maxY }
        let k = CGFloat(image.width) / root.bounds.width
        guard let crop = image.cropping(to: CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k)) else { return 0 }
        let rep = NSBitmapImageRep(cgImage: crop)
        var best = 0.0
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            best = max(best, 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent)
        } }
        return best
    }

    /// The main room's real list (`LobbyListView` with the `main-room-cards` rows and a
    /// tournament): an AppKit table with the rows' system buttons (Join, Rejoin, Spectate x2, the
    /// tournament's Join) and no Full button, a click selecting a row; its picture is written to
    /// `BAB_ROOM_LIST_SHEET` (else the temporary folder) for a look. The session gate is open
    /// (`SocketService.canSendMainRoomActions`), so the picture shows the buttons as a signed-in
    /// player sees them, enabled, the selected row's Join on the accent selection (review of
    /// audit item 2: a test process has no session, and the first picture showed every button
    /// dimmed); with the gate closed they are disabled.
    func testTheAppsListIsATableWithSystemButtons() throws {
        let socket = SocketService.shared
        let wasReady = socket.isSessionReady
        socket.isSessionReady = true
        defer { socket.isSessionReady = wasReady }
        XCTAssertTrue(socket.canSendMainRoomActions, "the gate open for the picture")
        func player(_ u: String) -> LobbyPlayer { LobbyPlayer(id: "sid-\(u)", username: u, pic: nil, isReady: false, isBot: false) }
        let mainRoom = MainRoomState()
        mainRoom.lobbies = [
            Lobby(id: "l1", name: "Friday night", players: [player("kim"), player("hal"), player("\u{1F916} Bot")], playerCount: 3),
            Lobby(id: "l2", name: "Ivy's table", players: [player("ivy"), player("jon"), player("ora"), player("max")], playerCount: 4),
            Lobby(id: "l3", name: "Regulars", players: [player("pat"), player("ned"), player("sam"), player("tia")], playerCount: 4),
        ]
        mainRoom.inProgressGames = [
            Lobby(id: "g1", name: "uma & wes vs vic & xan", players: [player("uma"), player("vic"), player("wes"), player("xan")],
                  playerCount: 4, isInProgress: true,
                  progress: GameProgress(currentHand: 5, team1Score: 120, team2Score: -85,
                                         team1Names: ["uma", "wes"], team2Names: ["vic", "xan"], spectatorCount: 2)),
            Lobby(id: "g2", name: "abe & cal vs bea & dot", players: [player("abe"), player("bea"), player("cal"), player("dot")],
                  playerCount: 4, isInProgress: true),
        ]
        mainRoom.tournaments = [TournamentSummary(id: "t1", name: "Sunday Cup", playerCount: 6, phase: "lobby", currentRound: 0,
                                                  totalRounds: 4, creatorUsername: "kim")]
        let auth = AuthState()
        auth.username = "ivy"
        window = TestWindow(size: CGSize(width: 640, height: 560))
        let host = window.host(LobbyListView()
            .environmentObject(mainRoom)
            .environmentObject(auth)
            .environmentObject(TournamentState())
            .background(Theme.background)
            .preferredColorScheme(.dark))
        window.show()
        window.layout()
        spin(0.4)
        let table = try table(host)
        XCTAssertEqual(contentRows(table).count, 6, "3 lobbies, 2 games, 1 tournament")
        func buttons(_ v: NSView) -> [NSButton] { ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons) }
        // SwiftUI's bordered buttons may or may not be NSButtons; the titles are read from what is there
        let titles = buttons(host).map(\.title).sorted()
        print("room list buttons: \(titles)")
        if !titles.isEmpty {
            XCTAssertEqual(titles, ["Join", "Join", "Rejoin", "Spectate", "Spectate"], "the rows' system buttons; Full has none")
            XCTAssertEqual(buttons(host).filter { !$0.isEnabled }.map(\.title), [], "the gate open: every row's button enabled")
        }
        try clicks(1, at: try point(0, x: nameX, in: host))
        settle()
        try giveTheListTheKeys(host)
        spin(0.2)
        let image = window.snapshot()
        // content rows (`contentRows`, past the section headers): 0, the selected "Friday night"'s
        // Join on the accent selection; 1, my held seat's Rejoin; 4, the second game's Spectate;
        // 5, the tournament's Join
        let inked = [0, 1, 4, 5].map { contentRows(table)[$0] }
        let openInk = inked.map { brightestTitle(inRow: $0, width: 90, of: table, image) }
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let env = ProcessInfo.processInfo.environment["BAB_ROOM_LIST_SHEET"]
        let url = URL(fileURLWithPath: env ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("mac-room-list.png"))
        try png.write(to: url)
        print("room list picture: \(url.path)")

        // the gate closed (signing in, a foreground probe): the same buttons, disabled, their
        // titles dimmed; the picture above, with the gate open, has them bright
        socket.isSessionReady = false
        spin(0.3)
        if !titles.isEmpty {
            XCTAssertEqual(buttons(host).filter(\.isEnabled).map(\.title), [], "the gate closed: every row's button disabled")
        }
        let closedInk = inked.map { brightestTitle(inRow: $0, width: 90, of: table, window.snapshot()) }
        print("room list button ink: open \(openInk) closed \(closedInk)")
        for (open, closed) in zip(openInk, closedInk) {
            XCTAssertGreaterThan(open, 0.8, "the gate open: an enabled button's title, near white")
            XCTAssertGreaterThan(open - closed, 0.15, "the gate open draws the buttons enabled, brighter than closed (\(open) vs \(closed))")
        }
    }

    /// The Mac's empty main room (owner 2026-12-04: "increase the size of the suits and message
    /// here a lot"): `LobbyListView` with no lobby, game or tournament is a ContentUnavailableView
    /// centred in the list's area (880 x 760: the 1180 x 820 window less the chat and the
    /// toolbar), the suits at ContentUnavailableView's image size, not iOS's .title row 60 pt from
    /// the top; the first lobby replaces it with the list. Its picture goes to
    /// `BAB_EMPTY_ROOM_SHEET` (else the temporary folder) for a look.
    func testTheEmptyRoomIsACentredContentUnavailableViewUntilALobbyArrives() throws {
        let mainRoom = MainRoomState()
        let auth = AuthState()
        auth.username = "ivy"
        let size = CGSize(width: 880, height: 760)
        window = TestWindow(size: size)
        let host = window.host(LobbyListView()
            .environmentObject(mainRoom)
            .environmentObject(auth)
            .environmentObject(TournamentState())
            .background(Theme.background)
            .preferredColorScheme(.dark))
        window.show()
        window.layout()
        spin(0.4)
        let image = window.snapshot()
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let env = ProcessInfo.processInfo.environment["BAB_EMPTY_ROOM_SHEET"]
        let url = URL(fileURLWithPath: env ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("mac-empty-room.png"))
        try png.write(to: url)
        print("empty room picture: \(url.path)")
        XCTAssertTrue(tables(host).isEmpty, "no list while the room is empty")

        // the heart (Theme.suitOnDark(.hearts), 0xff7b72): its box, in points
        let heart = try XCTUnwrap(Self.box(in: image, scale: window.scale) { r, g, b in r > 0.85 && g < 0.62 && b < 0.6 && r - g > 0.3 },
                                  "the red heart is drawn")
        print("empty room heart: \(heart)")
        XCTAssertGreaterThanOrEqual(heart.height, 46, "the suits big (56 pt boxes), not iOS's .title row (\(heart))")
        XCTAssertTrue((size.width * 0.35...size.width * 0.5).contains(heart.midX),
                      "the suits centred across the list, the heart second of four (\(heart))")
        XCTAssertGreaterThan(heart.minY, size.height * 0.25, "not stuck at the top (\(heart))")
        XCTAssertLessThan(heart.maxY, size.height * 0.6, "the image above the middle, its words and New Game under it")

        // the first lobby: the list, the empty view gone
        mainRoom.lobbies = [Lobby(id: "l1", name: "Friday night",
                                  players: [LobbyPlayer(id: "sid-kim", username: "kim", pic: nil, isReady: false, isBot: false)],
                                  playerCount: 1)]
        spin(0.4)
        XCTAssertEqual(contentRows(try table(host)).count, 1, "a lobby arrived: the list")
        XCTAssertNil(Self.box(in: window.snapshot(), scale: window.scale) { r, g, b in r > 0.85 && g < 0.62 && b < 0.6 && r - g > 0.3 },
                     "the suits gone with the empty view")
    }

    /// The box (in points) of the pixels of `image` that `match` takes (RGB, 0...1), nil for none.
    private static func box(in image: CGImage, scale: CGFloat, match: (Double, Double, Double) -> Bool) -> CGRect? {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            guard match(Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255) else { continue }
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= 0 else { return nil }
        // the context's rows run top down here (the buffer's first row is the image's top)
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    // MARK: - The click count (the button's one-send-per-run rule)

    /// "fixture.sentClick" (the UI test's probe): a key or no event reads "count=- lag=-"; a
    /// mouse-up reads its count, so a Game menu item whose action runs with the mouse-up that ended
    /// the menu's tracking reads "count=1 lag=<n>", which the UI test's `assertMenuSend` accepts
    /// beside "count=- lag=-" (review of audit item 2).
    #if DEBUG
    func testTheSentClickProbeReadsAMenusMouseUpAsOneClick() throws {
        XCTAssertEqual(UIFixture.sentClick(nil), "count=- lag=-")
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                                 isARepeat: false, keyCode: 36))
        XCTAssertEqual(UIFixture.sentClick(key), "count=- lag=-", "Return")
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        XCTAssertTrue(UIFixture.sentClick(up).hasPrefix("count=1 lag="), UIFixture.sentClick(up))
    }
    #endif

    func testTheClickCountIsTheMouseEventsAndOneOtherwise() throws {
        XCTAssertEqual(MacClickCount.of(nil), 1)
        for (type, n) in [(NSEvent.EventType.leftMouseUp, 2), (.leftMouseDown, 3), (.rightMouseUp, 1), (.leftMouseUp, 0)] {
            let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 0))
            XCTAssertEqual(MacClickCount.of(e), max(1, n), "\(type.rawValue) x\(n)")
        }
        // a key press (Space on a focused Join): clickCount would raise; counted as one click
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                                 isARepeat: false, keyCode: 49))
        XCTAssertEqual(MacClickCount.of(key), 1)
    }

    /// Only the mouse event being handled counts (review of PR 543): a press with no event of its
    /// own (VoiceOver, Voice Control) reads the last mouse-up AppKit dequeued, which may be a past
    /// double click's second click. Older than `maxAge`: counted 1, so that press sends.
    func testAStaleMouseEventCountsAsOneClick() throws {
        func up(_ n: Int, at t: TimeInterval) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: t,
                                             windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 0))
        }
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - 0.01), now: now), 2, "a click being handled: its count")
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - MacClickCount.maxAge), now: now), 2, "at the limit, still counted")
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - MacClickCount.maxAge - 0.05), now: now), 1, "older: a stale event")
        XCTAssertEqual(MacClickCount.of(try up(3, at: now - 30), now: now), 1)
        XCTAssertEqual(MacClickCount.of(try up(2, at: now + 0.2), now: now), 2, "stamped after now: handled now")
        // the clock: event times share ProcessInfo's (Carbon's event time is the same clock)
        XCTAssertEqual(GetCurrentEventTime(), ProcessInfo.processInfo.systemUptime, accuracy: 0.5)
    }
}
#endif

#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The Admin window's tables' columns (AdminTableColumns, 2026-12-04): a 20-character name (the
/// username limit) in full at the window's default size, every column user-resizable, each table's
/// ideals inside the default window's detail pane (no sideways scroll, a legacy scroller
/// included), each minimum wide enough for its header. The hosted checks lay out the real tables
/// offscreen and read their NSTableViews.
@MainActor
final class MacAdminTableColumnsTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Twenty-character names as people pick them: mixed case, a digit, a space, _ - .
    static let names = ["AlexandraKowalczyk20", "Christopher Robinson", "Maximilian_Schneider",
                        "Bartholomew-Jenkins.", "Wolfgang Mozart 1756", "Guinevere Montgomery"]

    private func width(_ s: String, _ weight: NSFont.Weight) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: weight)]).width)
    }

    private func headerWidth(_ title: String) -> CGFloat {
        NSTableHeaderCell(textCell: title).cellSize.width
    }

    private let tables: [(name: String, columns: [AdminColumnWidth], titles: [String], sortable: [Bool])] = [
        ("Players", AdminTableColumns.players, ["Player", "Created", "Last Seen", "Games", "Bot Games", "Admin", "Merged"],
         Array(repeating: true, count: 7)),
        ("Reports", AdminTableColumns.reports, ["Date", "Reporter", "Reported", "Reason", "Status"], [true, true, true, false, true]),
        ("Admins", AdminTableColumns.admins, ["Admin", "Since"], [true, true]),
        ("Audit", AdminTableColumns.audit, ["Time", "Action", "Result", "Actor", "Target", "Detail"], Array(repeating: false, count: 6)),
    ]

    // MARK: The rules

    func testTheReferenceNamesAreAtTheLimit() {
        for n in Self.names { XCTAssertEqual(n.count, AdminTableColumns.usernameLimit, n) }
    }

    /// Every table opens at its ideals in the default window's detail pane, with a legacy
    /// scroller's width to spare. The control: the old 980 pt window could not hold Players.
    func testEachTablesIdealsFitTheDefaultWindow() {
        let pane = MacAuxWindowRules.adminDetailWidth
        XCTAssertEqual(pane, 880)
        for t in tables {
            XCTAssertTrue(AdminTableColumns.fits(t.columns, in: pane), "\(t.name): \(AdminTableColumns.idealWidth(t.columns)) in \(pane)")
        }
        XCTAssertFalse(AdminTableColumns.fits(AdminTableColumns.players, in: 980 - MacAuxWindowRules.adminSidebarIdeal),
                       "the control: the old default window")
        XCTAssertLessThanOrEqual(MacAuxWindowRules.adminMinSize.width, MacAuxWindowRules.adminDefaultSize.width)
    }

    /// A column dragged to its minimum still shows its header (and the sort arrow where it sorts).
    func testEveryMinimumHoldsItsHeaderAndEveryIdealItsMinimum() {
        for t in tables {
            XCTAssertEqual(t.columns.count, t.titles.count, t.name)
            for (i, c) in t.columns.enumerated() {
                XCTAssertLessThanOrEqual(c.min, c.ideal, "\(t.name) \(t.titles[i])")
                let need = headerWidth(t.titles[i]) + (t.sortable[i] ? 12 : 0)
                XCTAssertGreaterThanOrEqual(c.min, need, "\(t.name) \(t.titles[i])")
            }
        }
    }

    /// The name columns at their ideals hold a 20-character name in the weight their cells draw
    /// it in (Players and Reported medium, Players after the online dot and, like Admins, with
    /// " (you)" on the admin's own row; Reporter, Actor and Target regular). A name of 20 wide letters does not fit: that
    /// is the middle truncation and the tooltip's case.
    func testTwentyCharacterNamesFitTheirColumns() {
        for n in Self.names {
            XCTAssertLessThanOrEqual(AdminTableColumns.playerLead + width(n, .medium), AdminTableColumns.player.ideal, n)
            XCTAssertLessThanOrEqual(AdminTableColumns.playerLead + width(n + " (you)", .medium),
                                     AdminTableColumns.player.ideal, "\(n) (you): my own row in Players")
            XCTAssertLessThanOrEqual(width(n, .regular), AdminTableColumns.reporter.ideal, n)
            XCTAssertLessThanOrEqual(width(n, .medium), AdminTableColumns.reported.ideal, n)
            XCTAssertLessThanOrEqual(width(n + " (you)", .medium), AdminTableColumns.adminName.ideal, n)
            XCTAssertLessThanOrEqual(width(n, .regular), AdminTableColumns.auditActor.ideal, n)
            XCTAssertLessThanOrEqual(width(n, .regular), AdminTableColumns.auditTarget.ideal, n)
        }
        XCTAssertLessThanOrEqual(width("signOutEverywhere", .medium), AdminTableColumns.auditAction.ideal)
        XCTAssertGreaterThan(AdminTableColumns.playerLead + width(String(repeating: "W", count: 20), .medium),
                             AdminTableColumns.player.ideal, "the extreme still truncates (middle, with a tooltip)")
    }

    // MARK: The real tables

    private func tableView(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap { self.tableView(in: $0) }.first
    }

    /// `content` laid out in the default window's detail pane; its table.
    private func layOut<V: View>(_ content: V) -> (NSTableView, TestWindow)? {
        let w = TestWindow(size: CGSize(width: MacAuxWindowRules.adminDetailWidth, height: 600))
        w.host(content.frame(maxWidth: .infinity, maxHeight: .infinity))
        w.show()
        let deadline = Date().addingTimeInterval(5)
        var table: NSTableView?
        while table == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            w.layout()
            table = tableView(in: w.rootView)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        w.layout()
        return table.map { ($0, w) }
    }

    private func assertOpens(_ name: String, _ columns: [AdminColumnWidth], _ content: some View,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let (table, w) = layOut(content) else { return XCTFail("\(name): no table", file: file, line: line) }
        defer { w.hide() }
        XCTAssertEqual(table.tableColumns.count, columns.count, name, file: file, line: line)
        for (c, rule) in zip(table.tableColumns, columns) {
            XCTAssertGreaterThanOrEqual(c.width, rule.ideal - 0.5, "\(name) \(c.title): \(c.width)", file: file, line: line)
            XCTAssertEqual(c.minWidth, rule.min, accuracy: 0.5, "\(name) \(c.title)", file: file, line: line)
            XCTAssertTrue(c.resizingMask.contains(.userResizingMask), "\(name) \(c.title) can be dragged", file: file, line: line)
        }
        if let clip = table.enclosingScrollView?.contentView {
            XCTAssertLessThanOrEqual(table.frame.width, clip.bounds.width + 0.5,
                                     "\(name): no sideways scroll at the default size (\(table.frame.width) in \(clip.bounds.width))",
                                     file: file, line: line)
        }
    }

    func testTheTablesOpenAtTheirIdealsInTheDefaultWindow() {
        assertOpens("Players", AdminTableColumns.players, AdminPlayersTable(admin: AdminState(), showsProfile: .constant(false)))
        assertOpens("Reports", AdminTableColumns.reports, AdminReportsTable(admin: AdminState()))
        assertOpens("Admins", AdminTableColumns.admins, AdminAdminsTable(admin: AdminState()))
        assertOpens("Audit", AdminTableColumns.audit, AdminAuditTable(admin: AdminState()))
    }

    /// The name cells truncate in the middle and keep the whole name as a tooltip; each table takes
    /// its widths from the rules.
    func testTheNameCellsTruncateInTheMiddleWithATooltip() throws {
        let files: [(String, Int, Int)] = [("AdminPlayersTable+macOS.swift", 7, 1), ("AdminReportsTable+macOS.swift", 5, 2),
                                           ("AdminAdminsTable+macOS.swift", 2, 1), ("AdminAuditTable+macOS.swift", 6, 1)]
        for (file, columns, middles) in files {
            let s = try source("BABOnline/Views/Admin/\(file)")
            XCTAssertEqual(s.components(separatedBy: ".width(AdminTableColumns.").count - 1, columns, file)
            XCTAssertFalse(s.contains(".width(min:"), "\(file): widths come from AdminTableColumns")
            XCTAssertEqual(s.components(separatedBy: ".truncationMode(.middle)").count - 1, middles, file)
        }
        let players = try source("BABOnline/Views/Admin/AdminPlayersTable+macOS.swift")
        XCTAssertTrue(players.contains(".help(p.username)"))
        let audit = try source("BABOnline/Views/Admin/AdminAuditTable+macOS.swift")
        XCTAssertTrue(audit.contains("nameCell(e.actor)") && audit.contains("nameCell(e.target)") && audit.contains(".help(name)"))
        let admins = try source("BABOnline/Views/Admin/AdminAdminsTable+macOS.swift")
        XCTAssertTrue(admins.contains(".help(a.username)"))
        let window = try source("BABOnline/App/MacAuxWindows.swift")
        XCTAssertTrue(window.contains(".defaultSize(MacAuxWindowRules.adminDefaultSize)"))
    }
}
#endif

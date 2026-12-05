#if os(macOS)
import SwiftUI

/// The Admin window's tables' columns (2026-12-04, the long-names pass): a minimum and an ideal
/// width per column, so a name of up to 20 characters (the username limit, `AdminCopy.renameRules`)
/// shows in full at the window's default size and every column can still be dragged wider or
/// narrower by the user (a column with a range, no maximum, is user-resizable). Where a name still
/// does not fit (a column dragged narrow, a 20-character name of wide letters such as "WWW…"),
/// its cell truncates in the middle and keeps the whole name as its tooltip.
///
/// How a SwiftUI Table on macOS 26 lays these out (measured offscreen, `MacAdminTableColumnsTests`):
/// the `.inset` style, 10 pt at each edge and a 17 pt intercell spacing per column, uniform column
/// autoresizing; the columns open at their ideal widths, grow together when the table is wider
/// than their sum, and keep their ideals (the table scrolls sideways) when it is narrower. So the
/// ideals of each table, with that overhead and a legacy scroller's width, fit the detail pane of
/// the default window (`MacAuxWindowRules.adminDetailWidth`).
struct AdminColumnWidth: Equatable {
    let min: CGFloat
    let ideal: CGFloat
}

enum AdminTableColumns {
    /// The longest username (sign-up and rename: 2 to 20 characters).
    static let usernameLimit = 20

    // MARK: Players (Player, Created, Last Seen, Games, Bot Games, Admin, Merged)

    /// The online dot (7 pt) and its gap (6 pt) before the name.
    static let playerLead: CGFloat = 13
    /// The name in the medium weight after the dot, with " (you)" on the admin's own row, as the
    /// Admins table's ("Guinevere Montgomery (you)" is 182 pt, "AlexandraKowalczyk20" alone 144).
    static let player = AdminColumnWidth(min: 110, ideal: 196)
    /// "12/31/26".
    static let created = AdminColumnWidth(min: 60, ideal: 70)
    /// "11/30/26, 12:51 AM" (114 pt).
    static let lastSeen = AdminColumnWidth(min: 90, ideal: 120)
    /// The header and its sort arrow ("Games" 40 pt + 12).
    static let games = AdminColumnWidth(min: 54, ideal: 56)
    /// "Bot Games" 61 pt + 12.
    static let botGames = AdminColumnWidth(min: 74, ideal: 78)
    static let admin = AdminColumnWidth(min: 50, ideal: 54)
    /// What is left: "merged into kim", "renamed to …" (truncated at the tail, a tooltip).
    /// (Gave Player the 32 pt its " (you)" needs, so Players still fits the default pane.)
    static let merged = AdminColumnWidth(min: 90, ideal: 140)
    static let players = [player, created, lastSeen, games, botGames, admin, merged]

    // MARK: Reports (Date, Reporter, Reported, Reason, Status)

    static let reportDate = AdminColumnWidth(min: 90, ideal: 120)
    /// A 20-character name in the regular weight (140 pt).
    static let reporter = AdminColumnWidth(min: 80, ideal: 150)
    /// In the medium weight (144 pt).
    static let reported = AdminColumnWidth(min: 80, ideal: 156)
    static let reason = AdminColumnWidth(min: 100, ideal: 180)
    static let status = AdminColumnWidth(min: 60, ideal: 120)
    static let reports = [reportDate, reporter, reported, reason, status]

    // MARK: Admins (Admin, Since)

    /// The name and " (you)" in the medium weight.
    static let adminName = AdminColumnWidth(min: 140, ideal: 260)
    static let adminSince = AdminColumnWidth(min: 90, ideal: 120)
    static let admins = [adminName, adminSince]

    // MARK: Audit (Time, Action, Result, Actor, Target, Detail)

    /// "11/30/26, 12:51 AM" with monospaced digits (124 pt).
    static let auditTime = AdminColumnWidth(min: 110, ideal: 128)
    /// "signOutEverywhere" in the medium weight (121 pt).
    static let auditAction = AdminColumnWidth(min: 90, ideal: 126)
    /// The symbol and "forbidden".
    static let auditResult = AdminColumnWidth(min: 70, ideal: 88)
    static let auditActor = AdminColumnWidth(min: 80, ideal: 146)
    static let auditTarget = AdminColumnWidth(min: 80, ideal: 146)
    /// What is left (the whole detail is the cell's tooltip).
    static let auditDetail = AdminColumnWidth(min: 80, ideal: 100)
    static let audit = [auditTime, auditAction, auditResult, auditActor, auditTarget, auditDetail]

    // MARK: The table around the columns

    /// The Table's own width around `columns` columns: 10 pt at each edge and at most 17 pt of
    /// intercell spacing per column (measured: 46 pt for three columns, so this is an upper bound).
    static func overhead(columns: Int) -> CGFloat { 20 + 17 * CGFloat(columns) }

    /// A legacy vertical scroller (shown all the time, the default with a mouse) takes this much
    /// of the table's width; an overlay scroller none.
    static let scrollerAllowance: CGFloat = 16

    /// The width a table of `columns` needs to show every column at its ideal.
    static func idealWidth(_ columns: [AdminColumnWidth]) -> CGFloat {
        columns.reduce(0) { $0 + $1.ideal } + overhead(columns: columns.count)
    }

    /// Whether `columns` open at their ideals without a sideways scroll in a pane `width` wide,
    /// a legacy scroller included.
    static func fits(_ columns: [AdminColumnWidth], in width: CGFloat) -> Bool {
        idealWidth(columns) <= width - scrollerAllowance
    }
}

extension MacAuxWindowRules {
    /// The Admin window's size when it opens (it is never restored): wide enough for every table's
    /// columns at their ideals (`AdminTableColumns`), the Players table's beside its profile
    /// inspector at its ideal width too (review of the native profile, 2026-12-04: at 1060 pt the
    /// inspector pushed Admin and Merged off the window); 980 pt cut the Players names at 150 pt.
    static let adminDefaultSize = CGSize(width: 1060 + MacProfileLayout.inspectorIdeal, height: 720)
    /// The smallest Admin window (its content's minimum): narrower, the tables scroll sideways.
    static let adminMinSize = CGSize(width: 760, height: 520)
    /// The sidebar's widths (`navigationSplitViewColumnWidth`).
    static let adminSidebarMin: CGFloat = 160
    static let adminSidebarIdeal: CGFloat = 180
    static let adminSidebarMax: CGFloat = 240
    /// The narrowest a table is in the default window: the detail pane beside the sidebar, less
    /// the Players profile inspector when it is open (measured: 800 pt beside the 180 pt sidebar
    /// in a 980 pt window).
    static var adminDetailWidth: CGFloat { adminDefaultSize.width - adminSidebarIdeal - MacProfileLayout.inspectorIdeal }
}

extension TableColumn {
    /// The column at `w`'s minimum and ideal, with no maximum (so the user can drag it).
    func width(_ w: AdminColumnWidth) -> TableColumn<RowValue, Sort, Content, Label> {
        width(min: w.min, ideal: w.ideal)
    }
}
#endif

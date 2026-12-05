#if os(macOS)
import Foundation

/// The Mac Admin window's tables (AdminWindow+macOS, 2026-12-04; owner: the Players list
/// "doesn't seem native style?"): the pure rules behind them, so they can be unit-tested
/// (`MacAdminWindowTests`). iOS keeps its card lists and none of this.

// MARK: - Players: the column headers' sort

/// A Players column header's comparator. The Table's `sortOrder` holds one of these; the rows
/// themselves are still sorted by `AdminPlayerSort` (`AdminState.shownPlayers`), whose rules
/// stand: an empty value last in either direction, online players first under Last seen,
/// tombstones without game counts, ties by name.
struct AdminPlayerComparator: SortComparator, Hashable {
    var column: AdminPlayerColumn
    var order: SortOrder

    /// The header's comparator before it is clicked: the column's own first direction (the
    /// web's, `AdminPlayerColumn.defaultAscending`), so a first click on a header sorts it the
    /// way the sort menu's choice does (`AdminPlayerSort.choosing`).
    init(_ column: AdminPlayerColumn) {
        self.column = column
        order = column.defaultAscending ? .forward : .reverse
    }

    init(column: AdminPlayerColumn, order: SortOrder) {
        self.column = column
        self.order = order
    }

    var sort: AdminPlayerSort { AdminPlayerSort(column: column, ascending: order == .forward) }

    /// The order `AdminPlayerSort` gives the two rows.
    func compare(_ a: AdminPlayer, _ b: AdminPlayer) -> ComparisonResult {
        guard a.username != b.username else { return .orderedSame }
        return sort.sorted([a, b]).first?.username == a.username ? .orderedAscending : .orderedDescending
    }
}

enum AdminTableSort {
    /// The Table's `sortOrder` for the panel's sort.
    static func comparators(for sort: AdminPlayerSort) -> [AdminPlayerComparator] {
        [AdminPlayerComparator(column: sort.column, order: sort.ascending ? .forward : .reverse)]
    }

    /// The panel's sort after a header click: the Table puts the clicked column first (its
    /// order flipped when it was already the sorted one). Nothing there keeps the sort as it was.
    static func sort(from comparators: [AdminPlayerComparator], keeping current: AdminPlayerSort) -> AdminPlayerSort {
        comparators.first?.sort ?? current
    }
}

// MARK: - Players: a row's actions

/// One action in a Players row's context menu, in the iOS row menu's order and words
/// (AdminPlayersView.menuItems), with View Profile first for a live account.
enum AdminPlayerAction: Hashable {
    case viewProfile
    /// A merged or renamed name: show the account it points at.
    case show(String)
    /// A tombstone's delete (a held name: Free name…).
    case deleteName(held: Bool)
    case finishRename(from: String)
    case resetLink
    case rename
    case makeAdmin
    case divider
    case signOutEverywhere
    case removeAdmin
    case deleteAccount

    var title: String {
        switch self {
        case .viewProfile: return "View Profile"
        case .show(let kept): return "Show \(kept)"
        case .deleteName(let held): return held ? "Free name…" : "Delete…"
        case .finishRename: return "Finish rename"
        case .resetLink: return "Reset link"
        case .rename: return "Rename…"
        case .makeAdmin: return "Make admin…"
        case .divider: return ""
        case .signOutEverywhere: return "Sign out everywhere…"
        case .removeAdmin: return "Remove admin…"
        case .deleteAccount: return "Delete account…"
        }
    }

    var isDestructive: Bool {
        switch self {
        case .deleteName, .signOutEverywhere, .removeAdmin, .deleteAccount: return true
        default: return false
        }
    }
}

enum AdminPlayerMenu {
    /// The row's actions. A tombstone offers only what applies to it; the destructive ones come
    /// last, after a divider. Every one is off while a reset link is on its way (`enabled`).
    static func actions(for p: AdminPlayer) -> [AdminPlayerAction] {
        if let kept = p.mergedInto {
            return (p.isHeldName ? [] : [.show(kept)]) + [.deleteName(held: p.isHeldName)]
        }
        var out: [AdminPlayerAction] = [.viewProfile, .divider]
        if let from = p.renameUnfinished { out.append(.finishRename(from: from)) }
        out += [.resetLink, .rename]
        if !p.isAdmin { out.append(.makeAdmin) }
        out += [.divider, .signOutEverywhere]
        if p.isAdmin { out.append(.removeAdmin) }
        out.append(.deleteAccount)
        return out
    }

    /// A reset link on its way: nothing else may take the place of its sheet (iOS: the row's
    /// More menu is off meanwhile).
    static func enabled(makingLink: Bool) -> Bool { !makingLink }

    /// The profile inspector's subject for the selected row: a live account's profile; a merged,
    /// renamed or held name has none of its own; nothing selected, "No Selection".
    static func inspected(_ p: AdminPlayer?) -> MacProfileSubject {
        guard let p else { return .noSelection }
        return p.isTombstone ? .noProfile(tombstoneNoProfile) : .player(p.username)
    }

    static let tombstoneNoProfile = "A merged, renamed or held name has no profile of its own."

    /// A double click (or Return) on a row: the one obvious, harmless action. A live account opens
    /// its profile; a merged or renamed name shows the account it points at; a held name, none.
    static func primary(for p: AdminPlayer) -> AdminPlayerAction? {
        if let kept = p.mergedInto { return p.isHeldName ? nil : .show(kept) }
        return .viewProfile
    }
}

// MARK: - The window's subtitle

/// The section's row count under the window's title (`.navigationSubtitle`), in place of the
/// count line in the list. nil: nothing loaded yet (Merge has no count).
enum AdminWindowCopy {
    private static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    /// "13 accounts"; filtered "2 of 13 accounts"; a capped roster "13 of 333 accounts".
    static func players(shown: Int, roster: AdminRoster?, query: String) -> String? {
        guard let roster else { return nil }
        let all = roster.players.count
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(shown) of \(plural(all, "account"))"
        }
        return roster.isCapped ? "\(all) of \(plural(roster.total, "account"))" : plural(all, "account")
    }

    /// "2 open reports" (Open) or "3 reports" (All).
    static func reports(_ count: Int?, openOnly: Bool) -> String? {
        count.map { plural($0, openOnly ? "open report" : "report") }
    }

    static func admins(_ count: Int?) -> String? { count.map { plural($0, "admin") } }

    /// "60 entries"; "Newest 50 entries" while older ones can still be loaded.
    static func audit(_ count: Int?, hasMore: Bool) -> String? {
        count.map { n in
            let entries = "\(n) \(n == 1 ? "entry" : "entries")"
            return hasMore ? "Newest \(entries)" : entries
        }
    }

    /// An audit row's result as a symbol and a word (no coloured capsule).
    static func auditResult(_ result: String) -> (symbol: String, word: String) {
        switch result {
        case "ok": return ("checkmark.circle", "ok")
        case "forbidden": return ("xmark.octagon", "forbidden")
        default: return ("exclamationmark.triangle", result)
        }
    }

    /// A report's Status cell: Open, or who closed it, when and why (AdminCopy.reportResolution).
    static func reportStatus(_ r: AdminReport) -> String {
        r.isOpen ? "Open" : AdminCopy.reportResolution(r)
    }

    /// The audit row's target as an account to show in Players, or nil when it is none. The
    /// server's target is "the account (or report id) acted on" (server/admin/audit.js): a
    /// resolveReport logs the reported name, or the report's id when it has none or the action
    /// failed (`report.reported || id`, the catch's `value.id`), and an id would filter Players
    /// to "No Matches".
    static func auditAccount(_ e: AdminAuditEntry) -> String? {
        guard let target = e.target, !target.isEmpty else { return nil }
        if e.action == AdminAction.resolveReport.rawValue, isObjectId(target) { return nil }
        return target
    }

    /// A Mongo ObjectId's 24 hex digits (a report's id).
    static func isObjectId(_ s: String) -> Bool {
        s.count == 24 && s.allSatisfy { $0.isHexDigit }
    }
}

// MARK: - The window's subtitle, read once

extension AdminState {
    /// The shown section's row count under the window's title (AdminWindowCopy); nil for Merge
    /// or before a load. The window's `.navigationSubtitle` and its DEBUG probe both read it.
    var windowSubtitle: String? {
        switch tab {
        case .players: return AdminWindowCopy.players(shown: shownPlayers.count, roster: roster, query: playerFilter)
        case .reports: return AdminWindowCopy.reports(reports?.count, openOnly: reportFilter == .open)
        case .admins: return AdminWindowCopy.admins(admins?.count)
        case .audit: return AdminWindowCopy.audit(audit?.count, hasMore: auditHasMore)
        case .merge: return nil
        }
    }
}

// MARK: - Reports and Admins: the columns' sort keys

/// Reports sort on the loaded list (small and unpaged): non-optional keys for KeyPathComparator.
extension AdminReport {
    var sortDate: Date { createdAt ?? .distantPast }
    var sortReporter: String { reporter.lowercased() }
    var sortReported: String { reported.lowercased() }
    /// Open first when ascending, then resolved, then dismissed.
    var sortStatus: Int { isOpen ? 0 : (status == "resolved" ? 1 : 2) }
}

extension AdminRoleEntry {
    var sortName: String { username.lowercased() }
    var sortSince: Date { adminSince ?? .distantPast }
}
#endif

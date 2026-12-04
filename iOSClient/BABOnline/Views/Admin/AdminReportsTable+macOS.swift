#if os(macOS)
import SwiftUI

/// Reports on the Mac: a native Table (Date, Reporter, Reported, Reason, Status; sorted on the
/// loaded list, newest first) over the selected report's details, as Mail shows a message under
/// its list. The details hold the whole reason and context, Show in Players, and for an open
/// report the note and Resolve / Dismiss (the iOS card's ids). The note is never a field in a
/// table cell: a text field in a Mac table stops starting editing once the table has the
/// keyboard focus (AdminForm). Open / All is in the window's toolbar (AdminWindow+macOS).
struct AdminReportsTable: View {
    @ObservedObject var admin: AdminState
    @State private var selection: AdminReport.ID?
    @State private var notes: [String: String] = [:]
    @State private var sortOrder = [KeyPathComparator(\AdminReport.sortDate, order: .reverse)]

    private var rows: [AdminReport] { (admin.reports ?? []).sorted(using: sortOrder) }

    private var selected: AdminReport? {
        guard let id = selection else { return nil }
        return admin.reports?.first { $0.id == id }
    }

    var body: some View {
        VSplitView {
            table
                .frame(minHeight: 160, idealHeight: 260)
            details
                .frame(minHeight: 150, idealHeight: 240)
        }
        .onChange(of: admin.reports) { keepSelection() }
        .onChange(of: admin.reportFilter) { Task { await admin.loadReports() } }
        .onAppear { keepSelection() }
    }

    private var table: some View {
        // widths: AdminTableColumns (names in full at the default window's size, middle truncation
        // and a tooltip where one is still cut short)
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Date", value: \.sortDate) { r in
                Text(AdminDates.dateTime(r.createdAt))
                    .lineLimit(1)
                    .accessibilityIdentifier("admin.report.\(r.id)")
            }
            .width(AdminTableColumns.reportDate)
            TableColumn("Reporter", value: \.sortReporter) { r in
                Text(r.reporter + (r.reporterDeleted ? " (deleted)" : ""))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(r.reporter + (r.reporterDeleted ? " (deleted)" : ""))
            }
            .width(AdminTableColumns.reporter)
            TableColumn("Reported", value: \.sortReported) { r in
                Text(r.reported + (r.reportedDeleted ? " (account deleted)" : ""))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(r.reported + (r.reportedDeleted ? " (account deleted)" : ""))
            }
            .width(AdminTableColumns.reported)
            TableColumn("Reason") { r in
                Text(r.reason)
                    .lineLimit(1)
                    .help(r.context.isEmpty ? r.reason : "\(r.reason)\n\(r.context)")
            }
            .width(AdminTableColumns.reason)
            TableColumn("Status", value: \.sortStatus) { r in
                Text(AdminWindowCopy.reportStatus(r))
                    .foregroundStyle(r.isOpen ? .primary : .secondary)
                    .lineLimit(1)
                    .help(AdminWindowCopy.reportStatus(r))
                    .accessibilityIdentifier(r.isOpen ? "" : "admin.report.resolution.\(r.id)")
            }
            .width(AdminTableColumns.status)
        }
        .contextMenu(forSelectionType: AdminReport.ID.self) { ids in
            if let r = report(ids) {
                if r.isOpen {
                    Button("Resolve") { close(r, "resolved") }
                        .disabled(admin.closingReports.contains(r.id))
                    Button("Dismiss") { close(r, "dismissed") }
                        .disabled(admin.closingReports.contains(r.id))
                    Divider()
                }
                Button("Show \(r.reported) in Players") { admin.showPlayer(r.reported) }
            }
        }
        .overlay { emptyState }
    }

    // MARK: The selected report

    @ViewBuilder
    private var details: some View {
        if let r = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(r.reporter)\(r.reporterDeleted ? " (deleted)" : "") reported \(r.reported)\(r.reportedDeleted ? " (account deleted)" : "")")
                            .font(.headline)
                        Spacer(minLength: 8)
                        Button("Show \(r.reported) in Players") { admin.showPlayer(r.reported) }
                            .accessibilityLabel("\(r.reported): show in Players")
                            .accessibilityIdentifier("admin.report.player.\(r.id)")
                    }
                    Text(AdminDates.dateTime(r.createdAt))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(r.reason)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !r.context.isEmpty {
                        Text(r.context)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if r.isOpen {
                        TextField("Note (optional)", text: note(r.id), axis: .vertical)
                            .lineLimit(1...4)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("admin.report.note.\(r.id)")
                        HStack {
                            Spacer()
                            Button("Dismiss") { close(r, "dismissed") }
                                .accessibilityIdentifier("admin.report.dismiss.\(r.id)")
                            Button("Resolve") { close(r, "resolved") }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("admin.report.resolve.\(r.id)")
                        }
                        .disabled(admin.closingReports.contains(r.id))
                    } else {
                        Text(AdminCopy.reportResolution(r))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        } else {
            Text(admin.reports?.isEmpty == false ? "Select a report to see it in full." : "")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let reports = admin.reports {
            if reports.isEmpty {
                ContentUnavailableView {
                    Label(admin.reportFilter == .open ? "No Open Reports" : "No Reports", systemImage: "flag")
                } description: {
                    Text(AdminCopy.emptyReports(openOnly: admin.reportFilter == .open))
                        .accessibilityIdentifier("admin.reports.empty")
                }
            }
        } else if admin.inFlight > 0 {
            ProgressView()
        } else {
            ContentUnavailableView {
                Label("No List Yet", systemImage: "flag")
            } description: {
                Text(AdminCopy.noListYet)
            }
        }
    }

    // MARK: Actions

    /// The selection follows the list: kept while its report is listed, else the first row (a
    /// resolved report leaves the open list, and the next one is ready to read).
    private func keepSelection() {
        if let id = selection, admin.reports?.contains(where: { $0.id == id }) == true { return }
        selection = rows.first?.id
    }

    private func report(_ ids: Set<AdminReport.ID>) -> AdminReport? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return admin.reports?.first { $0.id == id }
    }

    private func note(_ id: String) -> Binding<String> {
        // the cap as the server counts it (UTF-16 units); the trim is at send
        Binding(get: { notes[id] ?? "" }, set: { notes[id] = $0.utf16.count > AdminCopy.reportNoteLimit ? AdminCopy.reportNote($0) : $0 })
    }

    private func close(_ r: AdminReport, _ status: String) {
        let text = notes[r.id] ?? ""
        Task { await admin.closeReport(r, as: status, note: text) }
    }
}
#endif

import SwiftUI

/// Shared report/block affordances for chat surfaces (App Store Guideline 1.2).
extension View {
    /// Long-press context menu offering View Profile / Report / Block on chat rows from other
    /// users, and View Profile alone on my own (owner 2026-11-28). Shows nothing for system
    /// messages.
    func reportBlockMenu(for message: ChatMessage, currentUsername: String, reportTarget: Binding<String?>) -> some View {
        modifier(ReportBlockMenuModifier(message: message, currentUsername: currentUsername, reportTarget: reportTarget))
    }

    /// Report-reason prompt + safety feedback alerts, and the player profile sheet the rows'
    /// "View Profile" opens (iOS 1.2.2). Attach once per chat surface.
    func safetyAlerts(reportTarget: Binding<String?>, reportContext: String) -> some View {
        modifier(SafetyAlertsModifier(reportTarget: reportTarget, reportContext: reportContext))
            .playerProfileHost()
    }
}

/// The chat rows' long-press menu. "View Profile" (iOS 1.2.2, the web's tap on a name) opens
/// the player's profile on the surface's host (`safetyAlerts`); it is left out where there is none.
/// My own lines offer View Profile only (owner 2026-11-28): never Report or Block myself.
struct ReportBlockMenuModifier: ViewModifier {
    let message: ChatMessage
    let currentUsername: String
    @Binding var reportTarget: String?
    @Environment(\.viewPlayerProfile) private var viewProfile

    enum Item: Equatable { case viewProfile, report, block }

    /// What the menu offers for `message`: nothing for a system line or one with no name; View
    /// Profile (with a profile host) for anyone's, my own included; Report and Block for others'.
    static func items(for message: ChatMessage, currentUsername: String, canViewProfile: Bool) -> [Item] {
        guard message.type != .system, !message.username.isEmpty else { return [] }
        let mine = !currentUsername.isEmpty && message.username == currentUsername
        return (canViewProfile ? [.viewProfile] : []) + (mine ? [] : [.report, .block])
    }

    func body(content: Content) -> some View {
        content.contextMenu {
            let items = Self.items(for: message, currentUsername: currentUsername, canViewProfile: viewProfile != nil)
            if items.contains(.viewProfile), let viewProfile {
                Button {
                    viewProfile(message.username)
                } label: {
                    Label("View Profile", systemImage: "person.crop.circle")
                }
            }
            if items.contains(.report) {
                Button {
                    reportTarget = message.username
                } label: {
                    Label("Report User", systemImage: "exclamationmark.bubble")
                }
            }
            if items.contains(.block) {
                Button(role: .destructive) {
                    SafetyEmitter.blockUser(username: message.username)
                } label: {
                    Label("Block User", systemImage: "hand.raised")
                }
            }
        }
    }
}

struct SafetyAlertsModifier: ViewModifier {
    @EnvironmentObject var safetyState: SafetyState
    @ObservedObject private var profileSheets = ProfileSheets.shared
    @Binding var reportTarget: String?
    let reportContext: String
    /// This is the player profile sheet's own copy. While that sheet is up it shows the report /
    /// block feedback, and every surface under it holds its alert back: a surface that presents
    /// an alert while its sheet is up takes the sheet down.
    var insideProfile = false
    /// Whether this surface shows the report / block feedback at all: false where another
    /// surface on screen already does (the table's seat menu host while the Mac inspector's chat,
    /// with its own copy, is open), so one answer is never two alerts.
    var feedbackHere = true
    /// A report submitted from this prompt (the profile claims its answer, ProfileSheets).
    var onReportSent: (() -> Void)?

    private var showsFeedback: Bool {
        feedbackHere && safetyState.feedbackMessage != nil
            && (insideProfile || ProfileSheets.surfaceShowsFeedback(isUp: profileSheets.isUp, owner: profileSheets.feedbackOwner))
    }

    // Copied from the binding when the alert opens so the username survives
    // the alert's dismissal ordering.
    @State private var pendingTarget = ""
    @State private var reportReason = ""
    @State private var showReportAlert = false

    func body(content: Content) -> some View {
        content
            .onChange(of: reportTarget) { _, newValue in
                if let target = newValue {
                    pendingTarget = target
                    reportReason = ""
                    showReportAlert = true
                }
            }
            .alert("Report \(pendingTarget)", isPresented: $showReportAlert) {
                TextField("Reason", text: $reportReason)
                Button("Cancel", role: .cancel) {
                    reportTarget = nil
                }
                Button("Submit Report", role: .destructive) {
                    SafetyEmitter.reportUser(
                        username: pendingTarget,
                        reason: reportReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "No reason given"
                            : reportReason,
                        context: reportContext
                    )
                    onReportSent?()
                    reportTarget = nil
                }
            } message: {
                Text("Reports are reviewed and abusive accounts are removed.")
            }
            .alert(
                "Safety",
                isPresented: Binding(
                    get: { showsFeedback },
                    set: { if !$0, showsFeedback { safetyState.feedbackMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {
                    safetyState.feedbackMessage = nil
                }
            } message: {
                Text(safetyState.feedbackMessage ?? "")
            }
    }
}

import SwiftUI
import Combine

/// The seat menu's Report and Block / Unblock (macOS: a right click on a seat's avatar,
/// `GameSKScene.seatMenuEntries`), as the player profile offers them: the scene sends a request
/// here, as a seat click sends its name to `SeatTaps`, and the table's host (`seatSafetyHost`)
/// asks for the report's reason (SafetyAlertsModifier's prompt, the chat menus' and the
/// profile's) or confirms the block (the profile's "Block <name>?"), then uses the existing
/// emitters. Unblock goes at once, as the profile's button does.
enum SeatSafety {
    enum Request: Equatable {
        case report(String), block(String), unblock(String)

        var name: String {
            switch self {
            case let .report(n), let .block(n), let .unblock(n): return n
            }
        }
    }

    static let subject = PassthroughSubject<Request, Never>()

    /// The names I block, as the table's host last saw them (the menu offers Unblock for them).
    /// Main thread only.
    static var blocked: Set<String> = []

    /// The report's context for the server's log (the chat surfaces say theirs).
    static let reportContext = "table seat"

    /// The block confirmation's line (the profile's and the seat menu's).
    static let blockMessage = "You will no longer see their chat messages. You can unblock them from their profile or from Account settings."

    /// What the host does with a request.
    enum Step: Equatable {
        /// Ask for a reason (the report prompt), then report.
        case askReason(String)
        /// Ask "Block <name>?", then block.
        case confirmBlock(String)
        /// Unblock now.
        case unblock(String)
        /// Nothing (no name).
        case none
    }

    static func step(for request: Request) -> Step {
        guard !request.name.isEmpty else { return .none }
        switch request {
        case let .report(n): return .askReason(n)
        case let .block(n): return .confirmBlock(n)
        case let .unblock(n): return .unblock(n)
        }
    }
}

/// The table's host for `SeatSafety` (GameContainerView, macOS).
struct SeatSafetyHost: ViewModifier {
    /// False while another surface shows the report / block feedback (the inspector's chat).
    var showsFeedback: Bool

    @EnvironmentObject var safetyState: SafetyState
    @State private var reportTarget: String?
    /// The name the block confirmation asks about (kept while the alert goes away).
    @State private var blockName = ""
    @State private var confirmsBlock = false

    func body(content: Content) -> some View {
        content
            .onAppear { SeatSafety.blocked = safetyState.blockedUsers }
            .onReceive(safetyState.$blockedUsers) { SeatSafety.blocked = $0 }
            .onReceive(SeatSafety.subject) { request in
                switch SeatSafety.step(for: request) {
                case let .askReason(name): reportTarget = name
                case let .confirmBlock(name):
                    blockName = name
                    confirmsBlock = true
                case let .unblock(name): SafetyEmitter.unblockUser(username: name)
                case .none: break
                }
            }
            .modifier(SafetyAlertsModifier(reportTarget: $reportTarget, reportContext: SeatSafety.reportContext,
                                           feedbackHere: showsFeedback))
            .alert("Block \(blockName)?", isPresented: $confirmsBlock) {
                Button("Cancel", role: .cancel) {}
                Button("Block", role: .destructive) { SafetyEmitter.blockUser(username: blockName) }
            } message: {
                Text(SeatSafety.blockMessage)
            }
    }
}

extension View {
    /// Hosts the seat menu's Report and Block / Unblock (`SeatSafety`) for the table.
    func seatSafetyHost(showsFeedback: Bool) -> some View {
        modifier(SeatSafetyHost(showsFeedback: showsFeedback))
    }
}

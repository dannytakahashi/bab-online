import Foundation

/// The user's attention when my turn opens while the app is not in front (Mac PR3: the Dock
/// icon bounces once, `NSApp.requestUserAttention(.informationalRequest)`, and the request is
/// cancelled when the app becomes active). The seam is the platform's (`TurnAttention+macOS`;
/// iOS has the turn's haptic and sound, and its `shared` does nothing). ActionCoordinator calls
/// `turnOpened` on the reducer's `.haptic(.myTurn)`, the live edge into my own choice (never a
/// snapshot, a catch-up, a watcher or a spectator).
@MainActor
final class TurnAttention {
    /// What the platform does: whether the app is in front, a request (its id; nil: none made),
    /// a cancel.
    struct Output {
        var isActive: @MainActor () -> Bool
        var request: @MainActor () -> Int?
        var cancel: @MainActor (Int) -> Void

        /// Nothing (iOS, and a hosted unit-test run).
        static let none = Output(isActive: { true }, request: { nil }, cancel: { _ in })
    }

    static let shared = TurnAttention(output: TurnAttention.platformOutput)

    private let output: Output
    /// The request still bouncing (nil: none).
    private(set) var pending: Int?
    private var started = false
    private var lastTurn: AnyHashable?

    init(output: Output) {
        self.output = output
    }

    /// My turn opened (`turn`: its once-per-turn key, TurnCue): one request while the app is
    /// not in front (a newer turn's replaces it; the same turn seen open again asks nothing).
    func turnOpened(_ turn: AnyHashable) {
        guard turn != lastTurn else { return }
        lastTurn = turn
        guard !output.isActive() else { return }
        if let old = pending { output.cancel(old) }
        pending = output.request()
    }

    /// The app came to the front: the request is cancelled.
    func appActivated() {
        guard let id = pending else { return }
        pending = nil
        output.cancel(id)
    }

    /// Follows the app's activation (the app's launch; once).
    func start() {
        guard !started else { return }
        started = true
        TurnAttention.observeActivation { [weak self] in self?.appActivated() }
    }
}

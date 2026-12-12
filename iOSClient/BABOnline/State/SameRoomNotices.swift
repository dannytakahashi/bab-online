import Foundation
import Combine

/// Same room's two-button notices (docs/claude/voice.md "Same room"; the web's
/// `ui/components/SameRoomNotice.js`), queued as BadgeAwards queues its toasts: the note
/// "<name> marked you as in the same room." [Undo] and the hint "You and <name> look like you're
/// on the same Wi-Fi. Sitting together?" [Same room] [No thanks]. One at a time, in arrival
/// order; the note stays `noteSeconds`, the hint `hintSeconds` (then it counts as declined).
/// Never an alert or a modal: the table's bid clock runs on.
///
/// The pill (SameRoomToast) shows where the server-error and connection toasts do (the top
/// centre), so it waits while one of them is up (`cover`), and while a badge toast shows; then
/// it shows for its full time. VoiceOver hears its words once, when it first shows. A choice or
/// the time running out goes to `onChoice` (SameRoomSync). Main thread only.
@MainActor
final class SameRoomNotices: ObservableObject {
    static let shared = SameRoomNotices()

    enum Kind: Equatable {
        /// `by` marked me: [Undo] removes only the link between us.
        case note(by: String)
        /// `username` may be on my network: [Same room] [No thanks].
        case hint(username: String)

        var person: String {
            switch self {
            case .note(let by): return by
            case .hint(let u): return u
            }
        }
    }

    /// What became of a notice: its first button, its second, or its time ran out.
    enum Choice: Equatable { case primary, secondary, timeout }

    struct Notice: Equatable, Identifiable {
        let id: Int
        let kind: Kind
        let text: String
        var primary: String {
            if case .note = kind { return SameRoomCopy.undo }
            return SameRoomCopy.tag
        }
        /// The hint's [No thanks]; a note has one button.
        var secondary: String? {
            if case .hint = kind { return SameRoomCopy.noThanks }
            return nil
        }
    }

    /// What can sit in the pill's spot (the ServerErrorToast's notice, the connection pill, a
    /// badge toast).
    enum Cover: Hashable { case notice, connection, badge }

    /// The note's time (spec: 8 s) and the hint's (30 s, the web's HINT_MS).
    static var noteSeconds: TimeInterval = 8
    static var hintSeconds: TimeInterval = 30
    /// At most this many wait behind the one showing (more are dropped).
    static let maxWaiting = 8

    @Published private(set) var current: Notice?
    @Published private(set) var covers: Set<Cover> = []
    private(set) var waiting: [Notice] = []

    /// The notice on screen now.
    var shown: Notice? { covers.isEmpty ? current : nil }

    /// A choice, or the time ran out (SameRoomSync sets it).
    var onChoice: (Kind, Choice) -> Void = { _, _ in }
    /// Runs `body` after a delay (tests replace it to step time by hand).
    var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, body in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { body() } }
    }
    /// Says the notice's words to VoiceOver (tests record them).
    var announce: (String) -> Void = { A11y.announce($0) }

    private var serial = 0
    private var announcedId: Int?
    private var timerToken = 0

    init() {}

    /// A notice, after the ones waiting; one for the same kind already queued or showing is
    /// not added twice.
    func enqueue(_ kind: Kind, text: String) {
        guard current?.kind != kind, !waiting.contains(where: { $0.kind == kind }) else { return }
        serial += 1
        let notice = Notice(id: serial, kind: kind, text: text)
        if current == nil {
            current = notice
            arm()
        } else if waiting.count < Self.maxWaiting {
            waiting.append(notice)
        }
    }

    /// The shown notice's button (or its time): it goes, the next shows.
    func choose(_ choice: Choice) {
        guard let notice = current else { return }
        next()
        onChoice(notice.kind, choice)
    }

    /// Drop the notices `matching` (shown or waiting) with no choice (a hint answered by
    /// someone's mark, voice stopped).
    func drop(where matching: (Kind) -> Bool) {
        waiting.removeAll { matching($0.kind) }
        if let c = current, matching(c.kind) { next() }
    }

    /// Another toast takes the spot (`covering`) or leaves it. A covered notice hides and its
    /// time stops; uncovered, it shows for its full time again (announced only once).
    func cover(_ cover: Cover, _ covering: Bool) {
        if covering {
            guard covers.insert(cover).inserted else { return }
            timerToken += 1
        } else {
            guard covers.remove(cover) != nil else { return }
            arm()
        }
    }

    /// Signed out: nothing waits, nothing shows.
    func reset() {
        timerToken += 1
        current = nil
        waiting = []
        announcedId = nil
    }

    private func next() {
        timerToken += 1
        current = waiting.isEmpty ? nil : waiting.removeFirst()
        arm()
    }

    /// Starts the shown notice's time and says it once.
    private func arm() {
        guard let notice = shown else { return }
        timerToken += 1
        let token = timerToken
        if announcedId != notice.id {
            announcedId = notice.id
            announce(notice.text)
        }
        let seconds: TimeInterval
        if case .hint = notice.kind { seconds = Self.hintSeconds } else { seconds = Self.noteSeconds }
        schedule(seconds) { [weak self] in
            guard let self, self.timerToken == token, self.current?.id == notice.id else { return }
            self.choose(.timeout)
        }
    }
}

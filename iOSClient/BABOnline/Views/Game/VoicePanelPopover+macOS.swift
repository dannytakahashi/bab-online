#if os(macOS)
import AppKit
import SwiftUI

/// The voice panel on the Mac is a popover from my mic, not a sheet (Mac native design audit
/// 2026-12-04, "Do next" 3: the sheet dimmed the window, froze the table's keys and clicks even
/// with my bid clock running, and a held `` ` `` slid a whole sheet in and out). Like Control
/// Center's Sound module it closes on Esc or a click outside (SwiftUI's macOS popover is a
/// transient NSPopover) and leaves the table playable while it is up (TableKeyboard reads the
/// table's keys from the popover too: `MacKeyFocus.tableKeysFree`).
///
/// One presenter for the app's one main window, shared by:
/// - the screens that own the panel's state (`voicePanelPopoverHost`: the table, the game lobby,
///   the tournament lobby), which ask for it with their `showVoicePanel` (the mic's menu or
///   press and hold, the Voice menu's Voice Panel…, a held `` ` `` at the table), and draw it
///   from their content's top trailing corner when no mic can (the fallback);
/// - every mic that can carry it (`voicePanelAnchor`: the window toolbar's mic at the table,
///   VoiceBarButton; the lobby headers' and the felt's VoiceMuteButton), which draws it with
///   its arrow on the mic.
///
/// Where the panel goes is decided when it opens (`VoicePanelPlacement.place`): the mic that is
/// on screen (the toolbar's first), else the screen's own corner just under the toolbar's
/// trailing end, where the toolbar's overflow chevron sits when a narrow window folds the mic
/// into it (the folded mic's view leaves the window, so no arrow can point at it), else nothing
/// yet (the window is not up: it tries again for a moment, e.g. a fixture that opens the panel
/// as the screen appears).
@MainActor
final class VoicePanelPresenter: ObservableObject {
    static let shared = VoicePanelPresenter()

    /// Where the open panel is drawn: nil while closed.
    @Published private(set) var place: VoicePanelPlacement.Place?

    /// The open panel's content (the table's watchers, a fixture's refused mic).
    private(set) var watching: Set<String> = []
    private(set) var forceListenOnly = false

    /// The open popover's window (VoicePanelPopoverContent's probe): the table reads its keys
    /// from there too (TableKeyboard).
    private(set) weak var popoverWindow: NSWindow?

    /// The mics that can carry the panel, by their modifier's id.
    private var anchors: [UUID: (kind: VoicePanelPlacement.Kind, showing: () -> Bool)] = [:]
    /// The screens' corners (by host id): ready once in a window.
    private var corners: [UUID: () -> Bool] = [:]

    private struct Request {
        let host: UUID
        let onClose: () -> Void
        var generation: Int
    }
    private var request: Request?
    private var generation = 0

    /// How a placement that found no window yet tries again (tests: at once).
    var retry: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    static let retryDelay: TimeInterval = 0.1
    static let retryLimit = 30

    /// The panel is up (or on its way).
    var isOpen: Bool { request != nil }

    /// Esc closes the panel from its popover or the window it hangs over (`handleKey`), whether
    /// or not AppKit made the popover the key window (a transient popover closes on Esc only
    /// there; unit tests showed a popover that was not key ignore it). Tests turn it off.
    var installsKeyMonitor = true
    private var keyMonitor: Any?

    /// The popover's window while the panel is up.
    var openPopoverWindow: NSWindow? { isOpen ? popoverWindow : nil }

    // MARK: - Anchors

    func registerAnchor(_ id: UUID, kind: VoicePanelPlacement.Kind, showing: @escaping () -> Bool) {
        anchors[id] = (kind, showing)
    }

    func unregisterAnchor(_ id: UUID) {
        anchors[id] = nil
    }

    func registerCorner(_ host: UUID, ready: @escaping () -> Bool) {
        corners[host] = ready
    }

    func unregisterCorner(_ host: UUID) {
        corners[host] = nil
    }

    func popoverAppeared(in window: NSWindow?) {
        popoverWindow = window
    }

    // MARK: - Showing and hiding

    /// `host` asks for the panel. `onClose`: the system closed it (Esc, a click outside), so the
    /// host's own state follows.
    func show(host: UUID, watching: Set<String>, forceListenOnly: Bool, onClose: @escaping () -> Void) {
        self.watching = watching
        self.forceListenOnly = forceListenOnly
        if let request, request.host == host, place != nil { return }  // already up
        generation += 1
        request = Request(host: host, onClose: onClose, generation: generation)
        // the panel opened, whichever way: nothing left for the tip to teach (VoicePanelTip)
        VoicePanelTip.shared.panelOpened()
        installKeyMonitor()
        placePanel(attempt: 0)
    }

    /// The host's content changed while the panel is up (a watcher came or went).
    func update(host: UUID, watching: Set<String>, forceListenOnly: Bool) {
        guard request?.host == host else { return }
        if self.watching != watching { self.watching = watching }
        if self.forceListenOnly != forceListenOnly { self.forceListenOnly = forceListenOnly }
        objectWillChange.send()
    }

    /// `host` closes its panel (its state turned false, or it left the screen).
    func hide(host: UUID) {
        guard request?.host == host else { return }
        request = nil
        place = nil
        removeKeyMonitor()
    }

    /// The popover at `at` went away by itself (Esc, a click outside): the host's state follows.
    func systemClosed(_ at: VoicePanelPlacement.Place) {
        guard place == at, let request else { return }
        self.request = nil
        place = nil
        removeKeyMonitor()
        request.onClose()
    }

    // MARK: - Esc

    /// A key event while the panel is up (the local monitor's body): nil when it closed the panel.
    func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.type == .keyDown, event.keyCode == 53, let at = place, let window = event.window else { return event }
        let panel = popoverWindow
        let over = panel?.parent ?? NSApp.mainWindow
        let closes = VoicePanelPlacement.escCloses(inPopover: panel != nil && window === panel,
                                                   inWindowBelow: over != nil && window === over,
                                                   modifiers: !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                                                   textHasKeys: MacKeyFocus.isText(window.firstResponder),
                                                   sheetUp: window.attachedSheet != nil)
        guard closes else { return event }
        systemClosed(at)
        return nil
    }

    private func installKeyMonitor() {
        guard installsKeyMonitor, keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? event }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Whether the popover at `at` is up, for that anchor's `.popover`.
    func binding(for at: VoicePanelPlacement.Place) -> Binding<Bool> {
        Binding(get: { [weak self] in self?.place == at },
                set: { [weak self] on in if !on { self?.systemClosed(at) } })
    }

    private func placePanel(attempt: Int) {
        guard let request else { return }
        let mics = anchors.map { VoicePanelPlacement.Anchor(id: $0.key, kind: $0.value.kind, showing: $0.value.showing()) }
        let cornerReady = corners[request.host]?() ?? false
        if let found = VoicePanelPlacement.place(anchors: mics, host: request.host, cornerReady: cornerReady) {
            place = found
            return
        }
        guard attempt < Self.retryLimit else {
            // never on screen: closed, so the next ask starts again
            self.request = nil
            removeKeyMonitor()
            request.onClose()
            return
        }
        let token = request.generation
        retry(Self.retryDelay) { [weak self] in
            guard let self, self.request?.generation == token, self.place == nil else { return }
            self.placePanel(attempt: attempt + 1)
        }
    }

    /// The open panel's content.
    func panel() -> some View {
        VoicePanelPopoverContent(watching: watching, forceListenOnly: forceListenOnly) { [weak self] in
            guard let self, let at = self.place else { return }
            self.systemClosed(at)
        }
    }
}

/// Where the Mac's voice panel opens (pure, for VoicePanelPopoverTests).
enum VoicePanelPlacement {
    /// A mic that can carry the panel.
    enum Kind: Equatable {
        /// The window toolbar's mic at the table (VoiceBarButton).
        case toolbar
        /// A mic in the window's content: a lobby header's, the felt's (VoiceMuteButton).
        case content
    }

    struct Anchor: Equatable {
        let id: UUID
        let kind: Kind
        /// In a visible window, not hidden, with some of it in view (a mic the toolbar folded
        /// into its overflow menu has left the window).
        let showing: Bool
    }

    enum Place: Equatable {
        /// From that mic, its arrow on it.
        case anchor(UUID)
        /// From the host screen's top trailing corner, under the toolbar's trailing end.
        case corner(UUID)
    }

    /// The toolbar's mic when it is on screen, else a mic in the content on screen, else the
    /// host's corner once it is in a window; nil: nothing on screen yet. Mics are taken in id
    /// order, so the choice never depends on a dictionary's order.
    static func place(anchors: [Anchor], host: UUID, cornerReady: Bool) -> Place? {
        let showing = anchors.filter(\.showing).sorted { $0.id.uuidString < $1.id.uuidString }
        if let mic = showing.first(where: { $0.kind == .toolbar }) ?? showing.first { return .anchor(mic.id) }
        return cornerReady ? .corner(host) : nil
    }

    /// Esc closes the panel: a bare Esc in its popover, or in the window it hangs over while no
    /// text field or sheet there has the keys (the topmost thing first: a highlighted bid or the
    /// hand's focus wait for the next Esc).
    static func escCloses(inPopover: Bool, inWindowBelow: Bool, modifiers: Bool, textHasKeys: Bool, sheetUp: Bool) -> Bool {
        guard !modifiers, !textHasKeys, !sheetUp else { return false }
        return inPopover || inWindowBelow
    }

    /// A view is on screen for an arrow: in a visible window, not hidden, some of it in view.
    static func isShowing(inWindow: Bool, windowVisible: Bool, hidden: Bool, visibleArea: CGFloat) -> Bool {
        inWindow && windowVisible && !hidden && visibleArea > 0
    }
}

// MARK: - The modifiers

extension View {
    /// macOS: this screen owns the voice panel (`isPresented`, its `showVoicePanel`), drawn as a
    /// popover from my mic, or from the screen's top trailing corner when no mic is on screen.
    func voicePanelPopoverHost(isPresented: Binding<Bool>, watching: Set<String> = [], forceListenOnly: Bool = false) -> some View {
        modifier(VoicePanelPopoverHost(isPresented: isPresented, watching: watching, forceListenOnly: forceListenOnly))
    }

    /// macOS: this mic carries the voice panel's popover while it opens from here.
    func voicePanelAnchor(_ kind: VoicePanelPlacement.Kind) -> some View {
        modifier(VoicePanelAnchorModifier(kind: kind))
    }
}

struct VoicePanelPopoverHost: ViewModifier {
    @Binding var isPresented: Bool
    let watching: Set<String>
    let forceListenOnly: Bool
    @ObservedObject private var presenter = VoicePanelPresenter.shared
    @State private var host = UUID()

    /// The corner anchor's inset from the trailing edge: under the toolbar's last items.
    static let cornerInset: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(alignment: .topTrailing) {
                ViewWindowProbe { view in
                    presenter.registerCorner(host) { [weak view] in
                        guard let view else { return false }
                        return view.window?.isVisible == true
                    }
                }
                .frame(width: 1, height: 1)
                .padding(.trailing, Self.cornerInset)
                .accessibilityHidden(true)
                .popover(isPresented: presenter.binding(for: .corner(host)), arrowEdge: .bottom) {
                    presenter.panel()
                }
            }
            .onChange(of: isPresented, initial: true) { _, on in
                if on {
                    presenter.show(host: host, watching: watching, forceListenOnly: forceListenOnly) {
                        isPresented = false
                    }
                } else {
                    presenter.hide(host: host)
                }
            }
            .onChange(of: watching) { _, now in
                presenter.update(host: host, watching: now, forceListenOnly: forceListenOnly)
            }
            .onDisappear {
                presenter.hide(host: host)
                presenter.unregisterCorner(host)
            }
    }
}

struct VoicePanelAnchorModifier: ViewModifier {
    let kind: VoicePanelPlacement.Kind
    @ObservedObject private var presenter = VoicePanelPresenter.shared
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .background {
                ViewWindowProbe { view in
                    presenter.registerAnchor(id, kind: kind) { [weak view] in
                        guard let view else { return false }
                        let visible = view.visibleRect
                        return VoicePanelPlacement.isShowing(inWindow: view.window != nil,
                                                             windowVisible: view.window?.isVisible == true,
                                                             hidden: view.isHiddenOrHasHiddenAncestor,
                                                             visibleArea: visible.width * visible.height)
                    }
                }
                .accessibilityHidden(true)
            }
            .popover(isPresented: presenter.binding(for: .anchor(id)), arrowEdge: .bottom) {
                presenter.panel()
            }
            .onDisappear { presenter.unregisterAnchor(id) }
    }
}

/// An empty AppKit view that hands itself over once made, so its window and visibility can be
/// read when the panel opens.
struct ViewWindowProbe: NSViewRepresentable {
    let made: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        made(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class ProbeView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { false }
    }
}

/// The popover's own window, for the table's keys (VoicePanelPresenter.popoverWindow).
struct VoicePanelPopoverWindowProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class WindowView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { false }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            MainActor.assumeIsolated {
                if let window { VoicePanelPresenter.shared.popoverAppeared(in: window) }
            }
        }
    }
}
#endif

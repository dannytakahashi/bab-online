import SpriteKit

/// Tap a seat's avatar to open that player's profile (iOS 1.2.2; the web's avatar plate click,
/// OpponentManager.js). The seats take no touches of their own, so a touch on one reaches the
/// scene: one that goes down and ends on the same seat's avatar or name sends that seat's
/// current name, a bot's included as on the web, to `SeatTaps`, and the table's profile host
/// (GameContainerView `playerProfileHost(seatTaps:)`) opens the sheet. Nothing else in the
/// scene changes: no node is added and none becomes interactive.
///
/// A hand card takes its own `touchesBegan` (CardSpriteNode) but not the touch's end, which
/// UIKit forwards to the scene. Such a touch never began on the scene, so it is no seat tap;
/// neither is one that ends over a touchable card.
///
/// The decisions are the platform's input as `TableInput` (`handle(_:)`); the platform's
/// adapter maps its events to it (iOS: `GameSKScene+SeatTap.swift`, the touches; macOS:
/// `GameSKScene+Mouse.swift`, the mouse, the hover and the keys).
extension GameSKScene {
    /// The tap target around a seat's anchor, in the seat's own coordinates (the avatar is a
    /// 20 pt circle at the origin, the name sits under it): at least 44 pt each way.
    static let seatTapRect = CGRect(x: -40, y: -44, width: 80, height: 70)

    /// The pointer that went down on the scene itself and where (main thread; one table at a time).
    private static var seatTouchDown: (id: AnyHashable, point: CGPoint)?

    /// The name at the seat a scene point falls on; nil off every seat or with no table shown.
    func seatName(at point: CGPoint) -> String? { seat(at: point)?.name }

    /// The seat (position and name) a scene point falls on.
    func seat(at point: CGPoint) -> (position: Int, name: String)? {
        guard lastModel?.showsTable == true, let manager = opponentManager, !manager.layer.isHidden else { return nil }
        for (pos, node) in manager.nodes where node.parent != nil && !node.isHidden {
            if Self.seatTapRect.contains(convert(point, to: node)), !node.fullName.isEmpty { return (pos, node.fullName) }
        }
        return nil
    }

    /// A tapped seat: a pure spectator watches it over the shoulder where that is allowed
    /// (State/Table/Shoulder.swift `ShoulderRules.tap`), else its player's profile opens (the
    /// watched seat itself, a tournament table, a seat owner, the own-seat rule's other seats).
    func seatTapped(position: Int, name: String) {
        if let gs = gameState, ShoulderRules.tap(gs.state, position: position) == .watch {
            watchSeat(position)
            return
        }
        SeatTaps.subject.send(name)
    }

    /// Watch seat `position`'s hand over the shoulder (a pure spectator; `ShoulderRules.tap`).
    func watchSeat(_ position: Int) {
        gameState?.apply(.local(.watchSeat(position)))
        HapticManager.selection()
    }

    /// Whether the pointer at a scene point shows the pointing hand: over a card a click would
    /// play or lift now (`HandNode.isPlayable`), or over a seat's avatar (a click opens the
    /// profile or watches the seat).
    func pointsWithHand(at point: CGPoint) -> Bool {
        guard isSetUp else { return false }
        if let id = handNode.cardId(at: handNode.convert(point, from: self)) { return handNode.isPlayable(id) }
        return seat(at: point) != nil
    }

    /// The seat a touch taps: `began` is where it went down on the scene (nil when a node took
    /// the touch's beginning, i.e. a hand card), `ended` where it lifted. Both on the same seat,
    /// and no touchable card under the end point.
    func seatTapName(began: CGPoint?, ended: CGPoint) -> String? {
        guard let began, let name = seatName(at: ended), seatName(at: began) == name else { return nil }
        if nodes(at: ended).contains(where: { ($0 as? CardSpriteNode)?.isUserInteractionEnabled == true }) { return nil }
        return name
    }

    /// What a seat's context menu offers (a right click on its avatar; macOS): View Profile, and
    /// Watch Hand for a pure spectator (`ShoulderRules.allowed`), enabled where a click would
    /// watch that seat (`ShoulderRules.tap`). Nil off every seat.
    func seatMenuEntries(at point: CGPoint) -> (seat: (position: Int, name: String), entries: [SeatMenuEntry])? {
        guard let seat = seat(at: point) else { return nil }
        var entries = [SeatMenuEntry(action: .viewProfile, enabled: true)]
        if let gs = gameState, ShoulderRules.allowed(gs.state) {
            entries.append(SeatMenuEntry(action: .watchHand, enabled: ShoulderRules.tap(gs.state, position: seat.position) == .watch))
        }
        return (seat, entries)
    }

    /// A seat menu's choice, through the seat click's own paths (checked again: the table may
    /// have moved on while the menu was open).
    func perform(_ action: SeatMenuEntry.Action, position: Int, name: String) {
        switch action {
        case .viewProfile:
            SeatTaps.subject.send(name)
        case .watchHand:
            guard let gs = gameState, ShoulderRules.tap(gs.state, position: position) == .watch else { return }
            watchSeat(position)
        }
    }

    /// A key press for my hand (macOS keyboard card play): `key` nil for a key the hand does not
    /// read, `escape` for Esc (it clears the hand's focus). True when the hand used it.
    func handleHandKey(_ key: HandKeyboard.Key?, escape: Bool = false, modifiers: Bool = false) -> Bool {
        guard isSetUp else { return false }
        if escape {
            guard !modifiers, handNode.keyboard.focusedId != nil else { return false }
            handNode.clearKeyboardFocus()
            return true
        }
        guard let key, key != .other else { return false }
        return handNode.press(key, modifiers: modifiers)
    }

    /// What the scene does with one pointer input (the decisions behind the platform's events).
    func handle(_ input: TableInput) {
        switch input {
        case let .down(point, id):
            Self.seatTouchDown = (id, point)
        case .cancel:
            Self.seatTouchDown = nil
        case let .up(end, id, clicks):
            let down = Self.seatTouchDown
            Self.seatTouchDown = nil
            guard clicks == 1,
                  let name = seatTapName(began: down?.id == id ? down?.point : nil, ended: end),
                  let seat = seat(at: end), seat.name == name else { return }
            seatTapped(position: seat.position, name: name)
        case let .hover(point):
            // the hovered hand card rises when playable (HandNode.setHovered); nil: the pointer left
            guard isSetUp else { return }
            handNode.setHovered(point.flatMap { handNode.cardId(at: handNode.convert($0, from: self)) })
        }
    }
}

/// One pointer input on the table scene, in scene coordinates, whatever the platform's event
/// (a touch on iOS). Several pointers at once are a `.cancel`.
enum TableInput: Equatable {
    /// One pointer went down on the scene itself (no node took it), `id` naming it.
    case down(CGPoint, id: AnyHashable)
    /// That pointer lifted; `clicks`: the tap count.
    case up(CGPoint, id: AnyHashable, clicks: Int)
    /// The input stopped counting (cancelled, or more than one pointer).
    case cancel
    /// The pointer hovers at a point (nil: it left the scene). Never sent on iOS.
    case hover(CGPoint?)
}

/// One item of a seat's context menu (`GameSKScene.seatMenuEntries`).
struct SeatMenuEntry: Equatable {
    enum Action: Equatable {
        case viewProfile, watchHand

        var title: String {
            switch self {
            case .viewProfile: return "View Profile"
            case .watchHand: return "Watch Hand"
            }
        }

        /// The menu item's accessibility identifier.
        var id: String {
            switch self {
            case .viewProfile: return "seat.menu.profile"
            case .watchHand: return "seat.menu.watch"
            }
        }
    }

    let action: Action
    let enabled: Bool
}

import Foundation
import CoreGraphics
import Combine

/// The table size (Mac, plan §3.6; View > Actual Table Size / Larger / Smaller, Cmd-0 / Cmd-+ /
/// Cmd-−): a per-user ceiling on the table's automatic zoom, from 1.0 to `TableLayout.maxZoom`
/// (1.4) in `TableLayout.zoomStep` (0.05) steps; nil is automatic. The table's zoom is
/// min(automatic, ceiling): lowering it gives more felt and smaller cards, and nothing renders
/// again (the card textures are already made for the cap, `textureZoom`).
///
/// Kept as whole steps above 1.0, so a stored value always lands on the zoom grid that
/// TableLayout solves on (`TableLayout.zoom` is a step too). A ceiling at the cap is the same
/// as automatic (the automatic zoom never passes the cap), so it is stored as automatic.
/// Platform-neutral and pure; iOS never sets it, so every iOS layout is unchanged.
struct TableZoomCeiling: Equatable {
    /// The UserDefaults key: the ceiling as a Double (1.0 ... 1.35), absent for automatic.
    static let defaultsKey = "tableZoomCeiling"
    /// Steps of `TableLayout.zoomStep` from 1.0 to the cap (8).
    static let maxSteps = Int(((TableLayout.maxZoom - 1) / TableLayout.zoomStep).rounded())

    /// Whole steps above 1.0 (0 ..< maxSteps); nil: automatic.
    let steps: Int?

    static let automatic = TableZoomCeiling(steps: nil)

    private init(steps: Int?) {
        if let steps, steps < Self.maxSteps {
            self.steps = max(0, steps)
        } else {
            self.steps = nil
        }
    }

    /// The ceiling nearest `value` on the zoom grid (clamped to 1.0 ... the cap; the cap, or
    /// nil, is automatic).
    init(_ value: CGFloat?) {
        guard let value, value.isFinite else { self.init(steps: nil); return }
        self.init(steps: Int(((min(max(value, 1), TableLayout.maxZoom) - 1) / TableLayout.zoomStep).rounded()))
    }

    /// The ceiling's zoom, nil for automatic.
    var value: CGFloat? { steps.map { 1 + TableLayout.zoomStep * CGFloat($0) } }

    var isAutomatic: Bool { steps == nil }

    /// The table's zoom under this ceiling: min(the automatic zoom, the ceiling).
    func effective(auto: CGFloat) -> CGFloat {
        guard let value else { return auto }
        return min(auto, value)
    }

    /// The zoom the table shows now under this ceiling (`shown`: the table's own zoom while one
    /// is up, else the ceiling itself, or the cap when automatic), on the grid.
    private func shownSteps(_ shown: CGFloat?) -> Int {
        let ceiling = steps ?? Self.maxSteps
        guard let shown, shown.isFinite else { return ceiling }
        let s = Int(((min(max(shown, 1), TableLayout.maxZoom) - 1) / TableLayout.zoomStep).rounded())
        return min(s, ceiling)
    }

    /// Larger (Cmd-+): one step up; at the cap, automatic. Automatic is already the largest.
    func larger() -> TableZoomCeiling {
        guard let steps else { return self }
        return TableZoomCeiling(steps: steps + 1)
    }

    /// Smaller (Cmd-−): one step under the size shown now (`shown`, the table's zoom; nil away
    /// from the table), never under 1.0.
    func smaller(shown: CGFloat?) -> TableZoomCeiling {
        let s = shownSteps(shown)
        guard s > 0 else { return self }
        return TableZoomCeiling(steps: s - 1)
    }

    /// Larger changes something.
    var canEnlarge: Bool { larger() != self }
    /// Smaller changes something.
    func canShrink(shown: CGFloat?) -> Bool { smaller(shown: shown) != self }
    /// Actual Table Size (Cmd-0) changes something.
    var canReset: Bool { !isAutomatic }

    // MARK: - Storage

    static func load(from defaults: UserDefaults = .standard) -> TableZoomCeiling {
        guard let number = defaults.object(forKey: defaultsKey) as? NSNumber else { return .automatic }
        return TableZoomCeiling(CGFloat(number.doubleValue))
    }

    func save(to defaults: UserDefaults = .standard) {
        if let value {
            defaults.set(Double(value), forKey: Self.defaultsKey)
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }
}

/// The saved ceiling, observed by the View menu's items (BABCommands) and the table's layout.
@MainActor
final class TableZoomCeilingStore: ObservableObject {
    static let shared = TableZoomCeilingStore()

    @Published private(set) var ceiling: TableZoomCeiling
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ceiling = TableZoomCeiling.load(from: defaults)
    }

    func set(_ new: TableZoomCeiling) {
        guard new != ceiling else { return }
        ceiling = new
        new.save(to: defaults)
    }

    /// Cmd-0: automatic.
    func actualSize() { set(.automatic) }
    /// Cmd-+.
    func larger() { set(ceiling.larger()) }
    /// Cmd-−, from the size the table shows (`shown`, nil away from the table).
    func smaller(shown: CGFloat?) { set(ceiling.smaller(shown: shown)) }
}

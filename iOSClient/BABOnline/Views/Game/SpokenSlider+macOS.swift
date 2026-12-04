#if os(macOS)
import AppKit
import SwiftUI

/// The voice panel's per-player volume slider on the Mac, which VoiceOver reads as the words it
/// shows ("150%"). A SwiftUI `Slider` on macOS is an AppKit slider whose accessibility value is
/// the raw number, and `.accessibilityValue` does not reach it: XCUITest read "1.5" for 150%
/// (seen 2026-12-02 in the tart guest, macOS 27.2). The value stays the number, as every AppKit
/// slider's (XCUITest's `adjust(toNormalizedSliderPosition:)` and `normalizedSliderPosition`
/// read an NSSlider only through a numeric value: a string value sends them down the UIKit
/// slider path, which an AppKit slider cannot answer, `kAXErrorParameterizedAttributeUnsupported`,
/// seen in the tart guest), and its value description, what VoiceOver speaks, is "150%". iOS
/// keeps its `Slider` with `.accessibilityValue` (VoicePanelSheet).
struct SpokenSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    /// The accessibility value description, e.g. "150%".
    let spokenValue: String
    let identifier: String
    var isEnabled = true
    var tint: Color?
    /// The slider's size (the voice panel's popover uses `.small`, Control Center's slim slider).
    var controlSize: NSControl.ControlSize = .regular

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SpokenValueSlider {
        let slider = SpokenValueSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                                       target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.isContinuous = true
        slider.controlSize = controlSize
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        update(slider)
        return slider
    }

    func updateNSView(_ slider: SpokenValueSlider, context: Context) {
        context.coordinator.parent = self
        update(slider)
    }

    private func update(_ slider: SpokenValueSlider) {
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        if slider.doubleValue != value { slider.doubleValue = value }
        slider.isEnabled = isEnabled
        if slider.controlSize != controlSize { slider.controlSize = controlSize }
        slider.trackFillColor = tint.map { NSColor($0) }
        slider.spokenValue = spokenValue
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityIdentifier(identifier)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: SpokenSlider
        init(_ parent: SpokenSlider) { self.parent = parent }

        /// The slider moved: its value on the step (0.05: 5% at a time, as iOS's `step`).
        @objc func changed(_ sender: NSSlider) {
            let stepped = SpokenSlider.stepped(sender.doubleValue, range: parent.range, step: parent.step)
            if sender.doubleValue != stepped { sender.doubleValue = stepped }
            if parent.value != stepped { parent.value = stepped }
        }
    }

    /// `raw` on the nearest step from the range's start, inside the range.
    static func stepped(_ raw: Double, range: ClosedRange<Double>, step: Double) -> Double {
        guard raw.isFinite else { return range.lowerBound }
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        guard step > 0 else { return clamped }
        let n = ((clamped - range.lowerBound) / step).rounded()
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + n * step))
    }
}

/// An NSSlider whose accessibility value description (what VoiceOver speaks) is `spokenValue`.
final class SpokenValueSlider: NSSlider {
    var spokenValue = ""

    override func accessibilityValueDescription() -> String? { spokenValue }
}
#endif

#if os(macOS)
import AppKit
import SwiftUI

/// The voice panel's per-player volume slider on the Mac, whose accessibility value is the words
/// it shows ("150%"). A SwiftUI `Slider` on macOS is an AppKit slider whose value for
/// accessibility is the raw number, and `.accessibilityValue` does not reach it: VoiceOver and
/// XCUITest read "1.5" for 150% (seen 2026-12-02 in the tart guest, macOS 27.2;
/// `LobbyParityUITests.testEachPlayerHasAVolumeSlider` read no string at all). iOS keeps its
/// `Slider` with `.accessibilityValue` (VoicePanelSheet).
struct SpokenSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    /// The accessibility value, e.g. "150%".
    let spokenValue: String
    let identifier: String
    var isEnabled = true
    var tint: Color?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SpokenValueSlider {
        let slider = SpokenValueSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                                       target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.isContinuous = true
        slider.controlSize = .regular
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

/// An NSSlider whose accessibility value is `spokenValue` (its value description too).
final class SpokenValueSlider: NSSlider {
    var spokenValue = ""

    override func accessibilityValue() -> Any? { spokenValue }
    override func accessibilityValueDescription() -> String? { spokenValue }
}
#endif

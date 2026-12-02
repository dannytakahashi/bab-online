import Foundation
@testable import BAB_Online

// Tune fakes shared by the bid clock, tutorial and hint suites (moved from BidClockTests).

/// A tune player on a test clock: what it was asked, and where the tune is.
@MainActor
final class FakeTunePlayer: TunePlaying {
    enum Call: Equatable, CustomStringConvertible {
        case start(TimeInterval), stop(TimeInterval)
        var description: String {
            switch self {
            case .start(let r): return "start(\(r))"
            case .stop(let f): return "stop(\(f))"
            }
        }
        static func == (a: Call, b: Call) -> Bool {
            switch (a, b) {
            case (.start(let x), .start(let y)), (.stop(let x), .stop(let y)): return abs(x - y) < 0.0005
            default: return false
            }
        }
    }

    var calls: [Call] = []
    var enabled = true
    var duration: TimeInterval = 30
    var now: () -> TimeInterval
    private var endsAt: TimeInterval?

    init(_ clock: SoundClock?) {
        now = { clock?.t ?? 0 }
    }

    var tuneTimeLeft: TimeInterval? {
        guard let e = endsAt else { return nil }
        let left = e - now()
        return left > 0 ? left : nil
    }
    var tuneDuration: TimeInterval? { duration }

    func startTune(endingIn remaining: TimeInterval) -> Bool {
        guard enabled else { return false }
        calls.append(.start(remaining))
        endsAt = now() + min(remaining, duration)
        return true
    }

    func stopTune(fade: TimeInterval) {
        calls.append(.stop(fade))
        endsAt = nil
    }

    /// The output went quiet on its own (SoundPlayer muted it): nothing recorded.
    func silence() { endsAt = nil }
}

@MainActor
final class FakeTuneOutput: TuneOutput {
    var log: [String] = []
    var timeLeft: TimeInterval? { nil }
    var duration: TimeInterval? { 30 }
    func start(endingIn remaining: TimeInterval, volume: Float) -> Bool {
        log.append("start \(remaining) @\(String(format: "%.2f", volume))")
        return true
    }
    func setVolume(_ volume: Float) { log.append("volume \(volume)") }
    func stop(fade: TimeInterval) { log.append("stop \(fade)") }
}

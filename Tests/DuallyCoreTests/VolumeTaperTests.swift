import Foundation
import Testing
@testable import DuallyCore

/// The app volume slider: square-law loudness curve up to 100% at three quarters of the travel,
/// then a boost range linear in dB up to +12 dB (400%).
@Suite("Volume slider curve")
struct VolumeTaperTests {
    @Test("Ends and unity: 0 → silence, 0.75 → exactly 100%, 1 → 400%")
    func anchors() {
        #expect(VolumeTaper.gain(forPosition: 0) == 0)
        #expect(VolumeTaper.gain(forPosition: VolumeTaper.unityPosition) == 1)
        #expect(abs(VolumeTaper.gain(forPosition: 1) - 4) < 1e-5)
    }

    @Test("Positions near 100% snap to exactly 100% (the detent)")
    func detent() {
        #expect(VolumeTaper.gain(forPosition: 0.74) == 1)
        #expect(VolumeTaper.gain(forPosition: 0.76) == 1)
        #expect(VolumeTaper.gain(forPosition: 0.70) < 1)
    }

    @Test("Half way to unity is about -12 dB, not -6 dB (square law)")
    func loudnessCurve() {
        let g = VolumeTaper.gain(forPosition: VolumeTaper.unityPosition / 2)
        #expect(abs(VolumeTaper.decibels(forGain: g) - (-12.04)) < 0.05)
        #expect(VolumeTaper.percent(forGain: g) == 50)
    }

    @Test("Half way through the boost range is +6 dB (200%)")
    func boostCurve() {
        let g = VolumeTaper.gain(forPosition: (VolumeTaper.unityPosition + 1) / 2)
        #expect(abs(VolumeTaper.decibels(forGain: g) - 6.02) < 0.05)
        #expect(VolumeTaper.percent(forGain: g) == 200)
    }

    @Test("position(forGain:) inverts gain(forPosition:) away from the detent", arguments: [0.0, 0.1, 0.3, 0.5, 0.7, 0.8, 0.9, 1.0])
    func roundTrip(position: Double) {
        let back = VolumeTaper.position(forGain: VolumeTaper.gain(forPosition: position))
        #expect(abs(back - position) < 1e-6)
    }

    @Test("Out-of-range input is clamped")
    func clamping() {
        #expect(VolumeTaper.gain(forPosition: -1) == 0)
        #expect(abs(VolumeTaper.gain(forPosition: 2) - 4) < 1e-5)
        #expect(VolumeTaper.position(forGain: 10) == 1)
        #expect(VolumeTaper.position(forGain: -1) == 0)
    }

    @Test("Gain is monotonic across the whole slider")
    func monotonic() {
        var previous: Float = -1
        for i in 0...200 {
            let g = VolumeTaper.gain(forPosition: Double(i) / 200)
            #expect(g >= previous)
            previous = g
        }
    }
}

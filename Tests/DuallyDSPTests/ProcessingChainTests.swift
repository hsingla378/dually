import CDuallyRT
import Foundation
import Testing
@testable import DuallyDSP

private let sr = 48_000.0

@Suite("Biquad design")
struct BiquadDesignTests {
    @Test("Peak filter hits its gain at the centre and is flat far away", arguments: [-12.0, -6.0, 3.0, 9.0])
    func peak(gain: Double) {
        let c = BiquadCoefficients.design(type: .peak, frequency: 1000, gainDB: gain, q: 1.41, sampleRate: sr)
        #expect(abs(c.magnitudeDB(at: 1000, sampleRate: sr) - gain) < 0.01)
        #expect(abs(c.magnitudeDB(at: 20, sampleRate: sr)) < 0.1)
        #expect(abs(c.magnitudeDB(at: 18_000, sampleRate: sr)) < 0.2)
    }

    @Test("Shelves reach full gain on their side and 0 dB on the other")
    func shelves() {
        let low = BiquadCoefficients.design(type: .lowShelf, frequency: 120, gainDB: 6, q: 0.707, sampleRate: sr)
        #expect(abs(low.magnitudeDB(at: 20, sampleRate: sr) - 6) < 0.3)
        #expect(abs(low.magnitudeDB(at: 5000, sampleRate: sr)) < 0.1)
        let high = BiquadCoefficients.design(type: .highShelf, frequency: 8000, gainDB: -6, q: 0.707, sampleRate: sr)
        #expect(abs(high.magnitudeDB(at: 20_000, sampleRate: sr) + 6) < 0.5)
        #expect(abs(high.magnitudeDB(at: 200, sampleRate: sr)) < 0.1)
    }

    @Test("High-pass attenuates below cutoff by ~12 dB/octave")
    func highPass() {
        let c = BiquadCoefficients.design(type: .highPass, frequency: 100, gainDB: 0, q: 0.707, sampleRate: sr)
        #expect(abs(c.magnitudeDB(at: 100, sampleRate: sr) + 3.01) < 0.1)
        #expect(c.magnitudeDB(at: 25, sampleRate: sr) < -23)
        #expect(abs(c.magnitudeDB(at: 2000, sampleRate: sr)) < 0.05)
    }

    @Test("Extreme parameters stay finite (frequency above Nyquist, tiny Q)")
    func clamping() {
        let c = BiquadCoefficients.design(type: .peak, frequency: 40_000, gainDB: 24, q: 0.0001, sampleRate: 44_100)
        for v in [c.b0, c.b1, c.b2, c.a1, c.a2] { #expect(v.isFinite) }
    }
}

@Suite("Processing chain")
struct ProcessingChainTests {
    @Test("Neutral chain is transparent apart from the limiter's fixed latency")
    func transparent() {
        let chain = ProcessingChain(sampleRate: sr)
        let input = Signal.sine(frequency: 440, sampleRate: sr, frames: 9600)
        let output = run(chain, input)
        let lat = chain.latencyFrames
        var maxErr: Float = 0
        for n in lat..<(input.count / 2) {
            maxErr = max(maxErr, abs(output[2 * n] - input[2 * (n - lat)]))
        }
        #expect(maxErr < 1e-6)
    }

    @Test("Volume scales level exactly once settled", arguments: [0.5, 0.25, 0.1])
    func gain(value: Float) {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.gain = value })
        let out = run(chain, Signal.sine(frequency: 1000, sampleRate: sr, frames: 24_000))
        let ref = Signal.dB(0.5 / 2.0.squareRoot())
        let measured = Signal.dB(Signal.channelRMS(out, channel: 0, from: 12_000, to: 24_000))
        #expect(abs(measured - ref - Signal.dB(Double(value))) < 0.05)
    }

    @Test("Volume changes are smooth: no sample-to-sample jump beyond the signal's own slope")
    func noZipper() {
        let chain = ProcessingChain(sampleRate: sr)
        let input = Signal.sine(frequency: 100, sampleRate: sr, frames: 4800, amplitude: 0.8)
        var data = input
        data.withUnsafeMutableBufferPointer { buf in
            chain.process(buf.baseAddress!, frames: 2400)
            chain.setParameters(params { $0.gain = 0.1 })
            chain.process(buf.baseAddress! + 4800, frames: 2400)
        }
        // Max slope of a 100 Hz sine at 0.8 is 2*pi*100*0.8/48000 ~= 0.0105 per sample.
        var maxStep: Float = 0
        for n in 1..<4800 { maxStep = max(maxStep, abs(data[2 * n] - data[2 * (n - 1)])) }
        #expect(maxStep < 0.012)
    }

    @Test("Mute ramps to digital silence")
    func mute() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.muted = 1 })
        let out = run(chain, Signal.sine(frequency: 1000, sampleRate: sr, frames: 24_000))
        #expect(Signal.channelRMS(out, channel: 0, from: 12_000, to: 24_000) < 1e-6)
    }

    @Test("Boost above 100% never exceeds the limiter ceiling", arguments: [2.0, 4.0])
    func limiterCeiling(gain: Float) {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.gain = gain; $0.limiter_ceiling_db = -1 })
        let input = Signal.sine(frequency: 60, sampleRate: sr, frames: 48_000, amplitude: 0.9)
        let out = run(chain, input, block: 471) // odd block size on purpose
        let ceiling = powf(10, -1.0 / 20)
        #expect(Signal.peak(out) <= ceiling + 1e-6)
        // And it still gets louder than the input (limiting, not muting).
        #expect(Signal.channelRMS(out, channel: 0, from: 24_000, to: 48_000) > Signal.channelRMS(input, channel: 0, from: 24_000, to: 48_000))
    }

    @Test("Limiter handles a sudden full-scale transient without overshoot")
    func limiterTransient() {
        let limiter = LookaheadLimiter(sampleRate: sr)
        var data = [Float](repeating: 0, count: 4000)
        for n in 1000..<1010 { data[2 * n] = 3.0; data[2 * n + 1] = -3.0 }
        data.withUnsafeMutableBufferPointer { _ = limiter.process($0.baseAddress!, frames: 2000, ceiling: 0.9) }
        #expect(Signal.peak(data) <= 0.9 + 1e-6)
    }

    @Test("A +6 dB bell at 1 kHz measures +6 dB at 1 kHz and ~0 dB at 100 Hz")
    func eqAccuracy() {
        for (freq, expected) in [(1000.0, 6.0), (100.0, 0.0)] {
            let chain = ProcessingChain(sampleRate: sr)
            chain.setParameters(params { setBand(&$0, 0, .peak, 1000, 6, 1.41); $0.limiter_enabled = 0 })
            let input = Signal.sine(frequency: freq, sampleRate: sr, frames: 48_000, amplitude: 0.25)
            let out = run(chain, input)
            let gain = Signal.dB(Signal.channelRMS(out, channel: 0, from: 24_000, to: 48_000))
                - Signal.dB(Signal.channelRMS(input, channel: 0, from: 24_000, to: 48_000))
            #expect(abs(gain - expected) < 0.15, "freq \(freq): measured \(gain) dB")
        }
    }

    @Test("Preamp attenuates before the EQ")
    func preamp() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.eq_enabled = 1; $0.preamp_db = -6; $0.limiter_enabled = 0 })
        let input = Signal.sine(frequency: 1000, sampleRate: sr, frames: 24_000)
        let out = run(chain, input)
        let d = Signal.dB(Signal.channelRMS(out, channel: 0, from: 12_000, to: 24_000)) - Signal.dB(Signal.channelRMS(input, channel: 0, from: 12_000, to: 24_000))
        #expect(abs(d + 6) < 0.05)
    }

    @Test("Balance fully right silences the left channel")
    func balance() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.balance = 1 })
        let out = run(chain, Signal.sine(frequency: 1000, sampleRate: sr, frames: 4800))
        #expect(Signal.channelRMS(out, channel: 0, from: 100, to: 4800) == 0)
        #expect(Signal.channelRMS(out, channel: 1, from: 100, to: 4800) > 0.3)
    }

    @Test("Mono sums a left-only signal equally into both channels")
    func mono() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.mono = 1; $0.limiter_enabled = 0 })
        let out = run(chain, Signal.sine(frequency: 1000, sampleRate: sr, frames: 4800, right: false))
        let l = Signal.channelRMS(out, channel: 0, from: 1000, to: 4800)
        let r = Signal.channelRMS(out, channel: 1, from: 1000, to: 4800)
        #expect(abs(l - r) < 1e-6)
        #expect(abs(Signal.dB(l) - Signal.dB(0.25 / 2.0.squareRoot())) < 0.05)
    }

    @Test("Compressor reduces a loud steady signal by the expected amount")
    func compressor() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params {
            $0.compressor_enabled = 1; $0.comp_threshold_db = -20; $0.comp_ratio = 4
            $0.comp_attack_ms = 5; $0.comp_release_ms = 100; $0.limiter_enabled = 0
        })
        // Square-ish level: a 0 dBFS-peak sine is 20 dB over threshold -> 15 dB reduction at 4:1.
        let input = Signal.sine(frequency: 1000, sampleRate: sr, frames: 48_000, amplitude: 1)
        let out = run(chain, input)
        let reduction = Signal.dB(Signal.channelRMS(input, channel: 0, from: 24_000, to: 48_000))
            - Signal.dB(Signal.channelRMS(out, channel: 0, from: 24_000, to: 48_000))
        #expect(abs(reduction - 15) < 1.0, "reduction \(reduction)")
    }

    @Test("Loudness normaliser lifts quiet audio toward the target, bounded by max gain")
    func agc() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { $0.agc_enabled = 1; $0.agc_target_db = -18; $0.agc_max_gain_db = 12 })
        let input = Signal.sine(frequency: 1000, sampleRate: sr, frames: 48_000 * 12, amplitude: 0.02) // ~ -37 dBFS RMS
        let out = run(chain, input)
        let end = input.count / 2
        let boost = Signal.dB(Signal.channelRMS(out, channel: 0, from: end - 48_000, to: end))
            - Signal.dB(Signal.channelRMS(input, channel: 0, from: end - 48_000, to: end))
        #expect(boost > 10 && boost <= 12.05, "boost \(boost)")
    }

    @Test("NaN and infinity from an app are scrubbed and do not poison later audio")
    func nanSafety() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params { setBand(&$0, 0, .peak, 1000, 6, 1) })
        var input = Signal.sine(frequency: 1000, sampleRate: sr, frames: 9600)
        input[200] = .nan; input[201] = .infinity
        let out = run(chain, input)
        let allFinite = out.allSatisfy { $0.isFinite }
        #expect(allFinite)
        #expect(Signal.channelRMS(out, channel: 0, from: 4800, to: 9600) > 0.2)
    }

    @Test("Silence in gives silence out with EQ, dynamics and AGC enabled")
    func silence() {
        let chain = ProcessingChain(sampleRate: sr)
        chain.setParameters(params {
            setBand(&$0, 0, .lowShelf, 100, 9, 0.7); $0.compressor_enabled = 1; $0.comp_ratio = 3; $0.agc_enabled = 1
        })
        let out = run(chain, [Float](repeating: 0, count: 96_000))
        #expect(Signal.peak(out) == 0)
    }

    @Test("Meter reports the processed level")
    func meter() {
        let chain = ProcessingChain(sampleRate: sr)
        _ = run(chain, Signal.sine(frequency: 1000, sampleRate: sr, frames: 4800))
        let m = chain.meter.read()
        #expect(abs(m.peak - 0.5) < 0.01)
        #expect(abs(Double(m.rms) - 0.5 / 2.0.squareRoot()) < 0.02)
    }
}

@Suite("Limiter guarantees")
struct LimiterPropertyTests {
    /// Regression: with a delay of `window` (not `window - 1`) a single-sample spike right after
    /// silence slipped through above the ceiling. Exhaustively place a 1-sample spike at every
    /// offset within a block and check the ceiling holds.
    @Test("Single-sample spikes at every position never exceed the ceiling")
    func singleSampleSpikes() {
        for offset in 0..<200 {
            let limiter = LookaheadLimiter(sampleRate: 48_000)
            var data = [Float](repeating: 0, count: 1024)
            data[2 * (100 + offset)] = 5.0
            data.withUnsafeMutableBufferPointer { _ = limiter.process($0.baseAddress!, frames: 512, ceiling: 0.5) }
            #expect(Signal.peak(data) <= 0.5 + 1e-6, "offset \(offset)")
        }
    }

    @Test("Random full-scale noise at +12 dB never exceeds the ceiling")
    func randomNoise() {
        var rng = SystemRandomNumberGenerator()
        let limiter = LookaheadLimiter(sampleRate: 44_100)
        var data = (0..<88_200).map { _ in Float.random(in: -4...4, using: &rng) }
        data.withUnsafeMutableBufferPointer { _ = limiter.process($0.baseAddress!, frames: 44_100, ceiling: 0.89) }
        #expect(Signal.peak(data) <= 0.89 + 1e-6)
    }
}

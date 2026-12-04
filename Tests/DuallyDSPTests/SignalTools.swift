import CDuallyRT
import Foundation
@testable import DuallyDSP

/// Deterministic synthetic signals and measurements for numeric DSP verification.
enum Signal {
    /// Interleaved stereo sine. `right` lets a test drive channels differently.
    static func sine(frequency: Double, sampleRate: Double, frames: Int, amplitude: Float = 0.5,
                     left: Bool = true, right: Bool = true) -> [Float] {
        var out = [Float](repeating: 0, count: frames * 2)
        for n in 0..<frames {
            let s = amplitude * Float(sin(2 * Double.pi * frequency * Double(n) / sampleRate))
            out[2 * n] = left ? s : 0
            out[2 * n + 1] = right ? s : 0
        }
        return out
    }

    static func rms(_ x: ArraySlice<Float>) -> Double {
        guard !x.isEmpty else { return 0 }
        return (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot()
    }

    /// RMS of one channel over a frame range.
    static func channelRMS(_ x: [Float], channel: Int, from: Int, to: Int) -> Double {
        var sum = 0.0
        for n in from..<to { let v = Double(x[2 * n + channel]); sum += v * v }
        return (sum / Double(to - from)).squareRoot()
    }

    static func dB(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

    static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }
}

/// Runs a chain over a whole signal in device-sized blocks, like the IOProc does.
func run(_ chain: ProcessingChain, _ input: [Float], block: Int = 512) -> [Float] {
    var data = input
    let frames = data.count / 2
    data.withUnsafeMutableBufferPointer { buf in
        var offset = 0
        while offset < frames {
            let n = min(block, frames - offset)
            chain.process(buf.baseAddress! + 2 * offset, frames: n)
            offset += n
        }
    }
    return data
}

func params(_ configure: (inout du_chain_params) -> Void) -> du_chain_params {
    var p = ProcessingChain.neutralParameters()
    configure(&p)
    return p
}

func setBand(_ p: inout du_chain_params, _ index: Int, _ type: FilterType, _ f: Float, _ gain: Float, _ q: Float) {
    withUnsafeMutablePointer(to: &p.bands) { ptr in
        ptr.withMemoryRebound(to: du_band.self, capacity: Int(DU_MAX_BANDS)) { bands in
            bands[index] = du_band(type: type.rawValue, enabled: 1, frequency: f, gain_db: gain, q: q)
        }
    }
    p.band_count = max(p.band_count, Int32(index + 1))
    p.eq_enabled = 1
}

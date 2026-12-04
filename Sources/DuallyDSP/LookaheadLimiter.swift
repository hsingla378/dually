import Foundation

/// Stereo-linked look-ahead peak limiter with a hard guarantee: no output sample exceeds the ceiling.
///
/// For each input frame the required gain r[n] = min(1, ceiling / max(|L|,|R|)) is computed.
/// A sliding-window minimum over W frames (monotonic deque, O(1) amortised) gives m[n]; a W-frame
/// moving average of m gives a smooth gain curve. The audio is delayed by W-1 frames, so when frame
/// t is output every averaged term includes r[t]: the applied gain is <= r[t], i.e. no overshoot.
/// Release is a one-pole glide upwards only, which can only lower the gain further.
///
/// Latency: W-1 frames (~1.5 ms). All buffers are preallocated; `process` is real-time safe.
public final class LookaheadLimiter: @unchecked Sendable {
    public let window: Int
    public var latency: Int { window - 1 }

    // Delay line of exactly `window - 1` frames: the no-overshoot proof depends on this length.
    private let delayLength: Int
    private let delayL: UnsafeMutablePointer<Float>
    private let delayR: UnsafeMutablePointer<Float>
    private var delayPos = 0

    // Monotonic deque for the sliding minimum (ring buffer of capacity `window`).
    private let dqVal: UnsafeMutablePointer<Float>
    private let dqIdx: UnsafeMutablePointer<Int>
    private var dqHead = 0, dqCount = 0
    private var frameIndex = 0

    // Moving-average ring of m[n].
    private let avgRing: UnsafeMutablePointer<Float>
    private var avgPos = 0
    private var avgSum: Double = 0

    private var released: Float = 1
    private let releaseCoef: Float

    public init(sampleRate: Double, lookaheadSeconds: Double = 0.0015, releaseSeconds: Double = 0.08) {
        window = max(2, Int((lookaheadSeconds * sampleRate).rounded()))
        releaseCoef = Float(exp(-1.0 / (releaseSeconds * sampleRate)))
        delayLength = window - 1
        delayL = .allocate(capacity: delayLength); delayL.initialize(repeating: 0, count: delayLength)
        delayR = .allocate(capacity: delayLength); delayR.initialize(repeating: 0, count: delayLength)
        dqVal = .allocate(capacity: window); dqVal.initialize(repeating: 1, count: window)
        dqIdx = .allocate(capacity: window); dqIdx.initialize(repeating: 0, count: window)
        avgRing = .allocate(capacity: window); avgRing.initialize(repeating: 1, count: window)
        avgSum = Double(window)
    }

    deinit {
        delayL.deallocate(); delayR.deallocate(); dqVal.deallocate(); dqIdx.deallocate(); avgRing.deallocate()
    }

    /// Limits in place. Returns the maximum gain reduction applied in this block, in dB (>= 0).
    @discardableResult
    public func process(_ io: UnsafeMutablePointer<Float>, frames: Int, ceiling: Float) -> Float {
        let w = window
        var minGain: Float = 1
        for f in 0..<frames {
            let inL = io[2 * f], inR = io[2 * f + 1]
            let peak = max(abs(inL), abs(inR))
            let required: Float = peak > ceiling ? ceiling / peak : 1

            // Push into the monotonic deque (values increasing from head to tail).
            while dqCount > 0 {
                let tail = (dqHead + dqCount - 1) % w
                if dqVal[tail] >= required { dqCount -= 1 } else { break }
            }
            let slot = (dqHead + dqCount) % w
            dqVal[slot] = required; dqIdx[slot] = frameIndex; dqCount += 1
            // Expire the head once it leaves the window [frameIndex - w + 1, frameIndex].
            if dqIdx[dqHead] <= frameIndex - w { dqHead = (dqHead + 1) % w; dqCount -= 1 }
            let windowMin = dqVal[dqHead]

            // Moving average over the last w window minima.
            avgSum += Double(windowMin - avgRing[avgPos])
            avgRing[avgPos] = windowMin
            avgPos = (avgPos + 1) % w
            var g = Float(avgSum / Double(w))

            // Release: rise slowly, fall immediately.
            if g > released { g = released + (g - released) * (1 - releaseCoef) }
            released = g

            // Delay line: output the frame from w-1 frames ago.
            let outL = delayL[delayPos], outR = delayR[delayPos]
            delayL[delayPos] = inL; delayR[delayPos] = inR
            delayPos += 1; if delayPos == delayLength { delayPos = 0 }

            // Final safety clamp guards against float rounding at the boundary.
            io[2 * f] = max(-ceiling, min(outL * g, ceiling))
            io[2 * f + 1] = max(-ceiling, min(outR * g, ceiling))
            if g < minGain { minGain = g }
            frameIndex &+= 1
        }
        // Keep frameIndex bounded relative to the deque indices (wraps far beyond any session).
        return minGain < 1 ? -20 * log10f(max(minGain, 1e-6)) : 0
    }

    /// Delays without limiting so latency stays constant when the limiter is toggled.
    public func passThrough(_ io: UnsafeMutablePointer<Float>, frames: Int) {
        for f in 0..<frames {
            let outL = delayL[delayPos], outR = delayR[delayPos]
            delayL[delayPos] = io[2 * f]; delayR[delayPos] = io[2 * f + 1]
            delayPos += 1; if delayPos == delayLength { delayPos = 0 }
            io[2 * f] = outL; io[2 * f + 1] = outR
        }
    }
}

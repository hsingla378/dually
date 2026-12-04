import CDuallyRT
import Foundation

/// Lock-free level meter. The audio thread is the single writer; one UI/diagnostic thread reads.
public final class LevelMeter: @unchecked Sendable {
    // [0] cumulative sum of squares (double bits), [1] cumulative frame count
    private let accum = UnsafeMutablePointer<UInt64>.allocate(capacity: 2)
    private let peak = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
    private var lastSum: Double = 0
    private var lastFrames: UInt64 = 0

    public init() {
        accum.initialize(repeating: 0, count: 2)
        peak.initialize(to: 0)
    }

    deinit {
        accum.deallocate()
        peak.deallocate()
    }

    /// Real-time safe. `sumSquares` is the sum over all samples / channels of one buffer, `frames`
    /// the number of samples it covers.
    @inline(__always)
    public func accumulate(sumSquares: Double, samples: Int, peak p: Float) {
        du_store_double(accum, du_load_double(accum) + sumSquares)
        du_store_u64(accum + 1, du_load_u64(accum + 1) + UInt64(samples))
        du_max_float(peak, p)
    }

    /// Returns RMS and peak (linear, 0...) since the previous read and resets the peak.
    public func read() -> (rms: Float, peak: Float) {
        let sum = du_load_double(accum)
        let frames = du_load_u64(accum + 1)
        let dSum = sum - lastSum
        let dFrames = frames &- lastFrames
        lastSum = sum
        lastFrames = frames
        let rms = dFrames > 0 ? Float((max(dSum, 0) / Double(dFrames)).squareRoot()) : 0
        return (rms, du_exchange_float(peak, 0))
    }

    public static func dB(_ linear: Float) -> Float { linear > 0 ? 20 * log10(linear) : -.infinity }
}

/// A real-time safe float parameter (e.g. gain) written by the UI and read by the audio thread.
public final class AtomicFloat: @unchecked Sendable {
    private let storage = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
    public init(_ value: Float) { storage.initialize(to: 0); du_store_float(storage, value) }
    deinit { storage.deallocate() }
    public var value: Float {
        @inline(__always) get { du_load_float(storage) }
        set { du_store_float(storage, newValue) }
    }
}

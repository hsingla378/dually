import AudioToolbox
import CoreAudio
import Foundation
import DuallyAudio

// Real-time contexts for the lab tool. Each is a final class whose pointer is passed to a C IOProc.
// Nothing in the IOProcs allocates, locks, logs or calls into Objective-C.

@inline(__always)
func measure(_ buffer: AudioBuffer) -> (sumSquares: Double, samples: Int, peak: Float) {
    guard let data = buffer.mData else { return (0, 0, 0) }
    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
    let samples = data.assumingMemoryBound(to: Float.self)
    var sum: Double = 0
    var peak: Float = 0
    for i in 0..<count {
        let s = samples[i]
        sum += Double(s * s)
        let a = abs(s)
        if a > peak { peak = a }
    }
    return (sum, count, peak)
}

/// Sine generator writing to every channel of every output buffer of a device.
final class ToneContext {
    var phase: Double = 0
    let phaseIncrement: Double
    let amplitude: Float
    let meter = LevelMeter()

    init(frequency: Double, sampleRate: Double, amplitudeDB: Float) {
        phaseIncrement = 2 * .pi * frequency / sampleRate
        amplitude = powf(10, amplitudeDB / 20)
    }
}

let toneIOProc: AudioDeviceIOProc = { _, _, _, _, outOutputData, _, clientData in
    guard let clientData else { return noErr }
    let ctx = Unmanaged<ToneContext>.fromOpaque(clientData).takeUnretainedValue()
    let outputs = UnsafeMutableAudioBufferListPointer(outOutputData)
    guard let first = outputs.first, first.mNumberChannels > 0 else { return noErr }
    let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
    var phase = ctx.phase
    for buffer in outputs {
        guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let channels = Int(buffer.mNumberChannels)
        phase = ctx.phase
        for frame in 0..<frames {
            let sample = ctx.amplitude * Float(sin(phase))
            for ch in 0..<channels { data[frame * channels + ch] = sample }
            phase += ctx.phaseIncrement
            if phase > 2 * .pi { phase -= 2 * .pi }
        }
    }
    ctx.phase = phase
    let m = measure(outputs[0])
    ctx.meter.accumulate(sumSquares: m.sumSquares, samples: m.samples, peak: m.peak)
    return noErr
}

/// Reads all input buffers of a device and meters them.
final class InputMeterContext {
    let meter = LevelMeter()
}

let inputMeterIOProc: AudioDeviceIOProc = { _, _, inInputData, _, _, _, clientData in
    guard let clientData else { return noErr }
    let ctx = Unmanaged<InputMeterContext>.fromOpaque(clientData).takeUnretainedValue()
    let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    for buffer in inputs {
        let m = measure(buffer)
        ctx.meter.accumulate(sumSquares: m.sumSquares, samples: m.samples, peak: m.peak)
    }
    return noErr
}

/// Tap -> (gain) -> device output. Meters the tap signal before gain ("in") and what we write ("out").
final class TapReplayContext {
    let tapBufferIndex: Int          // index of the (interleaved stereo) tap buffer in the input list
    let selfTapIndex: Int            // -1 = no anti-ducking; else index of our own (unmuted) self-tap
    let render: Bool                 // false = meter only, write silence
    let gain: AtomicFloat
    let meterIn = LevelMeter()
    let meterOut = LevelMeter()
    let meterSelf = LevelMeter()
    let compensationDB = AtomicFloat(0)
    var smoothedGain: Float
    // Closed-loop ducking estimator state (audio thread only).
    var windowWritten: Double = 0
    var windowSelf: Double = 0
    var windowFrames = 0
    let windowLength: Int
    var compensation: Float = 1
    var compensationTarget: Float = 1
    var lastWindowWritten: Double = 0
    // v3 aligned estimator
    var writtenRing = [Double](repeating: 0, count: 64)   // allocated once, before IO starts
    var cycle = 0
    var lag = -1
    var firstWriteCycle = -1
    var duckSmoothed: Double = 1
    let lagValue = AtomicFloat(-1)

    init(tapBufferIndex: Int, selfTapIndex: Int, render: Bool, gain: Float, sampleRate: Double) {
        self.tapBufferIndex = tapBufferIndex
        self.selfTapIndex = selfTapIndex
        self.render = render
        self.gain = AtomicFloat(gain)
        self.smoothedGain = gain
        self.windowLength = Int(sampleRate * 0.02)
    }
}

let tapReplayIOProc: AudioDeviceIOProc = { _, _, inInputData, _, outOutputData, _, clientData in
    guard let clientData else { return noErr }
    let ctx = Unmanaged<TapReplayContext>.fromOpaque(clientData).takeUnretainedValue()
    let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    let outputs = UnsafeMutableAudioBufferListPointer(outOutputData)
    guard ctx.tapBufferIndex < inputs.count else { return noErr }
    let tap = inputs[ctx.tapBufferIndex]
    let m = measure(tap)
    ctx.meterIn.accumulate(sumSquares: m.sumSquares, samples: m.samples, peak: m.peak)

    guard ctx.render, let src = tap.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
    let srcChannels = max(Int(tap.mNumberChannels), 1)
    let frames = Int(tap.mDataByteSize) / (MemoryLayout<Float>.size * srcChannels)
    let target = ctx.gain.value
    var g = ctx.smoothedGain
    let step = frames > 0 ? (target - g) / Float(frames) : 0

    // Write into the first output buffer (the main device's first stream).
    guard let out = outputs.first, let dst = out.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
    let dstChannels = Int(out.mNumberChannels)
    let dstFrames = Int(out.mDataByteSize) / (MemoryLayout<Float>.size * max(dstChannels, 1))
    let n = min(frames, dstFrames)
    for f in 0..<n {
        g += step
        let l = src[f * srcChannels] * g
        let r = (srcChannels > 1 ? src[f * srcChannels + 1] : src[f * srcChannels]) * g
        if dstChannels == 1 {
            dst[f] = 0.5 * (l + r)
        } else {
            dst[f * dstChannels] = l
            dst[f * dstChannels + 1] = r
            if dstChannels > 2 { for ch in 2..<dstChannels { dst[f * dstChannels + ch] = 0 } }
        }
    }
    ctx.smoothedGain = target

    // Anti-ducking v3: aligned estimation of the system's ducking gain.
    // The self-tap returns our own output after ducking, `lag` IO cycles later. Keeping a ring of the
    // energy we wrote per cycle lets us compare like with like: duck = sqrt(E_self[k] / E_written[k-lag]).
    // That ratio is the pure system gain (independent of our compensation), so the loop cannot hunt.
    if ctx.selfTapIndex >= 0, ctx.selfTapIndex < inputs.count {
        let selfBuf = inputs[ctx.selfTapIndex]
        let selfM = measure(selfBuf)
        ctx.meterSelf.accumulate(sumSquares: selfM.sumSquares, samples: selfM.samples, peak: selfM.peak)
        let selfE = selfM.sumSquares / Double(max(Int(selfBuf.mNumberChannels), 1))

        // Estimate first (from history), then apply the compensation to this cycle's output.
        if ctx.lag < 0 {
            // Latency detection: first cycle we wrote audio vs first cycle the self-tap returned audio.
            if ctx.firstWriteCycle >= 0 && selfE > 1e-10 { ctx.lag = ctx.cycle - ctx.firstWriteCycle }
        } else if ctx.cycle - ctx.lag >= 0 {
            let ring = ctx.writtenRing.count
            let wE = ctx.writtenRing[(ctx.cycle - ctx.lag) % ring]
            if wE > 1e-6 {                              // enough signal to measure (> ~ -60 dBFS)
                let duck = max((selfE / wE).squareRoot(), 0.01)
                ctx.duckSmoothed = ctx.duckSmoothed * 0.5 + duck * 0.5   // 2-cycle smoothing
                let needed = Float(max(1, min(1 / ctx.duckSmoothed, 100)))
                // Overshoot guard: if the measured duck in THIS cycle says we're loud, cut at once.
                ctx.compensationTarget = min(needed, Float(max(1, 1 / duck)))
            } else if selfE < 1e-12 && wE > 1e-8 {
                ctx.compensationTarget = 1                    // self-tap went silent: fail safe
            }
        }
        let c0 = ctx.compensation, t = ctx.compensationTarget
        let maxUp = powf(10, (1.5 * Float(n) / 480) / 20)   // rise <= 1.5 dB per 10 ms
        let next: Float = t < c0 ? t : min(t, c0 * maxUp)
        let stepC = (next - c0) / Float(max(n, 1))
        var c = c0
        for f in 0..<n {
            c += stepC
            for ch in 0..<dstChannels { dst[f * dstChannels + ch] *= c }
        }
        ctx.compensation = next
        let written = measure(out)
        let wNow = written.sumSquares / Double(max(dstChannels, 1))
        ctx.writtenRing[ctx.cycle % ctx.writtenRing.count] = wNow
        if ctx.firstWriteCycle < 0 && wNow > 1e-10 { ctx.firstWriteCycle = ctx.cycle }
        ctx.cycle += 1
        ctx.compensationDB.value = 20 * log10f(ctx.compensation)
        ctx.lagValue.value = Float(ctx.lag)
    }
    let mo = measure(out)
    ctx.meterOut.accumulate(sumSquares: mo.sumSquares, samples: mo.samples, peak: mo.peak)
    return noErr
}

/// Records the RMS of every input IO cycle with its host time, for timeline analysis (onset bursts,
/// ducking dips). Storage is preallocated; the IOProc only writes into it.
final class SeriesMeterContext {
    let capacity: Int
    let times: UnsafeMutablePointer<UInt64>
    let levels: UnsafeMutablePointer<Float>
    let peaks: UnsafeMutablePointer<Float>
    var count = 0

    init(capacity: Int = 100_000) {
        self.capacity = capacity
        times = .allocate(capacity: capacity)
        levels = .allocate(capacity: capacity)
        peaks = .allocate(capacity: capacity)
    }

    deinit { times.deallocate(); levels.deallocate(); peaks.deallocate() }
}

let seriesMeterIOProc: AudioDeviceIOProc = { _, _, inInputData, inInputTime, _, _, clientData in
    guard let clientData else { return noErr }
    let ctx = Unmanaged<SeriesMeterContext>.fromOpaque(clientData).takeUnretainedValue()
    guard ctx.count < ctx.capacity else { return noErr }
    let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    var sum: Double = 0, n = 0
    var peak: Float = 0
    for b in inputs {
        let m = measure(b)
        sum += m.sumSquares; n += m.samples
        peak = max(peak, m.peak)
    }
    ctx.times[ctx.count] = inInputTime.pointee.mHostTime
    ctx.levels[ctx.count] = n > 0 ? Float((sum / Double(n)).squareRoot()) : 0
    ctx.peaks[ctx.count] = peak
    ctx.count += 1
    return noErr
}

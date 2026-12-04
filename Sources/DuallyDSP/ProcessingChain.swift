import CDuallyRT
import Foundation

/// The per-pipeline real-time DSP chain. Operates in place on interleaved stereo Float32.
///
/// Signal flow:
///   preamp -> EQ (up to DU_MAX_BANDS = 32 biquads: app + device + system layers) -> width / mono / swap / balance -> compressor -> loudness AGC
///   -> volume (smoothed) -> look-ahead peak limiter -> meter
///
/// Threading contract:
///   * `setParameters` is called from one non-real-time thread (the engine's control thread).
///   * `process` is called only from the audio IO thread. It never allocates, locks, or blocks.
///   * Parameters travel through a seqlock; a torn read is detected and the previous block is kept.
public final class ProcessingChain: @unchecked Sendable {
    public static let maxFrames = 8192

    public let sampleRate: Double
    public let meter = LevelMeter()
    /// Gain reduction applied by the limiter in the last callback, in dB (>= 0). Diagnostic only.
    public let limiterReductionDB = AtomicFloat(0)

    // Shared parameter block (writer: control thread, reader: audio thread).
    private let seq = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
    private let shared = UnsafeMutablePointer<du_chain_params>.allocate(capacity: 1)

    // ---- Everything below is owned by the audio thread after construction. ----
    private let lastSeen = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
    private let target = UnsafeMutablePointer<du_chain_params>.allocate(capacity: 1)

    // EQ smoothing state per band.
    private let curGain = UnsafeMutablePointer<Double>.allocate(capacity: Int(DU_MAX_BANDS))
    private let curLogFreq = UnsafeMutablePointer<Double>.allocate(capacity: Int(DU_MAX_BANDS))
    private let curQ = UnsafeMutablePointer<Double>.allocate(capacity: Int(DU_MAX_BANDS))
    private let curType = UnsafeMutablePointer<Int32>.allocate(capacity: Int(DU_MAX_BANDS))
    private let coeffs = UnsafeMutablePointer<BiquadCoefficients>.allocate(capacity: Int(DU_MAX_BANDS))
    private let stateL = UnsafeMutablePointer<BiquadState>.allocate(capacity: Int(DU_MAX_BANDS))
    private let stateR = UnsafeMutablePointer<BiquadState>.allocate(capacity: Int(DU_MAX_BANDS))
    private var bandsInitialised = false

    private var gain: Float = 1           // smoothed volume
    private var preamp: Float = 1         // smoothed preamp
    private let gainCoef: Float           // per-sample one-pole coefficient (~15 ms)

    private var compEnvDB: Float = 0      // compressor gain-reduction envelope

    // Loudness AGC state.
    private var kPre = BiquadCoefficients.identity, kHP = BiquadCoefficients.identity
    private var kPreL = BiquadState(), kPreR = BiquadState(), kHPL = BiquadState(), kHPR = BiquadState()
    private var agcMeanSquare: Double = 0
    private var agcGainDB: Float = 0
    private var agcPrimed = false

    private let limiter: LookaheadLimiter

    public var latencyFrames: Int { limiter.latency }

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        gainCoef = Float(exp(-1.0 / (0.015 * sampleRate)))
        limiter = LookaheadLimiter(sampleRate: sampleRate)
        seq.initialize(to: 0)
        lastSeen.initialize(to: UInt32.max)
        shared.initialize(to: ProcessingChain.neutralParameters())
        target.initialize(to: ProcessingChain.neutralParameters())
        curGain.initialize(repeating: 0, count: Int(DU_MAX_BANDS))
        curLogFreq.initialize(repeating: log2(1000), count: Int(DU_MAX_BANDS))
        curQ.initialize(repeating: 1, count: Int(DU_MAX_BANDS))
        curType.initialize(repeating: -1, count: Int(DU_MAX_BANDS))
        coeffs.initialize(repeating: .identity, count: Int(DU_MAX_BANDS))
        stateL.initialize(repeating: BiquadState(), count: Int(DU_MAX_BANDS))
        stateR.initialize(repeating: BiquadState(), count: Int(DU_MAX_BANDS))
        kPre = .design(type: .highShelf, frequency: 1681.97, gainDB: 3.9998, q: 0.7072, sampleRate: sampleRate)
        kHP = .design(type: .highPass, frequency: 38.135, gainDB: 0, q: 0.5003, sampleRate: sampleRate)
    }

    deinit {
        seq.deallocate(); shared.deallocate(); lastSeen.deallocate(); target.deallocate()
        curGain.deallocate(); curLogFreq.deallocate(); curQ.deallocate(); curType.deallocate()
        coeffs.deallocate(); stateL.deallocate(); stateR.deallocate()
    }

    public static func neutralParameters() -> du_chain_params {
        var p = du_chain_params()
        p.gain = 1
        p.stereo_width = 1
        p.limiter_enabled = 1
        p.limiter_ceiling_db = -0.5
        p.comp_ratio = 1
        p.comp_attack_ms = 10
        p.comp_release_ms = 150
        p.agc_target_db = -18
        p.agc_max_gain_db = 12
        return p
    }

    /// Publishes a new parameter block. Call from a single non-real-time thread.
    public func setParameters(_ parameters: du_chain_params) {
        var p = parameters
        withUnsafePointer(to: &p) { src in
            du_seq_write(seq, shared, src, MemoryLayout<du_chain_params>.size)
        }
    }

    /// Sets the starting volume before the first callback so audio never starts at the wrong level
    /// (avoids the "full-volume burst" users report from other tap-based mixers).
    public func primeGain(_ value: Float) { gain = value }

    // MARK: - Real-time processing

    /// Processes `frames` interleaved stereo frames in place. Real-time safe.
    public func process(_ io: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        _ = du_seq_read(seq, lastSeen, target, shared, MemoryLayout<du_chain_params>.size)
        let p = target.pointee
        let bypass = p.bypass != 0

        // 0. Sanitise: a single NaN/Inf from a misbehaving app would otherwise poison the IIR
        //    filter state and the limiter forever (permanent silence or noise).
        for i in 0..<(frames * 2) where !io[i].isFinite { io[i] = 0 }

        // 1. Preamp + EQ
        if !bypass && p.eq_enabled != 0 {
            let targetPre = dbToLinear(p.preamp_db)
            var pre = preamp
            if abs(targetPre - pre) > 1e-6 || abs(pre - 1) > 1e-6 {
                for f in 0..<frames {
                    pre = targetPre + (pre - targetPre) * gainCoef
                    io[2 * f] *= pre
                    io[2 * f + 1] *= pre
                }
            }
            preamp = pre
            runEQ(io, frames: frames)
        } else {
            preamp = 1
            resetEQStateIfNeeded()
        }

        // 2. Stereo image
        if !bypass {
            let width = p.mono != 0 ? 0 : max(0, min(p.stereo_width, 2))
            let swap = p.swap_channels != 0
            if width != 1 || swap {
                for f in 0..<frames {
                    var l = io[2 * f], r = io[2 * f + 1]
                    if swap { swap_(&l, &r) }
                    if width != 1 {
                        let m = 0.5 * (l + r), s = 0.5 * (l - r) * width
                        l = m + s; r = m - s
                    }
                    io[2 * f] = l; io[2 * f + 1] = r
                }
            }
        }
        // Balance applies even in bypass: it's a listening preference, not an effect.
        let bal = max(-1, min(p.balance, 1))
        if bal != 0 {
            let lg: Float = bal > 0 ? 1 - bal : 1
            let rg: Float = bal < 0 ? 1 + bal : 1
            for f in 0..<frames { io[2 * f] *= lg; io[2 * f + 1] *= rg }
        }

        // 3. Dynamics
        if !bypass && p.compressor_enabled != 0 && p.comp_ratio > 1 { runCompressor(io, frames: frames, p) }
        if !bypass && p.agc_enabled != 0 { runAGC(io, frames: frames, p) }

        // 4. Volume (mute = smoothed ramp to zero, so muting never clicks)
        let targetGain: Float = p.muted != 0 ? 0 : max(0, min(p.gain, 4))
        var g = gain
        if abs(targetGain - g) < 1e-6 && abs(g - 1) < 1e-6 {
            // unity: nothing to do
        } else {
            for f in 0..<frames {
                g = targetGain + (g - targetGain) * gainCoef
                io[2 * f] *= g
                io[2 * f + 1] *= g
            }
            if abs(g - targetGain) < 1e-5 { g = targetGain }
        }
        gain = g

        // 5. Limiter (always last: guarantees no sample exceeds the ceiling)
        if p.limiter_enabled != 0 {
            let reduction = limiter.process(io, frames: frames, ceiling: dbToLinear(min(p.limiter_ceiling_db, 0)))
            limiterReductionDB.value = reduction
        } else {
            limiter.passThrough(io, frames: frames)
        }

        // 6. Meter
        var sum: Double = 0
        var peak: Float = 0
        for i in 0..<(frames * 2) {
            let s = io[i]
            sum += Double(s * s)
            let a = abs(s)
            if a > peak { peak = a }
        }
        meter.accumulate(sumSquares: sum, samples: frames * 2, peak: peak)
    }

    @inline(__always) private func swap_(_ a: inout Float, _ b: inout Float) { let t = a; a = b; b = t }

    @inline(__always) private func dbToLinear(_ db: Float) -> Float { powf(10, db / 20) }

    private func resetEQStateIfNeeded() {
        guard bandsInitialised else { return }
        for i in 0..<Int(DU_MAX_BANDS) { stateL[i].reset(); stateR[i].reset(); curGain[i] = 0 }
        bandsInitialised = false
    }

    private func runEQ(_ io: UnsafeMutablePointer<Float>, frames: Int) {
        let count = Int(max(0, min(target.pointee.band_count, DU_MAX_BANDS)))
        // Per-buffer smoothing factor for parameter glides (~30 ms time constant).
        let alpha = 1 - exp(-Double(frames) / (0.03 * sampleRate))
        withUnsafeMutablePointer(to: &target.pointee.bands) { tuplePtr in
            tuplePtr.withMemoryRebound(to: du_band.self, capacity: Int(DU_MAX_BANDS)) { bands in
                for i in 0..<Int(DU_MAX_BANDS) {
                    let b = bands[i]
                    let active = i < count && b.enabled != 0
                    guard let type = FilterType(rawValue: b.type) else { continue }
                    // Disabled bell/shelf bands glide to 0 dB, then become transparent.
                    let tGain = active ? Double(b.gain_db) : 0
                    let tLogF = log2(Double(max(b.frequency, 10)))
                    let tQ = Double(max(b.q, 0.05))

                    if !active && !type.usesGain { curType[i] = -1; continue }
                    if curType[i] != b.type {
                        // Type changed or first use: jump to target, keep filter memory.
                        curType[i] = b.type
                        curGain[i] = bandsInitialised ? curGain[i] : tGain
                        curLogFreq[i] = tLogF
                        curQ[i] = tQ
                        coeffs[i] = .design(type: type, frequency: exp2(curLogFreq[i]), gainDB: curGain[i], q: curQ[i], sampleRate: sampleRate)
                    }
                    let moving = abs(curGain[i] - tGain) > 0.005 || abs(curLogFreq[i] - tLogF) > 0.0005 || abs(curQ[i] - tQ) > 0.0005
                    if moving {
                        curGain[i] += (tGain - curGain[i]) * alpha
                        curLogFreq[i] += (tLogF - curLogFreq[i]) * alpha
                        curQ[i] += (tQ - curQ[i]) * alpha
                        if abs(curGain[i] - tGain) <= 0.005 { curGain[i] = tGain }
                        coeffs[i] = .design(type: type, frequency: exp2(curLogFreq[i]), gainDB: curGain[i], q: curQ[i], sampleRate: sampleRate)
                    }
                    // A 0 dB bell/shelf is an identity filter: skip it entirely (bit-transparent).
                    if type.usesGain && abs(curGain[i]) < 0.005 && !moving {
                        stateL[i].reset(); stateR[i].reset()
                        continue
                    }
                    let c = coeffs[i]
                    var sl = stateL[i], sr = stateR[i]
                    for f in 0..<frames {
                        io[2 * f] = Float(sl.process(Double(io[2 * f]), c))
                        io[2 * f + 1] = Float(sr.process(Double(io[2 * f + 1]), c))
                    }
                    // Flush denormals (costly on Intel) once the filter has decayed.
                    if abs(sl.z1) < 1e-25 { sl.z1 = 0 }; if abs(sl.z2) < 1e-25 { sl.z2 = 0 }
                    if abs(sr.z1) < 1e-25 { sr.z1 = 0 }; if abs(sr.z2) < 1e-25 { sr.z2 = 0 }
                    stateL[i] = sl; stateR[i] = sr
                }
            }
        }
        bandsInitialised = true
    }

    private func runCompressor(_ io: UnsafeMutablePointer<Float>, frames: Int, _ p: du_chain_params) {
        let threshold = p.comp_threshold_db
        let ratio = max(p.comp_ratio, 1)
        let knee: Float = 6
        let att = Float(exp(-1.0 / (Double(max(p.comp_attack_ms, 0.1)) * 0.001 * sampleRate)))
        let rel = Float(exp(-1.0 / (Double(max(p.comp_release_ms, 1)) * 0.001 * sampleRate)))
        let makeup = p.comp_makeup_db
        let slope = 1 - 1 / ratio
        var env = compEnvDB
        for f in 0..<frames {
            let l = io[2 * f], r = io[2 * f + 1]
            let level = max(abs(l), abs(r))
            let levelDB = 20 * log10f(level + 1e-9)
            let over = levelDB - threshold
            var gr: Float
            if over <= -knee / 2 { gr = 0 }
            else if over >= knee / 2 { gr = over * slope }
            else { let x = over + knee / 2; gr = slope * x * x / (2 * knee) }
            env = gr > env ? att * env + (1 - att) * gr : rel * env + (1 - rel) * gr
            let g = powf(10, (makeup - env) / 20)
            io[2 * f] = l * g
            io[2 * f + 1] = r * g
        }
        compEnvDB = env
    }

    private func runAGC(_ io: UnsafeMutablePointer<Float>, frames: Int, _ p: du_chain_params) {
        // Measure K-weighted mean square of this buffer (ITU-R BS.1770 pre-filter + RLB high-pass).
        var ms: Double = 0
        var pl = kPreL, pr = kPreR, hl = kHPL, hr = kHPR
        for f in 0..<frames {
            let l = hl.process(pl.process(Double(io[2 * f]), kPre), kHP)
            let r = hr.process(pr.process(Double(io[2 * f + 1]), kPre), kHP)
            ms += l * l + r * r
        }
        kPreL = pl; kPreR = pr; kHPL = hl; kHPR = hr
        ms /= Double(frames)
        // ~3 s integration (EBU "short-term" loudness).
        let a = 1 - exp(-Double(frames) / (3.0 * sampleRate))
        let loudnessNow = 10 * log10(max(ms, 1e-12)) - 0.691
        if loudnessNow > -60 {                // gate silence: hold the gain during pauses
            if !agcPrimed { agcMeanSquare = ms; agcPrimed = true } else { agcMeanSquare += (ms - agcMeanSquare) * a }
        }
        let loudness = Float(10 * log10(max(agcMeanSquare, 1e-12)) - 0.691)
        var desired = agcPrimed ? p.agc_target_db - loudness : 0
        desired = max(-12, min(desired, max(0, p.agc_max_gain_db)))
        // Glide the applied gain slowly (~1.5 s) so the normaliser never "pumps".
        let glide = Float(1 - exp(-Double(frames) / (1.5 * sampleRate)))
        let startDB = agcGainDB
        let endDB = startDB + (desired - startDB) * glide
        let g0 = powf(10, startDB / 20), g1 = powf(10, endDB / 20)
        let step = (g1 - g0) / Float(frames)
        var g = g0
        for f in 0..<frames {
            g += step
            io[2 * f] *= g
            io[2 * f + 1] *= g
        }
        agcGainDB = endDB
    }
}

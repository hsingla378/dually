import CDuallyRT
import Foundation

/// One EQ band in Swift form. Converted to the C `du_band` when published to the audio thread.
///
/// Values are clamped to the editor's ranges whenever a band is created or decoded, because bands
/// also arrive from settings files and imported presets. A non-finite value (an AutoEQ line can say
/// "Gain nan") becomes the neutral default instead of reaching the filters.
public struct EQBand: Codable, Hashable, Sendable {
    public static let frequencyRange: ClosedRange<Float> = 20...20_000
    public static let gainRange: ClosedRange<Float> = -24...24
    public static let qRange: ClosedRange<Float> = 0.1...20

    public var type: FilterType
    public var frequency: Float
    public var gainDB: Float
    public var q: Float
    public var enabled: Bool

    public init(type: FilterType = .peak, frequency: Float, gainDB: Float = 0, q: Float = 1.0, enabled: Bool = true) {
        self.type = type
        self.frequency = Self.clamp(frequency, Self.frequencyRange, otherwise: 1000)
        self.gainDB = Self.clamp(gainDB, Self.gainRange, otherwise: 0)
        self.q = Self.clamp(q, Self.qRange, otherwise: 1)
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(type: try c.decodeIfPresent(FilterType.self, forKey: .type) ?? .peak,
                  frequency: try c.decode(Float.self, forKey: .frequency),
                  gainDB: try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? 0,
                  q: try c.decodeIfPresent(Float.self, forKey: .q) ?? 1,
                  enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true)
    }

    /// Clamps to `range`; NaN and infinity become `otherwise`.
    public static func clamp(_ value: Float, _ range: ClosedRange<Float>, otherwise: Float) -> Float {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : otherwise
    }

    /// True when the band changes the signal (a 0 dB bell or shelf is an identity filter).
    public var isAudible: Bool { enabled && (!type.usesGain || abs(gainDB) >= 0.01) }
}

/// The complete, value-typed description of what one processing chain should do.
///
/// This is the boundary between policy (settings, profiles, anti-ducking) and the real-time DSP.
/// It is built on the control thread, converted to the fixed-size C block, and published through
/// the chain's seqlock.
public struct ChainParameters: Hashable, Sendable {
    public var gain: Float = 1               // linear, 0 ... 4
    public var muted = false
    public var preampDB: Float = 0
    public var balance: Float = 0
    public var mono = false
    public var swapChannels = false
    public var bands: [EQBand] = []
    public var limiterEnabled = true
    public var limiterCeilingDB: Float = -0.5
    public var compressor: Compressor? = nil
    public var loudness: Loudness? = nil
    public var stereoWidth: Float = 1
    public var bypass = false

    public struct Compressor: Hashable, Sendable {
        public var thresholdDB: Float
        public var ratio: Float
        public var attackMS: Float
        public var releaseMS: Float
        public var makeupDB: Float
        public init(thresholdDB: Float, ratio: Float, attackMS: Float, releaseMS: Float, makeupDB: Float) {
            self.thresholdDB = thresholdDB
            self.ratio = ratio
            self.attackMS = attackMS
            self.releaseMS = releaseMS
            self.makeupDB = makeupDB
        }
    }

    public struct Loudness: Hashable, Sendable {
        public var targetDB: Float
        public var maxGainDB: Float
        public init(targetDB: Float, maxGainDB: Float) {
            self.targetDB = targetDB
            self.maxGainDB = maxGainDB
        }
    }

    public init() {}

    public static let maxBands = Int(DU_MAX_BANDS)

    /// Converts to the C parameter block. Bands beyond `DU_MAX_BANDS` and inaudible bands are dropped.
    public func cValue() -> du_chain_params {
        var p = ProcessingChain.neutralParameters()
        p.gain = max(0, min(gain, 4))
        p.muted = muted ? 1 : 0
        p.preamp_db = max(-24, min(preampDB, 24))
        p.balance = max(-1, min(balance, 1))
        p.mono = mono ? 1 : 0
        p.swap_channels = swapChannels ? 1 : 0
        let active = bands.filter(\.isAudible).prefix(Self.maxBands)
        p.eq_enabled = (active.isEmpty && preampDB == 0) ? 0 : 1
        p.band_count = Int32(active.count)
        withUnsafeMutablePointer(to: &p.bands) { tuple in
            tuple.withMemoryRebound(to: du_band.self, capacity: Self.maxBands) { out in
                for (i, b) in active.enumerated() {
                    out[i] = du_band(type: b.type.rawValue, enabled: 1,
                                     frequency: max(10, min(b.frequency, 24000)),
                                     gain_db: max(-24, min(b.gainDB, 24)),
                                     q: max(0.05, min(b.q, 40)))
                }
            }
        }
        p.limiter_enabled = limiterEnabled ? 1 : 0
        p.limiter_ceiling_db = min(limiterCeilingDB, 0)
        if let c = compressor {
            p.compressor_enabled = 1
            p.comp_threshold_db = c.thresholdDB
            p.comp_ratio = max(1, c.ratio)
            p.comp_attack_ms = c.attackMS
            p.comp_release_ms = c.releaseMS
            p.comp_makeup_db = c.makeupDB
        }
        if let l = loudness {
            p.agc_enabled = 1
            p.agc_target_db = l.targetDB
            p.agc_max_gain_db = l.maxGainDB
        }
        p.stereo_width = max(0, min(stereoWidth, 2))
        p.bypass = bypass ? 1 : 0
        return p
    }
}

extension ProcessingChain {
    public func setParameters(_ parameters: ChainParameters) { setParameters(parameters.cValue()) }
}

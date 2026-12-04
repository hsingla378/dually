import Foundation

/// Second-order IIR filter types (Robert Bristow-Johnson "Audio EQ Cookbook" designs).
public enum FilterType: Int32, Codable, CaseIterable, Sendable {
    case peak = 0
    case lowShelf = 1
    case highShelf = 2
    case lowPass = 3
    case highPass = 4
    case notch = 5
    case bandPass = 6

    public var displayName: String {
        switch self {
        case .peak: "Bell"
        case .lowShelf: "Low Shelf"
        case .highShelf: "High Shelf"
        case .lowPass: "Low Pass"
        case .highPass: "High Pass"
        case .notch: "Notch"
        case .bandPass: "Band Pass"
        }
    }

    /// Whether the gain parameter affects this filter type.
    public var usesGain: Bool { self == .peak || self == .lowShelf || self == .highShelf }

    /// Stable name used in settings and preset files (raw values are a C ABI detail).
    public var codingName: String {
        switch self {
        case .peak: "peak"
        case .lowShelf: "lowShelf"
        case .highShelf: "highShelf"
        case .lowPass: "lowPass"
        case .highPass: "highPass"
        case .notch: "notch"
        case .bandPass: "bandPass"
        }
    }

    public init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let match = FilterType.allCases.first(where: { $0.codingName == name }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown filter type \(name)"))
        }
        self = match
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(codingName)
    }
}

/// Normalised biquad coefficients (a0 == 1): y = b0 x + b1 x1 + b2 x2 - a1 y1 - a2 y2.
public struct BiquadCoefficients: Equatable, Sendable {
    public var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double

    public static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    /// Designs a filter. Frequency is clamped below Nyquist; Q is clamped to a sane range.
    /// Shelves use Q as in Equalizer APO / AutoEQ (Q = 0.707 is the cookbook slope S = 1: the
    /// steepest shelf without overshoot).
    public static func design(type: FilterType, frequency: Double, gainDB: Double, q: Double, sampleRate: Double) -> BiquadCoefficients {
        let nyquist = sampleRate / 2
        let f = min(max(frequency, 10), nyquist * 0.98)
        let q = min(max(q, 0.05), 40)
        let w0 = 2 * Double.pi * f / sampleRate
        let cosw = cos(w0), sinw = sin(w0)
        let A = pow(10, gainDB / 40)
        let alpha = sinw / (2 * q)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch type {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cosw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cosw; a2 = 1 - alpha / A
        case .lowShelf, .highShelf:
            let sqA2a = 2 * sqrt(A) * alpha
            if type == .lowShelf {
                b0 = A * ((A + 1) - (A - 1) * cosw + sqA2a)
                b1 = 2 * A * ((A - 1) - (A + 1) * cosw)
                b2 = A * ((A + 1) - (A - 1) * cosw - sqA2a)
                a0 = (A + 1) + (A - 1) * cosw + sqA2a
                a1 = -2 * ((A - 1) + (A + 1) * cosw)
                a2 = (A + 1) + (A - 1) * cosw - sqA2a
            } else {
                b0 = A * ((A + 1) + (A - 1) * cosw + sqA2a)
                b1 = -2 * A * ((A - 1) + (A + 1) * cosw)
                b2 = A * ((A + 1) + (A - 1) * cosw - sqA2a)
                a0 = (A + 1) - (A - 1) * cosw + sqA2a
                a1 = 2 * ((A - 1) - (A + 1) * cosw)
                a2 = (A + 1) - (A - 1) * cosw - sqA2a
            }
        case .lowPass:
            b0 = (1 - cosw) / 2; b1 = 1 - cosw; b2 = (1 - cosw) / 2
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        case .highPass:
            b0 = (1 + cosw) / 2; b1 = -(1 + cosw); b2 = (1 + cosw) / 2
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        case .notch:
            b0 = 1; b1 = -2 * cosw; b2 = 1
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        case .bandPass:
            b0 = alpha; b1 = 0; b2 = -alpha
            a0 = 1 + alpha; a1 = -2 * cosw; a2 = 1 - alpha
        }
        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    /// Magnitude response in dB at `frequency` (used for the EQ curve in the UI and for tests).
    public func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        // H(e^jw) = (b0 + b1 e^-jw + b2 e^-2jw) / (1 + a1 e^-jw + a2 e^-2jw)
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        let mag2 = (nr * nr + ni * ni) / max(dr * dr + di * di, 1e-300)
        return 10 * log10(max(mag2, 1e-300))
    }
}

/// Transposed direct form II state for one channel of one biquad section. Double precision keeps
/// low-frequency shelves at high sample rates numerically quiet.
public struct BiquadState: Sendable {
    public var z1: Double = 0
    public var z2: Double = 0
    public init() {}

    @inline(__always)
    public mutating func process(_ x: Double, _ c: BiquadCoefficients) -> Double {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }

    public mutating func reset() { z1 = 0; z2 = 0 }
}

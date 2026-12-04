import Foundation

/// Maps a volume slider's position to a linear gain and back.
///
/// The first three quarters of the slider cover 0...100% on a square-law curve, which follows
/// perceived loudness far better than a straight line (half way is about -12 dB, not -6 dB, and the
/// quiet end is not crammed into the first few pixels). The last quarter is the boost range, linear
/// in decibels from 0 dB to +12 dB (400%). 100% sits on a detent so it is easy to hit exactly.
public enum VolumeTaper {
    public static let unityPosition = 0.75
    public static let maxGain = Double(AppSettings.maxVolume)
    /// Positions this close to unity snap to exactly 100%.
    public static let detent = 0.015

    public static func gain(forPosition position: Double) -> Float {
        let p = min(max(position, 0), 1)
        if abs(p - unityPosition) < detent { return 1 }
        if p <= unityPosition {
            let x = p / unityPosition
            return Float(x * x)
        }
        let t = (p - unityPosition) / (1 - unityPosition)
        return Float(pow(maxGain, t))
    }

    public static func position(forGain gain: Float) -> Double {
        let g = min(max(Double(gain), 0), maxGain)
        if g <= 1 { return sqrt(g) * unityPosition }
        return unityPosition + (1 - unityPosition) * log(g) / log(maxGain)
    }

    /// The number shown next to the slider: loudness percent up to 100, gain percent above.
    public static func percent(forGain gain: Float) -> Int {
        let g = Double(max(gain, 0))
        if g <= 1 { return Int((sqrt(g) * 100).rounded()) }
        return Int((g * 100).rounded())
    }

    public static func decibels(forGain gain: Float) -> Float {
        gain > 0 ? 20 * log10(gain) : -.infinity
    }
}

import CoreAudio
import Darwin
import Foundation

/// Keeps Dually's own output from being ducked by voice-processing (call) apps.
///
/// coreaudiod lowers "other audio" on a device by -30 dB while a VoiceProcessingIO unit runs there.
/// A process that itself holds a duck request on the device is treated as a ducker and is not
/// lowered (measured, docs/EXPERIMENTS.md E9). Dually holds a request of 0.999, which lowers other
/// apps by -0.009 dB: inaudible. Releasing means requesting 1.0 again.
///
/// `AudioDeviceDuck` was public API from Mac OS X 10.7 and is still exported by CoreAudio, but it is
/// no longer in the SDK headers, so it is looked up at runtime. If a future macOS removes it,
/// `isAvailable` is false and anti-ducking reports itself unavailable instead of crashing.
///
/// Not thread-safe: call from the engine's control queue only.
public final class DuckExemption {
    private typealias DuckFn = @convention(c) (AudioObjectID, Float32, UnsafePointer<AudioTimeStamp>?, Float32) -> OSStatus
    private static let duckFn: DuckFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AudioDeviceDuck") else { return nil }
        return unsafeBitCast(sym, to: DuckFn.self)
    }()

    public static let holdLevel: Float32 = 0.999

    public static var isAvailable: Bool { duckFn != nil }

    public private(set) var held: Set<AudioObjectID> = []

    public init() {}

    /// Makes the set of held devices equal to `devices`. Returns devices that failed.
    @discardableResult
    public func reconcile(_ devices: Set<AudioObjectID>) -> [AudioObjectID] {
        guard let fn = Self.duckFn else { return Array(devices) }
        var failed: [AudioObjectID] = []
        for device in held.subtracting(devices) {
            _ = fn(device, 1.0, nil, 0)
            held.remove(device)
        }
        for device in devices.subtracting(held) {
            if fn(device, Self.holdLevel, nil, 0) == noErr { held.insert(device) } else { failed.append(device) }
        }
        return failed
    }

    public func releaseAll() { reconcile([]) }

    /// After a coreaudiod restart every device ID is new; forget the old ones without calling.
    public func forgetAll() { held.removeAll() }
}

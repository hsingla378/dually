import AudioToolbox
import CoreAudio
import Foundation

/// The output device's own (hardware or driver) volume and mute, as the menu bar volume shows it.
/// Uses the "virtual main volume", which the HAL synthesises for devices that only expose
/// per-channel volume (most USB and Bluetooth outputs). Read through the ordinary AudioObject API:
/// the old AudioHardwareService functions are deprecated.
public enum SystemVolume {
    private static let volumeAddress = HAL.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let muteAddress = HAL.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    public static func volume(_ device: AudioObjectID) -> Float? {
        guard HAL.has(device, volumeAddress) else { return nil }
        return try? HAL.get(device, volumeAddress, initial: Float32(0))
    }

    public static func canSetVolume(_ device: AudioObjectID) -> Bool {
        HAL.has(device, volumeAddress) && HAL.isSettable(device, volumeAddress)
    }

    @discardableResult
    public static func setVolume(_ device: AudioObjectID, _ value: Float) -> Bool {
        guard canSetVolume(device) else { return false }
        return (try? HAL.set(device, volumeAddress, Float32(max(0, min(value, 1))))) != nil
    }

    public static func isMuted(_ device: AudioObjectID) -> Bool? {
        guard HAL.has(device, muteAddress), let v = try? HAL.get(device, muteAddress, initial: UInt32(0)) else { return nil }
        return v != 0
    }

    @discardableResult
    public static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        guard HAL.has(device, muteAddress), HAL.isSettable(device, muteAddress) else { return false }
        return (try? HAL.set(device, muteAddress, UInt32(muted ? 1 : 0))) != nil
    }
}

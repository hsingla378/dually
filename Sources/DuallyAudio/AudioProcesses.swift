import CoreAudio
import Foundation

/// A process the HAL knows about (macOS 14+): any process that has a client connection to coreaudiod.
public struct AudioProcessInfo: Identifiable, Hashable, Sendable {
    public let id: AudioObjectID          // process object ID (valid until the process exits)
    public let pid: pid_t
    public let bundleID: String           // may be empty for CLI tools
    public let isRunningOutput: Bool
    public let isRunningInput: Bool
    public let deviceIDs: [AudioObjectID] // devices the process is currently doing IO on
}

public enum AudioProcesses {
    public static func allProcessObjectIDs() -> [AudioObjectID] {
        (try? HAL.getArray(HAL.systemObject, HAL.address(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)) ?? []
    }

    public static func info(_ id: AudioObjectID) -> AudioProcessInfo? {
        guard let pid = try? HAL.get(id, HAL.address(kAudioProcessPropertyPID), initial: pid_t(-1)), pid > 0 else { return nil }
        let devices = (try? HAL.getArray(id, HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput), of: AudioObjectID.self)) ?? []
        return AudioProcessInfo(
            id: id,
            pid: pid,
            bundleID: HAL.string(id, kAudioProcessPropertyBundleID) ?? "",
            isRunningOutput: (HAL.uint32(id, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0,
            isRunningInput: (HAL.uint32(id, kAudioProcessPropertyIsRunningInput) ?? 0) != 0,
            deviceIDs: devices
        )
    }

    public static func all() -> [AudioProcessInfo] { allProcessObjectIDs().compactMap(info) }

    public static func processObject(pid: pid_t) -> AudioObjectID? {
        guard let id = try? HAL.get(HAL.systemObject, HAL.address(kAudioHardwarePropertyTranslatePIDToProcessObject),
                                    qualifier: pid, initial: AudioObjectID(kAudioObjectUnknown)),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// All taps currently visible to this process (private taps of other processes are not visible).
    public static func visibleTapIDs() -> [AudioObjectID] {
        (try? HAL.getArray(HAL.systemObject, HAL.address(kAudioHardwarePropertyTapList), of: AudioObjectID.self)) ?? []
    }
}

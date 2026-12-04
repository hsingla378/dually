import CoreAudio
import Foundation

/// A snapshot of a hardware (or virtual) audio device as reported by the HAL.
public struct AudioDeviceInfo: Identifiable, Hashable, Sendable {
    public let id: AudioObjectID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let transportType: UInt32
    public let inputChannels: Int
    public let outputChannels: Int
    public let nominalSampleRate: Double
    public let isAlive: Bool
    public let isHidden: Bool
    public let classID: AudioClassID

    public var isAggregate: Bool { transportType == kAudioDeviceTransportTypeAggregate || classID == kAudioAggregateDeviceClassID }
    public var isBluetooth: Bool {
        transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }
    public var isBuiltIn: Bool { transportType == kAudioDeviceTransportTypeBuiltIn }
    public var isVirtual: Bool { transportType == kAudioDeviceTransportTypeVirtual }
    public var hasOutput: Bool { outputChannels > 0 }
    public var hasInput: Bool { inputChannels > 0 }

    public var transportName: String { Self.transportName(transportType) }

    public static func transportName(_ t: UInt32) -> String {
        switch t {
        case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
        case kAudioDeviceTransportTypeAggregate: return "Aggregate"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        case kAudioDeviceTransportTypePCI: return "PCI"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeFireWire: return "FireWire"
        case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth LE"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeAVB: return "AVB"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return "Continuity"
        case kAudioDeviceTransportTypeUnknown: return "Unknown"
        default: return fourCharCode(OSStatus(bitPattern: t))
        }
    }
}

public enum AudioDevices {
    public static func allDeviceIDs() -> [AudioObjectID] {
        (try? HAL.getArray(HAL.systemObject, HAL.address(kAudioHardwarePropertyDevices), of: AudioObjectID.self)) ?? []
    }

    public static func channelCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = HAL.address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    public static func info(_ id: AudioObjectID) -> AudioDeviceInfo? {
        guard let uid = HAL.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        return AudioDeviceInfo(
            id: id,
            uid: uid,
            name: HAL.string(id, kAudioObjectPropertyName) ?? uid,
            manufacturer: HAL.string(id, kAudioObjectPropertyManufacturer) ?? "",
            transportType: HAL.uint32(id, kAudioDevicePropertyTransportType) ?? kAudioDeviceTransportTypeUnknown,
            inputChannels: channelCount(id, scope: kAudioObjectPropertyScopeInput),
            outputChannels: channelCount(id, scope: kAudioObjectPropertyScopeOutput),
            nominalSampleRate: (try? HAL.get(id, HAL.address(kAudioDevicePropertyNominalSampleRate), initial: Float64(0))) ?? 0,
            isAlive: (HAL.uint32(id, kAudioDevicePropertyDeviceIsAlive) ?? 1) != 0,
            isHidden: (HAL.uint32(id, kAudioDevicePropertyIsHidden) ?? 0) != 0,
            classID: HAL.uint32(id, kAudioObjectPropertyClass) ?? 0
        )
    }

    public static func all() -> [AudioDeviceInfo] { allDeviceIDs().compactMap(info) }

    public static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        guard let id = try? HAL.get(HAL.systemObject, HAL.address(selector), initial: AudioObjectID(kAudioObjectUnknown)),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    public static var defaultOutput: AudioObjectID? { defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) }
    public static var defaultInput: AudioObjectID? { defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    public static var defaultSystemOutput: AudioObjectID? { defaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice) }

    public static func device(uid: String) -> AudioObjectID? {
        guard let id = try? HAL.objectForString(HAL.systemObject, HAL.address(kAudioHardwarePropertyTranslateUIDToDevice), string: uid),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Stream IDs for the given scope, in buffer-list order.
    public static func streams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> [AudioObjectID] {
        (try? HAL.getArray(device, HAL.address(kAudioDevicePropertyStreams, scope), of: AudioObjectID.self)) ?? []
    }

    public static func virtualFormat(_ stream: AudioObjectID) -> AudioStreamBasicDescription? {
        try? HAL.get(stream, HAL.address(kAudioStreamPropertyVirtualFormat), initial: AudioStreamBasicDescription())
    }

    /// The device's preferred left/right channel pair (1-based channel numbers), falling back to 1/2.
    public static func preferredStereoChannels(_ device: AudioObjectID) -> (UInt32, UInt32) {
        let pair = try? HAL.getArray(device, HAL.address(kAudioDevicePropertyPreferredChannelsForStereo, kAudioObjectPropertyScopeOutput), of: UInt32.self)
        if let pair, pair.count == 2 { return (pair[0], pair[1]) }
        return (1, 2)
    }
}

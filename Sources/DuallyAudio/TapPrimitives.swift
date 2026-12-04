import CoreAudio
@_exported import DuallyDSP
import Foundation

/// A Core Audio process tap (macOS 14.2+).
///
/// Taps are always created **private**: a private tap belongs to this process only, and coreaudiod
/// destroys it automatically if this process exits or crashes. That is the core of our fail-safe:
/// because `mutedWhenTapped` audio is only muted while a private tap exists, a crash un-mutes the
/// tapped app instead of leaving it silent.
public final class ProcessTap {
    public let id: AudioObjectID
    public let uuid: UUID
    public let format: AudioStreamBasicDescription
    public let description: CATapDescription
    private var destroyed = false

    public convenience init(processes: [AudioObjectID], muted: Bool, name: String) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.muteBehavior = muted ? .mutedWhenTapped : .unmuted
        try self.init(description: description, name: name)
    }

    /// Creates a private tap from a configured description (UUID and privacy are set here).
    public init(description: CATapDescription, name: String) throws {
        let uuid = UUID()
        description.uuid = uuid
        description.name = name
        description.isPrivate = true
        self.description = description
        var tapID = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tapID), "AudioHardwareCreateProcessTap")
        self.id = tapID
        self.uuid = uuid
        do {
            self.format = try HAL.get(tapID, HAL.address(kAudioTapPropertyFormat), initial: AudioStreamBasicDescription())
        } catch {
            AudioHardwareDestroyProcessTap(tapID)
            throw error
        }
    }

    /// Changes which processes the tap captures without recreating it (e.g. a browser started a new
    /// helper process). The aggregate device and IOProc keep running.
    public func updateProcesses(_ processes: [AudioObjectID]) throws {
        description.processes = processes
        var ref: CATapDescription = description
        var address = HAL.address(kAudioTapPropertyDescription)
        try withUnsafeMutablePointer(to: &ref) { ptr in
            try check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), ptr),
                      "set tap description")
        }
    }

    public func destroy() {
        guard !destroyed else { return }
        destroyed = true
        AudioHardwareDestroyProcessTap(id)
    }

    deinit { destroy() }
}

/// A private aggregate device that clocks one output device and pulls one or more taps as input.
/// Private aggregates are invisible to other apps and are torn down by coreaudiod when we exit.
public final class TapAggregateDevice {
    public static let uidPrefix = "dually.aggregate."
    public let id: AudioObjectID
    public let uid: String
    private var destroyed = false

    public convenience init(name: String, outputDeviceUID: String, tapUUIDs: [UUID], driftCompensation: Bool = true) throws {
        try self.init(name: name, outputDeviceUIDs: [outputDeviceUID], tapUUIDs: tapUUIDs, driftCompensation: driftCompensation)
    }

    /// The first device is the clock (main sub-device); further devices are drift-compensated to it,
    /// which is how one app plays to several outputs at once.
    public init(name: String, outputDeviceUIDs: [String], tapUUIDs: [UUID], driftCompensation: Bool = true) throws {
        precondition(!outputDeviceUIDs.isEmpty)
        let uid = Self.uidPrefix + UUID().uuidString
        let subDevices: [[String: Any]] = outputDeviceUIDs.enumerated().map { index, deviceUID in
            index == 0 ? [kAudioSubDeviceUIDKey: deviceUID]
                       : [kAudioSubDeviceUIDKey: deviceUID, kAudioSubDeviceDriftCompensationKey: 1]
        }
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUIDs[0],
            kAudioAggregateDeviceSubDeviceListKey: subDevices,
            kAudioAggregateDeviceTapListKey: tapUUIDs.map {
                [kAudioSubTapUIDKey: $0.uuidString, kAudioSubTapDriftCompensationKey: driftCompensation]
            },
        ]
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID), "AudioHardwareCreateAggregateDevice")
        self.id = deviceID
        self.uid = uid
    }

    public func destroy() {
        guard !destroyed else { return }
        destroyed = true
        AudioHardwareDestroyAggregateDevice(id)
    }

    deinit { destroy() }
}

/// Owns an IOProc registration on a device. The callback is a plain C function pointer with an
/// unretained context pointer, so the real-time thread never touches Swift reference counting
/// or closure contexts. The owner must keep `context` alive until `stop()` returns.
public final class IOProcHandle {
    public let deviceID: AudioObjectID
    public private(set) var procID: AudioDeviceIOProcID?
    private var running = false

    public init(deviceID: AudioObjectID, proc: @escaping AudioDeviceIOProc, context: UnsafeMutableRawPointer) throws {
        self.deviceID = deviceID
        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcID(deviceID, proc, context, &procID), "AudioDeviceCreateIOProcID")
        self.procID = procID
    }

    /// Tells the HAL which streams this IOProc uses. Unused streams get NULL buffers and, for input
    /// streams, are never opened: this is what keeps a device's microphone off while Dually reads a tap
    /// through an aggregate that contains that device. `enabled` must cover every stream in `scope`.
    public func setStreamUsage(scope: AudioObjectPropertyScope, enabled: [Bool]) throws {
        guard let procID, !enabled.isEmpty else { return }
        let header = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \AudioHardwareIOProcStreamUsage.mStreamIsOn) ?? 12
        let size = header + enabled.count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: max(size, MemoryLayout<AudioHardwareIOProcStreamUsage>.size), alignment: 8)
        defer { raw.deallocate() }
        let usage = raw.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = unsafeBitCast(procID, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(enabled.count)
        let flags = (raw + header).bindMemory(to: UInt32.self, capacity: enabled.count)
        for (i, on) in enabled.enumerated() { flags[i] = on ? 1 : 0 }
        var address = HAL.address(kAudioDevicePropertyIOProcStreamUsage, scope)
        try check(AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(size), raw), "set IOProc stream usage")
    }

    public func start() throws {
        guard let procID, !running else { return }
        try check(AudioDeviceStart(deviceID, procID), "AudioDeviceStart")
        running = true
    }

    /// Stops IO. `AudioDeviceStop` is synchronous with respect to the IO thread: once it returns
    /// the callback is no longer executing, so the context may be freed afterwards.
    public func stop() {
        guard let procID else { return }
        if running {
            AudioDeviceStop(deviceID, procID)
            running = false
        }
        AudioDeviceDestroyIOProcID(deviceID, procID)
        self.procID = nil
    }

    deinit { stop() }
}


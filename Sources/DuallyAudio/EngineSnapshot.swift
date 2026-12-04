import CoreAudio
import Foundation
import DuallyCore

public enum PipelineStatus: Hashable, Sendable {
    case none
    /// Verifying the System Audio Recording permission with a non-muting tap.
    case probing
    case active(reasons: [String], outputs: [String])
    case failed(String)
}

public struct AppStatus: Identifiable, Hashable, Sendable {
    public var id: AppKey { key }
    public var key: AppKey
    public var name: String
    public var bundlePath: String?
    public var pids: [Int32]
    /// Running output right now.
    public var isPlaying: Bool
    /// Playing now or within the hold window.
    public var isOutputActive: Bool
    public var usesMicrophone: Bool
    public var outputDeviceUIDs: [String]
    public var pipeline: PipelineStatus
    public var isSelf: Bool

    public init(key: AppKey, name: String, bundlePath: String? = nil, pids: [Int32] = [], isPlaying: Bool, isOutputActive: Bool,
                usesMicrophone: Bool = false, outputDeviceUIDs: [String] = [], pipeline: PipelineStatus = .none, isSelf: Bool = false) {
        self.key = key
        self.name = name
        self.bundlePath = bundlePath
        self.pids = pids
        self.isPlaying = isPlaying
        self.isOutputActive = isOutputActive
        self.usesMicrophone = usesMicrophone
        self.outputDeviceUIDs = outputDeviceUIDs
        self.pipeline = pipeline
        self.isSelf = isSelf
    }
}

public struct DeviceStatus: Identifiable, Hashable, Sendable {
    public var id: String { uid }
    public var objectID: AudioObjectID
    public var uid: String
    public var name: String
    public var transport: String
    public var hasOutput: Bool
    public var hasInput: Bool
    public var isDefaultOutput: Bool
    public var isDefaultInput: Bool
    public var isBluetooth: Bool
    public var isBuiltIn: Bool
    public var isAggregate: Bool
    public var sampleRate: Double

    public init(objectID: AudioObjectID, uid: String, name: String, transport: String, hasOutput: Bool, hasInput: Bool,
                isDefaultOutput: Bool = false, isDefaultInput: Bool = false, isBluetooth: Bool = false, isBuiltIn: Bool = false,
                isAggregate: Bool = false, sampleRate: Double = 48_000) {
        self.objectID = objectID
        self.uid = uid
        self.name = name
        self.transport = transport
        self.hasOutput = hasOutput
        self.hasInput = hasInput
        self.isDefaultOutput = isDefaultOutput
        self.isDefaultInput = isDefaultInput
        self.isBluetooth = isBluetooth
        self.isBuiltIn = isBuiltIn
        self.isAggregate = isAggregate
        self.sampleRate = sampleRate
    }
    /// A Bluetooth headset running at a call-quality rate (HFP: 8, 16 or 24 kHz).
    public var isInCallMode: Bool { isBluetooth && hasOutput && sampleRate > 0 && sampleRate < 32000 }
}

public struct EngineEvent: Hashable, Sendable, Identifiable {
    public var id: UUID = UUID()
    public var date: Date
    public var message: String
    public var isError: Bool

    public init(date: Date, message: String, isError: Bool) {
        self.date = date
        self.message = message
        self.isError = isError
    }
}

public struct EngineSnapshot: Hashable, Sendable {
    public var apps: [AppStatus] = []
    public var devices: [DeviceStatus] = []
    public var call = CallState.none
    public var permission: CapturePermission = .unknown
    /// When Dually started waiting for audio to verify the permission (nil when not waiting).
    public var permissionProbeSince: Date?
    public var antiDuckingAvailable = DuckExemption.isAvailable
    public var exemptDeviceUIDs: [String] = []
    public var skipped: [SkippedApp] = []
    public var events: [EngineEvent] = []
    public var micMuted = false
    public var isSuspended = false
    public var processingEnabled = true

    public init() {}

    public var activePipelineCount: Int {
        apps.filter { if case .active = $0.pipeline { return true } else { return false } }.count
    }
}

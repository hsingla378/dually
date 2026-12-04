import Foundation
import DuallyDSP

// The policy engine. Pure functions from "what is happening" (apps, devices, call state, settings)
// to "which apps Dually must process, where, and how". No Core Audio, no clocks, no I/O: every rule
// about when Dually touches an app's audio lives here and is unit-tested.

/// An app as the engine currently sees it: one or more processes grouped under one `AppKey`.
public struct AppActivity: Hashable, Sendable {
    public var key: AppKey
    public var name: String
    /// Core Audio process object IDs of every process in the group (sorted).
    public var processObjectIDs: [UInt32]
    public var pids: [Int32]
    /// Playing now, or within the engine's hold window after it stopped.
    public var isOutputActive: Bool
    public var isRunningOutput: Bool
    public var isRunningInput: Bool
    /// Output devices the app itself is playing to (UIDs), as reported by Core Audio.
    public var outputDeviceUIDs: [String]
    /// Dually's own process.
    public var isSelf: Bool

    public init(key: AppKey, name: String, processObjectIDs: [UInt32], pids: [Int32] = [], isOutputActive: Bool,
                isRunningOutput: Bool, isRunningInput: Bool, outputDeviceUIDs: [String], isSelf: Bool = false) {
        self.key = key
        self.name = name
        self.processObjectIDs = processObjectIDs.sorted()
        self.pids = pids
        self.isOutputActive = isOutputActive
        self.isRunningOutput = isRunningOutput
        self.isRunningInput = isRunningInput
        self.outputDeviceUIDs = outputDeviceUIDs
        self.isSelf = isSelf
    }
}

public struct OutputDevice: Hashable, Sendable {
    public var uid: String
    public var name: String
    public var isAggregate: Bool
    public var isBluetooth: Bool

    public init(uid: String, name: String, isAggregate: Bool = false, isBluetooth: Bool = false) {
        self.uid = uid
        self.name = name
        self.isAggregate = isAggregate
        self.isBluetooth = isBluetooth
    }
}

public enum CallOverride: String, Codable, Sendable, CaseIterable {
    case auto, forceOn, forceOff
}

public struct CallState: Hashable, Sendable {
    public var isActive: Bool
    /// Apps taking part in the call (using the microphone). Dually leaves their audio alone.
    public var participants: Set<AppKey>
    public var isManual: Bool

    public init(isActive: Bool = false, participants: Set<AppKey> = [], isManual: Bool = false) {
        self.isActive = isActive
        self.participants = participants
        self.isManual = isManual
    }

    public static let none = CallState()
}

/// Whether taps are known to deliver audio. macOS has no public API to check the System Audio
/// Recording permission, and a denied tap silently delivers zeros, so Dually never creates a
/// muting tap until it has seen real audio come through one.
public enum CapturePermission: String, Sendable {
    case unknown     // not yet verified this launch: only non-muting probe taps are allowed
    case granted     // a tap has delivered non-zero audio
}

public struct PipelineReasons: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let appSettings = PipelineReasons(rawValue: 1 << 0)
    public static let deviceProcessing = PipelineReasons(rawValue: 1 << 1)
    public static let systemProcessing = PipelineReasons(rawValue: 1 << 2)
    public static let antiDucking = PipelineReasons(rawValue: 1 << 3)

    public var labels: [String] {
        var l: [String] = []
        if contains(.appSettings) { l.append("app settings") }
        if contains(.deviceProcessing) { l.append("device EQ/volume") }
        if contains(.systemProcessing) { l.append("system EQ/effects") }
        if contains(.antiDucking) { l.append("anti-ducking") }
        return l
    }
}

/// One app Dually must process: tap these processes, render to these devices with these parameters.
public struct PipelinePlan: Hashable, Sendable {
    public var key: AppKey
    public var processObjectIDs: [UInt32]
    public var outputUIDs: [String]
    public var parameters: ChainParameters
    public var reasons: PipelineReasons
    /// false = permission probe: an unmuted, meter-only tap that never changes what the user hears.
    public var renders: Bool
    /// Hold a ducking exemption on the output devices (anti-ducking is on).
    public var exemptFromDucking: Bool

    public init(key: AppKey, processObjectIDs: [UInt32], outputUIDs: [String], parameters: ChainParameters,
                reasons: PipelineReasons, renders: Bool, exemptFromDucking: Bool) {
        self.key = key
        self.processObjectIDs = processObjectIDs
        self.outputUIDs = outputUIDs
        self.parameters = parameters
        self.reasons = reasons
        self.renders = renders
        self.exemptFromDucking = exemptFromDucking
    }
}

/// Apps Dually wanted to process but cannot, with the reason (shown in Diagnostics).
public struct SkippedApp: Hashable, Sendable {
    public var key: AppKey
    public var reason: String
}

public struct PlannerInput: Sendable {
    public var apps: [AppActivity]
    public var outputDevices: [OutputDevice]
    public var defaultOutputUID: String?
    public var settings: DuallySettings
    public var call: CallState
    public var permission: CapturePermission

    public init(apps: [AppActivity], outputDevices: [OutputDevice], defaultOutputUID: String?, settings: DuallySettings,
                call: CallState, permission: CapturePermission) {
        self.apps = apps
        self.outputDevices = outputDevices
        self.defaultOutputUID = defaultOutputUID
        self.settings = settings
        self.call = call
        self.permission = permission
    }
}

public struct PlannerOutput: Hashable, Sendable {
    public var pipelines: [PipelinePlan]
    public var skipped: [SkippedApp]
}

public enum CallDetector {
    /// An app is in a call while it uses the microphone, unless it is ignored or marked "never".
    public static func evaluate(apps: [AppActivity], settings: DuallySettings, override: CallOverride) -> CallState {
        let ignored = Set(settings.callDetection.ignoredApps)
        let participants = Set(apps.filter { app in
            !app.isSelf && app.isRunningInput && !ignored.contains(app.key)
                && settings.mix.settings(for: app.key).callRole != .never
        }.map(\.key))
        switch override {
        case .auto: return CallState(isActive: !participants.isEmpty, participants: participants, isManual: false)
        case .forceOn: return CallState(isActive: true, participants: participants, isManual: true)
        case .forceOff: return CallState(isActive: false, participants: [], isManual: true)
        }
    }
}

public enum Planner {
    public static func plan(_ input: PlannerInput) -> PlannerOutput {
        let s = input.settings
        guard s.general.processingEnabled else { return PlannerOutput(pipelines: [], skipped: []) }
        let mix = s.mix
        let devices = Dictionary(input.outputDevices.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let antiDuck = mix.antiDucking
        let antiDuckActive = antiDuck.mode == .always || (antiDuck.mode == .duringCalls && input.call.isActive)

        var plans: [PipelinePlan] = []
        var skipped: [SkippedApp] = []

        for app in input.apps.sorted(by: { $0.key < $1.key }) {
            guard !app.isSelf, app.isOutputActive, !app.processObjectIDs.isEmpty else { continue }
            let appSettings = mix.settings(for: app.key)
            let isParticipant = input.call.participants.contains(app.key)

            let outputs = resolveOutputs(app: app, route: appSettings.route, devices: devices, defaultUID: input.defaultOutputUID)
            guard let primary = outputs.first else {
                if !appSettings.isNeutral { skipped.append(SkippedApp(key: app.key, reason: "No output device available")) }
                continue
            }

            var reasons: PipelineReasons = []
            if !appSettings.isNeutral { reasons.insert(.appSettings) }
            // Call participants are only touched when the user adjusted them explicitly: leaving the
            // call app's audio alone keeps its echo cancellation working exactly as designed.
            if !isParticipant {
                if outputs.contains(where: { !(mix.devices[$0]?.isNeutral ?? true) }) { reasons.insert(.deviceProcessing) }
                if !mix.system.isNeutral { reasons.insert(.systemProcessing) }
                if antiDuckActive { reasons.insert(.antiDucking) }
            }
            guard !reasons.isEmpty else { continue }

            if let unsupported = outputs.first(where: { devices[$0]?.isAggregate == true }) {
                skipped.append(SkippedApp(key: app.key, reason: "Plays to an aggregate or multi-output device (\(devices[unsupported]?.name ?? unsupported)), which cannot be nested"))
                continue
            }

            let duckGain = duckGain(for: appSettings, isParticipant: isParticipant, call: input.call, antiDucking: antiDuck)
            let params = compose(app: appSettings, device: mix.devices[primary], system: mix.system,
                                 extraGain: duckGain, includeSharedLayers: !isParticipant)
            plans.append(PipelinePlan(
                key: app.key,
                processObjectIDs: app.processObjectIDs,
                outputUIDs: outputs,
                parameters: params,
                reasons: reasons,
                renders: input.permission == .granted,
                exemptFromDucking: antiDuck.mode != .off
            ))
        }
        return PlannerOutput(pipelines: plans, skipped: skipped)
    }

    /// Chooses the output device(s) for an app. Returns an empty list only when nothing is connected.
    public static func resolveOutputs(app: AppActivity, route: AppRoute, devices: [String: OutputDevice], defaultUID: String?) -> [String] {
        let usable: (String) -> Bool = { devices[$0] != nil }
        let followApp: [String] = {
            if let own = app.outputDeviceUIDs.first(where: usable) { return [own] }
            if let d = defaultUID, usable(d) { return [d] }
            return []
        }()
        switch route.mode {
        case .followApp:
            return followApp
        case .systemDefault:
            if let d = defaultUID, usable(d) { return [d] }
            return followApp
        case .preferred:
            if let first = route.deviceUIDs.first(where: usable) { return [first] }
            return followApp
        case .multiOutput:
            var seen = Set<String>()
            let all = route.deviceUIDs.filter { usable($0) && seen.insert($0).inserted }
            return all.isEmpty ? followApp : all
        }
    }

    /// Gain applied on top of the app volume while a call is active.
    public static func duckGain(for app: AppSettings, isParticipant: Bool, call: CallState, antiDucking: AntiDuckingSettings) -> Float {
        guard call.isActive, !isParticipant, antiDucking.mode != .off else { return 1 }
        switch app.duckPolicy {
        case .global: return antiDucking.mediaLevelDuringCalls
        case .never: return 1
        case .custom(let level): return level
        }
    }

    /// Layers app, device and system settings into one chain. EQ layers are concatenated (linear
    /// filters commute, so order does not matter); gains multiply; balance and mono come from the
    /// app unless it is neutral, then from the device.
    public static func compose(app: AppSettings, device: DeviceSettings?, system: SystemSettings,
                               extraGain: Float = 1, includeSharedLayers: Bool = true) -> ChainParameters {
        var p = ChainParameters()
        let device = includeSharedLayers ? (device ?? DeviceSettings()) : DeviceSettings()
        let system = includeSharedLayers ? system : SystemSettings()

        p.gain = app.volume * device.softwareVolume * extraGain
        p.muted = app.muted
        p.balance = abs(app.balance) > 0.001 ? app.balance : device.balance
        p.mono = app.mono || device.mono

        var preamp: Float = 0
        var bands: [EQBand] = []
        for eq in [app.eq, device.eq, system.eq] where eq.isActive {
            preamp += eq.preampDB
            bands += eq.bands.filter(\.isAudible).prefix(EQSettings.maxParametricBands)
        }
        p.preampDB = preamp
        p.bands = Array(bands.prefix(ChainParameters.maxBands))

        let effects = [app.effects, system.effects]
        if effects.contains(where: \.nightMode) {
            p.compressor = .init(thresholdDB: -26, ratio: 3, attackMS: 8, releaseMS: 250, makeupDB: 6)
        }
        if effects.contains(where: \.loudnessNormalization) {
            p.loudness = .init(targetDB: -20, maxGainDB: 10)
        }
        // Width: the app's own setting wins when it differs from neutral.
        p.stereoWidth = abs(app.effects.stereoWidth - 1) > 0.001 ? app.effects.stereoWidth : system.effects.stereoWidth
        p.limiterEnabled = true
        return p
    }
}

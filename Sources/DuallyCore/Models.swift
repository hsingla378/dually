import Foundation
import DuallyDSP

// Settings model. Every type decodes leniently: a missing or malformed field falls back to its
// default instead of failing the whole file, so older and newer settings files both load.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback()
    }
}

/// Stable identity of an app across launches: its bundle identifier, or `exe:<path>` for tools
/// without a bundle. Helper processes (browser renderers, Electron helpers) map to their parent app.
public struct AppKey: RawRepresentable, Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static func < (a: AppKey, b: AppKey) -> Bool { a.rawValue < b.rawValue }
    public var description: String { rawValue }
}

// MARK: - EQ and effects

public enum EQMode: String, Codable, Sendable, CaseIterable {
    case graphic, parametric
}

public struct EQSettings: Codable, Hashable, Sendable {
    public var enabled = false
    public var mode: EQMode = .graphic
    public var preampDB: Float = 0
    public var bands: [EQBand] = EQSettings.flatGraphicBands
    /// The preset these bands came from, if any (shown in the UI; edits clear it).
    public var presetID: String? = nil

    public init(enabled: Bool = false, mode: EQMode = .graphic, preampDB: Float = 0,
                bands: [EQBand] = EQSettings.flatGraphicBands, presetID: String? = nil) {
        self.enabled = enabled
        self.mode = mode
        self.preampDB = preampDB
        self.bands = bands
        self.presetID = presetID
    }

    /// ISO octave centres for the 10-band graphic EQ.
    public static let graphicFrequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    /// Octave-wide bells: Q = sqrt(2) / (2^1 - 1).
    public static let graphicQ: Float = 1.41
    public static let maxParametricBands = 10
    public static let preampRange: ClosedRange<Float> = -24...12

    public static var flatGraphicBands: [EQBand] {
        graphicFrequencies.map { EQBand(type: .peak, frequency: $0, gainDB: 0, q: graphicQ) }
    }

    public static func graphic(_ gains: [Float]) -> [EQBand] {
        zip(graphicFrequencies, gains).map { EQBand(type: .peak, frequency: $0, gainDB: $1, q: graphicQ) }
    }

    /// True when the EQ changes the signal.
    public var isActive: Bool { enabled && (abs(preampDB) >= 0.01 || bands.contains(where: \.isAudible)) }
}

extension EQSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EQSettings()
        enabled = c.value(.enabled, d.enabled)
        mode = c.value(.mode, d.mode)
        preampDB = EQBand.clamp(c.value(.preampDB, d.preampDB), EQSettings.preampRange, otherwise: 0)
        bands = c.value(.bands, d.bands)
        presetID = c.value(.presetID, d.presetID)
    }
}

public struct EffectsSettings: Codable, Hashable, Sendable {
    /// Compresses loud peaks and lifts quiet passages (late-night listening).
    public var nightMode = false
    /// Slowly normalises loudness between sources (K-weighted, ~3 s window).
    public var loudnessNormalization = false
    /// 1 = unchanged, 0 = mono, up to 2 = wider.
    public var stereoWidth: Float = 1

    public init(nightMode: Bool = false, loudnessNormalization: Bool = false, stereoWidth: Float = 1) {
        self.nightMode = nightMode
        self.loudnessNormalization = loudnessNormalization
        self.stereoWidth = stereoWidth
    }

    public var isNeutral: Bool { !nightMode && !loudnessNormalization && abs(stereoWidth - 1) < 0.001 }
}

extension EffectsSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EffectsSettings()
        nightMode = c.value(.nightMode, d.nightMode)
        loudnessNormalization = c.value(.loudnessNormalization, d.loudnessNormalization)
        stereoWidth = c.value(.stereoWidth, d.stereoWidth)
    }
}

// MARK: - Per-app settings

public enum RouteMode: String, Codable, Sendable, CaseIterable {
    /// Play to whatever device the app itself chose (normally the system default). No routing.
    case followApp
    /// Always the current system default output, even if the app picked another device.
    case systemDefault
    /// The first connected device from `deviceUIDs` (priority list with fallback).
    case preferred
    /// Every connected device from `deviceUIDs` at once.
    case multiOutput
}

public struct AppRoute: Codable, Hashable, Sendable {
    public var mode: RouteMode = .followApp
    public var deviceUIDs: [String] = []

    public init(mode: RouteMode = .followApp, deviceUIDs: [String] = []) {
        self.mode = mode
        self.deviceUIDs = deviceUIDs
    }

    public var isDefault: Bool { mode == .followApp }
}

extension AppRoute {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.value(.mode, .followApp)
        deviceUIDs = c.value(.deviceUIDs, [])
    }
}

/// How an app behaves while a call is active (only when anti-ducking is not off).
public enum DuckPolicy: Codable, Hashable, Sendable {
    /// Use the global "media level during calls".
    case global
    /// Never lowered (e.g. notifications, ringtones).
    case never
    /// Lowered to this linear level (0 ... 1).
    case custom(Float)

    private enum CodingKeys: String, CodingKey { case mode, level }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch c.value(.mode, "global") {
        case "never": self = .never
        case "custom": self = .custom(max(0, min(c.value(.level, Float(1)), 1)))
        default: self = .global
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .global: try c.encode("global", forKey: .mode)
        case .never: try c.encode("never", forKey: .mode)
        case .custom(let level):
            try c.encode("custom", forKey: .mode)
            try c.encode(level, forKey: .level)
        }
    }
}

/// Whether an app that uses the microphone counts as being in a call.
public enum CallRole: String, Codable, Sendable, CaseIterable {
    case auto      // yes while it uses the microphone
    case never     // never (voice recorders, dictation, tuners)
}

public struct AppSettings: Codable, Hashable, Sendable {
    /// Linear gain, 0 ... 4 (400 %). Above 1 the limiter prevents clipping.
    public var volume: Float = 1
    public var muted = false
    public var balance: Float = 0
    public var mono = false
    public var route = AppRoute()
    public var eq = EQSettings()
    public var effects = EffectsSettings()
    public var duckPolicy: DuckPolicy = .global
    public var callRole: CallRole = .auto
    public var pinned = false
    public var hidden = false

    public init() {}

    public static let maxVolume: Float = 4

    /// True when Dually does not need to touch this app's audio for its own sake.
    public var isNeutral: Bool {
        abs(volume - 1) < 0.0005 && !muted && abs(balance) < 0.001 && !mono && route.isDefault && !eq.isActive && effects.isNeutral
    }
}

extension AppSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        volume = max(0, min(c.value(.volume, d.volume), AppSettings.maxVolume))
        muted = c.value(.muted, d.muted)
        balance = max(-1, min(c.value(.balance, d.balance), 1))
        mono = c.value(.mono, d.mono)
        route = c.value(.route, d.route)
        eq = c.value(.eq, d.eq)
        effects = c.value(.effects, d.effects)
        duckPolicy = c.value(.duckPolicy, d.duckPolicy)
        callRole = c.value(.callRole, d.callRole)
        pinned = c.value(.pinned, d.pinned)
        hidden = c.value(.hidden, d.hidden)
    }
}

// MARK: - Device and system settings

public struct DeviceSettings: Codable, Hashable, Sendable {
    /// Software gain for devices without hardware volume (HDMI, some USB DACs), 0 ... 1.
    public var softwareVolume: Float = 1
    public var balance: Float = 0
    public var mono = false
    public var eq = EQSettings()

    public init() {}

    public var isNeutral: Bool { abs(softwareVolume - 1) < 0.0005 && abs(balance) < 0.001 && !mono && !eq.isActive }
}

extension DeviceSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DeviceSettings()
        softwareVolume = max(0, min(c.value(.softwareVolume, d.softwareVolume), 1))
        balance = max(-1, min(c.value(.balance, d.balance), 1))
        mono = c.value(.mono, d.mono)
        eq = c.value(.eq, d.eq)
    }
}

public struct SystemSettings: Codable, Hashable, Sendable {
    public var eq = EQSettings()
    public var effects = EffectsSettings()
    public init() {}
    public var isNeutral: Bool { !eq.isActive && effects.isNeutral }
}

extension SystemSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eq = c.value(.eq, EQSettings())
        effects = c.value(.effects, EffectsSettings())
    }
}

// MARK: - Anti-ducking and calls

public enum AntiDuckingMode: String, Codable, Sendable, CaseIterable {
    /// macOS lowers other audio during calls (the system default).
    case off
    /// Dually takes over playing apps when a call starts, so they are not lowered.
    case duringCalls
    /// Dually routes playing apps through its pipeline all the time, so even the first moment of a
    /// call is not lowered. Uses more CPU while audio plays.
    case always
}

public struct AntiDuckingSettings: Codable, Hashable, Sendable {
    public var mode: AntiDuckingMode = .duringCalls
    /// Level of other apps while a call is active: 1 = unchanged (no ducking), 0.5 = -6 dB.
    public var mediaLevelDuringCalls: Float = 1

    public init(mode: AntiDuckingMode = .duringCalls, mediaLevelDuringCalls: Float = 1) {
        self.mode = mode
        self.mediaLevelDuringCalls = mediaLevelDuringCalls
    }
}

extension AntiDuckingSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.value(.mode, .duringCalls)
        mediaLevelDuringCalls = max(0, min(c.value(.mediaLevelDuringCalls, Float(1)), 1))
    }
}

public struct CallDetectionSettings: Codable, Hashable, Sendable {
    /// Apps whose microphone use never counts as a call.
    public var ignoredApps: [AppKey] = CallDetectionSettings.defaultIgnored

    public init() {}

    /// System services that open the microphone without a call (dictation, Siri).
    public static let defaultIgnored: [AppKey] = [
        AppKey("com.apple.SpeechRecognitionCore.speechrecognitiond"),
        AppKey("com.apple.siri"),
        AppKey("com.apple.assistantd"),
        AppKey("com.apple.corespeechd"),
        AppKey("com.apple.DictationIM"),
    ]
}

extension CallDetectionSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ignoredApps = c.value(.ignoredApps, CallDetectionSettings.defaultIgnored)
    }
}

public struct BluetoothSettings: Codable, Hashable, Sendable {
    /// When a Bluetooth headset becomes the default input, switch input back to the built-in mic,
    /// so the headset stays in high-quality stereo (A2DP) instead of call mode (HFP).
    public var preferBuiltInMic = true
    /// Show a warning when a Bluetooth headset is in call mode.
    public var warnOnCallMode = true

    public init() {}
}

extension BluetoothSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferBuiltInMic = c.value(.preferBuiltInMic, true)
        warnOnCallMode = c.value(.warnOnCallMode, true)
    }
}

public struct DevicePrioritySettings: Codable, Hashable, Sendable {
    /// Switch the system output to the highest-priority connected device when devices change.
    public var autoSwitchOutput = false
    public var outputOrder: [String] = []
    public var autoSwitchInput = false
    public var inputOrder: [String] = []
    /// Last known names of devices, so disconnected devices still show a name in lists.
    public var knownNames: [String: String] = [:]

    public init() {}
}

extension DevicePrioritySettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoSwitchOutput = c.value(.autoSwitchOutput, false)
        outputOrder = c.value(.outputOrder, [])
        autoSwitchInput = c.value(.autoSwitchInput, false)
        inputOrder = c.value(.inputOrder, [])
        knownNames = c.value(.knownNames, [:])
    }
}

// MARK: - Hotkeys, profiles, automation

/// A global keyboard shortcut (Carbon virtual key code and Carbon modifier mask).
public struct Hotkey: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Carbon modifier masks (Carbon/HIToolbox Events.h), so DuallyCore stays free of Carbon.
public enum HotkeyModifier {
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12
}

public struct HotkeySettings: Codable, Hashable, Sendable {
    public var togglePanel: Hotkey? = nil
    public var toggleMicMute: Hotkey? = nil
    /// Always assigned: releasing every app must be reachable even when the panel cannot open.
    public var emergencyReset: Hotkey = HotkeySettings.defaultEmergencyReset
    public var toggleAntiDucking: Hotkey? = nil
    public init() {}

    /// Control-Option-Command-R (kVK_ANSI_R = 15).
    public static let defaultEmergencyReset = Hotkey(keyCode: 15, modifiers: HotkeyModifier.control | HotkeyModifier.option | HotkeyModifier.command)
}

extension HotkeySettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        togglePanel = c.value(.togglePanel, nil)
        toggleMicMute = c.value(.toggleMicMute, nil)
        emergencyReset = c.value(.emergencyReset, HotkeySettings.defaultEmergencyReset)
        toggleAntiDucking = c.value(.toggleAntiDucking, nil)
    }
}

/// The part of the settings a profile captures: everything that shapes the sound.
public struct MixState: Codable, Hashable, Sendable {
    public var apps: [AppKey: AppSettings] = [:]
    public var devices: [String: DeviceSettings] = [:]
    public var system = SystemSettings()
    public var antiDucking = AntiDuckingSettings()

    public init() {}

    public func settings(for app: AppKey) -> AppSettings { apps[app] ?? AppSettings() }

    /// Drops entries that are entirely default, keeping files small (pinned/hidden apps are kept).
    public func compacted() -> MixState {
        var m = self
        m.apps = apps.filter { $0.value != AppSettings() }
        m.devices = devices.filter { $0.value != DeviceSettings() }
        return m
    }
}

extension MixState {
    private enum Keys: String, CodingKey { case apps, devices, system, antiDucking }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        // Dictionaries with non-String keys encode as arrays in JSON; store them keyed by raw value.
        let rawApps: [String: AppSettings] = c.value(.apps, [:])
        apps = Dictionary(uniqueKeysWithValues: rawApps.map { (AppKey($0.key), $0.value) })
        devices = c.value(.devices, [:])
        system = c.value(.system, SystemSettings())
        antiDucking = c.value(.antiDucking, AntiDuckingSettings())
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(Dictionary(uniqueKeysWithValues: apps.map { ($0.key.rawValue, $0.value) }), forKey: .apps)
        try c.encode(devices, forKey: .devices)
        try c.encode(system, forKey: .system)
        try c.encode(antiDucking, forKey: .antiDucking)
    }
}

public struct Profile: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var mix: MixState
    public var hotkey: Hotkey?

    public init(id: UUID = UUID(), name: String, mix: MixState, hotkey: Hotkey? = nil) {
        self.id = id
        self.name = name
        self.mix = mix
        self.hotkey = hotkey
    }
}

extension Profile {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        name = c.value(.name, "Profile")
        mix = c.value(.mix, MixState())
        hotkey = c.value(.hotkey, nil)
    }
}

public enum AutomationTrigger: Codable, Hashable, Sendable {
    /// While this app is running.
    case appRunning(AppKey)
    /// While a call is active.
    case call
    /// While this device is connected.
    case deviceConnected(String)
    /// Every selected weekday at this time (weekday 1 = Sunday, as in `Calendar`).
    case schedule(weekdays: Set<Int>, hour: Int, minute: Int)

    /// Whether the trigger describes a state with an end (the profile can be undone when it ends).
    public var hasEnd: Bool {
        if case .schedule = self { return false }
        return true
    }
}

public struct AutomationRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var trigger: AutomationTrigger
    public var profileID: UUID
    /// Restore the previous mix when the trigger's state ends (app quits, call ends, device leaves).
    public var revertWhenEnded: Bool

    public init(id: UUID = UUID(), enabled: Bool = true, trigger: AutomationTrigger, profileID: UUID, revertWhenEnded: Bool = true) {
        self.id = id
        self.enabled = enabled
        self.trigger = trigger
        self.profileID = profileID
        self.revertWhenEnded = revertWhenEnded
    }
}

public enum AppSortOrder: String, Codable, Sendable, CaseIterable {
    case activity, name
}

public struct GeneralSettings: Codable, Hashable, Sendable {
    /// Master switch. Off = Dually releases every app and does nothing (same as emergency reset).
    public var processingEnabled = true
    public var showMeters = true
    public var showIdleApps = true
    public var sortOrder: AppSortOrder = .activity
    public var onboardingCompleted = false
    /// Keep the pipeline of turned-down or muted apps running while the app is open, even when it is
    /// silent. Avoids the ~40 ms full-volume moment when such an app starts a sound after a pause
    /// longer than the hold window (docs/EXPERIMENTS.md E11b), at the cost of keeping the output
    /// device running.
    public var keepAdjustedAppsReady = false
    /// Whether `dually://unmute-mic` (and `toggle-mic` while muted) may unmute the microphone. Off by
    /// default: any app, script or web page can open a link, and muting is the only direction that is
    /// safe to allow without asking. See `URLCommandGate`.
    public var allowLinksToUnmuteMicrophone = false

    public init() {}
}

extension GeneralSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GeneralSettings()
        processingEnabled = c.value(.processingEnabled, d.processingEnabled)
        showMeters = c.value(.showMeters, d.showMeters)
        showIdleApps = c.value(.showIdleApps, d.showIdleApps)
        sortOrder = c.value(.sortOrder, d.sortOrder)
        onboardingCompleted = c.value(.onboardingCompleted, d.onboardingCompleted)
        keepAdjustedAppsReady = c.value(.keepAdjustedAppsReady, d.keepAdjustedAppsReady)
        allowLinksToUnmuteMicrophone = c.value(.allowLinksToUnmuteMicrophone, d.allowLinksToUnmuteMicrophone)
    }
}

// MARK: - Root

public struct DuallySettings: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = DuallySettings.currentSchemaVersion
    public var mix = MixState()
    public var activeProfileID: UUID? = nil
    public var profiles: [Profile] = []
    public var automations: [AutomationRule] = []
    public var userPresets: [EQPreset] = []
    public var callDetection = CallDetectionSettings()
    public var bluetooth = BluetoothSettings()
    public var devicePriority = DevicePrioritySettings()
    public var hotkeys = HotkeySettings()
    public var general = GeneralSettings()

    public init() {}
}

extension DuallySettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DuallySettings()
        schemaVersion = c.value(.schemaVersion, d.schemaVersion)
        mix = c.value(.mix, d.mix)
        activeProfileID = c.value(.activeProfileID, d.activeProfileID)
        profiles = c.value(.profiles, d.profiles)
        automations = c.value(.automations, d.automations)
        userPresets = c.value(.userPresets, d.userPresets)
        callDetection = c.value(.callDetection, d.callDetection)
        bluetooth = c.value(.bluetooth, d.bluetooth)
        devicePriority = c.value(.devicePriority, d.devicePriority)
        hotkeys = c.value(.hotkeys, d.hotkeys)
        general = c.value(.general, d.general)
    }
}

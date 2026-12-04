import AppKit
import CoreAudio
import Foundation
import DuallyAudio
import DuallyCore
import Observation
import ServiceManagement

/// A level reading for one app, in dBFS.
struct AppLevel: Equatable {
    var rms: Float
    var peak: Float
    var limiting: Bool
}

/// One row of the mixer.
struct AppRow: Identifiable, Equatable {
    var id: AppKey { key }
    var key: AppKey
    var name: String
    var bundlePath: String?
    var status: AppStatus?
    var settings: AppSettings
    var isRunning: Bool { status != nil }
    var isPlaying: Bool { status?.isPlaying ?? false }
}

struct Banner: Identifiable, Equatable {
    enum Kind { case info, warning, error }
    enum Action: Equatable {
        case useInput(uid: String, name: String)
        case openPrivacySettings
        case resumeProcessing

        var label: String {
            switch self {
            case .useInput(_, let name): "Use \(name)"
            case .openPrivacySettings: "Open System Settings"
            case .resumeProcessing: "Turn Processing On"
            }
        }
    }
    var id: String
    var kind: Kind
    var title: String
    var message: String
    var action: Action? = nil
}

/// The app's single source of truth. Owns the settings (persisted), mirrors the engine's state,
/// and turns user intent into settings changes. Everything here runs on the main actor; the engine
/// does its Core Audio work on its own queue.
@MainActor
@Observable
final class AppModel {
    private(set) var settings: DuallySettings
    private(set) var snapshot = EngineSnapshot()
    private(set) var levels: [AppKey: AppLevel] = [:]
    private(set) var banners: [Banner] = []
    private(set) var runningBundleIDs: Set<AppKey> = []
    private(set) var systemVolume: Float?
    private(set) var systemMuted = false
    var callOverride: CallOverride = .auto {
        didSet { engine.setCallOverride(callOverride) }
    }
    var panelVisible = false {
        didSet { updateMeterTimer(); if panelVisible { refreshSystemVolume() } }
    }
    /// Asks the settings window to show a tab / EQ target (consumed by SettingsView).
    var settingsRequest: SettingsRequest?

    let safeMode: SafeMode.LaunchState
    /// Safe mode pauses processing for this run only: the saved setting is left as the user set it.
    private(set) var safeModeActive = false

    /// Whether Dually processes audio right now (the saved switch, unless safe mode overrides it).
    var isProcessing: Bool { settings.general.processingEnabled && !safeModeActive }

    /// What the engine runs with: the saved settings, with processing off while in safe mode.
    private var engineSettings: DuallySettings {
        var s = settings
        if safeModeActive { s.general.processingEnabled = false }
        return s
    }
    let supportDirectory: URL

    @ObservationIgnored let engine = AudioEngine()
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var removingData = false
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "io.github.hsingla378.dually.settings-save", qos: .utility)
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var revertStack = RevertStack()
    @ObservationIgnored private var lastAutomationContext: AutomationContext?
    @ObservationIgnored private var scheduleTimer: Timer?
    @ObservationIgnored private var seenPlaying: [AppKey: Date] = [:]
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored var onHotkeysChanged: (() -> Void)?
    @ObservationIgnored var openSettingsHandler: (() -> Void)?

    /// The app's bundle identifier before it was renamed from Mezzo to Dually.
    static let legacyBundleIdentifier = "org.mezzo.Mezzo"

    /// `legacyDirectory`: settings folder of the app's earlier name, copied from once if this one has
    /// no settings yet. Pass nil for anything that must not touch the user's real data (UI renders).
    init(directory: URL = SettingsStore.defaultDirectory(), legacyDirectory: URL? = SettingsStore.legacyDirectory()) {
        supportDirectory = directory
        let store = SettingsStore(directory: directory)
        self.store = store
        let legacyImport = legacyDirectory.map { store.importLegacySettings(from: $0) } ?? .nothingToImport
        safeMode = SafeMode.begin(directory: supportDirectory)
        let loaded = store.load()
        settings = loaded.settings
        if let notice = loaded.notice {
            banners.append(Banner(id: "settings-notice", kind: .warning, title: "Settings", message: notice))
        }
        switch legacyImport {
        case .imported:
            // macOS treats Dually as a new app, so show the welcome window again to ask for audio access.
            settings.general.onboardingCompleted = false
            try? store.save(settings)
            banners.append(Banner(id: "renamed", kind: .info, title: "Mezzo is now Dually",
                                  message: "Your settings were copied over, and the old Mezzo folder was left as it was. macOS asks for audio access again because Dually is a new app to it."))
        case .failed(let reason):
            banners.append(Banner(id: "renamed", kind: .warning, title: "Settings not carried over",
                                  message: "Dually couldn't copy your Mezzo settings (\(reason)). They are still in Application Support/Mezzo."))
        case .nothingToImport:
            break
        }
        safeModeActive = safeMode.isSafeMode
        if safeMode.isSafeMode {
            banners.append(Banner(
                id: "safe-mode", kind: .warning, title: "Safe mode",
                message: safeMode.forcedByUser
                    ? "Dually started with processing paused, as requested. Turn processing on when you are ready."
                    : "Dually did not quit cleanly twice in a row, so it started with processing paused. Your settings are unchanged.",
                action: .resumeProcessing))
        }
    }

    // MARK: Lifecycle

    func start() {
        engine.onSnapshot = { [weak self] snap in
            Task { @MainActor in self?.apply(snap) }
        }
        engine.start(settings: engineSettings)
        observeWorkspace()
        rescheduleAutomationTimer()
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.legacyBundleIdentifier).isEmpty {
            banners.append(Banner(id: "mezzo-running", kind: .warning, title: "Mezzo is still running",
                                  message: "Mezzo is Dually's earlier name. Quit Mezzo and move it to the Trash, so the two don't both change the same apps' sound."))
        }
    }

    func shutdown() {
        engine.shutdown()
        guard !removingData else { return }
        flushSave()
        SafeMode.endCleanly(directory: supportDirectory)
    }

    /// Uninstall: releases every app, removes the login item and everything Dually stored (settings,
    /// profiles, presets, backups), then quits without saving. Moving the app to the Trash is left
    /// to the user.
    func removeAllDataAndQuit() {
        engine.shutdown()
        saveWork?.cancel()
        removingData = true
        if SMAppService.mainApp.status != .notRegistered { try? SMAppService.mainApp.unregister() }
        try? FileManager.default.removeItem(at: supportDirectory)
        // AppKit's own preferences: the menu bar icon's position and the settings window's frame.
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        NSApp.terminate(nil)
    }

    // MARK: Settings mutation

    func update(_ change: (inout DuallySettings) -> Void) {
        let before = settings
        change(&settings)
        guard settings != before else { return }
        engine.update(settings: engineSettings)
        scheduleSave()
        if settings.hotkeys != before.hotkeys || settings.profiles.map(\.hotkey) != before.profiles.map(\.hotkey) {
            onHotkeysChanged?()
        }
        if settings.automations != before.automations { rescheduleAutomationTimer() }
    }

    func appSettings(_ key: AppKey) -> AppSettings { settings.mix.settings(for: key) }

    func updateApp(_ key: AppKey, _ change: (inout AppSettings) -> Void) {
        update { s in
            var a = s.mix.settings(for: key)
            change(&a)
            s.mix.apps[key] = a
        }
    }

    func resetApp(_ key: AppKey) {
        update { s in
            let pinned = s.mix.apps[key]?.pinned ?? false
            var a = AppSettings()
            a.pinned = pinned
            s.mix.apps[key] = a
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = Self.saveWorkItem(store: store, settings: settings)
        saveWork = work
        saveQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Built outside the main actor on purpose: a closure written inside this @MainActor class is
    /// main-actor isolated, and Swift 6 traps when such a closure runs on the background save queue.
    private nonisolated static func saveWorkItem(store: SettingsStore, settings: DuallySettings) -> DispatchWorkItem {
        DispatchWorkItem { try? store.save(settings) }
    }

    private func flushSave() {
        saveWork?.cancel()
        guard !removingData else { return }
        try? store.save(settings)
    }

    // MARK: Engine state

    private func apply(_ snap: EngineSnapshot) {
        let previous = snapshot
        snapshot = snap
        let now = Date()
        for app in snap.apps where app.isPlaying { seenPlaying[app.key] = now }
        let renamed = snap.devices.filter { !$0.isAggregate && settings.devicePriority.knownNames[$0.uid] != $0.name }
        if !renamed.isEmpty {
            update { s in for d in renamed { s.devicePriority.knownNames[d.uid] = d.name } }
        }
        if previous.devices.first(where: \.isDefaultOutput)?.uid != snap.devices.first(where: \.isDefaultOutput)?.uid {
            refreshSystemVolume()
        }
        updateStatusBanners()
        evaluateAutomation()
    }

    private func updateStatusBanners() {
        banners.removeAll { ["permission", "bt-call-mode", "anti-duck-unavailable"].contains($0.id) }
        if let since = snapshot.permissionProbeSince, Date().timeIntervalSince(since) > 5 {
            banners.append(Banner(id: "permission", kind: .warning, title: "Waiting for audio access",
                                  message: "Dually hasn't received audio from any app yet. If you declined System Audio Recording, allow it in System Settings and reopen Dually.",
                                  action: .openPrivacySettings))
        }
        if settings.bluetooth.warnOnCallMode, let out = snapshot.devices.first(where: { $0.isDefaultOutput && $0.isInCallMode }) {
            let builtIn = snapshot.devices.first { $0.isBuiltIn && $0.hasInput && !$0.hasOutput }
                ?? snapshot.devices.first { $0.isBuiltIn && $0.hasInput }
            let usingHeadsetMic = defaultInput?.uid == out.uid || defaultInput?.isBluetooth == true
            banners.append(Banner(id: "bt-call-mode", kind: .warning, title: "\(out.name) is in call mode",
                                  message: usingHeadsetMic
                                    ? "Sound quality drops while its microphone is in use. Using the Mac's microphone instead keeps the headphones in high quality (apps already in a call may need to rejoin)."
                                    : "An app is using its microphone, so sound quality is reduced until that app stops.",
                                  action: usingHeadsetMic ? builtIn.map { .useInput(uid: $0.uid, name: $0.name) } : nil))
        }
        if !snapshot.antiDuckingAvailable && settings.mix.antiDucking.mode != .off {
            banners.append(Banner(id: "anti-duck-unavailable", kind: .warning, title: "Anti-ducking unavailable",
                                  message: "This version of macOS no longer provides the call that keeps Dually's audio from being lowered. Other features still work."))
        }
    }

    func dismissBanner(_ id: String) { banners.removeAll { $0.id == id } }

    func perform(_ action: Banner.Action) {
        switch action {
        case .useInput(let uid, _): setDefaultInput(uid)
        case .openPrivacySettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .resumeProcessing: setProcessingEnabled(true)
        }
    }

    func post(_ banner: Banner) {
        banners.removeAll { $0.id == banner.id }
        banners.append(banner)
    }

    func reportHotkeyConflicts(_ failed: [Hotkey]) {
        dismissBanner("hotkeys")
        guard !failed.isEmpty else { return }
        let list = failed.map(\.displayString).joined(separator: ", ")
        post(Banner(id: "hotkeys", kind: .warning, title: "Shortcut unavailable",
                    message: "\(list) is already used by another app or by another Dually shortcut. Choose a different one in Settings → Shortcuts."))
    }

    /// Opens the settings window on a tab (and, for the equalizer, on a target).
    func openSettings(_ tab: SettingsRequest.Tab, eq target: EQTarget? = nil) {
        settingsRequest = SettingsRequest(tab: tab, eqTarget: target)
        openSettingsHandler?()
    }

    // MARK: Rows

    var rows: [AppRow] {
        let statuses = Dictionary(snapshot.apps.filter { !$0.isSelf }.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var keys = Set<AppKey>()
        for (key, status) in statuses {
            let s = settings.mix.apps[key]
            if s?.hidden == true { continue }
            if status.isOutputActive || s != nil || (settings.general.showIdleApps && seenPlaying[key] != nil) { keys.insert(key) }
            if case .failed = status.pipeline { keys.insert(key) }
        }
        for (key, s) in settings.mix.apps where s.pinned && !s.hidden { keys.insert(key) }
        let rows = keys.map { key -> AppRow in
            let status = statuses[key]
            return AppRow(key: key, name: status?.name ?? AppIcons.displayName(for: key), bundlePath: status?.bundlePath,
                          status: status, settings: settings.mix.settings(for: key))
        }
        return rows.sorted { a, b in
            if a.settings.pinned != b.settings.pinned { return a.settings.pinned }
            if settings.general.sortOrder == .activity {
                if a.isPlaying != b.isPlaying { return a.isPlaying }
                if a.isRunning != b.isRunning { return a.isRunning }
            }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var hiddenApps: [AppKey] { settings.mix.apps.filter(\.value.hidden).map(\.key).sorted() }

    var outputDevices: [DeviceStatus] { snapshot.devices.filter { $0.hasOutput && !$0.isAggregate } }
    var inputDevices: [DeviceStatus] { snapshot.devices.filter { $0.hasInput && !$0.isAggregate } }
    var defaultOutput: DeviceStatus? { snapshot.devices.first(where: \.isDefaultOutput) }
    var defaultInput: DeviceStatus? { snapshot.devices.first(where: \.isDefaultInput) }

    func deviceName(_ uid: String) -> String {
        snapshot.devices.first { $0.uid == uid }?.name ?? settings.devicePriority.knownNames[uid] ?? uid
    }

    // MARK: Meters

    private func updateMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
        guard panelVisible, settings.general.showMeters else {
            if !levels.isEmpty { levels = [:] }
            return
        }
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readMeters() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func readMeters() {
        var next: [AppKey: AppLevel] = [:]
        for (key, m) in engine.meters() {
            let r = m.output.read()
            next[key] = AppLevel(rms: LevelMeter.dB(r.rms), peak: LevelMeter.dB(r.peak), limiting: m.limiterReduction > 0.1)
        }
        // Avoid invalidating the UI when nothing moved (silence stays silence).
        if next != levels { levels = next }
    }

    // MARK: System output

    func refreshSystemVolume() {
        guard let out = defaultOutput else { systemVolume = nil; return }
        systemVolume = SystemVolume.volume(out.objectID)
        systemMuted = SystemVolume.isMuted(out.objectID) ?? false
    }

    func setSystemVolume(_ value: Float) {
        guard let out = defaultOutput else { return }
        if SystemVolume.setVolume(out.objectID, value) { systemVolume = value }
        if systemMuted && value > 0 { SystemVolume.setMuted(out.objectID, false); systemMuted = false }
    }

    func toggleSystemMute() {
        guard let out = defaultOutput else { return }
        if SystemVolume.setMuted(out.objectID, !systemMuted) { systemMuted.toggle() }
    }

    func setDefaultOutput(_ uid: String) { engine.setDefaultDevice(uid: uid, input: false) }
    func setDefaultInput(_ uid: String) { engine.setDefaultDevice(uid: uid, input: true) }

    // MARK: Global actions

    func toggleMicMute() { engine.setMicMuted(!snapshot.micMuted) }

    func setProcessingEnabled(_ on: Bool) {
        let leavingSafeMode = on && safeModeActive
        safeModeActive = false
        update { $0.general.processingEnabled = on }
        if leavingSafeMode { engine.update(settings: engineSettings) }
        if on { dismissBanner("safe-mode"); dismissBanner("emergency") }
    }

    func emergencyReset() {
        engine.emergencyReset()
        update { $0.general.processingEnabled = false }
        banners.removeAll { $0.id == "emergency" }
        banners.append(Banner(id: "emergency", kind: .warning, title: "Processing paused",
                              message: "Every app was released and plays normally. Turn processing back on when you're ready.",
                              action: .resumeProcessing))
    }

    func cycleAntiDucking() {
        update { s in
            s.mix.antiDucking.mode = s.mix.antiDucking.mode == .off ? .duringCalls : .off
        }
    }

    func requestPermission() { engine.requestCapturePermission() }

    /// Back to defaults, keeping a dated copy of the old file. Onboarding is not shown again.
    func resetAllSettings() {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = supportDirectory.appendingPathComponent("settings.backup-\(stamp).json")
        if let data = try? JSONEncoder().encode(settings) {
            try? data.write(to: backup, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        revertStack.clear()
        update { s in
            var fresh = DuallySettings()
            fresh.general.onboardingCompleted = true
            s = fresh
        }
        post(Banner(id: "settings-reset", kind: .info, title: "Settings reset", message: "The previous settings were saved as \(backup.lastPathComponent)."))
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                banners.append(Banner(id: "login-item", kind: .error, title: "Open at login",
                                      message: "macOS refused the change: \(error.localizedDescription)"))
            }
        }
    }

    // MARK: Profiles

    var activeProfile: Profile? { settings.profiles.first { $0.id == settings.activeProfileID } }
    var activeProfileModified: Bool { activeProfile.map { $0.mix.compacted() != settings.mix.compacted() } ?? false }

    func activateProfile(_ id: UUID, rule: UUID? = nil) {
        guard let profile = settings.profiles.first(where: { $0.id == id }) else { return }
        if let rule { revertStack.push(ruleID: rule, previous: settings.mix) } else { revertStack.clear() }
        update { s in
            s.mix = profile.mix
            s.activeProfileID = id
        }
    }

    @discardableResult
    func saveCurrentAsProfile(named name: String) -> UUID {
        let profile = Profile(name: name, mix: settings.mix.compacted())
        update { s in
            s.profiles.append(profile)
            s.activeProfileID = profile.id
        }
        return profile.id
    }

    func overwriteProfile(_ id: UUID) {
        update { s in
            if let i = s.profiles.firstIndex(where: { $0.id == id }) { s.profiles[i].mix = s.mix.compacted() }
        }
    }

    func deleteProfile(_ id: UUID) {
        update { s in
            s.profiles.removeAll { $0.id == id }
            s.automations.removeAll { $0.profileID == id }
            if s.activeProfileID == id { s.activeProfileID = nil }
        }
    }

    func activateProfile(named name: String) -> Bool {
        guard let p = settings.profiles.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        activateProfile(p.id)
        return true
    }

    // MARK: Automation

    private func observeWorkspace() {
        let ws = NSWorkspace.shared
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.refreshRunningApps() }
        }
        workspaceObservers.append(ws.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: refresh))
        workspaceObservers.append(ws.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: refresh))
        refreshRunningApps()
    }

    private func refreshRunningApps() {
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier.map { AppKey($0) } })
        evaluateAutomation()
    }

    private func evaluateAutomation() {
        let context = AutomationContext(
            runningApps: runningBundleIDs.union(snapshot.apps.map(\.key)),
            callActive: snapshot.call.isActive,
            connectedDevices: Set(snapshot.devices.map(\.uid)))
        guard context != lastAutomationContext else { return }
        let actions = AutomationEvaluator.actions(rules: settings.automations, previous: lastAutomationContext, current: context)
        lastAutomationContext = context
        for action in actions {
            switch action {
            case .activate(let profileID, let ruleID):
                activateProfile(profileID, rule: ruleID)
            case .revert(let ruleID):
                if let mix = revertStack.pop(ruleID: ruleID) {
                    update { s in
                        s.mix = mix
                        s.activeProfileID = s.profiles.first { $0.mix.compacted() == mix.compacted() }?.id
                    }
                }
            }
        }
    }

    private func rescheduleAutomationTimer() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        guard let next = AutomationEvaluator.nextSchedule(rules: settings.automations, after: Date(), calendar: .current) else { return }
        let timer = Timer(fire: next.date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for id in next.ruleIDs {
                    if let rule = self.settings.automations.first(where: { $0.id == id }) { self.activateProfile(rule.profileID) }
                }
                self.rescheduleAutomationTimer()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        scheduleTimer = timer
    }

    #if DEBUG
    /// Sets state directly, for `--render-ui` (debug builds only). The engine is never started.
    func applyPreview(settings: DuallySettings, snapshot: EngineSnapshot, levels: [AppKey: AppLevel], systemVolume: Float?) {
        self.settings = settings
        self.snapshot = snapshot
        self.levels = levels
        self.systemVolume = systemVolume
        for app in snapshot.apps where app.isPlaying { seenPlaying[app.key] = Date() }
        banners.removeAll()
        updateStatusBanners()
    }
    #endif

    // MARK: Diagnostics

    func diagnosticsReport() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        var lines: [String] = []
        lines.append("Dually \(info["CFBundleShortVersionString"] as? String ?? "dev") (\(info["CFBundleVersion"] as? String ?? "-"))")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Processing: \(isProcessing ? "on" : "off")  Safe mode: \(safeMode.isSafeMode)")
        lines.append("Permission: \(snapshot.permission.rawValue)  Anti-ducking available: \(snapshot.antiDuckingAvailable)  App grouping lookup: \(AppIdentityResolver.responsibilityLookupAvailable)")
        lines.append("Anti-ducking mode: \(settings.mix.antiDucking.mode.rawValue)  Call: \(snapshot.call.isActive) \(snapshot.call.participants.map(\.rawValue).sorted())")
        lines.append("Exempt devices: \(snapshot.exemptDeviceUIDs)")
        lines.append("")
        lines.append("Devices:")
        for d in snapshot.devices {
            lines.append("  \(d.name) [\(d.transport)] \(Int(d.sampleRate)) Hz out:\(d.hasOutput) in:\(d.hasInput)\(d.isDefaultOutput ? " default-out" : "")\(d.isDefaultInput ? " default-in" : "")")
        }
        lines.append("")
        lines.append("Apps:")
        for a in snapshot.apps where a.isOutputActive || a.pipeline != .none {
            lines.append("  \(a.name) (\(a.key.rawValue)) playing:\(a.isPlaying) mic:\(a.usesMicrophone) pipeline:\(a.pipeline)")
        }
        lines.append("")
        lines.append("Recent events:")
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        for e in snapshot.events.suffix(40) { lines.append("  \(f.string(from: e.date)) \(e.isError ? "!" : " ") \(e.message)") }
        return lines.joined(separator: "\n")
    }
}

/// Lets the panel ask the settings window to open on a given tab or EQ target.
struct SettingsRequest: Equatable {
    enum Tab: String, CaseIterable { case general, calls, devices, equalizer, profiles, shortcuts, diagnostics, about }
    var tab: Tab
    var eqTarget: EQTarget?
}

enum EQTarget: Hashable {
    case system
    case device(String)
    case app(AppKey)
}

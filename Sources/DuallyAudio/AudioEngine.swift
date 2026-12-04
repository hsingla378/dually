import CoreAudio
import Foundation
import DuallyCore
import DuallyDSP

/// The control plane. Watches Core Audio for process, device and default-device changes, asks the
/// `Planner` which apps need processing, and makes the running pipelines match.
///
/// Threading: every Core Audio call and every piece of mutable state below is confined to `queue`
/// (a serial queue). Property listeners are delivered on that queue. Public methods hop onto it.
/// The UI receives immutable `EngineSnapshot`s through `onSnapshot` (called on `queue`).
public final class AudioEngine: @unchecked Sendable {
    public let queue = DispatchQueue(label: "io.github.hsingla378.dually.engine", qos: .userInitiated)

    /// How long an app stays "active" after it stops playing, so short pauses do not tear down and
    /// rebuild its pipeline (which would cost a moment of unprocessed audio on resume).
    public var holdSeconds: TimeInterval = 30
    /// How long the microphone must stay unused before a call counts as over.
    public var callEndDebounce: TimeInterval = 1.5

    /// Set before `start()`. Called on the engine queue whenever the visible state changes.
    public var onSnapshot: (@Sendable (EngineSnapshot) -> Void)?

    /// Test seams (set before `start()`): restrict the engine to some processes, and override how
    /// a process maps to an app. The lab tool uses them to drive the real engine with its own child
    /// processes only, never the user's apps.
    public var processFilter: (@Sendable (pid_t) -> Bool)?
    public var identityResolver: (@Sendable (pid_t, String) -> ProcessIdentity?)?

    // MARK: State (engine queue only)

    private struct ProcessRecord {
        var objectID: AudioObjectID
        var pid: pid_t
        var identity: ProcessIdentity
        var isRunningOutput: Bool
        var isRunningInput: Bool
        var outputDeviceIDs: [AudioObjectID]
    }

    private var settings = DuallySettings()
    private var callOverride: CallOverride = .auto
    private var started = false
    private var suspended = false

    private var systemListeners: [HALListener] = []
    private var processListeners: [AudioObjectID: [HALListener]] = [:]
    private var deviceListeners: [AudioObjectID: [HALListener]] = [:]
    private var processes: [AudioObjectID: ProcessRecord] = [:]
    private var identityCache: [pid_t: ProcessIdentity] = [:]
    private var devices: [AudioObjectID: AudioDeviceInfo] = [:]
    private var defaultOutput: AudioObjectID?
    private var defaultInput: AudioObjectID?
    private var deviceConnectedAt: [String: Date] = [:]
    private var knownDeviceUIDs: Set<String> = []

    private var lastOutputActivity: [AppKey: Date] = [:]
    /// The devices an app last played to. Core Audio reports none while an app is paused, and a
    /// paused app must not be re-routed to the default device in the meantime.
    private var lastOutputDevices: [AppKey: [String]] = [:]
    private var wasRunningOutput: Set<AppKey> = []
    private var pipelines: [AppKey: AppPipeline] = [:]
    private var retiring: [AppPipeline] = []
    private var failures: [AppKey: (count: Int, retryAt: Date, message: String)] = [:]
    private let duck = DuckExemption()

    private var permission: CapturePermission = .unknown
    private var probeSince: Date?
    private var lastProbeRebuild: Date?
    private var permissionRequest: AppPipeline?

    private var call = CallState.none
    private var callQuietSince: Date?

    private var micMuteDesired = false
    private var savedInputVolumes: [String: [UInt32: Float32]] = [:]

    private var lastPlan: PlannerOutput?
    private var reconcilePending = false
    private var holdTimer: DispatchSourceTimer?
    private var watchdog: DispatchSourceTimer?
    private var events: [EngineEvent] = []
    private var lastSnapshot: EngineSnapshot?

    private let metersLock = NSLock()
    private var meterTable: [AppKey: PipelineMeters] = [:]

    private let ownPID = getpid()

    public init() {}

    // MARK: Public API (any thread)

    public func start(settings: DuallySettings) {
        queue.async { [self] in
            guard !started else { return }
            started = true
            self.settings = settings
            installSystemListeners()
            refreshDevices()
            // Devices present at launch were not "just connected": only later arrivals count.
            knownDeviceUIDs = Set(devices.values.map(\.uid))
            refreshProcessList()
            log("Engine started. Anti-ducking \(DuckExemption.isAvailable ? "available" : "unavailable on this macOS").")
            reconcileNow()
        }
    }

    public func update(settings: DuallySettings) {
        queue.async { [self] in
            let enabledChanged = settings.general.processingEnabled != self.settings.general.processingEnabled
            self.settings = settings
            if enabledChanged { log(settings.general.processingEnabled ? "Processing turned on." : "Processing turned off: every app released.") }
            scheduleReconcile()
        }
    }

    public func setCallOverride(_ value: CallOverride) {
        queue.async { [self] in
            callOverride = value
            callQuietSince = nil
            scheduleReconcile()
        }
    }

    /// Releases every app immediately and drops all duck holds. The caller should also switch
    /// processing off in the settings so nothing is rebuilt.
    public func emergencyReset() {
        queue.async { [self] in
            teardownAll()
            failures.removeAll()
            log("Emergency reset: every app released, nothing is processed.", error: true)
            publish()
        }
    }

    /// On quit: synchronously releases every app, drops duck holds and gives the microphone back,
    /// so nothing Dually changed outlives the process. Nothing is rebuilt afterwards.
    public func shutdown() {
        queue.sync { [self] in
            suspended = true
            teardownAll()
            if micMuteDesired {
                micMuteDesired = false
                applyMicMute()
            }
        }
    }

    /// Before sleep: release everything (devices are about to disappear anyway).
    public func suspend() {
        queue.async { [self] in
            guard !suspended else { return }
            suspended = true
            teardownAll()
            log("Suspended for sleep.")
            publish()
        }
    }

    /// After wake: devices come back over a second or two; rebuild after they settle.
    public func resume(after delay: TimeInterval = 1.5) {
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard suspended else { return }
            suspended = false
            refreshDevices()
            refreshProcessList()
            log("Resumed after wake.")
            reconcileNow()
        }
    }

    /// Shows the System Audio Recording prompt at a moment the user chose (onboarding), not in the
    /// middle of a call. macOS asks when an aggregate device containing a tap starts IO, so this runs
    /// a probe pipeline on Dually's own (silent) process for two seconds: nothing is muted or played.
    public func requestCapturePermission() {
        queue.async { [self] in
            guard permissionRequest == nil else { return }
            guard let own = AudioProcesses.processObject(pid: ownPID) else {
                log("Could not request permission: Dually has no Core Audio process object yet.", error: true)
                return
            }
            guard let output = defaultOutput, let uid = devices[output]?.uid else {
                log("Could not request permission: no output device.", error: true)
                return
            }
            let plan = PipelinePlan(key: AppKey("dually.permission-check"), processObjectIDs: [own], outputUIDs: [uid],
                                    parameters: ChainParameters(), reasons: [], renders: false, exemptFromDucking: false)
            do {
                permissionRequest = try AppPipeline(plan: plan, queue: queue)
                log("Asked macOS for System Audio Recording access.")
            } catch {
                log("Permission request failed: \(error)", error: true)
                return
            }
            queue.asyncAfter(deadline: .now() + 2) { [self] in
                permissionRequest?.destroy()
                permissionRequest = nil
            }
        }
    }

    public func setDefaultDevice(uid: String, input: Bool) {
        queue.async { [self] in
            guard let id = AudioDevices.device(uid: uid) else { return }
            setDefault(id, input: input, reason: nil)
        }
    }

    public func setMicMuted(_ muted: Bool) {
        queue.async { [self] in
            micMuteDesired = muted
            applyMicMute()
            publish()
        }
    }

    /// Current meters, keyed by app. Read from one thread only (the UI's).
    public func meters() -> [AppKey: PipelineMeters] {
        metersLock.lock()
        defer { metersLock.unlock() }
        return meterTable
    }

    // MARK: Listeners

    private func installSystemListeners() {
        let sys = HAL.systemObject
        func listen(_ selector: AudioObjectPropertySelector, _ handler: @escaping () -> Void) {
            if let l = HALListener(object: sys, address: HAL.address(selector), queue: queue, handler: handler) {
                systemListeners.append(l)
            }
        }
        listen(kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refreshProcessList(); self?.scheduleReconcile() }
        listen(kAudioHardwarePropertyDevices) { [weak self] in self?.devicesChanged() }
        listen(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.defaultsChanged() }
        listen(kAudioHardwarePropertyDefaultInputDevice) { [weak self] in self?.defaultsChanged() }
        listen(kAudioHardwarePropertyServiceRestarted) { [weak self] in self?.serviceRestarted() }
    }

    private func serviceRestarted() {
        log("coreaudiod restarted: rebuilding everything.", error: true)
        for p in pipelines.values { p.destroy() }
        pipelines.removeAll()
        retiring.forEach { $0.destroy() }
        retiring.removeAll()
        duck.forgetAll()
        processListeners.removeAll()
        deviceListeners.removeAll()
        processes.removeAll()
        devices.removeAll()
        refreshDevices()
        refreshProcessList()
        reconcileNow()
    }

    // MARK: Processes

    private func refreshProcessList() {
        let ids = Set(AudioProcesses.allProcessObjectIDs())
        for gone in Set(processes.keys).subtracting(ids) {
            processes.removeValue(forKey: gone)
            processListeners.removeValue(forKey: gone)
        }
        for id in ids where processes[id] == nil {
            guard refreshProcess(id) else { continue }
            var ls: [HALListener] = []
            for (sel, scope) in [(kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal),
                                 (kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal),
                                 (kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)] {
                if let l = HALListener(object: id, address: HAL.address(sel, scope), queue: queue, handler: { [weak self] in
                    guard let self else { return }
                    _ = self.refreshProcess(id)
                    self.scheduleReconcile()
                }) { ls.append(l) }
            }
            processListeners[id] = ls
        }
        let livePIDs = Set(processes.values.map(\.pid))
        identityCache = identityCache.filter { livePIDs.contains($0.key) }
    }

    @discardableResult
    private func refreshProcess(_ id: AudioObjectID) -> Bool {
        guard let info = AudioProcesses.info(id), processFilter?(info.pid) ?? true else {
            processes.removeValue(forKey: id)
            return false
        }
        let identity = identityCache[info.pid]
            ?? identityResolver?(info.pid, info.bundleID)
            ?? AppIdentityResolver.resolve(pid: info.pid, halBundleID: info.bundleID)
        identityCache[info.pid] = identity
        processes[id] = ProcessRecord(objectID: id, pid: info.pid, identity: identity,
                                      isRunningOutput: info.isRunningOutput, isRunningInput: info.isRunningInput,
                                      outputDeviceIDs: info.deviceIDs)
        return true
    }

    // MARK: Devices

    private func refreshDevices() {
        var fresh: [AudioObjectID: AudioDeviceInfo] = [:]
        for info in AudioDevices.all() where !info.uid.hasPrefix(TapAggregateDevice.uidPrefix) {
            fresh[info.id] = info
        }
        for gone in Set(devices.keys).subtracting(fresh.keys) { deviceListeners.removeValue(forKey: gone) }
        for id in fresh.keys where deviceListeners[id] == nil {
            var ls: [HALListener] = []
            for (sel, scope) in [(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal),
                                 (kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)] {
                if let l = HALListener(object: id, address: HAL.address(sel, scope), queue: queue, handler: { [weak self] in
                    guard let self, let info = AudioDevices.info(id) else { return }
                    self.devices[id] = info
                    self.publish()
                }) { ls.append(l) }
            }
            // Registered once per device, never per pipeline: see the note in AppPipeline.init.
            for (sel, scope) in [(kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal),
                                 (kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)] {
                if let l = HALListener(object: id, address: HAL.address(sel, scope), queue: queue, handler: { [weak self] in
                    guard let self else { return }
                    for (key, p) in self.pipelines where p.outputDeviceIDs.contains(id) { self.rebuild(key, p) }
                }) { ls.append(l) }
            }
            deviceListeners[id] = ls
        }
        devices = fresh
        defaultOutput = AudioDevices.defaultOutput
        defaultInput = AudioDevices.defaultInput
    }

    private func devicesChanged() {
        refreshDevices()
        let now = Date()
        let uids = Set(devices.values.map(\.uid))
        let connected = uids.subtracting(knownDeviceUIDs)
        let disconnected = knownDeviceUIDs.subtracting(uids)
        for uid in connected { deviceConnectedAt[uid] = now }
        for uid in disconnected { deviceConnectedAt.removeValue(forKey: uid) }
        let firstScan = knownDeviceUIDs.isEmpty
        knownDeviceUIDs = uids
        if firstScan { deviceConnectedAt.removeAll() }
        if !firstScan && (!connected.isEmpty || !disconnected.isEmpty) {
            for uid in connected { if let d = devices.values.first(where: { $0.uid == uid }) { log("Connected: \(d.name)") } }
            for uid in disconnected { log("Disconnected: \(settings.devicePriority.knownNames[uid] ?? uid)") }
            applyDevicePriority()
        }
        preferBuiltInMicIfNeeded()
        scheduleReconcile()
    }

    private func defaultsChanged() {
        defaultOutput = AudioDevices.defaultOutput
        defaultInput = AudioDevices.defaultInput
        preferBuiltInMicIfNeeded()
        if micMuteDesired { applyMicMute() }
        scheduleReconcile()
    }

    private func setDefault(_ id: AudioObjectID, input: Bool, reason: String?) {
        let selector = input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        do {
            try HAL.set(HAL.systemObject, HAL.address(selector), id)
            if let reason { log(reason) }
        } catch {
            log("Could not set default \(input ? "input" : "output"): \(error)", error: true)
        }
    }

    /// Switches the system output/input to the highest-priority connected device. Runs only when a
    /// device connects or disconnects, so a manual choice in between is respected.
    private func applyDevicePriority() {
        guard automaticChangesAllowed else { return }
        let pri = settings.devicePriority
        func best(_ order: [String], wantsOutput: Bool) -> AudioDeviceInfo? {
            for uid in order {
                if let d = devices.values.first(where: { $0.uid == uid && $0.isAlive && (wantsOutput ? $0.hasOutput : $0.hasInput) }) { return d }
            }
            return nil
        }
        if pri.autoSwitchOutput, let target = best(pri.outputOrder, wantsOutput: true), target.id != defaultOutput {
            setDefault(target.id, input: false, reason: "Output switched to \(target.name) (device priority).")
        }
        if pri.autoSwitchInput, let target = best(pri.inputOrder, wantsOutput: false), target.id != defaultInput {
            setDefault(target.id, input: true, reason: "Input switched to \(target.name) (device priority).")
        }
    }

    /// A Bluetooth headset that becomes the default input is forced into call mode (HFP: mono,
    /// 16-24 kHz) as soon as any app opens the mic. If it just connected and took over the input,
    /// move the input back to the built-in microphone so the headset keeps stereo playback quality.
    /// Paused (or safe mode, or asleep) means Dually changes nothing on its own, devices included.
    private var automaticChangesAllowed: Bool { settings.general.processingEnabled && !suspended }

    private func preferBuiltInMicIfNeeded() {
        guard automaticChangesAllowed, settings.bluetooth.preferBuiltInMic, let input = defaultInput, let dev = devices[input], dev.isBluetooth,
              let connectedAt = deviceConnectedAt[dev.uid], Date().timeIntervalSince(connectedAt) < 8 else { return }
        guard let builtIn = devices.values.first(where: { $0.isBuiltIn && $0.hasInput && $0.isAlive }) else { return }
        deviceConnectedAt.removeValue(forKey: dev.uid)   // act once per connection
        setDefault(builtIn.id, input: true, reason: "Input set to \(builtIn.name) so \(dev.name) keeps high-quality audio.")
    }

    // MARK: Microphone mute

    private func applyMicMute() {
        guard let input = defaultInput, let dev = devices[input] else { return }
        let muteAddress = HAL.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
        if HAL.has(input, muteAddress) && HAL.isSettable(input, muteAddress) {
            try? HAL.set(input, muteAddress, UInt32(micMuteDesired ? 1 : 0))
            log(micMuteDesired ? "Microphone muted (\(dev.name))." : "Microphone unmuted (\(dev.name)).")
            return
        }
        // No mute control: drive the input volume to zero and restore it later.
        var saved = savedInputVolumes[dev.uid] ?? [:]
        let channels = [UInt32(kAudioObjectPropertyElementMain)] + (1...UInt32(max(dev.inputChannels, 1))).map { $0 }
        for ch in channels {
            let addr = HAL.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, ch)
            guard HAL.has(input, addr), HAL.isSettable(input, addr) else { continue }
            if micMuteDesired {
                if saved[ch] == nil { saved[ch] = try? HAL.get(input, addr, initial: Float32(1)) }
                try? HAL.set(input, addr, Float32(0))
            } else if let v = saved[ch] {
                try? HAL.set(input, addr, v)
            }
        }
        savedInputVolumes[dev.uid] = micMuteDesired ? saved : nil
        log(micMuteDesired ? "Microphone muted (\(dev.name), volume set to 0)." : "Microphone restored (\(dev.name)).")
    }

    private func isMicMuted() -> Bool {
        guard let input = defaultInput else { return false }
        let muteAddress = HAL.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
        if HAL.has(input, muteAddress), let v = try? HAL.get(input, muteAddress, initial: UInt32(0)) { return v != 0 }
        return micMuteDesired
    }

    // MARK: Reconcile

    private func scheduleReconcile() {
        guard !reconcilePending else { return }
        reconcilePending = true
        queue.async { [self] in
            reconcilePending = false
            reconcileNow()
        }
    }

    private func currentActivities(now: Date) -> [AppActivity] {
        var groups: [AppKey: (identity: ProcessIdentity, records: [ProcessRecord])] = [:]
        for r in processes.values {
            groups[r.identity.key, default: (r.identity, [])].records.append(r)
        }
        let uidFor: (AudioObjectID) -> String? = { [devices] id in devices[id]?.uid }
        var result: [AppActivity] = []
        for (key, group) in groups {
            let running = group.records.contains(where: \.isRunningOutput)
            if running { lastOutputActivity[key] = now }
            let recent = lastOutputActivity[key].map { now.timeIntervalSince($0) < holdSeconds } ?? false
            let appSettings = settings.mix.settings(for: key)
            let keepReady = settings.general.keepAdjustedAppsReady && (appSettings.muted || appSettings.volume < 0.999)
            var outputs: [String] = []
            for r in group.records where r.isRunningOutput || !r.outputDeviceIDs.isEmpty {
                for id in r.outputDeviceIDs { if let uid = uidFor(id), !outputs.contains(uid) { outputs.append(uid) } }
            }
            if !outputs.isEmpty { lastOutputDevices[key] = outputs } else if let remembered = lastOutputDevices[key] { outputs = remembered }
            // Conditions changed (the app started playing): retry a failed pipeline right away.
            if running && !wasRunningOutput.contains(key) { failures.removeValue(forKey: key) }
            if running { wasRunningOutput.insert(key) } else { wasRunningOutput.remove(key) }
            result.append(AppActivity(
                key: key, name: group.identity.name,
                processObjectIDs: group.records.map(\.objectID),
                pids: group.records.map(\.pid).sorted(),
                isOutputActive: running || recent || keepReady,
                isRunningOutput: running,
                isRunningInput: group.records.contains(where: \.isRunningInput),
                outputDeviceUIDs: outputs,
                isSelf: group.records.contains { $0.pid == ownPID }
            ))
        }
        return result
    }

    private func updateCallState(_ apps: [AppActivity], now: Date) {
        let detected = CallDetector.evaluate(apps: apps, settings: settings, override: callOverride)
        if detected.isActive || detected.isManual || !call.isActive {
            if detected.isActive && !call.isActive {
                let names = apps.filter { detected.participants.contains($0.key) }.map(\.name)
                log(detected.isManual ? "Call mode turned on manually." : "Call started (\(names.joined(separator: ", "))).")
            } else if !detected.isActive && call.isActive {
                log("Call ended.")
            }
            call = detected
            callQuietSince = nil
            return
        }
        // Mic went quiet: wait before ending the call (apps briefly reopen the mic when switching devices).
        if callQuietSince == nil {
            callQuietSince = now
            queue.asyncAfter(deadline: .now() + callEndDebounce + 0.05) { [weak self] in self?.scheduleReconcile() }
        } else if now.timeIntervalSince(callQuietSince!) >= callEndDebounce {
            call = detected
            callQuietSince = nil
            log("Call ended.")
        }
    }

    private func reconcileNow() {
        guard started else { return }
        let now = Date()
        let apps = currentActivities(now: now)
        updateCallState(apps, now: now)

        guard !suspended else { publish(apps: apps); return }

        let outputDevices = devices.values
            .filter { $0.hasOutput && $0.isAlive && !$0.isHidden }
            .map { OutputDevice(uid: $0.uid, name: $0.name, isAggregate: $0.isAggregate, isBluetooth: $0.isBluetooth) }
        let defaultUID = defaultOutput.flatMap { devices[$0]?.uid }
        let input = PlannerInput(apps: apps, outputDevices: outputDevices, defaultOutputUID: defaultUID,
                                 settings: settings, call: call, permission: permission)
        let output = Planner.plan(input)
        lastPlan = output
        apply(output.pipelines, now: now)
        scheduleHoldTimer(apps: apps, now: now)
        publish(apps: apps)
    }

    private func apply(_ plans: [PipelinePlan], now: Date) {
        let wanted = Dictionary(uniqueKeysWithValues: plans.map { ($0.key, $0) })

        for (key, pipeline) in pipelines where wanted[key] == nil {
            pipeline.destroy()
            pipelines.removeValue(forKey: key)
        }
        failures = failures.filter { wanted[$0.key] != nil }

        for plan in plans {
            if let f = failures[plan.key], f.retryAt > now { continue }
            if let existing = pipelines[plan.key] {
                if existing.plan.outputUIDs != plan.outputUIDs || existing.plan.renders != plan.renders {
                    replace(existing, with: plan)
                    continue
                }
                if existing.plan.processObjectIDs != plan.processObjectIDs {
                    do { try existing.updateProcesses(plan.processObjectIDs) } catch {
                        replace(existing, with: plan)
                        continue
                    }
                }
                existing.apply(plan)
            } else {
                _ = build(plan)
            }
        }

        // Duck exemptions follow the rendering pipelines' output devices.
        var exempt = Set<AudioObjectID>()
        for p in pipelines.values where p.isRendering && p.plan.exemptFromDucking { exempt.formUnion(p.outputDeviceIDs) }
        let failed = duck.reconcile(exempt)
        if !failed.isEmpty && DuckExemption.isAvailable {
            log("Could not hold the anti-ducking exemption on \(failed.count) device(s).", error: true)
        }

        updateProbeState(now: now)
        updateWatchdog()
        updateMeterTable()
    }

    @discardableResult
    private func build(_ plan: PipelinePlan) -> AppPipeline? {
        do {
            let pipeline = try AppPipeline(plan: plan, queue: queue)
            pipeline.onInvalidated = { [weak self, weak pipeline] in
                guard let self, let pipeline else { return }
                self.rebuild(plan.key, pipeline)
            }
            pipelines[plan.key] = pipeline
            failures.removeValue(forKey: plan.key)
            return pipeline
        } catch {
            let count = (failures[plan.key]?.count ?? 0) + 1
            let backoff = min(pow(2, Double(count)), 60)
            failures[plan.key] = (count, Date().addingTimeInterval(backoff), "\(error)")
            log("Could not process \(plan.key.rawValue): \(error). Retrying in \(Int(backoff)) s.", error: true)
            queue.asyncAfter(deadline: .now() + backoff + 0.05) { [weak self] in self?.scheduleReconcile() }
            return nil
        }
    }

    /// A pipeline's output device changed underneath it (sample rate, streams, or it died): drop it
    /// and let the next reconcile build a fresh one for the device's new state.
    private func rebuild(_ key: AppKey, _ pipeline: AppPipeline) {
        guard pipelines[key] === pipeline else { return }
        log("Rebuilding \(key.rawValue): output device changed.")
        pipeline.destroy()
        pipelines.removeValue(forKey: key)
        refreshDevices()
        scheduleReconcile()
    }

    /// Builds the new pipeline first, then fades the old one out, so a rebuild never lets the app
    /// play unprocessed in between.
    private func replace(_ old: AppPipeline, with plan: PipelinePlan) {
        pipelines.removeValue(forKey: plan.key)
        if build(plan) != nil {
            old.fadeOut()
            retiring.append(old)
            let oldID = ObjectIdentifier(old)
            queue.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, let index = self.retiring.firstIndex(where: { ObjectIdentifier($0) == oldID }) else { return }
                self.retiring.remove(at: index).destroy()
            }
        } else {
            old.destroy()
        }
    }

    private func teardownAll() {
        permissionRequest?.destroy()
        permissionRequest = nil
        for p in pipelines.values { p.destroy() }
        pipelines.removeAll()
        retiring.forEach { $0.destroy() }
        retiring.removeAll()
        duck.releaseAll()
        watchdog?.cancel()
        watchdog = nil
        watchdogInterval = 0
        probeSince = nil
        updateMeterTable()
    }

    // MARK: Permission probe

    private func updateProbeState(now: Date) {
        if permission != .granted, pipelines.values.contains(where: \.sawAudio) {
            permission = .granted
            probeSince = nil
            log("System Audio Recording permission confirmed: audio is flowing through Dually.")
            scheduleReconcile()   // turn probes into rendering pipelines
            return
        }
        let probing = pipelines.values.contains { !$0.isRendering }
        if probing {
            if probeSince == nil { probeSince = now; lastProbeRebuild = now }
            // A tap created before the user answered the prompt may never deliver audio: recreate probes periodically.
            if let last = lastProbeRebuild, now.timeIntervalSince(last) > 6 {
                lastProbeRebuild = now
                for (key, p) in pipelines where !p.isRendering {
                    p.destroy()
                    pipelines.removeValue(forKey: key)
                }
                scheduleReconcile()
            }
        } else {
            probeSince = nil
        }
    }

    // MARK: Watchdog and timers

    private var watchdogInterval: TimeInterval = 0

    /// Runs every second while pipelines exist, and every 50 ms while a permission probe waits for
    /// audio (so the first processed sound starts as early as possible).
    private func updateWatchdog() {
        let interval: TimeInterval = pipelines.isEmpty ? 0 : (pipelines.values.contains { !$0.isRendering } ? 0.05 : 1)
        guard interval != watchdogInterval else { return }
        watchdogInterval = interval
        watchdog?.cancel()
        watchdog = nil
        guard interval > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(interval < 0.5 ? 10 : 250))
        timer.setEventHandler { [weak self] in self?.watchdogTick() }
        timer.resume()
        watchdog = timer
    }

    /// A rendering pipeline whose IOProc stops running leaves its app muted and silent. Detect that
    /// within ~2 s and release the app (then retry with backoff).
    private func watchdogTick() {
        let now = Date()
        for (key, p) in pipelines where !p.checkAlive(now: now) {
            log("\(key.rawValue): audio stopped flowing; releasing the app.", error: true)
            p.destroy()
            pipelines.removeValue(forKey: key)
            let count = (failures[key]?.count ?? 0) + 1
            failures[key] = (count, now.addingTimeInterval(min(pow(2, Double(count)), 60)), "IO stalled")
            scheduleReconcile()
        }
        updateProbeState(now: now)
    }

    /// Wakes the engine when the first held app's hold window ends, so idle pipelines are released.
    private func scheduleHoldTimer(apps: [AppActivity], now: Date) {
        holdTimer?.cancel()
        holdTimer = nil
        let expiries = apps.filter { !$0.isRunningOutput && $0.isOutputActive && pipelines[$0.key] != nil }
            .compactMap { lastOutputActivity[$0.key]?.addingTimeInterval(holdSeconds) }
        guard let next = expiries.min() else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0.1, next.timeIntervalSince(now) + 0.05), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.scheduleReconcile() }
        timer.resume()
        holdTimer = timer
    }

    // MARK: Publishing

    private func updateMeterTable() {
        let table = pipelines.mapValues(\.meters)
        metersLock.lock()
        meterTable = table
        metersLock.unlock()
    }

    private func log(_ message: String, error: Bool = false) {
        events.append(EngineEvent(date: Date(), message: message, isError: error))
        if events.count > 100 { events.removeFirst(events.count - 100) }
    }

    private func publish(apps providedApps: [AppActivity]? = nil) {
        let apps = providedApps ?? currentActivities(now: Date())
        var snap = EngineSnapshot()
        let skipped = Dictionary(lastPlan?.skipped.map { ($0.key, $0.reason) } ?? [], uniquingKeysWith: { a, _ in a })
        snap.apps = apps.map { a in
            let status: PipelineStatus
            if let p = pipelines[a.key] {
                status = p.isRendering ? .active(reasons: p.plan.reasons.labels, outputs: p.plan.outputUIDs) : .probing
            } else if let f = failures[a.key] {
                status = .failed(f.message)
            } else if let reason = skipped[a.key] {
                status = .failed(reason)
            } else {
                status = .none
            }
            let path = processes.values.first { $0.identity.key == a.key }?.identity.bundlePath
            return AppStatus(key: a.key, name: a.name, bundlePath: path, pids: a.pids, isPlaying: a.isRunningOutput,
                             isOutputActive: a.isOutputActive, usesMicrophone: a.isRunningInput,
                             outputDeviceUIDs: a.outputDeviceUIDs, pipeline: status, isSelf: a.isSelf)
        }.sorted { $0.key < $1.key }
        snap.devices = devices.values.map { d in
            DeviceStatus(objectID: d.id, uid: d.uid, name: d.name, transport: d.transportName, hasOutput: d.hasOutput,
                         hasInput: d.hasInput, isDefaultOutput: d.id == defaultOutput, isDefaultInput: d.id == defaultInput,
                         isBluetooth: d.isBluetooth, isBuiltIn: d.isBuiltIn, isAggregate: d.isAggregate,
                         sampleRate: d.nominalSampleRate)
        }.filter { !$0.isAggregate || $0.hasOutput }.sorted { $0.name < $1.name }
        snap.call = call
        snap.permission = permission
        snap.permissionProbeSince = probeSince
        snap.exemptDeviceUIDs = duck.held.compactMap { devices[$0]?.uid }.sorted()
        snap.skipped = lastPlan?.skipped ?? []
        snap.events = events
        snap.micMuted = isMicMuted()
        snap.isSuspended = suspended
        snap.processingEnabled = settings.general.processingEnabled
        guard snap != lastSnapshot else { return }
        lastSnapshot = snap
        onSnapshot?(snap)
    }
}

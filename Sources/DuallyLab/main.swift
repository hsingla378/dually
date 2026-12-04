import AVFoundation
import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import DuallyAudio
import DuallyCore

// dually-lab: developer tool for validating the Core Audio architecture and for reproducible,
// numeric audio experiments (tone generation, tap metering, loopback measurement, voice-processing
// ducking). It never records audio to disk; everything is metered in memory and printed.

setvbuf(stdout, nil, _IOLBF, 0)

struct Args {
    var command: String
    var options: [String: String]
    init() {
        var argv = Array(CommandLine.arguments.dropFirst())
        command = argv.isEmpty ? "help" : argv.removeFirst()
        options = [:]
        var i = 0
        while i < argv.count {
            let key = argv[i]
            if key.hasPrefix("--") {
                let name = String(key.dropFirst(2))
                if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") {
                    options[name] = argv[i + 1]; i += 2
                } else {
                    options[name] = "1"; i += 1
                }
            } else { i += 1 }
        }
    }
    func double(_ k: String, _ d: Double) -> Double { options[k].flatMap(Double.init) ?? d }
    func string(_ k: String) -> String? { options[k] }
}

let args = Args()

func log(_ s: String) {
    let t = String(format: "%7.2f", ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 10000))
    print("[\(t)] \(s)")
}

func dbString(_ x: Float) -> String { x > 0 ? String(format: "%6.1f dB", LevelMeter.dB(x)) : "  -inf dB" }

func resolveDevice(_ spec: String?, output: Bool = true) -> AudioDeviceInfo? {
    let all = AudioDevices.all()
    guard let spec, spec != "default" else {
        let id = output ? AudioDevices.defaultOutput : AudioDevices.defaultInput
        return all.first { $0.id == id }
    }
    return all.first { $0.uid == spec } ?? all.first { $0.name.localizedCaseInsensitiveContains(spec) && (output ? $0.hasOutput : $0.hasInput) }
}

func formatString(_ f: AudioStreamBasicDescription) -> String {
    let interleaved = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
    let float = f.mFormatFlags & kAudioFormatFlagIsFloat != 0
    return "\(Int(f.mSampleRate)) Hz, \(f.mChannelsPerFrame) ch, \(f.mBitsPerChannel)-bit \(float ? "float" : "int"), \(interleaved ? "interleaved" : "non-interleaved")"
}

func runFor(_ seconds: Double, every interval: Double = 0.5, _ tick: () -> Void) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
        tick()
    }
}

// MARK: - Commands

func cmdList() {
    print("== Devices ==")
    for d in AudioDevices.all() {
        var flags: [String] = []
        if d.id == AudioDevices.defaultOutput { flags.append("default-out") }
        if d.id == AudioDevices.defaultInput { flags.append("default-in") }
        if d.id == AudioDevices.defaultSystemOutput { flags.append("system-out") }
        print(String(format: "%4d  %-28@ in:%d out:%d  %6.0f Hz  %-10@ %@  uid=%@",
                     d.id, d.name as NSString, d.inputChannels, d.outputChannels, d.nominalSampleRate,
                     d.transportName as NSString, flags.joined(separator: ",") as NSString, d.uid as NSString))
    }
    print("== Audio processes (HAL clients) ==")
    for p in AudioProcesses.all().sorted(by: { $0.pid < $1.pid }) {
        let name = NSRunningApplication(processIdentifier: p.pid)?.localizedName ?? "-"
        print(String(format: "obj %4d pid %6d  out:%@ in:%@  %-34@ %@", p.id, p.pid,
                     p.isRunningOutput ? "Y" : "-", p.isRunningInput ? "Y" : "-",
                     p.bundleID as NSString, name as NSString))
    }
    print("== Visible taps: \(AudioProcesses.visibleTapIDs())")
    print("== Output volumes (virtual main volume via AudioObject API)")
    for d in AudioDevices.all() where d.hasOutput {
        print("  \(d.name): volume \(SystemVolume.volume(d.id).map { String(format: "%.2f", $0) } ?? "n/a") settable \(SystemVolume.canSetVolume(d.id)) muted \(SystemVolume.isMuted(d.id).map(String.init) ?? "n/a")")
    }
}

/// Plays a sine on a device until killed or for --seconds.
func cmdTone() throws {
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let ctx = ToneContext(frequency: args.double("freq", 440), sampleRate: device.nominalSampleRate,
                          amplitudeDB: Float(args.double("db", -20)))
    // --delay: stay connected to Core Audio but silent first (like an app that is open but not
    // playing). --repeat/--gap: play several bursts with silent gaps between them.
    let delay = args.double("delay", 0)
    if delay > 0 { log("tone child pid \(getpid()) waiting \(delay) s"); Thread.sleep(forTimeInterval: delay) }
    let repeats = max(1, Int(args.double("repeat", 1)))
    for i in 0..<repeats {
        let handle = try IOProcHandle(deviceID: device.id, proc: toneIOProc, context: Unmanaged.passUnretained(ctx).toOpaque())
        // Output only: on a duplex device (the loopback) an IOProc would otherwise also open the input,
        // and the engine would rightly see a process using the microphone.
        let inputStreams = AudioDevices.streams(device.id, scope: kAudioObjectPropertyScopeInput).count
        if inputStreams > 0 { try handle.setStreamUsage(scope: kAudioObjectPropertyScopeInput, enabled: Array(repeating: false, count: inputStreams)) }
        try handle.start()
        log("TONE ON \(args.double("freq", 440)) Hz @ \(args.double("db", -20)) dBFS on \(device.name) (pid \(getpid()))")
        runFor(args.double("seconds", 30), every: 1) {
            let r = ctx.meter.read()
            if args.string("quiet") == nil { log("tone out rms \(dbString(r.rms)) peak \(dbString(r.peak))") }
        }
        handle.stop()
        log("TONE OFF")
        if i < repeats - 1 { Thread.sleep(forTimeInterval: args.double("gap", 2)) }
    }
    withExtendedLifetime(ctx) {}
}

/// Records the per-cycle level of an input device and prints a compact timeline (host-uptime
/// seconds) of level changes. Used to measure onset bursts and ducking dips precisely.
func cmdSeriesMeter() throws {
    guard let device = resolveDevice(args.string("device"), output: false) else { throw CoreAudioError(-1, "resolve device") }
    let ctx = SeriesMeterContext()
    let handle = try IOProcHandle(deviceID: device.id, proc: seriesMeterIOProc, context: Unmanaged.passUnretained(ctx).toOpaque())
    try handle.start()
    log("series meter on \(device.name) (pid \(getpid()))")
    Thread.sleep(forTimeInterval: args.double("seconds", 10))
    handle.stop()
    // Bin into 20 ms windows, then merge runs whose level stays within 1 dB.
    let bin = 0.02
    var bins: [(t: Double, sum: Double, n: Int, peak: Float)] = []
    for i in 0..<ctx.count {
        let t = Double(AudioConvertHostTimeToNanos(ctx.times[i])) / 1e9
        let lvl = Double(ctx.levels[i])
        if let last = bins.last, t - last.t < bin {
            bins[bins.count - 1].sum += lvl * lvl; bins[bins.count - 1].n += 1
            bins[bins.count - 1].peak = max(last.peak, ctx.peaks[i])
        } else {
            bins.append((t, lvl * lvl, 1, ctx.peaks[i]))
        }
    }
    func db(_ ms: Double) -> Double { ms > 0 ? 10 * log10(ms) : -200 }
    var runStart = 0
    func flush(_ end: Int) {
        guard runStart < end else { return }
        let slice = bins[runStart..<end]
        let ms = slice.reduce(0) { $0 + $1.sum / Double($1.n) } / Double(slice.count)
        let pk = slice.map(\.peak).max() ?? 0
        let l = db(ms)
        print(String(format: "SERIES %9.3f -> %9.3f (%5.0f ms)  rms %@  peak %@",
                     slice.first!.t.truncatingRemainder(dividingBy: 10000), (slice.last!.t + bin).truncatingRemainder(dividingBy: 10000),
                     (slice.last!.t + bin - slice.first!.t) * 1000,
                     l < -150 ? "  -inf dB" : String(format: "%6.1f dB", l) as NSString, dbString(pk) as NSString))
    }
    for i in 1..<max(bins.count, 1) {
        let a = db(bins[i].sum / Double(bins[i].n)), b = db(bins[runStart].sum / Double(bins[runStart].n))
        if abs(a - b) > 1.0 && !(a < -100 && b < -100) { flush(i); runStart = i }
    }
    flush(bins.count)
    withExtendedLifetime(ctx) {}
}

/// E12: does a tap with muteBehavior .muted silence the process while nobody reads the tap, and
/// can a rendering pipeline take over from it without a gap or a blip?
func cmdMuteCheck() throws {
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let meter = try spawnSelf(["series-meter", "--device", device.uid, "--seconds", "13"])
    defer { meter.waitUntilExit() }
    let tone = try spawnSelf(["tone", "--device", device.uid, "--db", "-20", "--delay", "0.5", "--seconds", "12", "--quiet", "1"])
    defer { tone.terminate() }
    Thread.sleep(forTimeInterval: 2)
    guard let obj = AudioProcesses.processObject(pid: tone.processIdentifier) else { throw CoreAudioError(-1, "no process object") }
    log("STEP 1: create .muted tap (no aggregate, nobody reads it)")
    let desc = CATapDescription(stereoMixdownOfProcesses: [obj])
    desc.muteBehavior = .muted
    var standby: ProcessTap? = try ProcessTap(description: desc, name: "standby")
    Thread.sleep(forTimeInterval: 2.5)
    log("STEP 2: start a rendering pipeline at 10 % while the standby tap exists")
    var params = ChainParameters(); params.gain = 0.1
    let plan = PipelinePlan(key: AppKey("lab.media"), processObjectIDs: [obj], outputUIDs: [device.uid], parameters: params,
                            reasons: .appSettings, renders: true, exemptFromDucking: false)
    var pipeline: AppPipeline? = try AppPipeline(plan: plan, queue: DispatchQueue(label: "lab"))
    Thread.sleep(forTimeInterval: 2.5)
    log("STEP 3: destroy the standby tap (pipeline keeps running)")
    standby?.destroy(); standby = nil
    Thread.sleep(forTimeInterval: 2)
    log("STEP 4: destroy the pipeline (app back to normal)")
    pipeline?.destroy(); pipeline = nil
    Thread.sleep(forTimeInterval: 2)
    log("== mute-check done")
}

/// Drives the production AudioEngine against lab child processes only (never the user's apps).
///   --device UID   the loopback device (output and measured input)
///   --scenario onset    an app at --volume starts playing: how much unprocessed audio escapes?
///   --scenario antiduck a call (voice processing) starts while media plays: is media ducked?
func cmdEngineCheck() throws {
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let scenario = args.string("scenario") ?? "onset"
    let total = scenario == "onset" ? 14.0 : 16.0
    log("== engine-check \(scenario) on \(device.name)")

    let meter = try spawnSelf(["series-meter", "--device", device.uid, "--seconds", String(total)])
    defer { meter.waitUntilExit() }
    Thread.sleep(forTimeInterval: 0.5)

    final class Pids: @unchecked Sendable {
        let lock = NSLock(); var media: Int32 = -1; var call: Int32 = -1
        func get() -> (Int32, Int32) { lock.lock(); defer { lock.unlock() }; return (media, call) }
    }
    let pids = Pids()
    let engine = AudioEngine()
    engine.holdSeconds = args.double("hold", 30)
    engine.processFilter = { pid in let p = pids.get(); return pid == p.0 || pid == p.1 }
    engine.identityResolver = { pid, _ in
        let p = pids.get()
        if pid == p.0 { return ProcessIdentity(key: AppKey("lab.media"), name: "Lab media", bundlePath: nil) }
        if pid == p.1 { return ProcessIdentity(key: AppKey("lab.call"), name: "Lab call", bundlePath: nil) }
        return nil
    }
    final class Last: @unchecked Sendable { var status = ""; var events = 0 }
    let last = Last()
    engine.onSnapshot = { snap in
        let s = snap.apps.map { "\($0.key.rawValue)=\($0.pipeline)" }.joined(separator: " ") + " call=\(snap.call.isActive) perm=\(snap.permission.rawValue) exempt=\(snap.exemptDeviceUIDs.count)"
        if s != last.status { last.status = s; log("ENGINE \(s)") }
        for e in snap.events.dropFirst(last.events) { log("EVENT \(e.isError ? "!" : " ") \(e.message)") }
        last.events = snap.events.count
    }
    var settings = DuallySettings()
    settings.bluetooth.preferBuiltInMic = false
    if let mode = args.string("mode").flatMap(AntiDuckingMode.init(rawValue:)) { settings.mix.antiDucking.mode = mode }
    if scenario == "onset" {
        var a = AppSettings(); a.volume = Float(args.double("volume", 0.1))
        settings.mix.apps[AppKey("lab.media")] = a
    }
    engine.start(settings: settings)

    var children: [Process] = []
    if scenario == "onset" {
        // Silent for 2 s, then 3 s on, 2 s off, 3 s on: the second burst tests the hold window.
        let media = try spawnSelf(["tone", "--device", device.uid, "--db", "-20", "--delay", "2", "--seconds", "3",
                                   "--gap", "2", "--repeat", "2", "--quiet", "1"])
        pids.lock.lock(); pids.media = media.processIdentifier; pids.lock.unlock()
        children.append(media)
    } else {
        let media = try spawnSelf(["tone", "--device", device.uid, "--db", "-20", "--delay", "1", "--seconds", "13", "--quiet", "1"])
        pids.lock.lock(); pids.media = media.processIdentifier; pids.lock.unlock()
        children.append(media)
        Thread.sleep(forTimeInterval: 4)
        var vpioArgs = ["vpio", "--seconds", "6", "--out", device.uid]
        if let i = args.string("vpio-in") { vpioArgs += ["--in", i] }
        let call = try spawnSelf(vpioArgs)
        pids.lock.lock(); pids.call = call.processIdentifier; pids.lock.unlock()
        log("CALL child pid \(call.processIdentifier)")
        children.append(call)
    }
    // Dually's own process: is it doing input on anything other than its private aggregates?
    let probeOwn = {
        if let own = AudioProcesses.processObject(pid: getpid()), let info = AudioProcesses.info(own) {
            let inDevs = (try? HAL.getArray(own, HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput), of: AudioObjectID.self)) ?? []
            log("SELF running in:\(info.isRunningInput) out:\(info.isRunningOutput) input devices: \(inDevs.map { AudioDevices.info($0).map { "\($0.name)[\($0.uid.prefix(24))]" } ?? "\($0)" })")
        }
    }
    runFor(total - 1.5, every: 3) { probeOwn() }
    engine.emergencyReset()
    Thread.sleep(forTimeInterval: 0.3)
    children.forEach { $0.terminate() }
    log("== engine-check done")
}

/// CPU and memory cost of processing: N lab tone processes (never the user's apps) play to --device;
/// first with processing off, then with every app processed (volume, 10-band EQ, optional effects).
/// CPU is this process's user+system time per wall second, so 100 % = one core fully busy.
///   --device UID  --apps N (4)  --seconds S per phase (15)  --effects 1 (night mode + loudness)
/// This process's physical memory footprint (what Activity Monitor's "Memory" column shows).
func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

func threadCount() -> Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
    for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[i]) }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
    return Int(count)
}

/// Dually's own pipeline aggregates that still exist (they are named "Dually <app key>").
func duallyAggregateCount() -> Int {
    AudioDevices.all().filter { $0.isAggregate && $0.name.hasPrefix("Dually ") }.count
}

/// Scenario K, automated part: builds and releases pipelines over and over with the real engine and
/// checks that nothing accumulates (memory, threads, taps, aggregate devices). Only this tool's own
/// child processes are processed, on the device given (use the silent loopback device).
func cmdSoak() throws {
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let cycles = max(2, Int(args.double("cycles", 20)))
    let count = max(1, Int(args.double("apps", 3)))
    log("== soak: \(cycles) cycles of \(count) apps on \(device.name)")

    final class Pids: @unchecked Sendable {
        let lock = NSLock(); var list: [Int32] = []
        func index(_ pid: Int32) -> Int? { lock.lock(); defer { lock.unlock() }; return list.firstIndex(of: pid) }
        func set(_ new: [Int32]) { lock.lock(); list = new; lock.unlock() }
    }
    final class Latest: @unchecked Sendable { let lock = NSLock(); var active = 0 }
    let pids = Pids(), latest = Latest()
    let engine = AudioEngine()
    engine.holdSeconds = 0.5
    engine.processFilter = { pids.index($0) != nil }
    engine.identityResolver = { pid, _ in
        pids.index(pid).map { ProcessIdentity(key: AppKey("lab.app\($0)"), name: "Lab app \($0)", bundlePath: nil) }
    }
    engine.onSnapshot = { snap in latest.lock.lock(); latest.active = snap.activePipelineCount; latest.lock.unlock() }
    func active() -> Int { latest.lock.lock(); defer { latest.lock.unlock() }; return latest.active }
    func wait(for target: Int, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if active() == target { return true }; Thread.sleep(forTimeInterval: 0.05) }
        return active() == target
    }

    var settings = DuallySettings()
    settings.bluetooth.preferBuiltInMic = false
    settings.mix.antiDucking.mode = args.string("anti-ducking") == "always" ? .always : .off
    for i in 0..<count {
        var a = AppSettings()
        a.volume = 0.7
        a.eq = EQPresets.builtIn[1 + i % (EQPresets.builtIn.count - 1)].applied(to: EQSettings())
        settings.mix.apps[AppKey("lab.app\(i)")] = a
    }
    engine.start(settings: settings)

    var samples: [(footprint: Double, threads: Int)] = []
    var problems: [String] = []
    for cycle in 1...cycles {
        // This tool's main thread has no run loop, so nothing drains its autorelease pool unless a
        // cycle does it: without this, Foundation objects from spawning children pile up and look
        // like an engine leak.
        try autoreleasepool {
        let children = try (0..<count).map { i in
            try spawnSelf(["tone", "--device", device.uid, "--db", "-30", "--freq", String(220 * (i + 1)), "--seconds", "60", "--quiet", "1"])
        }
        pids.set(children.map(\.processIdentifier))
        if !wait(for: count, timeout: 10) { problems.append("cycle \(cycle): \(active()) of \(count) pipelines started") }
        Thread.sleep(forTimeInterval: 1)
        // Every fourth cycle also exercises pause/resume and emergency reset with pipelines running.
        if cycle % 4 == 0 {
            var off = settings; off.general.processingEnabled = false
            engine.update(settings: off)
            if !wait(for: 0, timeout: 5) { problems.append("cycle \(cycle): pause left \(active()) pipelines") }
            engine.update(settings: settings)
            if !wait(for: count, timeout: 10) { problems.append("cycle \(cycle): resume started \(active()) of \(count)") }
            engine.emergencyReset()
            Thread.sleep(forTimeInterval: 0.3)
            engine.update(settings: settings)   // reconciles again: everything comes back
            if !wait(for: count, timeout: 10) { problems.append("cycle \(cycle): rebuild after reset started \(active()) of \(count)") }
        }
        children.forEach { $0.terminate() }
        children.forEach { $0.waitUntilExit() }
        if !wait(for: 0, timeout: 10) { problems.append("cycle \(cycle): \(active()) pipelines left after the apps quit") }
        pids.set([])
        Thread.sleep(forTimeInterval: 0.5)
        let taps = AudioProcesses.visibleTapIDs().count, aggs = duallyAggregateCount()
        if taps != 0 || aggs != 0 { problems.append("cycle \(cycle): \(taps) taps and \(aggs) aggregates left over") }
        let sample = (footprintMB(), threadCount())
        samples.append(sample)
        log(String(format: "cycle %2d: footprint %.1f MB, threads %d, leftover taps %d, aggregates %d", cycle, sample.0, sample.1, taps, aggs))
        }
    }
    engine.shutdown()
    let taps = AudioProcesses.visibleTapIDs().count, aggs = duallyAggregateCount()
    // The first cycle warms caches (Core Audio, frameworks); growth is measured from cycle 2.
    let base = samples[1], last = samples[samples.count - 1]
    let peak = samples.map(\.footprint).max() ?? 0
    log(String(format: "RESULT soak: %d cycles; footprint %.1f → %.1f MB (peak %.1f) from cycle 2 to %d; threads %d → %d; after shutdown taps %d, aggregates %d; %@",
               cycles, base.footprint, last.footprint, peak, cycles, base.threads, last.threads, taps, aggs,
               problems.isEmpty ? "no problems" : "PROBLEMS: \(problems.joined(separator: "; "))"))
    if !problems.isEmpty || taps != 0 || aggs != 0 { exit(1) }
}

func cmdPerf() throws {
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let count = max(1, Int(args.double("apps", 4)))
    let seconds = args.double("seconds", 15)
    log("== perf: \(count) apps on \(device.name) at \(Int(device.nominalSampleRate)) Hz, \(Int(seconds)) s per phase")

    final class Pids: @unchecked Sendable {
        let lock = NSLock(); var list: [Int32] = []
        func index(_ pid: Int32) -> Int? { lock.lock(); defer { lock.unlock() }; return list.firstIndex(of: pid) }
    }
    let pids = Pids()
    let engine = AudioEngine()
    engine.processFilter = { pids.index($0) != nil }
    engine.identityResolver = { pid, _ in
        pids.index(pid).map { ProcessIdentity(key: AppKey("lab.app\($0)"), name: "Lab app \($0)", bundlePath: nil) }
    }
    final class Latest: @unchecked Sendable { let lock = NSLock(); var active = 0; var failed: [String] = [] }
    let latest = Latest()
    engine.onSnapshot = { snap in
        latest.lock.lock(); defer { latest.lock.unlock() }
        latest.active = snap.activePipelineCount
        latest.failed = snap.apps.compactMap { if case .failed(let m) = $0.pipeline { return m } else { return nil } }
    }

    var settings = DuallySettings()
    settings.bluetooth.preferBuiltInMic = false
    settings.mix.antiDucking.mode = .off
    settings.general.processingEnabled = false
    for i in 0..<count {
        var a = AppSettings()
        a.volume = 0.7
        a.eq = EQPresets.builtIn[1 + i % (EQPresets.builtIn.count - 1)].applied(to: EQSettings())
        if args.double("effects", 0) > 0 { a.effects = EffectsSettings(nightMode: true, loudnessNormalization: true, stereoWidth: 1.2) }
        settings.mix.apps[AppKey("lab.app\(i)")] = a
    }
    engine.start(settings: settings)

    var children: [Process] = []
    for i in 0..<count {
        let child = try spawnSelf(["tone", "--device", device.uid, "--db", "-30", "--freq", String(220 * (i + 1)),
                                   "--seconds", String(seconds * 2 + 12), "--quiet", "1"])
        pids.lock.lock(); pids.list.append(child.processIdentifier); pids.lock.unlock()
        children.append(child)
    }
    defer { children.forEach { $0.terminate() } }

    func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
    func measure(_ label: String) {
        let c0 = cpuSeconds(), t0 = Date()
        Thread.sleep(forTimeInterval: seconds)
        let cpu = (cpuSeconds() - c0) / Date().timeIntervalSince(t0) * 100
        latest.lock.lock(); let active = latest.active; let failed = latest.failed; latest.lock.unlock()
        log(String(format: "RESULT %@: cpu %.2f %% of one core, footprint %.1f MB, active pipelines %d%@",
                   label, cpu, footprintMB(), active, failed.isEmpty ? "" : " failed: \(failed)"))
    }

    Thread.sleep(forTimeInterval: 3)   // children start, engine sees them
    measure("processing off")
    settings.general.processingEnabled = true
    engine.update(settings: settings)
    for _ in 0..<80 {   // wait up to 8 s for every pipeline (permission probe first)
        latest.lock.lock(); let active = latest.active; latest.lock.unlock()
        if active == count { break }
        Thread.sleep(forTimeInterval: 0.1)
    }
    Thread.sleep(forTimeInterval: 1)
    measure("processing \(count) apps")
    engine.shutdown()
    log("== perf done")
}

/// Meters an input device (needs Microphone permission).
func cmdMeterInput() throws {
    guard let device = resolveDevice(args.string("device"), output: false) else { throw CoreAudioError(-1, "resolve device") }
    let ctx = InputMeterContext()
    let handle = try IOProcHandle(deviceID: device.id, proc: inputMeterIOProc, context: Unmanaged.passUnretained(ctx).toOpaque())
    try handle.start()
    log("metering input of \(device.name)")
    runFor(args.double("seconds", 10)) {
        let r = ctx.meter.read()
        log("input rms \(dbString(r.rms)) peak \(dbString(r.peak))")
    }
    handle.stop()
    withExtendedLifetime(ctx) {}
}

final class TapReplaySession {
    let tap: ProcessTap
    let aggregate: TapAggregateDevice
    let context: TapReplayContext
    let io: IOProcHandle

    var selfTap: ProcessTap?

    init(pid: pid_t, outputUID: String, muted: Bool, render: Bool, gain: Float, antiDuck: Bool = false) throws {
        guard let proc = AudioProcesses.processObject(pid: pid) else { throw CoreAudioError(-1, "no HAL process for pid \(pid)") }
        tap = try ProcessTap(processes: [proc], muted: muted, name: "dually-lab tap \(pid)")
        var tapUUIDs = [tap.uuid]
        if antiDuck, let me = AudioProcesses.processObject(pid: getpid()) {
            let d = CATapDescription(stereoMixdownOfProcesses: [me])
            d.muteBehavior = .unmuted
            selfTap = try ProcessTap(description: d, name: "dually-lab self tap")
            tapUUIDs.append(selfTap!.uuid)
        }
        aggregate = try TapAggregateDevice(name: "dually-lab \(pid)", outputDeviceUID: outputUID, tapUUIDs: tapUUIDs)
        let inputStreams = AudioDevices.streams(aggregate.id, scope: kAudioObjectPropertyScopeInput)
        let outputStreams = AudioDevices.streams(aggregate.id, scope: kAudioObjectPropertyScopeOutput)
        log("tap \(tap.id) format: \(formatString(tap.format))")
        for (i, s) in inputStreams.enumerated() { log("  agg input stream \(i): \(AudioDevices.virtualFormat(s).map(formatString) ?? "?")") }
        for (i, s) in outputStreams.enumerated() { log("  agg output stream \(i): \(AudioDevices.virtualFormat(s).map(formatString) ?? "?")") }
        // Taps are appended after the sub-devices' own input streams.
        let sr = AudioDevices.info(aggregate.id)?.nominalSampleRate ?? 48_000
        context = TapReplayContext(tapBufferIndex: max(inputStreams.count - (antiDuck ? 2 : 1), 0),
                                   selfTapIndex: antiDuck ? inputStreams.count - 1 : -1,
                                   render: render, gain: gain, sampleRate: sr)
        io = try IOProcHandle(deviceID: aggregate.id, proc: tapReplayIOProc, context: Unmanaged.passUnretained(context).toOpaque())
        try io.start()
    }

    func stop() {
        io.stop()
        aggregate.destroy()
        tap.destroy()
        selfTap?.destroy()
    }
}

/// Taps a process. --mute 1 mutes its original output and re-renders it with --gain (per-app volume).
func cmdTap() throws {
    guard let pidString = args.string("pid"), let pid = pid_t(pidString) else { throw CoreAudioError(-1, "--pid required") }
    guard let device = resolveDevice(args.string("device")) else { throw CoreAudioError(-1, "resolve device") }
    let muted = args.string("mute") == "1"
    let session = try TapReplaySession(pid: pid, outputUID: device.uid, muted: muted, render: muted, gain: Float(args.double("gain", 1)))
    log("tapping pid \(pid) -> \(device.name) muted=\(muted) gain=\(args.double("gain", 1))")
    runFor(args.double("seconds", 10)) {
        let i = session.context.meterIn.read(), o = session.context.meterOut.read()
        log("tap in rms \(dbString(i.rms)) | replay out rms \(dbString(o.rms)) peak \(dbString(o.peak))")
    }
    session.stop()
}

/// Starts a raw VoiceProcessingIO unit (what call apps use) to trigger macOS "other audio ducking".
/// --in / --out pick the devices so the experiment never touches the user's call devices.
nonisolated(unsafe) let silenceRender: AURenderCallback = { _, ioActionFlags, _, _, _, ioData in
    if let ioData {
        for b in UnsafeMutableAudioBufferListPointer(ioData) { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
    }
    ioActionFlags.pointee.insert(.unitRenderAction_OutputIsSilence)
    return noErr
}

func cmdVPIO() throws {
    var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_VoiceProcessingIO,
                                         componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    guard let comp = AudioComponentFindNext(nil, &desc) else { throw CoreAudioError(-1, "find VPIO") }
    var unitOpt: AudioUnit?
    try check(AudioComponentInstanceNew(comp, &unitOpt), "new VPIO")
    guard let unit = unitOpt else { throw CoreAudioError(-1, "VPIO nil") }
    var one: UInt32 = 1
    try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, 4), "enable input")
    try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, 4), "enable output")
    if let inDev = resolveDevice(args.string("in"), output: false) {
        var id = inDev.id
        let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 1, &id, 4)
        log("VPIO input device -> \(inDev.name): status \(st)")
    }
    if let outDev = resolveDevice(args.string("out")) {
        var id = outDev.id
        let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4)
        log("VPIO output device -> \(outDev.name): status \(st)")
    }
    var cb = AURenderCallbackStruct(inputProc: silenceRender, inputProcRefCon: nil)
    try check(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb,
                                   UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "render callback")
    let levelName = args.string("ducking") ?? "default"
    if levelName != "default" {
        let levels: [String: AUVoiceIOOtherAudioDuckingLevel] = ["min": .min, "mid": .mid, "max": .max]
        var cfg = AUVoiceIOOtherAudioDuckingConfiguration(mEnableAdvancedDucking: false, mDuckingLevel: levels[levelName] ?? .default)
        let st = AudioUnitSetProperty(unit, kAUVoiceIOProperty_OtherAudioDuckingConfiguration, kAudioUnitScope_Global, 0, &cfg,
                                      UInt32(MemoryLayout<AUVoiceIOOtherAudioDuckingConfiguration>.size))
        log("ducking config \(levelName): status \(st)")
    }
    try check(AudioUnitInitialize(unit), "init VPIO")
    try check(AudioOutputUnitStart(unit), "start VPIO")
    var dev = AudioObjectID(0); var size = UInt32(4)
    AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, &size)
    log("voice processing running on device \(dev) (\(AudioDevices.info(dev)?.name ?? "?")), pid \(getpid())")
    runFor(args.double("seconds", 10), every: 1) {}
    AudioOutputUnitStop(unit)
    AudioUnitUninitialize(unit)
    AudioComponentInstanceDispose(unit)
    log("voice processing stopped")
}

func cmdTaps() {
    log("visible taps: \(AudioProcesses.visibleTapIDs())")
    let aggs = AudioDevices.all().filter(\.isAggregate)
    log("aggregate devices: \(aggs.map { "\($0.name) [\($0.uid)]" })")
}

/// Spawns a child of this same binary (so it shares this app's TCC identity).
func spawnSelf(_ arguments: [String]) throws -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    p.arguments = arguments
    try p.run()
    return p
}

/// The core feasibility experiment for anti-ducking. Plays a tone in a child process, measures it
/// three ways while another child turns voice processing on and off:
///   (1) a process tap on the tone process (is tap audio pre- or post-duck?)
///   (2) an optional loopback input (true post-mix signal) when --loopback names a loopback device
///   (3) with --replay 1: the tone is tapped muted and re-rendered by us; the loopback then shows
///       whether our re-rendered audio escapes ducking.
func cmdDuckingExperiment() throws {
    let toneDevice = resolveDevice(args.string("device"))!
    let replay = args.string("replay") == "1"
    let tapVPIO = args.string("tap-vpio") == "1"      // tap the *call* process (muted) instead of the media
    let gain = Float(args.double("gain", 1))
    let antiDuck = args.string("antiduck") == "1"
    log("== ducking experiment: tone on \(toneDevice.name), replay=\(replay), tapVPIO=\(tapVPIO), gain=\(gain), vpio ducking=\(args.string("ducking") ?? "default"), vpio-out=\(args.string("vpio-out") ?? "default")")
    let tone = try spawnSelf(["tone", "--device", toneDevice.uid, "--db", "-20", "--seconds", "40"])
    defer { tone.terminate() }
    Thread.sleep(forTimeInterval: 1.5)

    var session: TapReplaySession? = tapVPIO ? nil
        : try TapReplaySession(pid: tone.processIdentifier, outputUID: toneDevice.uid, muted: replay, render: replay, gain: gain, antiDuck: antiDuck)
    var loopbackCtx: InputMeterContext?
    var loopbackIO: IOProcHandle?
    if let lb = args.string("loopback"), let lbDev = resolveDevice(lb, output: false) {
        let c = InputMeterContext()
        loopbackIO = try IOProcHandle(deviceID: lbDev.id, proc: inputMeterIOProc, context: Unmanaged.passUnretained(c).toOpaque())
        try loopbackIO?.start()
        loopbackCtx = c
    }

    func report(_ phase: String) {
        let t = session?.context.meterIn.read(), o = session?.context.meterOut.read()
        let lb = loopbackCtx?.meter.read()
        let sf = session?.context.meterSelf.read()
        let comp = session?.context.compensationDB.value ?? 0
        let lag = session?.context.lagValue.value ?? -1
        log("\(phase) | self \(sf.map { dbString($0.rms) } ?? "n/a") | lag \(Int(lag)) | comp \(String(format: "%5.1f", comp)) dB | tap \(t.map { dbString($0.rms) } ?? "n/a") | our-out \(o.map { dbString($0.rms) } ?? "n/a") | loopback rms \(lb.map { dbString($0.rms) } ?? "n/a") peak \(lb.map { dbString($0.peak) } ?? "n/a")")
    }

    // E9: exemption via the formerly-public AudioDeviceDuck (looked up at runtime, not linked).
    if args.string("duck-exempt") == "1" {
        typealias DuckFn = @convention(c) (AudioObjectID, Float32, UnsafePointer<AudioTimeStamp>?, Float32) -> OSStatus
        if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AudioDeviceDuck") {
            let fn = unsafeBitCast(sym, to: DuckFn.self)
            let st = fn(toneDevice.id, 0.999, nil, 0)
            log("AudioDeviceDuck(\(toneDevice.name), 0.999) -> \(st)")
        } else { log("AudioDeviceDuck symbol not found") }
    }
    // E10: public-API idea: an initialised-but-not-started VPIO unit with minimum ducking.
    var dormantVPIO: AudioUnit?
    if args.string("vpio-exempt") == "1" {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_VoiceProcessingIO,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        if let comp = AudioComponentFindNext(nil, &desc), AudioComponentInstanceNew(comp, &dormantVPIO) == noErr, let u = dormantVPIO {
            var id = toneDevice.id
            AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4)
            var cfg = AUVoiceIOOtherAudioDuckingConfiguration(mEnableAdvancedDucking: false, mDuckingLevel: .min)
            let s1 = AudioUnitSetProperty(u, kAUVoiceIOProperty_OtherAudioDuckingConfiguration, kAudioUnitScope_Global, 0, &cfg,
                                          UInt32(MemoryLayout<AUVoiceIOOtherAudioDuckingConfiguration>.size))
            let s2 = AudioUnitInitialize(u)
            log("dormant VPIO: config \(s1), init \(s2) (not started)")
        }
    }

    runFor(3) { report("baseline   ") }
    var vpioArgs = ["vpio", "--seconds", "9"]
    if let d = args.string("ducking") { vpioArgs += ["--ducking", d] }
    if let d = args.string("vpio-in") { vpioArgs += ["--in", d] }
    if let d = args.string("vpio-out") { vpioArgs += ["--out", d] }
    let vpio = try spawnSelf(vpioArgs)
    if tapVPIO {
        Thread.sleep(forTimeInterval: 2.5)
        session = try TapReplaySession(pid: vpio.processIdentifier, outputUID: toneDevice.uid, muted: true, render: replay, gain: 1)
        log("tapped VPIO process \(vpio.processIdentifier) muted")
    }
    runFor(7) { report("VPIO active") }
    vpio.waitUntilExit()
    runFor(3) { report("after VPIO ") }

    loopbackIO?.stop()
    session?.stop()
    if let u = dormantVPIO { AudioUnitUninitialize(u); AudioComponentInstanceDispose(u) }
    withExtendedLifetime(loopbackCtx) {}
    log("== done")
}

do {
    switch args.command {
    case "list": cmdList()
    case "tone": try cmdTone()
    case "meter-input": try cmdMeterInput()
    case "tap": try cmdTap()
    case "vpio": try cmdVPIO()
    case "taps": cmdTaps()
    case "loopback-check":
        // Plays a tone on --device and meters the same device's input: proves it is a loopback.
        let d = resolveDevice(args.string("device"))!
        let tone = try spawnSelf(["tone", "--device", d.uid, "--db", "-20", "--seconds", "6"])
        Thread.sleep(forTimeInterval: 1)
        let ctx = InputMeterContext()
        let io = try IOProcHandle(deviceID: d.id, proc: inputMeterIOProc, context: Unmanaged.passUnretained(ctx).toOpaque())
        try io.start()
        runFor(4) { let r = ctx.meter.read(); log("loopback input rms \(dbString(r.rms)) peak \(dbString(r.peak))") }
        io.stop(); tone.terminate()
    case "ducking-experiment": try cmdDuckingExperiment()
    case "series-meter": try cmdSeriesMeter()
    case "engine-check": try cmdEngineCheck()
    case "mute-check": try cmdMuteCheck()
    case "perf": try cmdPerf()
    case "soak": try cmdSoak()
    default:
        print("""
        dually-lab <command> [options]
          list                                   devices and audio processes
          tone --device UID --freq 440 --db -20 --seconds 30
          meter-input --device UID --seconds 10  (needs Microphone permission)
          tap --pid PID [--mute 1 --gain 0.5] --device UID --seconds 10
          vpio --seconds 10 [--ducking default|min|mid|max]
          taps                                   list visible taps / aggregate devices
          ducking-experiment --device UID [--loopback UID] [--replay 1] [--ducking LEVEL]
          engine-check --device UID --scenario onset|antiduck [--volume 0.1 --hold 30 --mode always]
          mute-check --device UID                (does an unread muted tap mute? E12)
          perf --device UID [--apps 4 --seconds 15 --effects 1]   CPU and memory of the engine
          soak --device UID [--cycles 20 --apps 3 --anti-ducking always]   leak and leftover check
        """)
    }
} catch {
    log("ERROR: \(error)")
    exit(1)
}

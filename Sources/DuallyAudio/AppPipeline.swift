import CDuallyRT
import CoreAudio
import Foundation
import DuallyCore

// MARK: - Output channel mapping (pure)

/// Where one output device's left and right channels live in the aggregate's output buffer list.
public struct DeviceSlot: Equatable, Sendable {
    public var leftBuffer: Int
    public var leftChannel: Int
    public var rightBuffer: Int
    public var rightChannel: Int
    /// The device has a single channel: write (L + R) / 2 to it.
    public var mono: Bool
}

public enum OutputMapping {
    /// Maps each sub-device's preferred stereo pair to buffer/channel positions.
    ///
    /// - Parameters:
    ///   - streamChannels: for each sub-device, in aggregate order, the channel count of each of its
    ///     output streams. The aggregate's output buffer list is these streams concatenated.
    ///   - preferredStereo: for each sub-device, its preferred (left, right) channel numbers, 1-based
    ///     across all of that device's output channels (kAudioDevicePropertyPreferredChannelsForStereo).
    public static func slots(streamChannels: [[Int]], preferredStereo: [(UInt32, UInt32)]) -> [DeviceSlot] {
        var slots: [DeviceSlot] = []
        var bufferBase = 0
        for (device, channels) in streamChannels.enumerated() {
            defer { bufferBase += channels.count }
            let total = channels.reduce(0, +)
            guard total > 0 else { continue }
            func locate(_ channelNumber: Int) -> (Int, Int)? {
                guard channelNumber >= 1, channelNumber <= total else { return nil }
                var remaining = channelNumber - 1
                for (stream, count) in channels.enumerated() {
                    if remaining < count { return (bufferBase + stream, remaining) }
                    remaining -= count
                }
                return nil
            }
            if total == 1, let only = locate(1) {
                slots.append(DeviceSlot(leftBuffer: only.0, leftChannel: only.1, rightBuffer: only.0, rightChannel: only.1, mono: true))
                continue
            }
            let pref = device < preferredStereo.count ? preferredStereo[device] : (1, 2)
            let left = locate(Int(pref.0)) ?? locate(1)!
            let right = locate(Int(pref.1)) ?? locate(2) ?? left
            slots.append(DeviceSlot(leftBuffer: left.0, leftChannel: left.1, rightBuffer: right.0, rightChannel: right.1, mono: false))
        }
        return slots
    }

    /// Which output buffers the slots write to (all others are switched off for the IOProc).
    public static func usedBuffers(_ slots: [DeviceSlot], totalBuffers: Int) -> [Bool] {
        var used = [Bool](repeating: false, count: totalBuffers)
        for s in slots {
            if s.leftBuffer < totalBuffers { used[s.leftBuffer] = true }
            if s.rightBuffer < totalBuffers { used[s.rightBuffer] = true }
        }
        return used
    }
}

// MARK: - Real-time context

/// Everything the IOProc touches. Allocated on the control queue before IO starts and freed only
/// after `AudioDeviceStop` has returned, so the audio thread never allocates or frees.
final class PipelineContext {
    static let maxDevices = 4

    let chain: ProcessingChain
    let render: Bool
    let tapIndex: Int
    let slotCount: Int
    let slots: UnsafeMutablePointer<Int32>         // 5 ints per device: lBuf, lCh, rBuf, rCh, mono
    let zeroCount: Int
    let zeroBuffers: UnsafeMutablePointer<Int32>   // output buffers to clear each cycle
    let scratch: UnsafeMutablePointer<Float>
    let inputMeter = LevelMeter()
    /// Incremented every IO cycle; the watchdog checks it advances.
    let heartbeat = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
    /// Set to 1 the first time the tap delivers a non-zero sample (proves capture permission).
    let sawAudio = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)

    init(chain: ProcessingChain, render: Bool, tapIndex: Int, slots deviceSlots: [DeviceSlot], zeroBuffers zero: [Int]) {
        self.chain = chain
        self.render = render
        self.tapIndex = tapIndex
        let devices = Array(deviceSlots.prefix(Self.maxDevices))
        slotCount = devices.count
        slots = .allocate(capacity: max(1, devices.count) * 5)
        for (i, s) in devices.enumerated() {
            slots[5 * i] = Int32(s.leftBuffer)
            slots[5 * i + 1] = Int32(s.leftChannel)
            slots[5 * i + 2] = Int32(s.rightBuffer)
            slots[5 * i + 3] = Int32(s.rightChannel)
            slots[5 * i + 4] = s.mono ? 1 : 0
        }
        zeroCount = zero.count
        zeroBuffers = .allocate(capacity: max(1, zero.count))
        for (i, b) in zero.enumerated() { zeroBuffers[i] = Int32(b) }
        scratch = .allocate(capacity: ProcessingChain.maxFrames * 2)
        scratch.initialize(repeating: 0, count: ProcessingChain.maxFrames * 2)
        heartbeat.initialize(to: 0)
        sawAudio.initialize(to: 0)
    }

    deinit {
        slots.deallocate()
        zeroBuffers.deallocate()
        scratch.deallocate()
        heartbeat.deallocate()
        sawAudio.deallocate()
    }
}

/// Tap -> ProcessingChain -> every output device's stereo pair. Real-time safe: no allocation,
/// locks, Objective-C, logging or syscalls.
let pipelineIOProc: AudioDeviceIOProc = { _, _, inInputData, _, outOutputData, _, clientData in
    guard let clientData else { return noErr }
    let ctx = Unmanaged<PipelineContext>.fromOpaque(clientData).takeUnretainedValue()
    _ = du_add_u64(ctx.heartbeat, 1)
    let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    let outputs = UnsafeMutableAudioBufferListPointer(outOutputData)

    if ctx.render {
        for i in 0..<ctx.zeroCount {
            let b = Int(ctx.zeroBuffers[i])
            if b < outputs.count, let data = outputs[b].mData { memset(data, 0, Int(outputs[b].mDataByteSize)) }
        }
    }
    guard ctx.tapIndex < inputs.count, let raw = inputs[ctx.tapIndex].mData else { return noErr }
    let tap = inputs[ctx.tapIndex]
    let src = raw.assumingMemoryBound(to: Float.self)
    let srcChannels = max(Int(tap.mNumberChannels), 1)
    let frames = Int(tap.mDataByteSize) / (MemoryLayout<Float>.size * srcChannels)

    // Pre-processing meter (shows the app's activity even when muted) and the permission proof.
    var sum: Double = 0
    var peak: Float = 0
    let count = frames * srcChannels
    for i in 0..<count {
        let s = src[i]
        sum += Double(s * s)
        let a = abs(s)
        if a > peak { peak = a }
    }
    ctx.inputMeter.accumulate(sumSquares: sum, samples: count, peak: peak)
    if peak > 0 && du_load_u32(ctx.sawAudio) == 0 { du_store_u32(ctx.sawAudio, 1) }

    guard ctx.render else { return noErr }
    let scratch = ctx.scratch
    var offset = 0
    while offset < frames {
        let n = min(ProcessingChain.maxFrames, frames - offset)
        for f in 0..<n {
            let i = (offset + f) * srcChannels
            scratch[2 * f] = src[i]
            scratch[2 * f + 1] = srcChannels > 1 ? src[i + 1] : src[i]
        }
        ctx.chain.process(scratch, frames: n)
        for d in 0..<ctx.slotCount {
            let lb = Int(ctx.slots[5 * d]), lc = Int(ctx.slots[5 * d + 1])
            let rb = Int(ctx.slots[5 * d + 2]), rc = Int(ctx.slots[5 * d + 3])
            let mono = ctx.slots[5 * d + 4] != 0
            guard lb < outputs.count, rb < outputs.count,
                  let lData = outputs[lb].mData?.assumingMemoryBound(to: Float.self),
                  let rData = outputs[rb].mData?.assumingMemoryBound(to: Float.self) else { continue }
            let lStride = max(Int(outputs[lb].mNumberChannels), 1)
            let rStride = max(Int(outputs[rb].mNumberChannels), 1)
            let lFrames = Int(outputs[lb].mDataByteSize) / (MemoryLayout<Float>.size * lStride)
            let rFrames = Int(outputs[rb].mDataByteSize) / (MemoryLayout<Float>.size * rStride)
            let m = min(n, lFrames - offset, rFrames - offset)
            guard m > 0 else { continue }
            if mono {
                for f in 0..<m { lData[(offset + f) * lStride + lc] = 0.5 * (scratch[2 * f] + scratch[2 * f + 1]) }
            } else {
                for f in 0..<m {
                    lData[(offset + f) * lStride + lc] = scratch[2 * f]
                    rData[(offset + f) * rStride + rc] = scratch[2 * f + 1]
                }
            }
        }
        offset += n
    }
    return noErr
}

// MARK: - Pipeline

public struct PipelineError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// Meters shared with the UI. The audio thread writes, one UI thread reads.
public final class PipelineMeters: @unchecked Sendable {
    public let input: LevelMeter
    public let output: LevelMeter
    let limiterReductionDB: AtomicFloat
    init(input: LevelMeter, output: LevelMeter, limiter: AtomicFloat) {
        self.input = input
        self.output = output
        self.limiterReductionDB = limiter
    }
    public var limiterReduction: Float { limiterReductionDB.value }
}

/// One app's audio path: a private process tap (muting the app's own output), a private aggregate
/// device clocked by the output device(s), and an IOProc running the app's ProcessingChain.
///
/// Creation order is chosen so that every failure leaves the app audible: the tap only mutes the
/// app while it is being read, and it is destroyed if any later step fails. All methods must be
/// called on the engine's control queue.
public final class AppPipeline {
    public let key: AppKey
    public private(set) var plan: PipelinePlan
    public let outputDeviceIDs: [AudioObjectID]
    public let sampleRate: Double
    public let meters: PipelineMeters
    public let createdAt = Date()

    private let tap: ProcessTap
    private let aggregate: TapAggregateDevice
    private let ioProc: IOProcHandle
    private let context: PipelineContext
    private let contextRef: Unmanaged<PipelineContext>
    private var listeners: [HALListener] = []
    private var destroyed = false
    private var lastHeartbeat: UInt64 = 0
    private var stalledSince: Date?

    /// Called (on `queue`) when the pipeline can no longer work as built: sample rate or device change.
    public var onInvalidated: (() -> Void)?

    public init(plan: PipelinePlan, queue: DispatchQueue) throws {
        self.key = plan.key
        self.plan = plan

        // 1. Output devices must exist and use Float32 buffers (the IOProc writes floats).
        var deviceIDs: [AudioObjectID] = []
        for uid in plan.outputUIDs.prefix(PipelineContext.maxDevices) {
            guard let id = AudioDevices.device(uid: uid) else { throw PipelineError(message: "Output device \(uid) is not connected") }
            for stream in AudioDevices.streams(id, scope: kAudioObjectPropertyScopeOutput) {
                guard let f = AudioDevices.virtualFormat(stream), f.mFormatID == kAudioFormatLinearPCM,
                      f.mFormatFlags & kAudioFormatFlagIsFloat != 0, f.mBitsPerChannel == 32,
                      f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 else {
                    throw PipelineError(message: "Output device \(uid) does not use 32-bit float audio")
                }
            }
            deviceIDs.append(id)
        }
        guard !deviceIDs.isEmpty else { throw PipelineError(message: "No output device") }
        outputDeviceIDs = deviceIDs

        // 2. Tap. Rendering pipelines mute the app while tapped; probes never change what is heard.
        let tap = try ProcessTap(processes: plan.processObjectIDs.map { AudioObjectID($0) }, muted: plan.renders,
                                 name: "Dually \(plan.key.rawValue)")
        do {
            // 3. Aggregate: output device(s) + the tap.
            let aggregate = try TapAggregateDevice(name: "Dually \(plan.key.rawValue)",
                                                   outputDeviceUIDs: Array(plan.outputUIDs.prefix(deviceIDs.count)),
                                                   tapUUIDs: [tap.uuid])
            do {
                let rate = (try? HAL.get(aggregate.id, HAL.address(kAudioDevicePropertyNominalSampleRate), initial: Float64(0))) ?? 0
                guard rate > 0 else { throw PipelineError(message: "Aggregate has no sample rate") }
                sampleRate = rate

                // 4. Chain, primed at the target level so audio never starts at the wrong volume.
                let chain = ProcessingChain(sampleRate: rate)
                chain.setParameters(plan.parameters)
                chain.primeGain(plan.parameters.muted ? 0 : plan.parameters.gain)

                // 5. Buffer layout: the sub-devices' input streams come first, the tap last.
                let inputStreams = AudioDevices.streams(aggregate.id, scope: kAudioObjectPropertyScopeInput)
                let tapIndex = max(inputStreams.count - 1, 0)
                let subDevices = (try? HAL.getArray(aggregate.id, HAL.address(kAudioAggregateDevicePropertyActiveSubDeviceList), of: AudioObjectID.self)) ?? deviceIDs
                let streamChannels: [[Int]] = subDevices.map { dev in
                    AudioDevices.streams(dev, scope: kAudioObjectPropertyScopeOutput).map { s in
                        Int(AudioDevices.virtualFormat(s)?.mChannelsPerFrame ?? 0)
                    }
                }
                let slots = OutputMapping.slots(streamChannels: streamChannels, preferredStereo: subDevices.map(AudioDevices.preferredStereoChannels))
                let totalOutputBuffers = streamChannels.reduce(0) { $0 + $1.count }
                let usedOutputs = OutputMapping.usedBuffers(slots, totalBuffers: totalOutputBuffers)
                let zero = usedOutputs.enumerated().filter(\.element).map(\.offset)

                let context = PipelineContext(chain: chain, render: plan.renders, tapIndex: tapIndex, slots: slots, zeroBuffers: zero)
                let ref = Unmanaged.passRetained(context)
                do {
                    let io = try IOProcHandle(deviceID: aggregate.id, proc: pipelineIOProc, context: ref.toOpaque())
                    do {
                        // 6. Only the tap is read: the devices' own inputs (microphones) stay closed.
                        if !inputStreams.isEmpty {
                            try io.setStreamUsage(scope: kAudioObjectPropertyScopeInput,
                                                  enabled: inputStreams.indices.map { $0 == tapIndex })
                        }
                        if totalOutputBuffers > 0 {
                            try io.setStreamUsage(scope: kAudioObjectPropertyScopeOutput,
                                                  enabled: plan.renders ? usedOutputs : usedOutputs.map { _ in false })
                        }
                        try io.start()
                    } catch {
                        io.stop()
                        throw error
                    }
                    self.ioProc = io
                    self.context = context
                    self.contextRef = ref
                } catch {
                    ref.release()
                    throw error
                }
            } catch {
                aggregate.destroy()
                throw error
            }
            self.aggregate = aggregate
        } catch {
            tap.destroy()
            throw error
        }
        self.tap = tap
        meters = PipelineMeters(input: context.inputMeter, output: context.chain.meter, limiter: context.chain.limiterReductionDB)

        // Rebuild when the clock device changes rate (e.g. Bluetooth switching to call mode). Only
        // the pipeline's own aggregate is watched here: Core Audio keeps a removed listener block
        // until its object goes away, so per-pipeline listeners on a real output device would pile
        // up for as long as that device exists (measured with `dually-lab soak`). The engine watches
        // each real device once instead, and rebuilds the pipelines on it when it dies or its
        // output streams change.
        if let l = HALListener(object: aggregate.id, address: HAL.address(kAudioDevicePropertyNominalSampleRate), queue: queue,
                               handler: { [weak self] in self?.onInvalidated?() }) {
            listeners.append(l)
        }
    }

    public var isRendering: Bool { plan.renders }
    public var heartbeat: UInt64 { du_load_u64(context.heartbeat) }
    public var sawAudio: Bool { du_load_u32(context.sawAudio) != 0 }

    /// Applies new parameters (smoothly) without touching Core Audio.
    public func apply(_ newPlan: PipelinePlan) {
        if newPlan.parameters != plan.parameters { context.chain.setParameters(newPlan.parameters) }
        plan = newPlan
    }

    /// Fades this pipeline to silence (used for crossfades when it is replaced).
    public func fadeOut() {
        var p = plan.parameters
        p.muted = true
        context.chain.setParameters(p)
    }

    public func updateProcesses(_ ids: [UInt32]) throws {
        try tap.updateProcesses(ids.map { AudioObjectID($0) })
        plan.processObjectIDs = ids
    }

    /// Returns false when the IOProc has not run for about three seconds. Devices get a grace period
    /// after creation: Bluetooth outputs can take over a second to start.
    public func checkAlive(now: Date) -> Bool {
        let beat = heartbeat
        defer { lastHeartbeat = beat }
        if beat != lastHeartbeat { stalledSince = nil; return true }
        if now.timeIntervalSince(createdAt) < 4 { return true }
        if stalledSince == nil { stalledSince = now }
        return now.timeIntervalSince(stalledSince!) < 3
    }

    public func destroy() {
        guard !destroyed else { return }
        destroyed = true
        listeners.forEach { $0.remove() }
        listeners.removeAll()
        ioProc.stop()            // synchronous: the IOProc is not running after this returns
        contextRef.release()
        aggregate.destroy()
        tap.destroy()            // un-mutes the app
    }

    deinit { destroy() }
}

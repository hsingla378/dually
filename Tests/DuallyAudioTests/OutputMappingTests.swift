import Testing
@testable import DuallyAudio

/// The pipeline writes the processed stereo signal into an aggregate device's output buffers. These
/// tests pin down where L and R land for the device layouts Dually meets: one interleaved stereo
/// stream, devices that split channels into several streams, mono devices, multichannel interfaces
/// with a preferred pair other than 1/2, and several devices at once (multi-output).
@Suite("Output mapping")
struct OutputMappingTests {
    @Test("Stereo device with one interleaved stream: L and R are channels 0 and 1 of buffer 0")
    func stereo() {
        let slots = OutputMapping.slots(streamChannels: [[2]], preferredStereo: [(1, 2)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 0, rightChannel: 1, mono: false)])
    }

    @Test("A device that exposes each channel as its own stream maps L and R to separate buffers")
    func splitStreams() {
        let slots = OutputMapping.slots(streamChannels: [[1, 1]], preferredStereo: [(1, 2)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 1, rightChannel: 0, mono: false)])
    }

    @Test("A single-channel device gets a mono slot (L+R/2 written to its only channel)")
    func monoDevice() {
        let slots = OutputMapping.slots(streamChannels: [[1]], preferredStereo: [(1, 2)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 0, rightChannel: 0, mono: true)])
    }

    @Test("A multichannel interface honours its preferred stereo pair (here channels 3 and 4)")
    func preferredPair() {
        let slots = OutputMapping.slots(streamChannels: [[8]], preferredStereo: [(3, 4)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 2, rightBuffer: 0, rightChannel: 3, mono: false)])
    }

    @Test("A preferred pair spanning two streams lands in the right streams")
    func preferredPairAcrossStreams() {
        let slots = OutputMapping.slots(streamChannels: [[2, 2]], preferredStereo: [(2, 3)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 1, rightBuffer: 1, rightChannel: 0, mono: false)])
    }

    @Test("An out-of-range preferred pair falls back to channels 1 and 2")
    func invalidPreference() {
        let slots = OutputMapping.slots(streamChannels: [[2]], preferredStereo: [(7, 9)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 0, rightChannel: 1, mono: false)])
    }

    @Test("Multi-output: each device's buffers are offset by the streams of the devices before it")
    func multipleDevices() {
        let slots = OutputMapping.slots(streamChannels: [[2], [1, 1], [1]], preferredStereo: [(1, 2), (1, 2), (1, 2)])
        #expect(slots == [
            DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 0, rightChannel: 1, mono: false),
            DeviceSlot(leftBuffer: 1, leftChannel: 0, rightBuffer: 2, rightChannel: 0, mono: false),
            DeviceSlot(leftBuffer: 3, leftChannel: 0, rightBuffer: 3, rightChannel: 0, mono: true),
        ])
    }

    @Test("A device with no output channels is skipped without shifting the others")
    func emptyDevice() {
        let slots = OutputMapping.slots(streamChannels: [[], [2]], preferredStereo: [(1, 2), (1, 2)])
        #expect(slots == [DeviceSlot(leftBuffer: 0, leftChannel: 0, rightBuffer: 0, rightChannel: 1, mono: false)])
    }

    @Test("Only buffers a slot writes to are marked used; the rest are switched off")
    func usedBuffers() {
        let slots = OutputMapping.slots(streamChannels: [[8, 2]], preferredStereo: [(1, 2)])
        #expect(OutputMapping.usedBuffers(slots, totalBuffers: 2) == [true, false])
    }
}

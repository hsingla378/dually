import CoreAudio
import Foundation

/// A registered Core Audio property listener. Removing it (or deinit) unregisters the block.
/// Listener blocks run on the queue given at registration, never on a real-time thread.
public final class HALListener {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock
    private var registered = false

    public init?(object: AudioObjectID, address: AudioObjectPropertyAddress, queue: DispatchQueue, handler: @escaping () -> Void) {
        self.object = object
        self.address = address
        self.queue = queue
        self.block = { _, _ in handler() }
        guard AudioObjectAddPropertyListenerBlock(object, &self.address, queue, block) == noErr else { return nil }
        registered = true
    }

    public func remove() {
        guard registered else { return }
        registered = false
        AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
    }

    deinit { remove() }
}

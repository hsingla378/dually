import CoreAudio
import Foundation

/// An error returned by a Core Audio HAL call, with the operation that failed.
public struct CoreAudioError: Error, CustomStringConvertible, Equatable {
    public let status: OSStatus
    public let operation: String

    public init(_ status: OSStatus, _ operation: String) {
        self.status = status
        self.operation = operation
    }

    public var description: String { "\(operation) failed: \(fourCharCode(status)) (\(status))" }
}

/// Renders an OSStatus / selector as its four-character code when printable, e.g. `'!obj'`.
public func fourCharCode(_ value: OSStatus) -> String {
    let n = UInt32(bitPattern: value)
    let bytes = [UInt8((n >> 24) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
    if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
        return "'" + String(decoding: bytes, as: UTF8.self) + "'"
    }
    return String(value)
}

@inline(__always)
public func check(_ status: OSStatus, _ operation: @autoclosure () -> String) throws {
    guard status == noErr else { throw CoreAudioError(status, operation()) }
}

/// Thin, typed access to `AudioObject` properties. All calls are synchronous IPC to coreaudiod,
/// so they must never be made from a real-time audio thread.
public enum HAL {
    public static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    public static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    public static func has(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        return AudioObjectHasProperty(object, &address)
    }

    public static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(object, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    /// Reads a fixed-size (POD) property value.
    public static func get<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) throws -> T {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        try withUnsafeMutablePointer(to: &value) { ptr in
            try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, ptr),
                      "get \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
        }
        return value
    }

    /// Reads a fixed-size property using a qualifier (e.g. translating a PID to a process object).
    public static func get<T, Q>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, qualifier: Q, initial: T) throws -> T {
        var address = address
        var value = initial
        var qualifier = qualifier
        var size = UInt32(MemoryLayout<T>.size)
        try withUnsafeMutablePointer(to: &qualifier) { qptr in
            try withUnsafeMutablePointer(to: &value) { ptr in
                try check(AudioObjectGetPropertyData(object, &address, UInt32(MemoryLayout<Q>.size), qptr, &size, ptr),
                          "get(qualified) \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
            }
        }
        return value
    }

    /// Reads a variable-length array property.
    public static func getArray<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, of _: T.Type) throws -> [T] {
        var address = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size),
                  "size of \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer),
                  "get array \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
        let typed = buffer.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: Int(size) / MemoryLayout<T>.stride))
    }

    /// Reads a CFString property. Core Audio returns these +1 retained.
    public static func getString(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) throws -> String {
        var address = address
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try withUnsafeMutablePointer(to: &value) { ptr in
            try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, ptr),
                      "get string \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
        }
        guard let value else { return "" }
        return value.takeRetainedValue() as String
    }

    /// Reads an AudioObjectID-valued property qualified by a CFString (e.g. translate UID -> device).
    public static func objectForString(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, string: String) throws -> AudioObjectID {
        var address = address
        var cfString = string as CFString
        var result = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try withUnsafeMutablePointer(to: &cfString) { qptr in
            try check(AudioObjectGetPropertyData(object, &address, UInt32(MemoryLayout<CFString>.size), qptr, &size, &result),
                      "translate \(string)")
        }
        return result
    }

    public static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) throws {
        var address = address
        var value = value
        try withUnsafeMutablePointer(to: &value) { ptr in
            try check(AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), ptr),
                      "set \(fourCharCode(OSStatus(bitPattern: address.mSelector))) on \(object)")
        }
    }

    // MARK: Convenience readers used everywhere

    public static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                              scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        try? get(object, address(selector, scope), initial: UInt32(0))
    }

    public static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                              scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        try? getString(object, address(selector, scope))
    }
}

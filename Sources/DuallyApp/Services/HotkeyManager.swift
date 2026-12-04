import AppKit
import Carbon.HIToolbox
import DuallyCore

/// System-wide shortcuts through Carbon's RegisterEventHotKey: public, works from a menu bar app,
/// and unlike an event tap it needs no Accessibility or Input Monitoring permission.
@MainActor
final class HotkeyManager {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var bindings: [(Hotkey, () -> Void)] = []
    private var handlerInstalled = false
    private var nextID: UInt32 = 1
    private var paused = false

    static let shared = HotkeyManager()

    /// Replaces all registrations. Returns the hotkeys that could not be registered (already taken
    /// by another app, or listed twice).
    @discardableResult
    func register(_ bindings: [(Hotkey, () -> Void)]) -> [Hotkey] {
        self.bindings = bindings
        return paused ? [] : apply()
    }

    /// Stops listening while a shortcut field records keys, so pressing an existing shortcut
    /// records it instead of firing it.
    func pause() {
        paused = true
        unregisterAll()
    }

    func resume() {
        guard paused else { return }
        paused = false
        apply()
    }

    @discardableResult
    private func apply() -> [Hotkey] {
        installHandlerIfNeeded()
        unregisterAll()
        var failed: [Hotkey] = []
        var seen = Set<Hotkey>()
        for (hotkey, action) in bindings {
            guard seen.insert(hotkey).inserted else { failed.append(hotkey); continue }
            let id = nextID
            nextID &+= 1
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4455_4C59), id: id) // 'DULY'
            let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = action
            } else {
                failed.append(hotkey)
            }
        }
        return failed
    }

    private func unregisterAll() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        actions.removeAll()
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            // Carbon delivers hot key events on the main thread's event loop.
            MainActor.assumeIsolated { HotkeyManager.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

extension Hotkey {
    /// "⌃⌥⌘R"-style label.
    var displayString: String {
        var s = ""
        if modifiers & HotkeyModifier.control != 0 { s += "⌃" }
        if modifiers & HotkeyModifier.option != 0 { s += "⌥" }
        if modifiers & HotkeyModifier.shift != 0 { s += "⇧" }
        if modifiers & HotkeyModifier.command != 0 { s += "⌘" }
        return s + Hotkey.keyName(keyCode)
    }

    /// Spoken form for VoiceOver ("Control Option Command R").
    var accessibilityLabel: String {
        var parts: [String] = []
        if modifiers & HotkeyModifier.control != 0 { parts.append("Control") }
        if modifiers & HotkeyModifier.option != 0 { parts.append("Option") }
        if modifiers & HotkeyModifier.shift != 0 { parts.append("Shift") }
        if modifiers & HotkeyModifier.command != 0 { parts.append("Command") }
        parts.append(Hotkey.keyName(keyCode))
        return parts.joined(separator: " ")
    }

    static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    static func keyName(_ code: UInt32) -> String {
        let special: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
            kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        ]
        if let s = special[Int(code)] { return s }
        // Translate through the current keyboard layout so the label matches the key cap.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return "#\(code)" }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return "#\(code)" }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }

    /// Converts AppKit modifier flags to Carbon masks.
    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= HotkeyModifier.command }
        if flags.contains(.option) { m |= HotkeyModifier.option }
        if flags.contains(.control) { m |= HotkeyModifier.control }
        if flags.contains(.shift) { m |= HotkeyModifier.shift }
        return m
    }
}

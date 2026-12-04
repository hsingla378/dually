import AppKit
import Carbon.HIToolbox
import DuallyCore
import SwiftUI

extension SettingsRequest.Tab: Identifiable {
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .calls: "Calls & Ducking"
        case .devices: "Devices"
        case .equalizer: "Equalizer & Effects"
        case .profiles: "Profiles & Automation"
        case .shortcuts: "Shortcuts"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .calls: "phone"
        case .devices: "hifispeaker.2"
        case .equalizer: "slider.vertical.3"
        case .profiles: "square.stack"
        case .shortcuts: "keyboard"
        case .diagnostics: "stethoscope"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: SettingsRequest.Tab
    @State private var eqTarget: EQTarget

    init(tab: SettingsRequest.Tab = .general, eqTarget: EQTarget = .system) {
        _tab = State(initialValue: tab)
        _eqTarget = State(initialValue: eqTarget)
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsRequest.Tab.allCases, selection: Binding(get: { tab }, set: { if let t = $0 { tab = t } })) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            SettingsTabContent(tab: $tab, eqTarget: $eqTarget)
                .navigationTitle(tab.title)
        }
        .onAppear(perform: consumeRequest)
        .onChange(of: model.settingsRequest) { consumeRequest() }
    }

    private func consumeRequest() {
        guard let request = model.settingsRequest else { return }
        tab = request.tab
        if let target = request.eqTarget { eqTarget = target }
        model.settingsRequest = nil
    }
}

// MARK: - Shortcut recorder

/// Click, then press a key combination. Escape cancels; Delete clears (when allowed). A shortcut
/// needs Command, Control or Option, except function keys.
struct HotkeyField: View {
    @Binding var hotkey: Hotkey?
    var allowClear = true
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type shortcut…" : (hotkey?.displayString ?? "Record Shortcut"))
                    .frame(minWidth: 110)
                    .foregroundStyle(recording ? AnyShapeStyle(.tint) : (hotkey == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
            }
            .accessibilityLabel(recording ? "Recording shortcut. Press keys, or Escape to cancel." : "Shortcut: \(hotkey?.accessibilityLabel ?? "none")")
            if allowClear, hotkey != nil, !recording {
                Button {
                    hotkey = nil
                } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotkeyManager.shared.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = Int(event.keyCode)
            let mods = Hotkey.carbonModifiers(event.modifierFlags)
            if code == kVK_Escape && mods == 0 { stop(); return nil }
            if (code == kVK_Delete || code == kVK_ForwardDelete) && mods == 0 {
                if allowClear { hotkey = nil }
                stop()
                return nil
            }
            let hasCommandLike = mods & (HotkeyModifier.command | HotkeyModifier.control | HotkeyModifier.option) != 0
            guard hasCommandLike || Hotkey.functionKeys.contains(code) else {
                NSSound.beep()
                return nil
            }
            hotkey = Hotkey(keyCode: UInt32(code), modifiers: mods)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            HotkeyManager.shared.resume()
        }
    }
}

// MARK: - Shared bits

/// A setting's title with a one-line explanation under it.
struct SettingLabel: View {
    var title: String
    var detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension AppModel {
    func binding<T>(_ path: WritableKeyPath<DuallySettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { v in self.update { $0[keyPath: path] = v } })
    }
}

/// One settings tab without the sidebar. `--render-ui` draws it on its own, because the sidebar's
/// material doesn't draw in an off-screen snapshot.
struct SettingsTabContent: View {
    @Binding var tab: SettingsRequest.Tab
    @Binding var eqTarget: EQTarget

    var body: some View {
        switch tab {
        case .general: GeneralSettingsTab()
        case .calls: CallsSettingsTab()
        case .devices: DevicesSettingsTab(openEQ: { uid in eqTarget = .device(uid); tab = .equalizer })
        case .equalizer: EqualizerSettingsTab(target: $eqTarget)
        case .profiles: ProfilesSettingsTab()
        case .shortcuts: ShortcutsSettingsTab()
        case .diagnostics: DiagnosticsSettingsTab()
        case .about: AboutSettingsTab()
        }
    }
}

import DuallyAudio
import DuallyCore
import SwiftUI

// MARK: - Devices

struct DevicesSettingsTab: View {
    @Environment(AppModel.self) private var model
    var openEQ: (String) -> Void

    var body: some View {
        Form {
            Section {
                ForEach(model.outputDevices) { device in
                    DeviceRow(device: device, openEQ: openEQ)
                }
            } header: {
                Text("Outputs")
            } footer: {
                Text("Device volume, balance, mono and EQ apply to every app playing to that device. To do this Dually processes those apps, so set them only when you need them.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Switch output automatically", isOn: model.binding(\.devicePriority.autoSwitchOutput))
                PriorityList(order: model.binding(\.devicePriority.outputOrder), candidates: model.outputDevices.map(\.uid))
                    .disabled(!model.settings.devicePriority.autoSwitchOutput)
            } header: {
                Text("Output priority")
            } footer: {
                Text("When a device connects or disconnects, Dually makes the highest connected device on this list the system output.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Input priority") {
                Toggle("Switch input automatically", isOn: model.binding(\.devicePriority.autoSwitchInput))
                PriorityList(order: model.binding(\.devicePriority.inputOrder), candidates: model.inputDevices.map(\.uid))
                    .disabled(!model.settings.devicePriority.autoSwitchInput)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    var device: DeviceStatus
    var openEQ: (String) -> Void
    @State private var expanded = false

    var body: some View {
        let s = model.settings.mix.devices[device.uid] ?? DeviceSettings()
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Volume").frame(width: 80, alignment: .leading)
                    VolumeSlider(gain: binding(\.softwareVolume, s.softwareVolume), label: "\(device.name) software volume")
                    PercentLabel(gain: s.softwareVolume)
                }
                HStack {
                    Text("Balance").frame(width: 80, alignment: .leading)
                    Slider(value: Binding(get: { Double(s.balance) }, set: { v in update { $0.balance = Float(abs(v) < 0.04 ? 0 : v) } }), in: -1...1) {
                        Text("Balance")
                    } minimumValueLabel: { Text("L").font(.caption) } maximumValueLabel: { Text("R").font(.caption) }
                }
                Toggle("Mono", isOn: Binding(get: { s.mono }, set: { v in update { $0.mono = v } }))
                HStack {
                    Text("Equalizer: \(s.eq.enabled ? "on" : "off")").foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit Equalizer…") { openEQ(device.uid) }
                    Button("Reset") { model.update { $0.mix.devices[device.uid] = nil } }
                        .disabled(s.isNeutral)
                }
            }
            .padding(.vertical, 4)
        } label: {
            HStack {
                Image(systemName: device.isBluetooth ? "headphones" : (device.isBuiltIn ? "laptopcomputer" : "hifispeaker"))
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if device.isDefaultOutput { Text("System output").font(.caption).foregroundStyle(.secondary) }
                if !s.isNeutral { Image(systemName: "slider.horizontal.3").foregroundStyle(.tint).accessibilityLabel("Adjusted") }
            }
        }
    }

    private var detail: String {
        var parts = [device.transport]
        if device.sampleRate > 0 { parts.append(String(format: "%g kHz", device.sampleRate / 1000)) }
        if device.isInCallMode { parts.append("call mode") }
        return parts.joined(separator: " · ")
    }

    private func update(_ change: (inout DeviceSettings) -> Void) {
        model.update { s in
            var d = s.mix.devices[device.uid] ?? DeviceSettings()
            change(&d)
            s.mix.devices[device.uid] = d.isNeutral ? nil : d
        }
    }

    private func binding(_ path: WritableKeyPath<DeviceSettings, Float>, _ current: Float) -> Binding<Float> {
        Binding(get: { current }, set: { v in update { $0[keyPath: path] = v } })
    }
}

/// An ordered list of device UIDs (highest priority first) with add, remove and reorder. Devices
/// that are not connected stay on the list and are shown greyed out.
private struct PriorityList: View {
    @Environment(AppModel.self) private var model
    @Binding var order: [String]
    var candidates: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if order.isEmpty {
                Text("No devices yet. Add them in the order you prefer.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(order.enumerated()), id: \.element) { index, uid in
                let connected = candidates.contains(uid)
                HStack {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
                    Text(model.deviceName(uid)).foregroundStyle(connected ? .primary : .secondary)
                    if !connected { Text("not connected").font(.caption).foregroundStyle(.tertiary) }
                    Spacer()
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0).accessibilityLabel("Move \(model.deviceName(uid)) up")
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == order.count - 1).accessibilityLabel("Move \(model.deviceName(uid)) down")
                    Button { order.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Remove \(model.deviceName(uid))")
                }
                .buttonStyle(.borderless)
            }
            let addable = candidates.filter { !order.contains($0) }
            Menu("Add Device") {
                ForEach(addable, id: \.self) { uid in Button(model.deviceName(uid)) { order.append(uid) } }
            }
            .fixedSize()
            .disabled(addable.isEmpty)
        }
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
    }
}

// MARK: - Equalizer

struct EqualizerSettingsTab: View {
    @Environment(AppModel.self) private var model
    @Binding var target: EQTarget

    var body: some View {
        let targets = model.eqTargets
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Apply to", selection: $target) {
                    Text(model.title(for: .system)).tag(EQTarget.system)
                    if !targets.devices.isEmpty {
                        Section("Output devices") {
                            ForEach(targets.devices, id: \.self) { uid in Text(model.deviceName(uid)).tag(EQTarget.device(uid)) }
                        }
                    }
                    if !targets.apps.isEmpty {
                        Section("Apps") {
                            ForEach(targets.apps, id: \.self) { key in Text(model.title(for: .app(key))).tag(EQTarget.app(key)) }
                        }
                    }
                }
                .frame(maxWidth: 420)
                Text(explanation).font(.caption).foregroundStyle(.secondary)
                EQEditorView(target: target)
            }
            .padding(20)
        }
    }

    private var explanation: String {
        switch target {
        case .system: "Applies to every app Dually can process. Call apps are left alone so your voice and theirs stay unchanged."
        case .device: "Applies to every app playing to this device, on top of each app's own EQ. Good for correcting headphones or speakers."
        case .app: "Applies to this app only, on top of the device and system-wide EQ."
        }
    }
}

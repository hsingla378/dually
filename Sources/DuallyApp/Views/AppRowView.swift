import DuallyAudio
import DuallyCore
import SwiftUI

/// One app in the mixer: icon, name, status, volume (with boost), mute, level meter, and an
/// expandable section with routing, balance, mono, EQ preset and call behaviour.
struct AppRowView: View {
    @Environment(AppModel.self) private var model
    var row: AppRow
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(nsImage: AppIcons.icon(for: row.key, bundlePath: row.bundlePath))
                    .resizable()
                    .frame(width: 24, height: 24)
                    .opacity(row.isRunning ? 1 : 0.5)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(row.name).font(.callout.weight(.medium)).lineLimit(1)
                        if row.settings.pinned {
                            Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.secondary)
                                .accessibilityLabel("Pinned")
                        }
                        Spacer(minLength: 4)
                        statusBadge
                    }
                    HStack(spacing: 6) {
                        IconButton(systemName: row.settings.muted ? "speaker.slash.fill" : speakerSymbol,
                                   label: row.settings.muted ? "Unmute \(row.name)" : "Mute \(row.name)",
                                   active: row.settings.muted, tint: .red) {
                            model.updateApp(row.key) { $0.muted.toggle() }
                        }
                        .frame(width: 22)
                        VolumeSlider(gain: Binding(get: { row.settings.volume }, set: { v in model.updateApp(row.key) { $0.volume = v } }),
                                     label: "\(row.name) volume", disabled: blocked)
                        PercentLabel(gain: row.settings.volume, muted: row.settings.muted)
                    }
                    // Levels exist only for apps Dually is processing; others show no meter rather than a fake one.
                    if model.settings.general.showMeters, row.status?.pipeline.isActive == true {
                        MeterBar(level: model.levels[row.key])
                            .padding(.leading, 28)
                            .padding(.trailing, 48)
                    }
                }
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 18, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(expanded ? "Hide options" : "More options")
                .accessibilityLabel(expanded ? "Hide options for \(row.name)" : "More options for \(row.name)")
            }
            if expanded { details.transition(.opacity) }
        }
        .padding(8)
        .background(expanded ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contextMenu { contextMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.name)
    }

    private var speakerSymbol: String {
        let v = row.settings.volume
        if v < 0.01 { return "speaker.fill" }
        if v < 0.34 { return "speaker.wave.1.fill" }
        if v < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    /// Call participants are left alone; changes apply after the call.
    private var blocked: Bool { model.snapshot.call.participants.contains(row.key) }

    @ViewBuilder private var statusBadge: some View {
        let (text, color): (String, Color) = {
            guard let status = row.status else { return ("Not running", .secondary) }
            if model.snapshot.call.participants.contains(row.key) { return ("In call · untouched", .green) }
            switch status.pipeline {
            case .failed: return ("Couldn't adjust", .red)
            case .probing: return ("Checking access…", .orange)
            case .active: return (status.isPlaying ? "Playing" : "Ready", status.isPlaying ? .primary : .secondary)
            case .none: return (status.isPlaying ? "Playing" : "Idle", .secondary)
            }
        }()
        Text(text)
            .font(.caption2)
            .foregroundStyle(color)
            .lineLimit(1)
            .help(helpText)
    }

    private var helpText: String {
        guard let status = row.status else { return "Settings are kept and apply when the app plays." }
        switch status.pipeline {
        case .failed(let message): return message
        case .active(let reasons, let outputs): return "Adjusted for: \(reasons.joined(separator: ", ")). Playing to \(outputs.map(model.deviceName).joined(separator: ", "))."
        case .probing: return "Dually is checking that it may adjust audio. The app plays normally meanwhile."
        case .none: return status.isPlaying ? "Playing unchanged: nothing to adjust." : "Not playing."
        }
    }

    // MARK: Details

    private var details: some View {
        let s = row.settings
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            LabeledRow("Output") { outputMenu }
            LabeledRow("Balance") {
                HStack(spacing: 6) {
                    Text("L").font(.caption2).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(s.balance) }, set: { v in
                        let snapped = abs(v) < 0.04 ? 0 : v
                        model.updateApp(row.key) { $0.balance = Float(snapped) }
                    }), in: -1...1)
                    .controlSize(.mini)
                    .accessibilityLabel("Balance")
                    .accessibilityValue(s.balance == 0 ? "Centre" : s.balance < 0 ? "\(Int(-s.balance * 100)) percent left" : "\(Int(s.balance * 100)) percent right")
                    Text("R").font(.caption2).foregroundStyle(.secondary)
                }
            }
            LabeledRow("Mono") {
                Toggle("Mix to mono", isOn: Binding(get: { s.mono }, set: { v in model.updateApp(row.key) { $0.mono = v } }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            LabeledRow("Equalizer") {
                HStack {
                    eqMenu
                    Button("Edit…") { model.openSettings(.equalizer, eq: .app(row.key)) }
                        .controlSize(.small)
                }
            }
            LabeledRow("During calls") { duckMenu }
            HStack {
                Toggle("Pin", isOn: Binding(get: { s.pinned }, set: { v in model.updateApp(row.key) { $0.pinned = v } }))
                    .controlSize(.small)
                Spacer()
                Button("Reset") { model.resetApp(row.key) }
                    .controlSize(.small)
                    .help("Back to 100%, no EQ, follow the app's output")
            }
        }
        .font(.caption)
    }

    private var outputMenu: some View {
        let route = row.settings.route
        let label: String = {
            switch route.mode {
            case .followApp: return "Same as app"
            case .systemDefault: return "System output"
            case .preferred: return route.deviceUIDs.first.map(model.deviceName) ?? "Preferred"
            case .multiOutput: return route.deviceUIDs.map(model.deviceName).joined(separator: " + ")
            }
        }()
        return Menu {
            Button { setRoute(AppRoute()) } label: { check("Same as the app chooses", route.mode == .followApp) }
            Button { setRoute(AppRoute(mode: .systemDefault)) } label: { check("Always the system output", route.mode == .systemDefault) }
            Divider()
            ForEach(model.outputDevices) { device in
                Button { setRoute(AppRoute(mode: .preferred, deviceUIDs: [device.uid])) } label: {
                    check(device.name, route.mode == .preferred && route.deviceUIDs.first == device.uid)
                }
            }
            Divider()
            Menu("Play on Several Devices") {
                ForEach(model.outputDevices) { device in
                    let on = route.mode == .multiOutput && route.deviceUIDs.contains(device.uid)
                    Button { toggleMulti(device.uid) } label: { check(device.name, on) }
                }
            }
        } label: {
            Text(label).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Output: \(label)")
    }

    private func setRoute(_ route: AppRoute) { model.updateApp(row.key) { $0.route = route } }

    private func toggleMulti(_ uid: String) {
        model.updateApp(row.key) { s in
            var uids = s.route.mode == .multiOutput ? s.route.deviceUIDs : (s.route.mode == .preferred ? Array(s.route.deviceUIDs.prefix(1)) : [])
            if let i = uids.firstIndex(of: uid) { uids.remove(at: i) } else { uids.append(uid) }
            s.route = uids.isEmpty ? AppRoute() : AppRoute(mode: .multiOutput, deviceUIDs: uids)
        }
    }

    private var eqMenu: some View {
        let eq = row.settings.eq
        let presets = EQPresets.builtIn + model.settings.userPresets
        let current = eq.enabled ? (presets.first { $0.id == eq.presetID }?.name ?? "Custom") : "Off"
        return Menu {
            Button { model.updateApp(row.key) { $0.eq.enabled = false } } label: { check("Off", !eq.enabled) }
            Divider()
            ForEach(EQPresets.builtIn) { preset in
                Button { applyPreset(preset) } label: { check(preset.name, eq.enabled && eq.presetID == preset.id) }
            }
            if !model.settings.userPresets.isEmpty {
                Divider()
                ForEach(model.settings.userPresets) { preset in
                    Button { applyPreset(preset) } label: { check(preset.name, eq.enabled && eq.presetID == preset.id) }
                }
            }
        } label: {
            Text(current).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Equalizer preset: \(current)")
    }

    private func applyPreset(_ preset: EQPreset) {
        model.updateApp(row.key) { $0.eq = preset.applied(to: $0.eq) }
    }

    private var duckMenu: some View {
        let policy = row.settings.duckPolicy
        return Menu {
            Button { model.updateApp(row.key) { $0.duckPolicy = .global } } label: { check(DuckPolicy.global.title, policy == .global) }
            Button { model.updateApp(row.key) { $0.duckPolicy = .never } } label: { check(DuckPolicy.never.title, policy == .never) }
            Menu("Lower To") {
                ForEach([0.75, 0.5, 0.3, 0.15, 0] as [Float], id: \.self) { level in
                    Button { model.updateApp(row.key) { $0.duckPolicy = .custom(level) } } label: {
                        check(level == 0 ? "Silent" : "\(Int(level * 100))%", policy == .custom(level))
                    }
                }
            }
            Divider()
            Button {
                model.updateApp(row.key) { $0.callRole = $0.callRole == .never ? .auto : .never }
            } label: {
                check("Never Counts as a Call", row.settings.callRole == .never)
            }
        } label: {
            Text(policy.title).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("What happens to this app's audio while you're on a call")
        .accessibilityLabel("During calls: \(policy.title)")
    }

    @ViewBuilder private var contextMenu: some View {
        Button(row.settings.muted ? "Unmute" : "Mute") { model.updateApp(row.key) { $0.muted.toggle() } }
        Button(row.settings.pinned ? "Unpin" : "Pin") { model.updateApp(row.key) { $0.pinned.toggle() } }
        Button("Hide from List") { model.updateApp(row.key) { $0.hidden = true } }
        Divider()
        Button("Reset to Defaults") { model.resetApp(row.key) }
        Button("Edit Equalizer…") { model.openSettings(.equalizer, eq: .app(row.key)) }
    }

    @ViewBuilder private func check(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// "Label ........ control" row used in the expanded app details.
struct LabeledRow<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}

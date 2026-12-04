import DuallyAudio
import DuallyCore
import SwiftUI

/// The menu bar panel: status, output device and volume, call status, the per-app mixer, and
/// quick controls for profiles and anti-ducking.
struct PanelView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var expanded: AppKey?
    @State private var savingProfile = false
    @State private var newProfileName = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.banners) { banner in
                        BannerView(banner: banner, perform: model.perform, dismiss: { model.dismissBanner(banner.id) })
                    }
                    outputSection
                    if model.snapshot.call.isActive || model.callOverride != .auto { callSection }
                    appsSection
                }
                .padding(12)
            }
            .frame(maxHeight: 520)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
        .frame(width: 360)
        .alert("Save Profile", isPresented: $savingProfile) {
            TextField("Name", text: $newProfileName)
            Button("Save") {
                let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.saveCurrentAsProfile(named: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves every app, device and system setting as they are now.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Dually").font(.headline)
                Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            IconButton(systemName: model.snapshot.micMuted ? "mic.slash.fill" : "mic.fill",
                       label: model.snapshot.micMuted ? "Unmute microphone" : "Mute microphone",
                       active: model.snapshot.micMuted, tint: .red) { model.toggleMicMute() }
            IconButton(systemName: "gearshape", label: "Settings") { model.openSettings(.general) }
            Toggle(isOn: Binding(get: { model.isProcessing }, set: { model.setProcessingEnabled($0) })) {
                Text("Processing")
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .help(model.isProcessing ? "Pause all processing" : "Turn processing on")
            .accessibilityLabel("Processing")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var statusLine: String {
        let snap = model.snapshot
        if !model.isProcessing { return "Paused: every app plays normally" }
        if snap.isSuspended { return "Waiting for audio devices…" }
        var parts: [String] = []
        let count = snap.activePipelineCount
        parts.append(count == 0 ? "Idle" : "Adjusting \(count) app\(count == 1 ? "" : "s")")
        if snap.call.isActive { parts.append("On a call") }
        if !snap.exemptDeviceUIDs.isEmpty { parts.append("Anti-ducking on") }
        return parts.joined(separator: " · ")
    }

    // MARK: Output

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionHeader(title: "Output")
                Spacer()
                Menu {
                    ForEach(model.outputDevices) { device in
                        Button {
                            model.setDefaultOutput(device.uid)
                        } label: {
                            if device.isDefaultOutput { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                        }
                    }
                    Divider()
                    Menu("Input") {
                        ForEach(model.inputDevices) { device in
                            Button {
                                model.setDefaultInput(device.uid)
                            } label: {
                                if device.isDefaultInput { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                            }
                        }
                    }
                } label: {
                    Text(model.defaultOutput?.name ?? "No output")
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Output device: \(model.defaultOutput?.name ?? "none")")
            }
            HStack(spacing: 8) {
                IconButton(systemName: model.systemMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: model.systemMuted ? "Unmute output" : "Mute output",
                           active: model.systemMuted, tint: .red) { model.toggleSystemMute() }
                if let volume = model.systemVolume {
                    Slider(value: Binding(get: { Double(volume) }, set: { model.setSystemVolume(Float($0)) }), in: 0...1)
                        .controlSize(.small)
                        .accessibilityLabel("Output volume")
                        .accessibilityValue("\(Int((volume * 100).rounded())) percent")
                    Text("\(Int((volume * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                        .accessibilityHidden(true)
                } else {
                    Text("This device sets its own volume")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
    }

    // MARK: Call

    private var callSection: some View {
        let call = model.snapshot.call
        let names = call.participants.map { key in model.snapshot.apps.first { $0.key == key }?.name ?? AppIcons.displayName(for: key) }.sorted()
        return HStack(spacing: 8) {
            Image(systemName: call.isActive ? "phone.fill" : "phone")
                .foregroundStyle(call.isActive ? .green : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(call.isActive ? (names.isEmpty ? "On a call" : "On a call: \(names.joined(separator: ", "))") : "No call")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(callDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Picker("Call detection", selection: Binding(get: { model.callOverride }, set: { model.callOverride = $0 })) {
                Text("Auto").tag(CallOverride.auto)
                Text("On a call").tag(CallOverride.forceOn)
                Text("No call").tag(CallOverride.forceOff)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .controlSize(.small)
            .help("Override automatic call detection")
        }
        .padding(10)
        .background(.green.opacity(model.snapshot.call.isActive ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private var callDetail: String {
        let mode = model.settings.mix.antiDucking.mode
        if mode == .off { return "macOS lowers other audio during the call." }
        let level = model.settings.mix.antiDucking.mediaLevelDuringCalls
        return level >= 0.999 ? "Other audio stays at your volume." : "Other audio plays at \(Int((level * 100).rounded()))%."
    }

    // MARK: Apps

    private var appsSection: some View {
        let rows = model.rows
        let filtered = search.isEmpty ? rows : rows.filter { $0.name.localizedCaseInsensitiveContains(search) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionHeader(title: "Apps")
                Spacer()
                Menu {
                    Picker("Sort", selection: Binding(get: { model.settings.general.sortOrder }, set: { v in model.update { $0.general.sortOrder = v } })) {
                        Text("By activity").tag(AppSortOrder.activity)
                        Text("By name").tag(AppSortOrder.name)
                    }
                    Toggle("Show recently used apps", isOn: Binding(get: { model.settings.general.showIdleApps }, set: { v in model.update { $0.general.showIdleApps = v } }))
                    Toggle("Show meters", isOn: Binding(get: { model.settings.general.showMeters }, set: { v in model.update { $0.general.showMeters = v } }))
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("App list options")
            }
            if rows.count > 6 {
                TextField("Search apps", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
            if filtered.isEmpty {
                emptyState(searching: !search.isEmpty)
            } else {
                VStack(spacing: 4) {
                    ForEach(filtered) { row in
                        AppRowView(row: row, expanded: Binding(
                            get: { expanded == row.key },
                            set: { expanded = $0 ? row.key : nil }))
                    }
                }
            }
        }
    }

    private func emptyState(searching: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: searching ? "magnifyingglass" : "speaker.wave.2")
                .font(.title2).foregroundStyle(.tertiary)
            Text(searching ? "No matching apps" : "No apps are playing sound")
                .font(.callout).foregroundStyle(.secondary)
            if !searching {
                Text("Apps appear here when they play audio.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                if model.settings.profiles.isEmpty {
                    Text("No profiles yet")
                }
                ForEach(model.settings.profiles) { profile in
                    Button {
                        model.activateProfile(profile.id)
                    } label: {
                        if profile.id == model.settings.activeProfileID { Label(profile.name, systemImage: "checkmark") } else { Text(profile.name) }
                    }
                }
                Divider()
                if let active = model.activeProfile, model.activeProfileModified {
                    Button("Update “\(active.name)” with Current Mix") { model.overwriteProfile(active.id) }
                }
                Button("Save Current Mix as Profile…") {
                    newProfileName = ""
                    savingProfile = true
                }
                Button("Manage Profiles…") { model.openSettings(.profiles) }
            } label: {
                Label(profileLabel, systemImage: "square.stack")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Profile: \(profileLabel)")

            Spacer()

            Menu {
                Picker("Anti-ducking", selection: Binding(get: { model.settings.mix.antiDucking.mode }, set: { v in model.update { $0.mix.antiDucking.mode = v } })) {
                    ForEach(AntiDuckingMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Call Settings…") { model.openSettings(.calls) }
            } label: {
                Label("Anti-ducking: \(model.settings.mix.antiDucking.mode.title)", systemImage: "shield.lefthalf.filled")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Anti-ducking: \(model.settings.mix.antiDucking.mode.title)")
            .accessibilityLabel("Anti-ducking: \(model.settings.mix.antiDucking.mode.title)")

            IconButton(systemName: "arrow.uturn.backward.circle", label: "Emergency reset: release every app now") {
                model.emergencyReset()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var profileLabel: String {
        guard let active = model.activeProfile else { return "No profile" }
        return model.activeProfileModified ? "\(active.name) (edited)" : active.name
    }
}

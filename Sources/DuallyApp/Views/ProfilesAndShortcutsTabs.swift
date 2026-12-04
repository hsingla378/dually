import AppKit
import DuallyCore
import SwiftUI

// MARK: - Profiles & automation

struct ProfilesSettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var newName = ""
    @State private var deleting: Profile?

    var body: some View {
        Form {
            Section {
                if model.settings.profiles.isEmpty {
                    Text("A profile saves the whole mix: every app's volume, routing and EQ, device and system EQ, and the anti-ducking setting.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.settings.profiles) { profile in
                    ProfileRow(profile: profile, onDelete: { deleting = profile })
                }
                HStack {
                    TextField("New profile name", text: $newName, prompt: Text("New profile name"))
                        .labelsHidden()
                        .onSubmit(save)
                    Button("Save Current Mix", action: save)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Profiles")
            }

            Section {
                if model.settings.profiles.isEmpty {
                    Text("Save a profile first, then switch to it automatically.").foregroundStyle(.secondary)
                } else {
                    ForEach(model.settings.automations) { rule in
                        AutomationRow(rule: rule)
                    }
                    addRuleMenu
                }
            } header: {
                Text("Automation")
            } footer: {
                Text("Rules switch profiles when something happens. With “go back”, the previous mix returns when the app quits, the call ends or the device disconnects.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let p = deleting { model.deleteProfile(p.id) }
                deleting = nil
            }
        } message: {
            Text("Automation rules that use this profile are deleted too.")
        }
    }

    private func save() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.saveCurrentAsProfile(named: String(name.prefix(80)))
        newName = ""
    }

    private var addRuleMenu: some View {
        let profileID = model.settings.profiles[0].id
        let runningApps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        return Menu("Add Rule") {
            Menu("When an App Is Open") {
                ForEach(runningApps, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier!) {
                        add(.appRunning(AppKey(app.bundleIdentifier!)), profileID)
                    }
                }
            }
            Button("When a Call Starts") { add(.call, profileID) }
            Menu("When a Device Connects") {
                ForEach(model.snapshot.devices.filter { !$0.isAggregate }) { device in
                    Button(device.name) { add(.deviceConnected(device.uid), profileID) }
                }
            }
            Button("On a Schedule") { add(.schedule(weekdays: [2, 3, 4, 5, 6], hour: 9, minute: 0), profileID) }
        }
        .fixedSize()
    }

    private func add(_ trigger: AutomationTrigger, _ profileID: UUID) {
        model.update { $0.automations.append(AutomationRule(trigger: trigger, profileID: profileID, revertWhenEnded: trigger.hasEnd)) }
    }
}

private struct ProfileRow: View {
    @Environment(AppModel.self) private var model
    var profile: Profile
    var onDelete: () -> Void
    @State private var name = ""

    var body: some View {
        HStack {
            Image(systemName: profile.id == model.settings.activeProfileID ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(profile.id == model.settings.activeProfileID ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityLabel(profile.id == model.settings.activeProfileID ? "Active" : "")
            TextField("Profile name", text: $name, prompt: Text("Name"))
                .labelsHidden()
                .textFieldStyle(.plain)
                .onSubmit(rename)
                .frame(maxWidth: 180)
            HotkeyField(hotkey: Binding(get: { profile.hotkey }, set: { v in edit { $0.hotkey = v } }))
            Spacer()
            Button("Use") { model.activateProfile(profile.id) }
            Button("Update") { model.overwriteProfile(profile.id) }
                .help("Replace this profile with the current mix")
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete \(profile.name)")
        }
        .onAppear { name = profile.name }
        .onChange(of: profile.name) { name = profile.name }
    }

    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { name = profile.name; return }
        edit { $0.name = String(trimmed.prefix(80)) }
    }

    private func edit(_ change: (inout Profile) -> Void) {
        model.update { s in
            if let i = s.profiles.firstIndex(where: { $0.id == profile.id }) { change(&s.profiles[i]) }
        }
    }
}

private struct AutomationRow: View {
    @Environment(AppModel.self) private var model
    var rule: AutomationRule
    private static let weekdaySymbols = Calendar.current.veryShortWeekdaySymbols

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: binding(\.enabled)).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityLabel("Rule enabled")
                Text(triggerText)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                Picker("Profile", selection: binding(\.profileID)) {
                    ForEach(model.settings.profiles) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button(role: .destructive) {
                    model.update { $0.automations.removeAll { $0.id == rule.id } }
                } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete rule")
            }
            if rule.trigger.hasEnd {
                Toggle("Go back to the previous mix when it ends", isOn: binding(\.revertWhenEnded))
                    .controlSize(.small)
                    .padding(.leading, 44)
            }
            if case .schedule(let weekdays, let hour, let minute) = rule.trigger {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { day in
                        Toggle(Self.weekdaySymbols[day - 1], isOn: Binding(get: { weekdays.contains(day) }, set: { on in
                            var days = weekdays
                            if on { days.insert(day) } else { days.remove(day) }
                            setTrigger(.schedule(weekdays: days, hour: hour, minute: minute))
                        }))
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }
                    DatePicker("Time", selection: Binding(get: {
                        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
                    }, set: { date in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                        setTrigger(.schedule(weekdays: weekdays, hour: c.hour ?? hour, minute: c.minute ?? minute))
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                }
                .padding(.leading, 44)
            }
        }
    }

    private var triggerText: String {
        switch rule.trigger {
        case .appRunning(let key): "While \(AppIcons.displayName(for: key)) is open"
        case .call: "During a call"
        case .deviceConnected(let uid): "While \(model.deviceName(uid)) is connected"
        case .schedule: "On a schedule"
        }
    }

    private func binding<T>(_ path: WritableKeyPath<AutomationRule, T>) -> Binding<T> {
        Binding(get: { rule[keyPath: path] }, set: { v in edit { $0[keyPath: path] = v } })
    }

    private func setTrigger(_ trigger: AutomationTrigger) { edit { $0.trigger = trigger } }

    private func edit(_ change: (inout AutomationRule) -> Void) {
        model.update { s in
            if let i = s.automations.firstIndex(where: { $0.id == rule.id }) { change(&s.automations[i]) }
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsSettingsTab: View {
    @Environment(AppModel.self) private var model

    private let urls: [(String, String)] = [
        ("dually://profile/Work", "Switch to the profile named Work"),
        ("dually://toggle-mic", "Mute the microphone, or unmute it if allowed below"),
        ("dually://mute-mic", "Mute the microphone"),
        ("dually://unmute-mic", "Unmute the microphone, only if allowed below"),
        ("dually://anti-ducking/during-calls", "Anti-ducking: off, during-calls, always or toggle"),
        ("dually://pause", "Pause processing (resume: dually://resume)"),
        ("dually://reset", "Emergency reset"),
        ("dually://panel", "Show or hide the panel"),
    ]

    var body: some View {
        Form {
            Section("Keyboard shortcuts") {
                LabeledContent("Show Dually panel") { HotkeyField(hotkey: model.binding(\.hotkeys.togglePanel)) }
                LabeledContent("Mute microphone") { HotkeyField(hotkey: model.binding(\.hotkeys.toggleMicMute)) }
                LabeledContent("Turn anti-ducking on or off") { HotkeyField(hotkey: model.binding(\.hotkeys.toggleAntiDucking)) }
                LabeledContent {
                    HStack {
                        HotkeyField(hotkey: Binding(get: { model.settings.hotkeys.emergencyReset },
                                                    set: { v in if let v { model.update { $0.hotkeys.emergencyReset = v } } }),
                                    allowClear: false)
                        Button("Default") { model.update { $0.hotkeys.emergencyReset = HotkeySettings.defaultEmergencyReset } }
                            .disabled(model.settings.hotkeys.emergencyReset == HotkeySettings.defaultEmergencyReset)
                    }
                } label: {
                    SettingLabel("Emergency reset", "Releases every app at once and pauses processing. Always on.")
                }
                Text("Profile shortcuts are set in Profiles & Automation. Shortcuts work in any app and need no extra permission.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(urls, id: \.0) { url, detail in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url).font(.callout.monospaced()).textSelection(.enabled)
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Copy")
                        .accessibilityLabel("Copy \(url)")
                    }
                }
                Toggle(isOn: model.binding(\.general.allowLinksToUnmuteMicrophone)) {
                    SettingLabel("Allow links to unmute the microphone",
                                 "Off: links can mute the microphone but not unmute it. Any app, script or web page can open a dually:// link, so leave this off unless your own shortcuts need to unmute.")
                }
            } header: {
                Text("Shortcuts app and scripts")
            } footer: {
                Text("In the Shortcuts app, add an “Open URLs” action with one of these. From Terminal: open \"dually://toggle-mic\". Profile names with spaces need %20, for example dually://profile/Late%20Night.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

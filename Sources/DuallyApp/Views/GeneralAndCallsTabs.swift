import AppKit
import DuallyAudio
import DuallyCore
import ServiceManagement
import SwiftUI

// MARK: - General

struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmReset = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.isProcessing }, set: { model.setProcessingEnabled($0) })) {
                    SettingLabel("Process audio", "Off releases every app: they play exactly as if Dually weren't running.")
                }
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { v in
                    model.launchAtLogin = v
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                })) {
                    SettingLabel("Open at login", loginDetail)
                }
            }
            Section("Mixer") {
                Toggle("Show level meters", isOn: model.binding(\.general.showMeters))
                Toggle("Show apps that played recently", isOn: model.binding(\.general.showIdleApps))
                Picker("Sort apps", selection: model.binding(\.general.sortOrder)) {
                    Text("By activity").tag(AppSortOrder.activity)
                    Text("By name").tag(AppSortOrder.name)
                }
                Toggle(isOn: model.binding(\.general.keepAdjustedAppsReady)) {
                    SettingLabel("Keep turned-down apps ready",
                                 "When a muted or turned-down app starts a sound after more than 30 seconds of silence, its first ~40 ms can play at full volume while Dually catches it. This keeps Dually attached to those apps all the time instead, which keeps the output device awake.")
                }
            }
            if !model.hiddenApps.isEmpty {
                Section("Hidden apps") {
                    ForEach(model.hiddenApps, id: \.self) { key in
                        HStack {
                            Image(nsImage: AppIcons.icon(for: key, bundlePath: nil)).resizable().frame(width: 18, height: 18)
                            Text(AppIcons.displayName(for: key))
                            Spacer()
                            Button("Show") { model.updateApp(key) { $0.hidden = false } }
                        }
                    }
                }
            }
            Section("Settings file") {
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.supportDirectory.appendingPathComponent("settings.json")]) }
                    Spacer()
                    Button("Reset All Settings…", role: .destructive) { confirmReset = true }
                }
            }
            Section {
                HStack {
                    SettingLabel("Uninstall", "Removes Dually's settings, profiles, presets and login item, then quits. Afterwards, move Dually to the Trash.")
                    Spacer()
                    Button("Remove Data and Quit…", role: .destructive) { confirmRemove = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.resetAllSettings() }
        } message: {
            Text("Every app, device, EQ, profile, automation and shortcut setting goes back to its default. A copy of the current settings is kept next to the settings file.")
        }
        .confirmationDialog("Remove all of Dually's data?", isPresented: $confirmRemove) {
            Button("Remove and Quit", role: .destructive) { model.removeAllDataAndQuit() }
        } message: {
            Text("This deletes \(model.supportDirectory.path) and removes Dually from Login Items. Every app goes back to playing normally. This can't be undone.")
        }
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private var loginDetail: String {
        switch SMAppService.mainApp.status {
        case .requiresApproval: "Waiting for approval in System Settings → General → Login Items."
        case .notFound: "Available once Dually is in your Applications folder."
        default: "Starts Dually in the menu bar when you log in."
        }
    }
}

// MARK: - Calls & ducking

struct CallsSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Picker(selection: model.binding(\.mix.antiDucking.mode)) {
                    ForEach(AntiDuckingMode.allCases, id: \.self) { mode in
                        SettingLabel(mode.title, mode.explanation).tag(mode)
                    }
                } label: {
                    Text("Anti-ducking")
                }
                .pickerStyle(.radioGroup)
                if !model.snapshot.antiDuckingAvailable {
                    Label("This version of macOS doesn't offer the call Dually uses to stop ducking. Volume, EQ and routing still work.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.caption)
                }
                LabeledContent {
                    HStack {
                        Slider(value: Binding(get: { Double(model.settings.mix.antiDucking.mediaLevelDuringCalls) },
                                              set: { v in model.update { $0.mix.antiDucking.mediaLevelDuringCalls = Float((v * 20).rounded() / 20) } }),
                               in: 0...1)
                        .accessibilityLabel("Other audio during calls")
                        .accessibilityValue("\(Int(model.settings.mix.antiDucking.mediaLevelDuringCalls * 100)) percent")
                        Text("\(Int((model.settings.mix.antiDucking.mediaLevelDuringCalls * 100).rounded()))%")
                            .monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                } label: {
                    SettingLabel("Other audio during calls", "Your own level instead of the macOS one. 100% leaves it untouched.")
                }
                .disabled(model.settings.mix.antiDucking.mode == .off)
            } header: {
                Text("Ducking")
            } footer: {
                Text("Dually never changes the call app's own audio: the people you talk to sound exactly as the call app plays them.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Call detection") {
                Picker("Mode", selection: Binding(get: { model.callOverride }, set: { model.callOverride = $0 })) {
                    Text("Automatic").tag(CallOverride.auto)
                    Text("Always on a call").tag(CallOverride.forceOn)
                    Text("Never on a call").tag(CallOverride.forceOff)
                }
                LabeledContent("Right now", value: callStatus)
                VStack(alignment: .leading, spacing: 6) {
                    SettingLabel("Never counts as a call", "Apps that use the microphone without being a call: dictation, Siri, voice recorders, tuners.")
                    ForEach(model.settings.callDetection.ignoredApps, id: \.self) { key in
                        HStack {
                            Text(AppIcons.displayName(for: key))
                            if AppIcons.displayName(for: key) != key.rawValue {
                                Text(key.rawValue).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Button {
                                model.update { $0.callDetection.ignoredApps.removeAll { $0 == key } }
                            } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(AppIcons.displayName(for: key))")
                        }
                    }
                    HStack {
                        Menu("Add App") {
                            ForEach(addableApps, id: \.key) { app in
                                Button(app.name) { model.update { $0.callDetection.ignoredApps.append(app.key) } }
                            }
                        }
                        .fixedSize()
                        .disabled(addableApps.isEmpty)
                        Spacer()
                        Button("Restore Defaults") { model.update { $0.callDetection.ignoredApps = CallDetectionSettings.defaultIgnored } }
                    }
                }
            }

            Section("Bluetooth headsets") {
                Toggle(isOn: model.binding(\.bluetooth.preferBuiltInMic)) {
                    SettingLabel("Use the Mac's microphone when headphones connect",
                                 "Using a Bluetooth headset's microphone switches it to call mode, which sounds much worse. When headphones connect and macOS picks their microphone, Dually switches the input to the built-in microphone once.")
                }
                Toggle(isOn: model.binding(\.bluetooth.warnOnCallMode)) {
                    SettingLabel("Warn when headphones drop to call quality", "Shows a notice in the panel with a one-click fix.")
                }
            }

            let custom = customApps
            if !custom.isEmpty {
                Section("Apps with their own call behaviour") {
                    ForEach(custom, id: \.self) { key in
                        let s = model.settings.mix.settings(for: key)
                        LabeledContent(AppIcons.displayName(for: key)) {
                            Text([s.duckPolicy == .global ? nil : s.duckPolicy.title, s.callRole == .never ? "never a call" : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Change these from the app's row in the menu bar panel.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var callStatus: String {
        let call = model.snapshot.call
        guard call.isActive else { return "No call" }
        let names = call.participants.map(AppIcons.displayName(for:)).sorted()
        return names.isEmpty ? "On a call (set by you)" : "On a call: " + names.joined(separator: ", ")
    }

    private var addableApps: [(key: AppKey, name: String)] {
        let ignored = Set(model.settings.callDetection.ignoredApps)
        var seen = Set<AppKey>()
        return model.snapshot.apps
            .filter { !$0.isSelf && !ignored.contains($0.key) && seen.insert($0.key).inserted }
            .map { ($0.key, $0.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var customApps: [AppKey] {
        model.settings.mix.apps.filter { $0.value.duckPolicy != .global || $0.value.callRole == .never }.map(\.key).sorted()
    }
}

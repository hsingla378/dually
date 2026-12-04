import AppKit
import DuallyAudio
import DuallyCore
import SwiftUI

// MARK: - Diagnostics

struct DiagnosticsSettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        let snap = model.snapshot
        Form {
            Section("Status") {
                LabeledContent("Processing", value: model.isProcessing ? (snap.isSuspended ? "Waiting for devices" : "On") : "Paused")
                LabeledContent("Audio access", value: permissionText)
                LabeledContent("Anti-ducking", value: snap.antiDuckingAvailable
                               ? (snap.exemptDeviceUIDs.isEmpty ? "Ready" : "Protecting \(snap.exemptDeviceUIDs.map(model.deviceName).joined(separator: ", "))")
                               : "Not available on this macOS")
                LabeledContent("Apps adjusted", value: "\(snap.activePipelineCount)")
                LabeledContent("Call", value: snap.call.isActive ? "Yes\(snap.call.isManual ? " (set by you)" : "")" : "No")
                LabeledContent("Safe mode", value: model.safeMode.isSafeMode ? "Yes" : "No")
            }
            if !snap.skipped.isEmpty {
                Section("Not adjusted") {
                    ForEach(snap.skipped, id: \.self) { item in
                        LabeledContent(AppIcons.displayName(for: item.key), value: item.reason)
                    }
                }
            }
            Section("Recent events") {
                if snap.events.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                ForEach(snap.events.suffix(60).reversed()) { event in
                    HStack(alignment: .firstTextBaseline) {
                        Text(event.date, format: .dateTime.hour().minute().second())
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(event.message)
                            .font(.caption)
                            .foregroundStyle(event.isError ? .red : .primary)
                            .textSelection(.enabled)
                    }
                }
            }
            Section("Tools") {
                HStack {
                    Button(copied ? "Copied" : "Copy Report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.diagnosticsReport(), forType: .string)
                        copied = true
                    }
                    .help("Copies device names, app names and recent events. Nothing is sent anywhere.")
                    Button("Ask for Audio Access") { model.requestPermission() }
                    Button("Open Privacy Settings") { model.perform(.openPrivacySettings) }
                    Spacer()
                    Button("Emergency Reset", role: .destructive) { model.emergencyReset() }
                }
                Text("Hold Shift while opening Dually, or run it with --safe-mode, to start with processing paused.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var permissionText: String {
        switch model.snapshot.permission {
        case .granted: "Allowed"
        case .unknown: model.snapshot.permissionProbeSince == nil ? "Not checked yet (checked when an app plays)" : "Checking…"
        }
    }
}

// MARK: - About

struct AboutSettingsTab: View {
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "development build") (\(info["CFBundleVersion"] as? String ?? "-"))"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Dually").font(.title2.weight(.semibold))
                        Text("Version \(version)").foregroundStyle(.secondary)
                        Text("Per-app volume, routing and EQ, and audio that doesn't duck during calls.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Privacy") {
                Text("Dually works entirely on this Mac. It has no network code, no analytics and no accounts. Audio passes through Dually in memory to apply your settings and is never recorded or saved.")
                Text("It needs one permission, System Audio Recording, because macOS uses that permission for any app that changes other apps' sound.")
                    .foregroundStyle(.secondary)
            }
            Section("License") {
                Text("Free and open-source software under the MIT License.")
                if let notices = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                    Button("Third-Party Notices") { NSWorkspace.shared.open(notices) }
                }
                if let license = Bundle.main.url(forResource: "LICENSE", withExtension: nil) {
                    Button("License Text") { NSWorkspace.shared.open(license) }
                }
            }
            Section("Support Dually") {
                Text("Dually is developed independently. If it's useful to you and you'd like to support its development, you can buy me a coffee. It's completely optional and doesn't unlock anything.")
                if let url = AboutSettingsTab.supportURL {
                    Button("Buy Me a Coffee") { NSWorkspace.shared.open(url) }
                        .help("Opens buymeacoffee.com in your browser")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Opened in the default browser. Dually itself makes no network request.
    static let supportURL = URL(string: "https://buymeacoffee.com/himanshusingla")
}

// MARK: - Onboarding

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    var onFinish: () -> Void
    @State private var step = 0
    @State private var requested = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: permission
                default: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(28)
            Divider()
            HStack {
                ForEach(0..<3) { i in
                    Circle().fill(i == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 6, height: 6)
                }
                .accessibilityHidden(true)
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == 2 ? "Done" : "Continue") {
                    if step == 2 { onFinish() } else { step += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 430)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            Text("Welcome to Dually").font(.largeTitle.weight(.semibold))
            Text("Dually lives in the menu bar. It lets you:").foregroundStyle(.secondary)
            feature("speaker.wave.2", "Set each app's volume", "Including boost above 100%, mute, balance and mono.")
            feature("phone", "Keep music audible during calls", "macOS lowers other audio while a call app uses the microphone. Dually can stop that.")
            feature("slider.vertical.3", "EQ and route each app", "Send an app to another output, or EQ your headphones once for everything.")
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One permission").font(.title.weight(.semibold))
            Text("To change another app's sound, macOS requires the **System Audio Recording** permission. Dually uses it only to adjust audio as it plays. It never saves, records or sends audio anywhere, and has no network access at all.")
            Text("When you continue, macOS asks once. Choose **Allow**. If you miss it, open System Settings → Privacy & Security → Screen & System Audio Recording and turn on Dually under **System Audio Recording Only**.")
                .foregroundStyle(.secondary)
            HStack {
                Button(requested ? "Asked" : "Ask macOS Now") {
                    model.requestPermission()
                    requested = true
                }
                .disabled(requested)
                Button("Open Privacy Settings") { model.perform(.openPrivacySettings) }
            }
            Text("Until access is confirmed, Dually only listens for whether audio arrives; it doesn't change any app.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You're set").font(.title.weight(.semibold))
            feature("menubar.rectangle", "Click the Dually icon in the menu bar", "Apps appear as they play. Right-click the icon for quick actions.")
            feature("arrow.uturn.backward.circle", "Emergency reset: \(model.settings.hotkeys.emergencyReset.displayString)", "If anything ever sounds wrong, this releases every app at once.")
            Toggle("Open Dually at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
        }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

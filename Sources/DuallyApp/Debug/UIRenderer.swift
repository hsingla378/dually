#if DEBUG
import AppKit
import DuallyAudio
import DuallyCore
import SwiftUI

/// `Dually --render-ui <folder>` (debug builds only): draws the panel, every settings tab and the
/// onboarding window offscreen with sample data, in light and dark, and saves PNGs. No audio engine,
/// no permissions, no real settings: used to check the UI and to make README screenshots.
@MainActor
enum UIRenderer {
    static func run(output: URL) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // A bare debug binary has no bundle icon: use the repository's.
        if let icon = NSImage(contentsOfFile: "Tools/AppIcon.icns") { NSApp.applicationIconImage = icon }
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("dually-render-\(UUID().uuidString)")
        let model = AppModel(directory: scratch, legacyDirectory: nil)
        let sample = Sample.make()
        model.applyPreview(settings: sample.settings, snapshot: sample.snapshot, levels: sample.levels, systemVolume: 0.62)

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .aqua ? "light" : "dark"
            render(PanelView().environment(model), width: 360, appearance: appearance, background: .windowBackgroundColor,
                   to: output.appendingPathComponent("panel-\(suffix).png"))
        }
        for tab in SettingsRequest.Tab.allCases {
            // The tab alone: the window's sidebar doesn't draw in an off-screen snapshot.
            let content = SettingsTabContent(tab: .constant(tab), eqTarget: .constant(tab == .equalizer ? .app(Sample.music) : .system))
            render(content.environment(model).frame(width: 620, height: 620), width: 620, appearance: .aqua,
                   background: .windowBackgroundColor, to: output.appendingPathComponent("settings-\(tab.rawValue).png"))
        }
        render(OnboardingView(onFinish: {}).environment(model), width: 520, appearance: .aqua, background: .windowBackgroundColor,
               to: output.appendingPathComponent("onboarding.png"))
        if let music = model.rows.first(where: { $0.key == Sample.music }) {
            render(AppRowView(row: music, expanded: .constant(true)).environment(model).padding(10), width: 360, appearance: .aqua,
                   background: .windowBackgroundColor, to: output.appendingPathComponent("app-options.png"))
        }
        renderBrandImages(output: output)
        try? FileManager.default.removeItem(at: scratch)
        print(output.path)
    }

    // MARK: README and social images

    /// The README hero (light and dark) and GitHub's social preview (1280 × 640 px), composed from
    /// the panel screenshots rendered above and the app icon. No other artwork.
    private static func renderBrandImages(output: URL) {
        let icon = NSApp.applicationIconImage ?? NSImage()
        snapshot(Image(nsImage: icon).resizable().frame(width: 128, height: 128), scale: 2, to: output.appendingPathComponent("icon.png"))
        for dark in [false, true] {
            guard let panel = NSImage(contentsOf: output.appendingPathComponent(dark ? "panel-dark.png" : "panel-light.png")) else { continue }
            snapshot(BrandCard(icon: icon, panel: panel, dark: dark, size: .hero), scale: 2,
                     to: output.appendingPathComponent(dark ? "hero-dark.png" : "hero-light.png"))
            if !dark {
                snapshot(BrandCard(icon: icon, panel: panel, dark: false, size: .social), scale: 2,
                         to: output.appendingPathComponent("social-preview.png"))
            }
        }
    }

    private static func snapshot<V: View>(_ view: V, scale: CGFloat, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Name, tagline and the real panel, on a plain background.
    private struct BrandCard: View {
        enum Size { case hero, social }
        let icon: NSImage
        let panel: NSImage
        let dark: Bool
        let size: Size

        var body: some View {
            let hero = size == .hero
            let ink = dark ? Color(white: 0.96) : Color(white: 0.09)
            let soft = dark ? Color(white: 0.70) : Color(white: 0.36)
            HStack(spacing: hero ? 64 : 40) {
                VStack(alignment: .leading, spacing: hero ? 14 : 10) {
                    Image(nsImage: icon).resizable().frame(width: hero ? 92 : 76, height: hero ? 92 : 76)
                    Text("Dually").font(.system(size: hero ? 56 : 50, weight: .semibold)).foregroundStyle(ink)
                    Text("Every sound. Independently.").font(.system(size: hero ? 26 : 24)).foregroundStyle(ink.opacity(0.85))
                    Text("Per-app volume, output and EQ for your Mac, and calls that don't turn everything else down.")
                        .font(.system(size: hero ? 17 : 15)).foregroundStyle(soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: hero ? 400 : 330, alignment: .leading)
                        .padding(.top, 4)
                }
                Image(nsImage: panel).resizable().aspectRatio(contentMode: .fit)
                    .frame(height: hero ? 456 : 268)
                    .clipShape(RoundedRectangle(cornerRadius: hero ? 14 : 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: hero ? 14 : 10, style: .continuous)
                        .strokeBorder(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 1))
                    .shadow(color: .black.opacity(dark ? 0.5 : 0.16), radius: hero ? 24 : 14, y: hero ? 10 : 6)
            }
            .frame(width: hero ? 1000 : 640, height: hero ? 540 : 320)
            .background(dark ? Color(red: 0.086, green: 0.094, blue: 0.11) : Color(red: 0.965, green: 0.969, blue: 0.976))
            .environment(\.colorScheme, dark ? .dark : .light)
        }
    }

    private static func render<V: View>(_ view: V, width: CGFloat, appearance: NSAppearance.Name, background: NSColor, to url: URL) {
        let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
        let host = NSHostingView(rootView: view
            .background(Color(nsColor: background))
            .environment(\.colorScheme, scheme))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = background
        window.contentView = host
        // Lists and sidebars only draw in a window that is on screen: park it far off to the side.
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // SwiftUI lays out asynchronously: let the run loop settle, then size the window to fit.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let size = host.fittingSize
        window.setContentSize(NSSize(width: width, height: max(size.height, 100)))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            background.setFill()
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Built-in Apple apps only, so the images show nothing from this Mac and no third-party marks.
    enum Sample {
        static let music = AppKey("com.apple.Music")
        static let safari = AppKey("com.apple.Safari")
        static let facetime = AppKey("com.apple.FaceTime")
        static let podcasts = AppKey("com.apple.podcasts")
        static let tv = AppKey("com.apple.TV")

        static func make() -> (settings: DuallySettings, snapshot: EngineSnapshot, levels: [AppKey: AppLevel]) {
            var settings = DuallySettings()
            settings.general.onboardingCompleted = true
            var musicSettings = AppSettings()
            musicSettings.volume = 0.55
            musicSettings.eq = EQPresets.builtIn.first { $0.id == "builtin.bass-boost" }!.applied(to: EQSettings())
            musicSettings.pinned = true
            settings.mix.apps[music] = musicSettings
            var safariSettings = AppSettings()
            safariSettings.volume = 1.8
            settings.mix.apps[safari] = safariSettings
            var podcastSettings = AppSettings()
            podcastSettings.muted = true
            settings.mix.apps[podcasts] = podcastSettings
            var tvSettings = AppSettings()
            tvSettings.pinned = true
            settings.mix.apps[tv] = tvSettings
            settings.mix.antiDucking.mediaLevelDuringCalls = 0.8
            let work = Profile(name: "Work", mix: settings.mix, hotkey: Hotkey(keyCode: 13, modifiers: HotkeyModifier.control | HotkeyModifier.option))
            settings.profiles = [work, Profile(name: "Movie night", mix: MixState())]
            settings.activeProfileID = work.id
            settings.automations = [AutomationRule(trigger: .call, profileID: work.id),
                                    AutomationRule(trigger: .schedule(weekdays: [2, 3, 4, 5, 6], hour: 9, minute: 0), profileID: work.id, revertWhenEnded: false)]
            settings.hotkeys.toggleMicMute = Hotkey(keyCode: 46, modifiers: HotkeyModifier.control | HotkeyModifier.option)
            settings.devicePriority.autoSwitchOutput = true
            settings.devicePriority.outputOrder = ["sample.headphones", "sample.speakers"]
            settings.devicePriority.knownNames = ["sample.headphones": "Headphones", "sample.speakers": "MacBook Speakers"]

            var snapshot = EngineSnapshot()
            snapshot.permission = .granted
            snapshot.devices = [
                DeviceStatus(objectID: 1, uid: "sample.headphones", name: "Headphones", transport: "Bluetooth", hasOutput: true, hasInput: true,
                             isDefaultOutput: true, isBluetooth: true),
                DeviceStatus(objectID: 2, uid: "sample.speakers", name: "MacBook Speakers", transport: "Built-in", hasOutput: true, hasInput: false, isBuiltIn: true),
                DeviceStatus(objectID: 3, uid: "sample.mic", name: "MacBook Microphone", transport: "Built-in", hasOutput: false, hasInput: true,
                             isDefaultInput: true, isBuiltIn: true),
                DeviceStatus(objectID: 4, uid: "sample.display", name: "Studio Display", transport: "USB", hasOutput: true, hasInput: false),
            ]
            snapshot.apps = [
                AppStatus(key: music, name: "Music", isPlaying: true, isOutputActive: true, outputDeviceUIDs: ["sample.headphones"],
                          pipeline: .active(reasons: ["app settings", "anti-ducking"], outputs: ["sample.headphones"])),
                AppStatus(key: safari, name: "Safari", isPlaying: true, isOutputActive: true, outputDeviceUIDs: ["sample.headphones"],
                          pipeline: .active(reasons: ["app settings", "anti-ducking"], outputs: ["sample.headphones"])),
                AppStatus(key: facetime, name: "FaceTime", isPlaying: true, isOutputActive: true, usesMicrophone: true, outputDeviceUIDs: ["sample.headphones"]),
                AppStatus(key: podcasts, name: "Podcasts", isPlaying: false, isOutputActive: true, outputDeviceUIDs: ["sample.headphones"],
                          pipeline: .active(reasons: ["app settings"], outputs: ["sample.headphones"])),
            ]
            snapshot.call = CallState(isActive: true, participants: [facetime])
            snapshot.exemptDeviceUIDs = ["sample.headphones"]
            let now = Date()
            snapshot.events = [
                EngineEvent(date: now.addingTimeInterval(-40), message: "Engine started. Anti-ducking available.", isError: false),
                EngineEvent(date: now.addingTimeInterval(-12), message: "Call started: FaceTime.", isError: false),
                EngineEvent(date: now.addingTimeInterval(-11), message: "Music: processing (app settings, anti-ducking) → Headphones.", isError: false),
            ]
            let levels: [AppKey: AppLevel] = [
                music: AppLevel(rms: -18, peak: -9, limiting: false),
                safari: AppLevel(rms: -10, peak: -2, limiting: true),
            ]
            return (settings, snapshot, levels)
        }
    }
}
#endif

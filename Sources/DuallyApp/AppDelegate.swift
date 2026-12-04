import AppKit
import DuallyCore
import SwiftUI

/// The AppKit shell: status item, popover, settings and onboarding windows, global shortcuts,
/// the `dually://` URL scheme, and system events (sleep, wake, fast user switching, quit).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var signalSources: [DispatchSourceSignal] = []

    // MARK: Launch and quit

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        setUpPopover()
        model.onHotkeysChanged = { [weak self] in self?.registerHotkeys() }
        model.openSettingsHandler = { [weak self] in self?.showSettings() }
        model.start()
        registerHotkeys()
        observeSystemEvents()
        handleTerminationSignals()
        trackStatusIcon()
        if !model.settings.general.onboardingCompleted { showOnboarding() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    /// `killall Dually` and logout send SIGTERM: quit through AppKit so the engine releases every
    /// app and the crash marker is cleared.
    private func handleTerminationSignals() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "Dually"
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusIcon()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showStatusMenu()
        } else {
            togglePopover()
        }
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        let processing = model.isProcessing
        menu.addItem(withTitle: processing ? "Pause Processing" : "Resume Processing", action: #selector(toggleProcessing), keyEquivalent: "")
        menu.addItem(withTitle: model.snapshot.micMuted ? "Unmute Microphone" : "Mute Microphone", action: #selector(toggleMic), keyEquivalent: "")
        menu.addItem(withTitle: "Emergency Reset", action: #selector(emergencyReset), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        menu.addItem(withTitle: "Quit Dually", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        guard let button = statusItem.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func toggleProcessing() { model.setProcessingEnabled(!model.isProcessing) }
    @objc private func toggleMic() { model.toggleMicMute() }
    @objc private func emergencyReset() { model.emergencyReset() }
    @objc private func openSettingsFromMenu() { showSettings() }

    /// Re-renders the icon whenever something it shows changes (Observation, no polling).
    private func trackStatusIcon() {
        withObservationTracking {
            updateStatusIcon()
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackStatusIcon() }
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let processing = model.isProcessing
        let micMuted = model.snapshot.micMuted
        let needsAttention = model.banners.contains { $0.kind == .error }
        let symbol = micMuted ? "mic.slash.fill" : "slider.vertical.3"
        var description = "Dually"
        if !processing { description += ", processing paused" }
        if micMuted { description += ", microphone muted" }
        if needsAttention { description += ", needs attention" }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = !processing
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    // MARK: Panel

    private func setUpPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let host = NSHostingController(rootView: PanelView().environment(model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
    }

    func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) { model.panelVisible = true }
    func popoverDidClose(_ notification: Notification) { model.panelVisible = false }

    // MARK: Windows

    func showSettings() {
        if popover.isShown { popover.performClose(nil) }
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView().environment(model))
            let window = NSWindow(contentViewController: host)
            window.title = "Dually Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 820, height: 580))
            window.contentMinSize = NSSize(width: 720, height: 480)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("DuallySettings")
            window.delegate = self
            settingsWindow = window
            if window.frame.origin == .zero { window.center() }
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(onFinish: { [weak self] in
                self?.model.update { $0.general.onboardingCompleted = true }
                self?.onboardingWindow?.close()
            }).environment(model)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Welcome to Dually"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            onboardingWindow = window
        }
        NSApp.activate()
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === onboardingWindow {
            if !model.settings.general.onboardingCompleted { model.update { $0.general.onboardingCompleted = true } }
            onboardingWindow = nil
        }
    }

    // MARK: Shortcuts

    private func registerHotkeys() {
        let h = model.settings.hotkeys
        var bindings: [(Hotkey, () -> Void)] = [(h.emergencyReset, { [weak self] in self?.model.emergencyReset() })]
        if let k = h.togglePanel { bindings.append((k, { [weak self] in self?.togglePopover() })) }
        if let k = h.toggleMicMute { bindings.append((k, { [weak self] in self?.model.toggleMicMute() })) }
        if let k = h.toggleAntiDucking { bindings.append((k, { [weak self] in self?.model.cycleAntiDucking() })) }
        for profile in model.settings.profiles {
            guard let k = profile.hotkey else { continue }
            let id = profile.id
            bindings.append((k, { [weak self] in self?.model.activateProfile(id) }))
        }
        model.reportHotkeyConflicts(HotkeyManager.shared.register(bindings))
    }

    // MARK: URL scheme (also how Shortcuts drives Dually: the "Open URLs" action)

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handle(url) }
    }

    /// Links are untrusted: `URLCommand` parses only known commands and `URLCommandGate` keeps links
    /// from unmuting the microphone unless the user allowed it (Settings → Shortcuts).
    private func handle(_ url: URL) {
        guard let command = URLCommand.parse(url) else { return }
        let decision = URLCommandGate.decide(command, micMuted: model.snapshot.micMuted,
                                             allowUnmute: model.settings.general.allowLinksToUnmuteMicrophone)
        guard case .run(let micMuted) = decision else {
            model.post(Banner(id: "url-unmute-blocked", kind: .warning, title: "Link blocked",
                              message: "A dually:// link tried to unmute your microphone. Links can only mute it unless you turn on “Allow links to unmute the microphone” in Settings → Shortcuts."))
            return
        }
        if let micMuted {
            model.engine.setMicMuted(micMuted)
            return
        }
        switch command {
        case .profile(let name):
            if !model.activateProfile(named: name) {
                model.post(Banner(id: "url", kind: .warning, title: "Profile not found", message: "No profile is named “\(name)”."))
            }
        case .antiDucking(let mode?): model.update { $0.mix.antiDucking.mode = mode }
        case .antiDucking(nil): model.cycleAntiDucking()
        case .pause: model.setProcessingEnabled(false)
        case .resume: model.setProcessingEnabled(true)
        case .reset: model.emergencyReset()
        case .panel: togglePopover()
        case .settings: showSettings()
        case .muteMic, .unmuteMic, .toggleMic: break // handled above
        }
    }

    // MARK: System events

    private func observeSystemEvents() {
        let nc = NSWorkspace.shared.notificationCenter
        let engine = model.engine
        // Sleep: release everything before devices go away. Wake: rebuild once they settle.
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in engine.suspend() })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in engine.resume(after: 1.5) })
        // Fast user switching: the other user's session owns the audio hardware while we are away.
        observers.append(nc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in engine.suspend() })
        observers.append(nc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in engine.resume(after: 0.5) })
    }
}

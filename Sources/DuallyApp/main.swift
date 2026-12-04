import AppKit

// Dually is a menu bar app (LSUIElement): no Dock icon, no main window. The delegate owns everything.
#if DEBUG
if let i = CommandLine.arguments.firstIndex(of: "--render-ui") {
    let folder = CommandLine.arguments.indices.contains(i + 1) ? CommandLine.arguments[i + 1] : "ui-render"
    MainActor.assumeIsolated { UIRenderer.run(output: URL(fileURLWithPath: folder)) }
    exit(0)
}
#endif

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()

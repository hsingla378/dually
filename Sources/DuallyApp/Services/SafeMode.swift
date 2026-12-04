import AppKit
import Foundation

/// Crash-loop protection. A marker file is written at launch and removed on a clean quit. If the
/// previous two launches did not quit cleanly, or the user holds Shift while Dually starts (or passes
/// `--safe-mode`), Dually starts with processing paused so a bad setting cannot keep breaking audio.
enum SafeMode {
    struct LaunchState {
        var previousRunCrashed: Bool
        var consecutiveCrashes: Int
        var forcedByUser: Bool
        var isSafeMode: Bool { forcedByUser || consecutiveCrashes >= 2 }
    }

    static func begin(directory: URL) -> LaunchState {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let marker = directory.appendingPathComponent("running.marker")
        let crashed = fm.fileExists(atPath: marker.path)
        let previous = (try? String(contentsOf: marker, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        let count = crashed ? previous + 1 : 0
        try? String(count).write(to: marker, atomically: true, encoding: .utf8)
        let forced = NSEvent.modifierFlags.contains(.shift) || CommandLine.arguments.contains("--safe-mode")
        return LaunchState(previousRunCrashed: crashed, consecutiveCrashes: count, forcedByUser: forced)
    }

    static func endCleanly(directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("running.marker"))
    }
}

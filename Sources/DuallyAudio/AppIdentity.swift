import Darwin
import Foundation
import DuallyCore

/// Who a process belongs to, for grouping and for remembering settings.
public struct ProcessIdentity: Hashable, Sendable {
    public var key: AppKey
    public var name: String
    /// Path of the app bundle the process belongs to (for the icon), if any.
    public var bundlePath: String?

    public init(key: AppKey, name: String, bundlePath: String?) {
        self.key = key
        self.name = name
        self.bundlePath = bundlePath
    }
}

/// Maps processes to the app the user thinks of.
///
/// Browsers and Electron apps play audio from helper processes ("Google Chrome Helper", "Slack
/// Helper (Renderer)"); WebKit plays from a shared `com.apple.WebKit.GPU` service. To show "Chrome"
/// rather than a dozen helpers, Dually asks macOS which app is *responsible* for the process (the
/// same attribution Activity Monitor and the privacy indicators use) and then takes the outermost
/// `.app` bundle on that executable's path.
///
/// The responsibility lookup (`responsibility_get_pid_responsible_for_pid`) is not in the public
/// SDK headers. It is a read-only query, resolved at runtime with `dlsym`; when unavailable, Dually
/// falls back to the process's own executable path and loses only WebKit attribution.
public enum AppIdentityResolver {
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    public static var responsibilityLookupAvailable: Bool { responsibleFn != nil }

    public static func responsiblePID(for pid: pid_t) -> pid_t {
        guard let fn = responsibleFn else { return pid }
        let r = fn(pid)
        return r > 0 ? r : pid
    }

    public static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The outermost `*.app` directory in a path ("/Applications/Slack.app/Contents/Frameworks/
    /// Slack Helper.app/Contents/MacOS/Slack Helper" -> "/Applications/Slack.app").
    public static func outermostAppBundle(in path: String) -> String? {
        let components = (path as NSString).pathComponents
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return NSString.path(withComponents: Array(components[...index]))
    }

    /// Resolves the app a process belongs to. `halBundleID` is Core Audio's own attribution.
    public static func resolve(pid: pid_t, halBundleID: String) -> ProcessIdentity {
        let responsible = responsiblePID(for: pid)
        for candidate in responsible == pid ? [pid] : [responsible, pid] {
            if let path = executablePath(candidate), let bundlePath = outermostAppBundle(in: path),
               let bundle = Bundle(path: bundlePath), let id = bundle.bundleIdentifier {
                return ProcessIdentity(key: AppKey(id), name: displayName(bundle: bundle, path: bundlePath), bundlePath: bundlePath)
            }
        }
        if !halBundleID.isEmpty {
            return ProcessIdentity(key: AppKey(halBundleID), name: friendlyName(forBundleID: halBundleID), bundlePath: nil)
        }
        let path = executablePath(pid) ?? "pid \(pid)"
        return ProcessIdentity(key: AppKey("exe:" + path), name: (path as NSString).lastPathComponent, bundlePath: nil)
    }

    static func displayName(bundle: Bundle, path: String) -> String {
        let info = bundle.localizedInfoDictionary ?? [:]
        let base = bundle.infoDictionary ?? [:]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let n = (info[key] ?? base[key]) as? String, !n.isEmpty { return n }
        }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Readable names for common system audio clients that have no app bundle.
    /// Names for system processes that have no app bundle to read a name from.
    public static let knownNames: [String: String] = [
        "com.apple.systemsoundserverd": "System Sounds",
        "com.apple.WebKit.GPU": "Web Content",
        "com.apple.avconferenced": "FaceTime Audio",
        "com.apple.CoreSpeech": "Siri",
        "com.apple.NotificationCenter": "Notifications",
        "com.apple.UserNotificationCenter": "Notifications",
        "com.apple.coreaudiod": "Core Audio",
        "com.apple.SpeechRecognitionCore.speechrecognitiond": "Speech Recognition",
        "com.apple.siri": "Siri",
        "com.apple.assistantd": "Siri Assistant",
        "com.apple.corespeechd": "Siri Voice Trigger",
        "com.apple.DictationIM": "Dictation",
    ]

    static func friendlyName(forBundleID id: String) -> String {
        if let n = knownNames[id] { return n }
        return id.split(separator: ".").last.map(String.init) ?? id
    }
}

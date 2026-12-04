import Foundation

/// A `dually://` link, parsed. Links are how Shortcuts and scripts drive Dually, but any app, script or
/// web page (after the browser's "Open Dually?" prompt) can open one, so they are untrusted input:
/// only known commands parse, the argument is length-limited, and `URLCommandGate` decides whether a
/// parsed command may run.
public enum URLCommand: Equatable, Sendable {
    case profile(String)
    case muteMic
    case unmuteMic
    case toggleMic
    /// `nil` switches anti-ducking on or off (`dually://anti-ducking` or `/toggle`).
    case antiDucking(AntiDuckingMode?)
    case pause
    case resume
    case reset
    case panel
    case settings

    public static let scheme = "dually"
    /// Longest argument kept (a profile name). Longer input is cut, not rejected.
    public static let maxArgumentLength = 200

    /// `dually://<command>[/<argument>]`, case-insensitive. Returns nil for another scheme, an
    /// unknown command, or a command that needs an argument and has none.
    public static func parse(_ url: URL) -> URLCommand? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let command = url.host()?.lowercased() ?? ""
        // pathComponents is percent-decoded: dually://profile/Late%20Night → "Late Night".
        let argument = url.pathComponents.dropFirst().first.map { String($0.prefix(maxArgumentLength)) }
        switch command {
        case "profile":
            guard let name = argument, !name.isEmpty else { return nil }
            return .profile(name)
        case "mute-mic": return .muteMic
        case "unmute-mic": return .unmuteMic
        case "toggle-mic": return .toggleMic
        case "anti-ducking":
            switch argument?.lowercased() {
            case "off": return .antiDucking(.off)
            case "during-calls", "on": return .antiDucking(.duringCalls)
            case "always": return .antiDucking(.always)
            case nil, "toggle": return .antiDucking(nil)
            default: return nil
            }
        case "pause": return .pause
        case "resume": return .resume
        case "reset": return .reset
        case "panel": return .panel
        case "settings": return .settings
        default: return nil
        }
    }
}

public enum URLCommandDecision: Equatable, Sendable {
    /// Run the command. For the microphone, `micMuted` is the state to set.
    case run(micMuted: Bool?)
    /// A link tried to unmute the microphone and links aren't allowed to.
    case blockedUnmute
}

public enum URLCommandGate {
    /// Links may always mute the microphone. Unmuting it, directly or by toggling while it is muted,
    /// runs only if the user turned on `GeneralSettings.allowLinksToUnmuteMicrophone`: otherwise a
    /// link someone sends you could make you audible in a call while Dually shows you as muted.
    ///
    /// The decision carries the microphone state to set, worked out from the same `micMuted` value
    /// it was checked against, so the caller never re-reads a state that may have changed since.
    /// The other commands only choose between the user's own settings and are always allowed.
    public static func decide(_ command: URLCommand, micMuted: Bool, allowUnmute: Bool) -> URLCommandDecision {
        let target: Bool
        switch command {
        case .muteMic: target = true
        case .unmuteMic: target = false
        case .toggleMic: target = !micMuted
        default: return .run(micMuted: nil)
        }
        if target == false && !allowUnmute { return .blockedUnmute }
        return .run(micMuted: target)
    }
}

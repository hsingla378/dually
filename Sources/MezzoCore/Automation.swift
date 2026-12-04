import Foundation

/// What automation rules can observe.
public struct AutomationContext: Equatable, Sendable {
    public var runningApps: Set<AppKey>
    public var callActive: Bool
    public var connectedDevices: Set<String>

    public init(runningApps: Set<AppKey> = [], callActive: Bool = false, connectedDevices: Set<String> = []) {
        self.runningApps = runningApps
        self.callActive = callActive
        self.connectedDevices = connectedDevices
    }

    func holds(_ trigger: AutomationTrigger) -> Bool {
        switch trigger {
        case .appRunning(let key): runningApps.contains(key)
        case .call: callActive
        case .deviceConnected(let uid): connectedDevices.contains(uid)
        case .schedule: false
        }
    }
}

public enum AutomationAction: Equatable, Sendable {
    case activate(profileID: UUID, ruleID: UUID)
    case revert(ruleID: UUID)
}

public enum AutomationEvaluator {
    /// Edge-triggered evaluation: a rule fires when its condition becomes true and reverts (when it
    /// asks to) when the condition becomes false. With `previous == nil` (launch), conditions that
    /// already hold fire once.
    public static func actions(rules: [AutomationRule], previous: AutomationContext?, current: AutomationContext) -> [AutomationAction] {
        var out: [AutomationAction] = []
        for rule in rules where rule.enabled && rule.trigger.hasEnd {
            let was = previous?.holds(rule.trigger) ?? false
            let now = current.holds(rule.trigger)
            if now && !was { out.append(.activate(profileID: rule.profileID, ruleID: rule.id)) }
            if was && !now && rule.revertWhenEnded { out.append(.revert(ruleID: rule.id)) }
        }
        return out
    }

    /// The next time any enabled schedule rule fires strictly after `date`, and which rules fire then.
    public static func nextSchedule(rules: [AutomationRule], after date: Date, calendar: Calendar) -> (date: Date, ruleIDs: [UUID])? {
        var best: (Date, [UUID])?
        for rule in rules where rule.enabled {
            guard case .schedule(let weekdays, let hour, let minute) = rule.trigger, !weekdays.isEmpty else { continue }
            var candidates: [Date] = []
            for weekday in weekdays where (1...7).contains(weekday) {
                var components = DateComponents()
                components.weekday = weekday
                components.hour = max(0, min(hour, 23))
                components.minute = max(0, min(minute, 59))
                components.second = 0
                if let d = calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime) {
                    candidates.append(d)
                }
            }
            guard let next = candidates.min() else { continue }
            if let b = best {
                if next < b.0 { best = (next, [rule.id]) } else if next == b.0 { best = (b.0, b.1 + [rule.id]) }
            } else {
                best = (next, [rule.id])
            }
        }
        return best.map { (date: $0.0, ruleIDs: $0.1) }
    }
}

/// Remembers the mix to restore when an automation's condition ends.
///
/// Rules can overlap (a call starts while a game profile is active). Reverting the most recent rule
/// restores the mix from before it. Reverting an older rule must not undo the newer one, so its saved
/// mix is handed to the entry above it instead: when that one ends, the mix from before both returns.
public struct RevertStack: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var ruleID: UUID
        public var previous: MixState
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func push(ruleID: UUID, previous: MixState) {
        entries.removeAll { $0.ruleID == ruleID }
        entries.append(Entry(ruleID: ruleID, previous: previous))
    }

    /// Returns the mix to restore, or nil if nothing should change now.
    public mutating func pop(ruleID: UUID) -> MixState? {
        guard let index = entries.firstIndex(where: { $0.ruleID == ruleID }) else { return nil }
        let entry = entries.remove(at: index)
        if index == entries.count { return entry.previous }   // it was the top
        entries[index].previous = entry.previous               // hand the older mix up
        return nil
    }

    /// Manual profile changes or edits by the user make old snapshots meaningless.
    public mutating func clear() { entries.removeAll() }
}

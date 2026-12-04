import Foundation
import DuallyDSP
import Testing
@testable import DuallyCore

@Suite("Settings persistence")
struct SettingsTests {
    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dually-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func roundTrip() throws {
        var s = DuallySettings()
        var a = AppSettings()
        a.volume = 1.5
        a.route = AppRoute(mode: .multiOutput, deviceUIDs: ["x", "y"])
        a.duckPolicy = .custom(0.3)
        a.eq = EQPresets.builtIn[3].applied(to: a.eq)
        s.mix.apps[AppKey("com.spotify.client")] = a
        s.mix.antiDucking.mode = .always
        s.profiles = [Profile(name: "Focus", mix: s.mix, hotkey: Hotkey(keyCode: 1, modifiers: 256))]
        s.automations = [AutomationRule(trigger: .appRunning(AppKey("us.zoom.xos")), profileID: s.profiles[0].id),
                         AutomationRule(trigger: .schedule(weekdays: [2, 3], hour: 22, minute: 30), profileID: s.profiles[0].id)]
        let store = SettingsStore(directory: tempDir())
        try store.save(s)
        let loaded = store.load()
        #expect(loaded.notice == nil)
        #expect(loaded.settings == s)
    }

    @Test func fileIsPrivateToTheUser() throws {
        let store = SettingsStore(directory: tempDir())
        try store.save(DuallySettings())
        let perms = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)
    }

    @Test func defaultEntriesAreNotWritten() throws {
        var s = DuallySettings()
        s.mix.apps[AppKey("untouched")] = AppSettings()
        let store = SettingsStore(directory: tempDir())
        try store.save(s)
        #expect(store.load().settings.mix.apps.isEmpty)
    }

    @Test func missingAndMalformedFieldsFallBackToDefaults() throws {
        let json = """
        {"schemaVersion":1,"mix":{"apps":{"com.a":{"volume":"loud","muted":true},"com.b":{"volume":9}},
         "antiDucking":{"mode":"sideways"}},"general":{}}
        """
        let s = try JSONDecoder().decode(DuallySettings.self, from: Data(json.utf8))
        #expect(s.mix.apps[AppKey("com.a")]?.volume == 1)      // malformed -> default
        #expect(s.mix.apps[AppKey("com.a")]?.muted == true)    // valid field kept
        #expect(s.mix.apps[AppKey("com.b")]?.volume == 4)      // out of range -> clamped
        #expect(s.mix.antiDucking.mode == .duringCalls)          // unknown enum -> default
        #expect(s.general.processingEnabled)
    }

    @Test func corruptFileIsMovedAsideNotDeleted() throws {
        let dir = tempDir()
        let store = SettingsStore(directory: dir)
        try Data("{ not json".utf8).write(to: store.fileURL)
        let result = store.load()
        #expect(result.settings == DuallySettings())
        #expect(result.notice != nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("settings.corrupt-") })
    }

    @Test func newerSchemaIsBackedUp() throws {
        let dir = tempDir()
        let store = SettingsStore(directory: dir)
        try Data(#"{"schemaVersion":99,"futureField":true}"#.utf8).write(to: store.fileURL)
        let result = store.load()
        #expect(result.notice?.contains("newer") == true)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("settings.v99.backup.json").path))
    }
}

@Suite("EQ presets")
struct PresetTests {
    let autoEQ = """
    Preamp: -6.4 dB
    Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
    Filter 2: ON PK Fc 1953 Hz Gain -3.1 dB Q 1.42
    Filter 3: OFF PK Fc 3000 Hz Gain 9.0 dB Q 2.00
    Filter 4: ON HSC Fc 10000 Hz Gain -2.0 dB Q 0.70
    Filter 5: ON PK Fc 60 Hz Gain 1.0 dB
    """

    @Test func parsesAutoEQParametricText() throws {
        let p = try EQPresets.parseParametricText(autoEQ, name: "HD 600")
        #expect(p.preampDB == -6.4)
        #expect(p.mode == .parametric)
        #expect(p.bands.count == 4)   // the OFF filter is skipped
        #expect(p.bands[0] == EQBand(type: .lowShelf, frequency: 105, gainDB: 5.5, q: 0.70))
        #expect(p.bands[2].type == .highShelf)
        #expect(p.bands[3].q == 1)    // default Q for a bell without one
    }

    @Test func rejectsTextThatIsNotAnEQ() {
        #expect(throws: EQPresets.ImportError.unrecognisedFormat) { try EQPresets.parseParametricText("hello world", name: "x") }
        #expect(throws: EQPresets.ImportError.noFilters) { try EQPresets.parseParametricText("Preamp: -3 dB", name: "x") }
    }

    @Test func rejectsTooManyFilters() {
        let text = (1...12).map { "Filter \($0): ON PK Fc \(100 * $0) Hz Gain 1 dB Q 1" }.joined(separator: "\n")
        #expect(throws: EQPresets.ImportError.tooManyFilters(12)) { try EQPresets.parseParametricText(text, name: "x") }
    }

    @Test func parametricTextRoundTrips() throws {
        let original = try EQPresets.parseParametricText(autoEQ, name: "HD 600")
        let again = try EQPresets.parseParametricText(EQPresets.exportParametricText(original), name: "HD 600")
        #expect(again.bands == original.bands)
        #expect(abs(again.preampDB - original.preampDB) < 0.05)
    }

    @Test func jsonImportGivesFreshIDs() throws {
        let data = try EQPresets.exportJSON([EQPresets.builtIn[1]])
        let imported = try EQPresets.importPresets(data, suggestedName: "x")
        #expect(imported.count == 1)
        #expect(imported[0].name == "Bass Boost")
        #expect(imported[0].id != EQPresets.builtIn[1].id)
        #expect(!imported[0].isBuiltIn)
    }

    @Test func builtInsAreTenBandAndNeverClipByDesign() {
        for preset in EQPresets.builtIn {
            #expect(preset.bands.count == 10)
            let maxBoost = preset.bands.map(\.gainDB).max() ?? 0
            #expect(preset.preampDB + maxBoost <= maxBoost / 2 + 0.5, "\(preset.name)")
        }
    }

    @Test func filterTypesAreStoredByName() throws {
        let json = String(data: try JSONEncoder().encode(EQBand(type: .highShelf, frequency: 8000)), encoding: .utf8)!
        #expect(json.contains("\"highShelf\""))
    }

    // Preset files and settings.json are user-controlled input: extreme or non-numeric values must
    // never reach the filters.
    @Test func importedTextIsClampedToTheEditorRanges() throws {
        let text = """
        Preamp: 60 dB
        Filter 1: ON PK Fc 5 Hz Gain 200 dB Q 0
        Filter 2: ON PK Fc 90000 Hz Gain -90 dB Q 500
        Filter 3: ON PK Fc 1000 Hz Gain nan dB Q inf
        """
        let p = try EQPresets.parseParametricText(text, name: "x")
        #expect(p.preampDB == 12)
        #expect(p.bands[0].frequency == 20 && p.bands[0].gainDB == 24 && abs(p.bands[0].q - 0.1) < 1e-6)
        #expect(p.bands[1].frequency == 20_000 && p.bands[1].gainDB == -24 && p.bands[1].q == 20)
        #expect(p.bands[2].gainDB == 0 && p.bands[2].q == 1)
    }

    @Test func decodedBandsAndPreampAreClamped() throws {
        let json = #"{"enabled":true,"mode":"parametric","preampDB":-100,"bands":[{"type":"peak","frequency":1,"gainDB":99,"q":0}]}"#
        let eq = try JSONDecoder().decode(EQSettings.self, from: Data(json.utf8))
        #expect(eq.preampDB == -24)
        #expect(eq.bands.count == 1)
        #expect(eq.bands[0].frequency == 20 && eq.bands[0].gainDB == 24 && abs(eq.bands[0].q - 0.1) < 1e-6)
    }

    @Test func importedJSONKeepsAtMostTenBands() throws {
        let bands = (0..<14).map { EQBand(frequency: Float(100 + $0 * 100), gainDB: 1) }
        let file = try JSONEncoder().encode(EQPresets.File(presets: [EQPreset(name: "Big", mode: .parametric, bands: bands)]))
        let presets = try EQPresets.importPresets(file, suggestedName: "x")
        #expect(presets.first?.bands.count == EQSettings.maxParametricBands)
    }
}

@Suite("Automation")
struct AutomationTests {
    let profile = UUID()

    @Test func firesOnStartAndRevertsOnEnd() {
        let rule = AutomationRule(trigger: .appRunning(AppKey("us.zoom.xos")), profileID: profile)
        let running = AutomationContext(runningApps: [AppKey("us.zoom.xos")])
        #expect(AutomationEvaluator.actions(rules: [rule], previous: AutomationContext(), current: running) == [.activate(profileID: profile, ruleID: rule.id)])
        #expect(AutomationEvaluator.actions(rules: [rule], previous: running, current: running).isEmpty)
        #expect(AutomationEvaluator.actions(rules: [rule], previous: running, current: AutomationContext()) == [.revert(ruleID: rule.id)])
    }

    @Test func conditionsTrueAtLaunchFireOnce() {
        let rule = AutomationRule(trigger: .call, profileID: profile)
        #expect(AutomationEvaluator.actions(rules: [rule], previous: nil, current: AutomationContext(callActive: true)).count == 1)
    }

    @Test func disabledAndNoRevertRules() {
        var rule = AutomationRule(trigger: .deviceConnected("hp"), profileID: profile, revertWhenEnded: false)
        let on = AutomationContext(connectedDevices: ["hp"])
        #expect(AutomationEvaluator.actions(rules: [rule], previous: on, current: AutomationContext()).isEmpty)
        rule.enabled = false
        #expect(AutomationEvaluator.actions(rules: [rule], previous: AutomationContext(), current: on).isEmpty)
    }

    @Test func nextScheduleFindsTheEarliestRule() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // Wednesday 2026-12-02 12:00 UTC.
        let now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12)))
        let evening = AutomationRule(trigger: .schedule(weekdays: [4], hour: 22, minute: 0), profileID: profile)     // Wed 22:00
        let morning = AutomationRule(trigger: .schedule(weekdays: [5, 6], hour: 7, minute: 30), profileID: profile)  // Thu/Fri 07:30
        let next = try #require(AutomationEvaluator.nextSchedule(rules: [morning, evening], after: now, calendar: cal))
        #expect(next.ruleIDs == [evening.id])
        #expect(cal.component(.hour, from: next.date) == 22)
        let after = try #require(AutomationEvaluator.nextSchedule(rules: [morning, evening], after: next.date, calendar: cal))
        #expect(after.ruleIDs == [morning.id])
        #expect(cal.component(.weekday, from: after.date) == 5)
    }

    @Test func revertStackHandlesOverlappingRules() {
        var base = MixState()
        base.antiDucking.mode = .off
        var game = MixState()
        game.antiDucking.mode = .always
        let gameRule = UUID(), callRule = UUID()
        var stack = RevertStack()
        stack.push(ruleID: gameRule, previous: base)      // game starts: remember base
        stack.push(ruleID: callRule, previous: game)      // call starts on top: remember game
        #expect(stack.pop(ruleID: gameRule) == nil)       // game quits mid-call: keep the call profile
        #expect(stack.pop(ruleID: callRule) == base)      // call ends: back to the mix before both
        #expect(stack.entries.isEmpty)
    }
}

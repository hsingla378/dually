import Foundation
import Testing
@testable import DuallyCore

@Suite("dually:// links")
struct URLCommandTests {
    func parse(_ string: String) -> URLCommand? { URLCommand.parse(URL(string: string)!) }

    @Test func parsesEveryCommand() {
        #expect(parse("dually://profile/Work") == .profile("Work"))
        #expect(parse("dually://mute-mic") == .muteMic)
        #expect(parse("dually://unmute-mic") == .unmuteMic)
        #expect(parse("dually://toggle-mic") == .toggleMic)
        #expect(parse("dually://anti-ducking/off") == .antiDucking(.off))
        #expect(parse("dually://anti-ducking/during-calls") == .antiDucking(.duringCalls))
        #expect(parse("dually://anti-ducking/on") == .antiDucking(.duringCalls))
        #expect(parse("dually://anti-ducking/always") == .antiDucking(.always))
        #expect(parse("dually://anti-ducking/toggle") == .antiDucking(nil))
        #expect(parse("dually://anti-ducking") == .antiDucking(nil))
        #expect(parse("dually://pause") == .pause)
        #expect(parse("dually://resume") == .resume)
        #expect(parse("dually://reset") == .reset)
        #expect(parse("dually://panel") == .panel)
        #expect(parse("dually://settings") == .settings)
    }

    @Test func schemeAndCommandAreCaseInsensitive() {
        #expect(parse("DUALLY://Mute-Mic") == .muteMic)
        #expect(parse("Dually://ANTI-DUCKING/Always") == .antiDucking(.always))
    }

    /// Links are untrusted: anything unknown is ignored rather than guessed at.
    @Test func rejectsUnknownInput() {
        #expect(parse("mezzo://mute-mic") == nil)          // the old scheme is not handled
        #expect(parse("https://example.com/mute-mic") == nil)
        #expect(parse("dually://format-disk") == nil)
        #expect(parse("dually://anti-ducking/sideways") == nil)
        #expect(parse("dually://profile") == nil)          // a profile needs a name
        #expect(parse("dually://") == nil)
    }

    @Test func profileNamesArePercentDecodedAndLengthLimited() {
        #expect(parse("dually://profile/Late%20Night") == .profile("Late Night"))
        let long = String(repeating: "a", count: 500)
        guard case .profile(let name)? = parse("dually://profile/\(long)") else {
            Issue.record("long profile link did not parse")
            return
        }
        #expect(name.count == URLCommand.maxArgumentLength)
    }

    // MARK: Microphone gate

    @Test func linksCanAlwaysMute() {
        for allow in [false, true] {
            #expect(URLCommandGate.decide(.muteMic, micMuted: false, allowUnmute: allow) == .run(micMuted: true))
            #expect(URLCommandGate.decide(.toggleMic, micMuted: false, allowUnmute: allow) == .run(micMuted: true))
        }
    }

    /// The default: a link someone sends you can't make you audible in a call.
    @Test func linksCannotUnmuteByDefault() {
        #expect(GeneralSettings().allowLinksToUnmuteMicrophone == false)
        #expect(URLCommandGate.decide(.unmuteMic, micMuted: true, allowUnmute: false) == .blockedUnmute)
        #expect(URLCommandGate.decide(.toggleMic, micMuted: true, allowUnmute: false) == .blockedUnmute)
        // Even when the microphone already looks unmuted: the state Dually last saw may be stale.
        #expect(URLCommandGate.decide(.unmuteMic, micMuted: false, allowUnmute: false) == .blockedUnmute)
    }

    @Test func linksUnmuteOnlyWhenAllowed() {
        #expect(URLCommandGate.decide(.unmuteMic, micMuted: true, allowUnmute: true) == .run(micMuted: false))
        #expect(URLCommandGate.decide(.toggleMic, micMuted: true, allowUnmute: true) == .run(micMuted: false))
    }

    @Test func otherCommandsAreUnaffected() {
        let commands: [URLCommand] = [.profile("Work"), .antiDucking(nil), .antiDucking(.off), .pause, .resume, .reset, .panel, .settings]
        for command in commands {
            #expect(URLCommandGate.decide(command, micMuted: true, allowUnmute: false) == .run(micMuted: nil))
        }
    }

    /// Settings files written before the option existed keep the safe default.
    @Test func olderSettingsFilesDecodeWithUnmuteOff() throws {
        let json = #"{"processingEnabled": true, "showMeters": false}"#
        let general = try JSONDecoder().decode(GeneralSettings.self, from: Data(json.utf8))
        #expect(general.allowLinksToUnmuteMicrophone == false)
        #expect(general.showMeters == false)
    }
}

@Suite("Rename from Mezzo")
struct RenameMigrationTests {
    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dually-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a settings file the way the old app did, in a "Mezzo" folder.
    func legacyFolder(with settings: DuallySettings) throws -> URL {
        let legacy = tempDir().appendingPathComponent("Mezzo")
        try SettingsStore(directory: legacy).save(settings)
        return legacy
    }

    @Test func copiesOldSettingsOnceAndKeepsTheOriginal() throws {
        var old = DuallySettings()
        old.mix.apps[AppKey("com.apple.Music")] = { var a = AppSettings(); a.volume = 0.4; return a }()
        let legacy = try legacyFolder(with: old)
        let original = try Data(contentsOf: legacy.appendingPathComponent("settings.json"))

        let store = SettingsStore(directory: tempDir().appendingPathComponent("Dually"))
        #expect(store.importLegacySettings(from: legacy) == .imported)
        #expect(store.load().settings.mix.apps[AppKey("com.apple.Music")]?.volume == 0.4)
        let perms = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? NSNumber
        #expect(perms?.intValue == 0o600)

        // The old folder is untouched.
        #expect(try Data(contentsOf: legacy.appendingPathComponent("settings.json")) == original)
        // Once Dually has settings of its own, the old ones are never copied again.
        #expect(store.importLegacySettings(from: legacy) == .nothingToImport)
    }

    @Test func neverOverwritesExistingSettings() throws {
        let legacy = try legacyFolder(with: DuallySettings())
        let store = SettingsStore(directory: tempDir())
        var current = DuallySettings()
        current.general.showMeters = false
        try store.save(current)
        #expect(store.importLegacySettings(from: legacy) == .nothingToImport)
        #expect(store.load().settings.general.showMeters == false)
    }

    @Test func nothingToImportWithoutOldSettings() {
        let store = SettingsStore(directory: tempDir())
        #expect(store.importLegacySettings(from: tempDir().appendingPathComponent("Mezzo")) == .nothingToImport)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test func legacyFolderSitsNextToTheNewOne() {
        #expect(SettingsStore.legacyDirectory().lastPathComponent == "Mezzo")
        #expect(SettingsStore.defaultDirectory().lastPathComponent == "Dually")
        #expect(SettingsStore.legacyDirectory().deletingLastPathComponent() == SettingsStore.defaultDirectory().deletingLastPathComponent())
    }

    @Test func importsPresetFilesExportedByMezzo() throws {
        let preset = EQPresets.builtIn[0]
        var file = EQPresets.File(presets: [preset])
        file.format = "mezzo-eq-presets"
        let data = try JSONEncoder().encode(file)
        let imported = try EQPresets.importPresets(data, suggestedName: "x")
        #expect(imported.count == 1)
        #expect(imported[0].bands == preset.bands)
        #expect(imported[0].id != preset.id)
    }

    @Test func exportsTheNewPresetFormat() throws {
        let data = try EQPresets.exportJSON([EQPresets.builtIn[0]])
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["format"] as? String == "dually-eq-presets")
        #expect(try EQPresets.importPresets(data, suggestedName: "x").count == 1)
    }
}

import Foundation

/// Loads and saves `settings.json` in Application Support.
///
/// * Writes are atomic (temporary file + rename), so a crash mid-write never corrupts the file.
/// * The file is readable by the user only (0600).
/// * A file that cannot be parsed is moved aside (never deleted) and Dually starts with defaults.
/// * A file written by a newer Dually is backed up before this version first overwrites it.
public final class SettingsStore: @unchecked Sendable {
    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("settings.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Dually", isDirectory: true)
    }

    /// Where version 0.1 development builds kept their settings, before the app was renamed from
    /// Mezzo to Dually. Only ever read, by `importLegacySettings`.
    public static func legacyDirectory() -> URL {
        defaultDirectory().deletingLastPathComponent().appendingPathComponent("Mezzo", isDirectory: true)
    }

    public enum LegacyImport: Equatable, Sendable {
        case nothingToImport
        case imported
        case failed(String)
    }

    /// Copies `settings.json` from the folder the app used under its earlier name, once: only when
    /// this folder has no settings yet and the old one has. The old folder is never changed or
    /// deleted, so the user's data survives whatever happens here. A copied file that turns out to be
    /// unreadable is handled by `load()` like any other (moved aside, defaults used).
    public func importLegacySettings(from legacy: URL) -> LegacyImport {
        let fm = FileManager.default
        let source = legacy.appendingPathComponent("settings.json")
        guard legacy.standardizedFileURL != directory.standardizedFileURL,
              !fm.fileExists(atPath: fileURL.path), fm.fileExists(atPath: source.path) else { return .nothingToImport }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(at: source, to: fileURL)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return .imported
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public struct LoadResult {
        public var settings: DuallySettings
        public var notice: String?
    }

    public func load() -> LoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return LoadResult(settings: DuallySettings(), notice: nil) }
        do {
            let data = try Data(contentsOf: fileURL)
            let migrated = try Self.migrate(data)
            var settings = try JSONDecoder().decode(DuallySettings.self, from: migrated.data)
            var notice: String?
            if migrated.fromVersion > DuallySettings.currentSchemaVersion {
                let backup = directory.appendingPathComponent("settings.v\(migrated.fromVersion).backup.json")
                if !fm.fileExists(atPath: backup.path) { try? fm.copyItem(at: fileURL, to: backup) }
                notice = "Settings were written by a newer version of Dually. A copy was kept at \(backup.lastPathComponent)."
            }
            settings.schemaVersion = DuallySettings.currentSchemaVersion
            return LoadResult(settings: settings, notice: notice)
        } catch {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let aside = directory.appendingPathComponent("settings.corrupt-\(stamp).json")
            try? fm.moveItem(at: fileURL, to: aside)
            return LoadResult(settings: DuallySettings(),
                              notice: "Settings could not be read and were reset. The old file was kept as \(aside.lastPathComponent).")
        }
    }

    public func save(_ settings: DuallySettings) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var s = settings
        s.mix = s.mix.compacted()
        s.profiles = s.profiles.map { var p = $0; p.mix = p.mix.compacted(); return p }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(s)
        try data.write(to: fileURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Upgrades older JSON layouts to the current schema. Each step transforms the raw JSON object,
    /// so old fields can be renamed or restructured before decoding.
    static func migrate(_ data: Data) throws -> (data: Data, fromVersion: Int) {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let version = object["schemaVersion"] as? Int ?? 1
        var v = version
        while v < DuallySettings.currentSchemaVersion {
            switch v {
            // case 1: object = migrateV1toV2(object)
            default: break
            }
            v += 1
        }
        object["schemaVersion"] = max(version, DuallySettings.currentSchemaVersion)
        return (try JSONSerialization.data(withJSONObject: object), version)
    }
}

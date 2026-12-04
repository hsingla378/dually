import Foundation
import DuallyDSP

/// A named EQ curve. Built-in presets ship with Dually; user presets live in the settings file and
/// can be exported/imported as JSON or as Equalizer APO / AutoEQ "ParametricEQ.txt" text.
public struct EQPreset: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var mode: EQMode
    public var preampDB: Float
    public var bands: [EQBand]

    public init(id: String = UUID().uuidString, name: String, mode: EQMode, preampDB: Float = 0, bands: [EQBand]) {
        self.id = id
        self.name = name
        self.mode = mode
        self.preampDB = preampDB
        self.bands = bands
    }

    public var isBuiltIn: Bool { id.hasPrefix("builtin.") }

    /// Applies the preset to an EQ, enabling it.
    public func applied(to eq: EQSettings) -> EQSettings {
        var e = eq
        e.enabled = true
        e.mode = mode
        e.preampDB = EQBand.clamp(preampDB, EQSettings.preampRange, otherwise: 0)
        e.bands = Array(bands.prefix(EQSettings.maxParametricBands))
        e.presetID = id
        return e
    }
}

extension EQPreset {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        name = c.value(.name, "Imported")
        mode = c.value(.mode, .parametric)
        preampDB = EQBand.clamp(c.value(.preampDB, 0), EQSettings.preampRange, otherwise: 0)
        bands = Array(c.value(.bands, [EQBand]()).prefix(EQSettings.maxParametricBands))
    }
}

public enum EQPresets {
    /// Built-in 10-band curves (31 Hz ... 16 kHz). The preamp is set so the loudest boost does not
    /// push full-scale material into the limiter: preamp = -max(boost) / 2 when boosting.
    public static let builtIn: [EQPreset] = [
        graphic("flat", "Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        graphic("bass-boost", "Bass Boost", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        graphic("bass-reducer", "Bass Reducer", [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        graphic("treble-boost", "Treble Boost", [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
        graphic("treble-reducer", "Treble Reducer", [0, 0, 0, 0, 0, 0, -2, -4, -5, -6]),
        graphic("voice-clarity", "Voice Clarity", [-6, -4, -2, 0, 1, 2, 3, 3, 1, 0]),
        graphic("podcast", "Podcast", [-4, -2, 0, 1, 2, 2, 2, 1, 0, -1]),
        graphic("loudness", "Loudness", [5, 4, 2, 0, -1, -1, 0, 2, 4, 4]),
        graphic("small-speakers", "Small Speakers", [-6, -3, 2, 3, 1, 0, 0, 1, 2, 1]),
        graphic("acoustic", "Acoustic", [4, 4, 3, 1, 1, 1, 2, 3, 3, 2]),
        graphic("classical", "Classical", [4, 3, 2, 1, -1, -1, 0, 2, 3, 3]),
        graphic("electronic", "Electronic", [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
        graphic("hip-hop", "Hip-Hop", [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        graphic("jazz", "Jazz", [3, 2, 1, 2, -2, -2, 0, 1, 2, 3]),
        graphic("pop", "Pop", [-1, -1, 0, 2, 4, 4, 2, 0, -1, -1]),
        graphic("rock", "Rock", [5, 4, 3, 1, -1, -1, 1, 2, 3, 4]),
        graphic("late-night", "Late Night", [-4, -3, -1, 0, 1, 2, 2, 1, 0, -1]),
    ]

    private static func graphic(_ id: String, _ name: String, _ gains: [Float]) -> EQPreset {
        let maxBoost = gains.max() ?? 0
        let preamp: Float = maxBoost > 0 ? -(maxBoost / 2).rounded() : 0
        return EQPreset(id: "builtin." + id, name: name, mode: .graphic, preampDB: preamp, bands: EQSettings.graphic(gains))
    }

    // MARK: - JSON

    public struct File: Codable {
        public static let formatName = "dually-eq-presets"
        /// Files exported before the app was renamed from Mezzo. Same layout, still imported.
        public static let legacyFormatNames: Set<String> = ["mezzo-eq-presets"]
        public var format = formatName
        public var version = 1
        public var presets: [EQPreset]
        public init(presets: [EQPreset]) { self.presets = presets }
    }

    public static func exportJSON(_ presets: [EQPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(presets: presets))
    }

    public enum ImportError: Error, Equatable, CustomStringConvertible {
        case unrecognisedFormat
        case noFilters
        case tooManyFilters(Int)

        public var description: String {
            switch self {
            case .unrecognisedFormat: "The file is not a Dually preset file or Equalizer APO / AutoEQ parametric EQ text."
            case .noFilters: "The file contains no enabled filters."
            case .tooManyFilters(let n): "The file has \(n) filters; Dually supports up to \(EQSettings.maxParametricBands)."
            }
        }
    }

    /// Imports presets from Dually JSON or from Equalizer APO / AutoEQ parametric text.
    /// Imported presets get fresh IDs so they never collide with built-ins or each other.
    public static func importPresets(_ data: Data, suggestedName: String) throws -> [EQPreset] {
        if let file = try? JSONDecoder().decode(File.self, from: data), File.formatName == file.format || File.legacyFormatNames.contains(file.format) {
            return file.presets.map { p in
                var p = p
                p.id = UUID().uuidString
                p.bands = Array(p.bands.prefix(EQSettings.maxParametricBands))
                return p
            }
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.unrecognisedFormat
        }
        return [try parseParametricText(text, name: suggestedName)]
    }

    /// Parses the Equalizer APO configuration subset that AutoEQ publishes, e.g.
    ///
    ///     Preamp: -6.2 dB
    ///     Filter 1: ON LSC Fc 105 Hz Gain 2.1 dB Q 0.70
    ///     Filter 2: ON PK Fc 210 Hz Gain -3.5 dB Q 1.20
    ///
    /// Supported filter codes: PK/PEQ, LS/LSC/LSQ, HS/HSC/HSQ, LP/LPQ, HP/HPQ, NO, BP.
    /// Disabled ("OFF") filters are skipped. Unknown lines are ignored.
    public static func parseParametricText(_ text: String, name: String) throws -> EQPreset {
        var preamp: Float = 0
        var bands: [EQBand] = []
        var sawRecognisedLine = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let head = tokens.first?.lowercased() else { continue }
            if head == "preamp:" {
                if tokens.count > 1, let v = Float(tokens[1]) { preamp = EQBand.clamp(v, EQSettings.preampRange, otherwise: 0); sawRecognisedLine = true }
                continue
            }
            guard head == "filter" || head.hasPrefix("filter") else { continue }
            sawRecognisedLine = true
            // Find ON/OFF then the type code.
            guard let onIndex = tokens.firstIndex(where: { $0.uppercased() == "ON" || $0.uppercased() == "OFF" }) else { continue }
            if tokens[onIndex].uppercased() == "OFF" { continue }
            guard onIndex + 1 < tokens.count, let type = filterType(tokens[onIndex + 1]) else { continue }
            func number(after key: String) -> Float? {
                guard let i = tokens.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }), i + 1 < tokens.count else { return nil }
                return Float(tokens[i + 1])
            }
            guard let fc = number(after: "Fc"), fc > 0 else { continue }
            let gain = number(after: "Gain") ?? 0
            // Equalizer APO's default Q for shelves without Q is 0.707; bells without Q use 1.
            let q = number(after: "Q") ?? (type == .lowShelf || type == .highShelf ? 0.707 : 1)
            bands.append(EQBand(type: type, frequency: fc, gainDB: gain, q: q))
        }
        guard sawRecognisedLine else { throw ImportError.unrecognisedFormat }
        guard !bands.isEmpty else { throw ImportError.noFilters }
        guard bands.count <= EQSettings.maxParametricBands else { throw ImportError.tooManyFilters(bands.count) }
        return EQPreset(name: name, mode: .parametric, preampDB: preamp, bands: bands)
    }

    private static func filterType(_ code: String) -> FilterType? {
        switch code.uppercased() {
        case "PK", "PEQ", "MODAL": .peak
        case "LS", "LSC", "LSQ": .lowShelf
        case "HS", "HSC", "HSQ": .highShelf
        case "LP", "LPQ": .lowPass
        case "HP", "HPQ": .highPass
        case "NO": .notch
        case "BP": .bandPass
        default: nil
        }
    }

    /// Exports a preset as Equalizer APO parametric text (readable by AutoEQ-compatible tools).
    public static func exportParametricText(_ preset: EQPreset) -> String {
        var lines = ["# \(preset.name) (exported from Dually)", String(format: "Preamp: %.1f dB", preset.preampDB)]
        for (i, b) in preset.bands.enumerated() {
            let code: String = switch b.type {
            case .peak: "PK"
            case .lowShelf: "LSC"
            case .highShelf: "HSC"
            case .lowPass: "LPQ"
            case .highPass: "HPQ"
            case .notch: "NO"
            case .bandPass: "BP"
            }
            lines.append(String(format: "Filter %d: %@ %@ Fc %.0f Hz Gain %.1f dB Q %.2f",
                                i + 1, b.enabled ? "ON" : "OFF", code, b.frequency, b.gainDB, b.q))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

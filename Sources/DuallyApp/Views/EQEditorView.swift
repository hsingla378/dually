import AppKit
import DuallyCore
import DuallyDSP
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model access per target

extension AppModel {
    func eq(for target: EQTarget) -> EQSettings {
        switch target {
        case .system: settings.mix.system.eq
        case .device(let uid): settings.mix.devices[uid]?.eq ?? EQSettings()
        case .app(let key): settings.mix.settings(for: key).eq
        }
    }

    func updateEQ(_ target: EQTarget, _ change: (inout EQSettings) -> Void) {
        update { s in
            switch target {
            case .system: change(&s.mix.system.eq)
            case .device(let uid):
                var d = s.mix.devices[uid] ?? DeviceSettings()
                change(&d.eq)
                s.mix.devices[uid] = d
            case .app(let key):
                var a = s.mix.settings(for: key)
                change(&a.eq)
                s.mix.apps[key] = a
            }
        }
    }

    /// Output devices have no effects section (EQ, volume, balance and mono only).
    func effects(for target: EQTarget) -> EffectsSettings? {
        switch target {
        case .system: settings.mix.system.effects
        case .device: nil
        case .app(let key): settings.mix.settings(for: key).effects
        }
    }

    func updateEffects(_ target: EQTarget, _ change: (inout EffectsSettings) -> Void) {
        update { s in
            switch target {
            case .system: change(&s.mix.system.effects)
            case .device: break
            case .app(let key):
                var a = s.mix.settings(for: key)
                change(&a.effects)
                s.mix.apps[key] = a
            }
        }
    }

    func title(for target: EQTarget) -> String {
        switch target {
        case .system: "All apps (system-wide)"
        case .device(let uid): deviceName(uid)
        case .app(let key): snapshot.apps.first { $0.key == key }?.name ?? AppIcons.displayName(for: key)
        }
    }

    /// Targets offered in the picker: system, connected outputs (plus configured ones), and apps
    /// that are running or have settings.
    var eqTargets: (devices: [String], apps: [AppKey]) {
        var deviceUIDs = outputDevices.map(\.uid)
        for uid in settings.mix.devices.keys where !deviceUIDs.contains(uid) { deviceUIDs.append(uid) }
        var apps = Set(settings.mix.apps.keys)
        for app in snapshot.apps where !app.isSelf && app.isOutputActive { apps.insert(app.key) }
        let sortedApps = apps.sorted { title(for: .app($0)).localizedCaseInsensitiveCompare(title(for: .app($1))) == .orderedAscending }
        return (deviceUIDs, sortedApps)
    }
}

/// Frequency response of an EQ (sum of every audible band plus the preamp), for drawing.
enum EQResponse {
    static let sampleRate = 48_000.0

    static func decibels(_ eq: EQSettings, at frequency: Double) -> Double {
        var total = Double(eq.preampDB)
        for band in eq.bands where band.isAudible {
            let c = BiquadCoefficients.design(type: band.type, frequency: Double(band.frequency), gainDB: Double(band.gainDB),
                                              q: Double(band.q), sampleRate: sampleRate)
            total += c.magnitudeDB(at: frequency, sampleRate: sampleRate)
        }
        return total
    }

    /// Log-spaced frequencies from 20 Hz to 20 kHz.
    static func frequencies(count: Int) -> [Double] {
        (0..<count).map { 20 * pow(1000, Double($0) / Double(count - 1)) }
    }
}

// MARK: - Editor

struct EQEditorView: View {
    @Environment(AppModel.self) private var model
    var target: EQTarget
    @State private var savingPreset = false
    @State private var presetName = ""
    @State private var importError: String?

    var body: some View {
        let eq = model.eq(for: target)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Toggle("Equalizer", isOn: Binding(get: { eq.enabled }, set: { v in model.updateEQ(target) { $0.enabled = v } }))
                    .toggleStyle(.switch)
                Picker("Mode", selection: Binding(get: { eq.mode }, set: { setMode($0) })) {
                    Text("Graphic").tag(EQMode.graphic)
                    Text("Parametric").tag(EQMode.parametric)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                presetMenu(eq)
            }

            ResponseCurve(eq: eq)
                .frame(height: 140)
                .opacity(eq.enabled ? 1 : 0.4)

            HStack {
                Text("Preamp").frame(width: 70, alignment: .leading)
                Slider(value: Binding(get: { Double(eq.preampDB) }, set: { v in
                    model.updateEQ(target) { $0.preampDB = Float((v * 2).rounded() / 2); $0.presetID = nil }
                }), in: -24...12)
                .accessibilityLabel("Preamp")
                .accessibilityValue(String(format: "%.1f decibels", eq.preampDB))
                Text(String(format: "%+.1f dB", eq.preampDB)).font(.callout.monospacedDigit()).frame(width: 64, alignment: .trailing)
            }
            .disabled(!eq.enabled)

            Group {
                if eq.mode == .graphic { graphicBands(eq) } else { parametricBands(eq) }
            }
            .disabled(!eq.enabled)

            if let effects = model.effects(for: target) {
                Divider()
                effectsSection(effects)
            }
        }
        .alert("Save Preset", isPresented: $savingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") { savePreset(eq) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't Import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    // MARK: Graphic

    private func graphicBands(_ eq: EQSettings) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(eq.bands.enumerated()), id: \.offset) { index, band in
                VStack(spacing: 6) {
                    Text(String(format: "%+.0f", band.gainDB)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    VerticalSlider(value: Binding(get: { Double(band.gainDB) }, set: { v in
                        model.updateEQ(target) { e in
                            guard index < e.bands.count else { return }
                            e.bands[index].gainDB = Float((v * 2).rounded() / 2)
                            e.presetID = nil
                        }
                    }), range: -12...12, label: "\(frequencyLabel(band.frequency)) hertz")
                    .frame(width: 22, height: 150)
                    Text(frequencyLabel(band.frequency)).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Parametric

    private func parametricBands(_ eq: EQSettings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("On").frame(width: 28)
                Text("Type").frame(width: 110, alignment: .leading)
                Text("Frequency (Hz)").frame(width: 110, alignment: .leading)
                Text("Gain (dB)").frame(width: 80, alignment: .leading)
                Text("Q").frame(width: 60, alignment: .leading)
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(eq.bands.enumerated()), id: \.offset) { index, band in
                HStack {
                    Toggle("", isOn: bandBinding(index, \.enabled, band.enabled)).labelsHidden().frame(width: 28)
                    Picker("Type", selection: bandBinding(index, \.type, band.type)) {
                        ForEach(FilterType.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().frame(width: 110)
                    TextField("Frequency", value: bandBinding(index, \.frequency, band.frequency, clamp: 20...20000), format: .number.precision(.fractionLength(0)))
                        .frame(width: 110)
                    TextField("Gain", value: bandBinding(index, \.gainDB, band.gainDB, clamp: -24...24), format: .number.precision(.fractionLength(1)))
                        .frame(width: 80)
                        .disabled(!band.type.usesGain)
                    TextField("Q", value: bandBinding(index, \.q, band.q, clamp: 0.1...20), format: .number.precision(.fractionLength(2)))
                        .frame(width: 60)
                    Button {
                        model.updateEQ(target) { e in if index < e.bands.count { e.bands.remove(at: index); e.presetID = nil } }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove band \(index + 1)")
                }
                .textFieldStyle(.roundedBorder)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Band \(index + 1)")
            }
            Button {
                model.updateEQ(target) { e in
                    guard e.bands.count < EQSettings.maxParametricBands else { return }
                    e.bands.append(EQBand(type: .peak, frequency: 1000, gainDB: 0, q: 1))
                    e.presetID = nil
                }
            } label: { Label("Add Band", systemImage: "plus") }
            .disabled(eq.bands.count >= EQSettings.maxParametricBands)
            .help("Up to \(EQSettings.maxParametricBands) bands")
        }
    }

    private func bandBinding<T>(_ index: Int, _ path: WritableKeyPath<EQBand, T>, _ current: T) -> Binding<T> {
        Binding(get: { current }, set: { v in
            model.updateEQ(target) { e in
                guard index < e.bands.count else { return }
                e.bands[index][keyPath: path] = v
                e.presetID = nil
            }
        })
    }

    private func bandBinding(_ index: Int, _ path: WritableKeyPath<EQBand, Float>, _ current: Float, clamp: ClosedRange<Float>) -> Binding<Float> {
        Binding(get: { current }, set: { v in
            model.updateEQ(target) { e in
                guard index < e.bands.count, v.isFinite else { return }
                e.bands[index][keyPath: path] = min(max(v, clamp.lowerBound), clamp.upperBound)
                e.presetID = nil
            }
        })
    }

    /// Switching to graphic keeps the sound as close as possible: each graphic band takes the
    /// current curve's level at its centre frequency.
    private func setMode(_ mode: EQMode) {
        model.updateEQ(target) { e in
            guard e.mode != mode else { return }
            if mode == .graphic {
                let flatPreamp = EQSettings(enabled: true, mode: e.mode, preampDB: 0, bands: e.bands)
                let gains = EQSettings.graphicFrequencies.map { f -> Float in
                    let db = Float(EQResponse.decibels(flatPreamp, at: Double(f)))
                    return min(max((db * 2).rounded() / 2, -12), 12)
                }
                e.bands = EQSettings.graphic(gains)
            }
            e.mode = mode
            e.presetID = nil
        }
    }

    // MARK: Presets

    private func presetMenu(_ eq: EQSettings) -> some View {
        let all = EQPresets.builtIn + model.settings.userPresets
        let name = all.first { $0.id == eq.presetID }?.name ?? "Custom"
        return Menu {
            Section("Built-in") {
                ForEach(EQPresets.builtIn) { preset in
                    Button(preset.name) { model.updateEQ(target) { $0 = preset.applied(to: $0) } }
                }
            }
            if !model.settings.userPresets.isEmpty {
                Section("Mine") {
                    ForEach(model.settings.userPresets) { preset in
                        Button(preset.name) { model.updateEQ(target) { $0 = preset.applied(to: $0) } }
                    }
                }
            }
            Divider()
            Button("Save as Preset…") { presetName = ""; savingPreset = true }
            if let user = model.settings.userPresets.first(where: { $0.id == eq.presetID }) {
                Button("Delete “\(user.name)”", role: .destructive) {
                    model.update { $0.userPresets.removeAll { $0.id == user.id } }
                    model.updateEQ(target) { $0.presetID = nil }
                }
            }
            Divider()
            Button("Import Presets…") { importPresets() }
            Button("Export Current Curve (AutoEQ / Equalizer APO)…") { exportCurve(eq, name: name) }
            Button("Export My Presets…") { exportUserPresets() }
                .disabled(model.settings.userPresets.isEmpty)
        } label: {
            Label("Preset: \(name)", systemImage: "slider.horizontal.3")
        }
        .fixedSize()
    }

    private func savePreset(_ eq: EQSettings) {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let preset = EQPreset(name: String(name.prefix(80)), mode: eq.mode, preampDB: eq.preampDB, bands: eq.bands)
        model.update { $0.userPresets.append(preset) }
        model.updateEQ(target) { $0.presetID = preset.id }
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, UTType(filenameExtension: "txt") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Dually preset file, or an AutoEQ / Equalizer APO parametric text file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 1_000_000 else { importError = "The file is larger than 1 MB, which is too big for a preset file."; return }
            let data = try Data(contentsOf: url)
            let presets = try EQPresets.importPresets(data, suggestedName: url.deletingPathExtension().lastPathComponent)
            model.update { $0.userPresets.append(contentsOf: presets) }
            if let first = presets.first { model.updateEQ(target) { $0 = first.applied(to: $0) } }
        } catch let error as EQPresets.ImportError {
            importError = error.description
        } catch {
            importError = error.localizedDescription
        }
    }

    private func exportCurve(_ eq: EQSettings, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name) ParametricEQ.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let preset = EQPreset(name: name, mode: eq.mode, preampDB: eq.preampDB, bands: eq.bands)
        try? EQPresets.exportParametricText(preset).write(to: url, atomically: true, encoding: .utf8)
    }

    private func exportUserPresets() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Dually Presets.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? EQPresets.exportJSON(model.settings.userPresets) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: Effects

    private func effectsSection(_ effects: EffectsSettings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Effects").font(.headline)
            Toggle(isOn: Binding(get: { effects.nightMode }, set: { v in model.updateEffects(target) { $0.nightMode = v } })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Night mode")
                    Text("Compresses loud moments so dialogue and explosions sit closer together.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(get: { effects.loudnessNormalization }, set: { v in model.updateEffects(target) { $0.loudnessNormalization = v } })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Even out loudness")
                    Text("Slowly raises quiet material and lowers loud material towards a common level.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Stereo width").frame(width: 100, alignment: .leading)
                Slider(value: Binding(get: { Double(effects.stereoWidth) }, set: { v in
                    let snapped = abs(v - 1) < 0.04 ? 1 : v
                    model.updateEffects(target) { $0.stereoWidth = Float(snapped) }
                }), in: 0...2) {
                    Text("Stereo width")
                } minimumValueLabel: {
                    Text("Mono").font(.caption)
                } maximumValueLabel: {
                    Text("Wide").font(.caption)
                }
                .accessibilityValue("\(Int(effects.stereoWidth * 100)) percent")
            }
        }
    }

    private func frequencyLabel(_ f: Float) -> String {
        f >= 1000 ? (f.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(f / 1000))k" : String(format: "%.1fk", f / 1000)) : "\(Int(f))"
    }
}

// MARK: - Response curve

struct ResponseCurve: View {
    var eq: EQSettings
    private let range: ClosedRange<Double> = -15...15

    var body: some View {
        Canvas { context, size in
            func x(_ f: Double) -> CGFloat { CGFloat(log10(f / 20) / 3) * size.width }
            func y(_ db: Double) -> CGFloat {
                let clamped = min(max(db, range.lowerBound), range.upperBound)
                return CGFloat((range.upperBound - clamped) / (range.upperBound - range.lowerBound)) * size.height
            }
            // Grid
            var grid = Path()
            for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                grid.move(to: CGPoint(x: x(f), y: 0)); grid.addLine(to: CGPoint(x: x(f), y: size.height))
            }
            for db in [-12.0, -6, 6, 12] {
                grid.move(to: CGPoint(x: 0, y: y(db))); grid.addLine(to: CGPoint(x: size.width, y: y(db)))
            }
            context.stroke(grid, with: .color(.secondary.opacity(0.18)), lineWidth: 0.5)
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: y(0))); zero.addLine(to: CGPoint(x: size.width, y: y(0)))
            context.stroke(zero, with: .color(.secondary.opacity(0.45)), lineWidth: 0.8)
            for (f, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
                context.draw(Text(label).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: x(f) + 2, y: size.height - 6), anchor: .leading)
            }
            for db in [-12.0, 12] {
                context.draw(Text("\(Int(db))").font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 3, y: y(db)), anchor: .leading)
            }
            // Curve
            let freqs = EQResponse.frequencies(count: 160)
            var curve = Path()
            for (i, f) in freqs.enumerated() {
                let p = CGPoint(x: x(f), y: y(EQResponse.decibels(eq, at: f)))
                if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            }
            context.stroke(curve, with: .color(.accentColor), lineWidth: 2)
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel("Frequency response")
        .accessibilityValue(eq.enabled ? "Equalizer on, preamp \(String(format: "%.1f", eq.preampDB)) decibels" : "Equalizer off")
    }
}

// MARK: - Vertical slider

/// A vertical slider for graphic EQ bands. Drag to set, double-click to reset to 0, and arrow keys
/// or VoiceOver increment / decrement in 0.5 dB steps.
struct VerticalSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var label: String
    var step: Double = 0.5

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let zeroFraction = (0 - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack {
                Capsule().fill(.quaternary).frame(width: 4)
                // Fill from 0 dB to the value.
                let top = height * (1 - max(fraction, zeroFraction))
                let bottom = height * (1 - min(fraction, zeroFraction))
                Capsule().fill(Color.accentColor.opacity(0.8))
                    .frame(width: 4, height: max(bottom - top, 0))
                    .position(x: geo.size.width / 2, y: (top + bottom) / 2)
                Circle()
                    .fill(.background)
                    .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 0.5))
                    .shadow(radius: 1, y: 0.5)
                    .frame(width: 16, height: 16)
                    .position(x: geo.size.width / 2, y: height * (1 - fraction))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = 1 - min(max(g.location.y / height, 0), 1)
                value = range.lowerBound + f * (range.upperBound - range.lowerBound)
            })
            .onTapGesture(count: 2) { value = 0 }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%+.1f decibels", value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
        .focusable()
        .onKeyPress(.upArrow) { value = min(value + step, range.upperBound); return .handled }
        .onKeyPress(.downArrow) { value = max(value - step, range.lowerBound); return .handled }
    }
}

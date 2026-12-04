import AppKit
import DuallyAudio
import DuallyCore
import SwiftUI

// MARK: - App icons and names

/// Icons and names for app keys, including apps that are not running (pinned or remembered).
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for key: AppKey, bundlePath: String?) -> NSImage {
        let path = bundlePath ?? appURL(for: key)?.path
        let cacheKey = path ?? key.rawValue
        if let hit = cache[cacheKey] { return hit }
        let image: NSImage
        if let path {
            image = NSWorkspace.shared.icon(forFile: path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        image.size = NSSize(width: 32, height: 32)
        cache[cacheKey] = image
        return image
    }

    static func displayName(for key: AppKey) -> String {
        if key.rawValue.hasPrefix("exe:") {
            return URL(fileURLWithPath: String(key.rawValue.dropFirst(4))).lastPathComponent
        }
        if let known = AppIdentityResolver.knownNames[key.rawValue] { return known }
        if let url = appURL(for: key) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return key.rawValue
    }

    private static func appURL(for key: AppKey) -> URL? {
        guard !key.rawValue.hasPrefix("exe:") else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: key.rawValue)
    }
}

// MARK: - Volume slider

/// A volume slider using `VolumeTaper`: 0...100% over the first three quarters, boost to 400%
/// over the last quarter, with a tick at 100%.
struct VolumeSlider: View {
    @Binding var gain: Float
    var label: String
    var maxGain: Float = AppSettings.maxVolume
    var disabled = false

    var body: some View {
        let position = Binding<Double>(
            get: { VolumeTaper.position(forGain: gain) },
            set: { gain = min(VolumeTaper.gain(forPosition: $0), maxGain) })
        Slider(value: position, in: 0...(maxGain >= AppSettings.maxVolume ? 1 : VolumeTaper.position(forGain: maxGain)))
            .controlSize(.small)
            .disabled(disabled)
            .background(alignment: .bottomLeading) {
                if maxGain > 1 {
                    GeometryReader { geo in
                        // The track is inset by roughly half a knob on each side.
                        let inset: CGFloat = 8
                        let x = inset + (geo.size.width - inset * 2) * VolumeTaper.unityPosition
                        Rectangle()
                            .fill(.secondary.opacity(0.6))
                            .frame(width: 1, height: 4)
                            .offset(x: x, y: geo.size.height - 2)
                    }
                    .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(label)
            .accessibilityValue("\(VolumeTaper.percent(forGain: gain)) percent")
    }
}

struct PercentLabel: View {
    var gain: Float
    var muted = false
    var body: some View {
        Text(muted ? "Muted" : "\(VolumeTaper.percent(forGain: gain))%")
            .font(.caption.monospacedDigit())
            .foregroundStyle(gain > 1 && !muted ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .frame(width: 42, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

// MARK: - Meter

/// Output level: RMS bar with a peak tick, on a -60...0 dBFS scale. Turns orange while the
/// limiter is working.
struct MeterBar: View {
    var level: AppLevel?

    var body: some View {
        GeometryReader { geo in
            let rms = fraction(level?.rms)
            let peak = fraction(level?.peak)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(level?.limiting == true ? AnyShapeStyle(.orange) : AnyShapeStyle(.green.opacity(0.85)))
                    .frame(width: max(0, geo.size.width * rms))
                if peak > 0.01 {
                    Rectangle()
                        .fill(.primary.opacity(0.5))
                        .frame(width: 1.5)
                        .offset(x: geo.size.width * peak - 1)
                }
            }
        }
        .frame(height: 3)
        .animation(.linear(duration: 0.05), value: level)
        .accessibilityHidden(true)
    }

    private func fraction(_ db: Float?) -> CGFloat {
        guard let db, db.isFinite else { return 0 }
        return CGFloat(min(max((db + 60) / 60, 0), 1))
    }
}

// MARK: - Banner

struct BannerView: View {
    var banner: Banner
    var perform: (Banner.Action) -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.body)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(banner.title).font(.callout.weight(.semibold))
                Text(banner.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let action = banner.action {
                    Button(action.label) { perform(action) }
                        .controlSize(.small)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Dismiss")
            .accessibilityLabel("Dismiss \(banner.title)")
        }
        .padding(10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private var icon: String {
        switch banner.kind {
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch banner.kind {
        case .info: .blue
        case .warning: .orange
        case .error: .red
        }
    }
}

// MARK: - Small helpers

struct IconButton: View {
    var systemName: String
    var label: String
    var active = false
    var tint: Color = .accentColor
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 22)
                .foregroundStyle(active ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct SectionHeader: View {
    var title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

extension AntiDuckingMode {
    var title: String {
        switch self {
        case .off: "Off"
        case .duringCalls: "During calls"
        case .always: "Always"
        }
    }

    var explanation: String {
        switch self {
        case .off: "macOS lowers other audio while a call app uses the microphone (the system default)."
        case .duringCalls: "Dually keeps the apps it processes at your volume during calls. Recommended."
        case .always: "Also protects audio when no call was detected. Can cause about 2 seconds of dropouts as a call starts."
        }
    }
}

extension DuckPolicy {
    var title: String {
        switch self {
        case .global: "Use the global setting"
        case .never: "Never lower"
        case .custom(let level): "Lower to \(Int((level * 100).rounded()))%"
        }
    }
}

extension RouteMode {
    var title: String {
        switch self {
        case .followApp: "Where the app plays"
        case .systemDefault: "System output"
        case .preferred: "Preferred device"
        case .multiOutput: "Several devices"
        }
    }
}

extension PipelineStatus {
    var isActive: Bool { if case .active = self { true } else { false } }
}

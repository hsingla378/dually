// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mezzo",
    platforms: [.macOS("14.2")],
    products: [
        .executable(name: "Mezzo", targets: ["MezzoApp"]),
        .executable(name: "mezzo-lab", targets: ["MezzoLab"]),
    ],
    targets: [
        // Tiny C module: lock-free atomics usable from the real-time audio thread
        // without depending on the macOS 15+ Synchronization module.
        .target(name: "CMezzoRT"),
        // Pure DSP: no Core Audio, fully unit-testable with synthetic signals.
        .target(name: "MezzoDSP", dependencies: ["CMezzoRT"]),
        // Pure policy: settings, presets, the pipeline planner, call detection, automation.
        .target(name: "MezzoCore", dependencies: ["MezzoDSP"]),
        // Core Audio: devices, processes, taps, pipelines, the engine.
        .target(name: "MezzoAudio", dependencies: ["CMezzoRT", "MezzoDSP", "MezzoCore"]),
        // The menu bar app (SwiftUI + AppKit).
        .executableTarget(name: "MezzoApp", dependencies: ["MezzoAudio", "MezzoCore", "MezzoDSP"]),
        // Measurement tool used for the proof-of-concept experiments (docs/EXPERIMENTS.md).
        .executableTarget(name: "MezzoLab", dependencies: ["MezzoAudio", "MezzoCore"]),
        .testTarget(name: "MezzoDSPTests", dependencies: ["MezzoDSP"]),
        .testTarget(name: "MezzoCoreTests", dependencies: ["MezzoCore"]),
        .testTarget(name: "MezzoAudioTests", dependencies: ["MezzoAudio"]),
    ]
)

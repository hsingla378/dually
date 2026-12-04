// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dually",
    platforms: [.macOS("14.2")],
    products: [
        .executable(name: "Dually", targets: ["DuallyApp"]),
        .executable(name: "dually-lab", targets: ["DuallyLab"]),
    ],
    targets: [
        // Tiny C module: lock-free atomics usable from the real-time audio thread
        // without depending on the macOS 15+ Synchronization module.
        .target(name: "CDuallyRT"),
        // Pure DSP: no Core Audio, fully unit-testable with synthetic signals.
        .target(name: "DuallyDSP", dependencies: ["CDuallyRT"]),
        // Pure policy: settings, presets, the pipeline planner, call detection, automation.
        .target(name: "DuallyCore", dependencies: ["DuallyDSP"]),
        // Core Audio: devices, processes, taps, pipelines, the engine.
        .target(name: "DuallyAudio", dependencies: ["CDuallyRT", "DuallyDSP", "DuallyCore"]),
        // The menu bar app (SwiftUI + AppKit).
        .executableTarget(name: "DuallyApp", dependencies: ["DuallyAudio", "DuallyCore", "DuallyDSP"]),
        // Measurement tool used for the proof-of-concept experiments (docs/EXPERIMENTS.md).
        .executableTarget(name: "DuallyLab", dependencies: ["DuallyAudio", "DuallyCore"]),
        .testTarget(name: "DuallyDSPTests", dependencies: ["DuallyDSP"]),
        .testTarget(name: "DuallyCoreTests", dependencies: ["DuallyCore"]),
        .testTarget(name: "DuallyAudioTests", dependencies: ["DuallyAudio"]),
    ]
)

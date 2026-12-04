# Dually: notes for coding agents

Dually is a native macOS menu bar app (Swift 6, SwiftPM, macOS 14.2+) for per-app volume, routing,
EQ and anti-ducking, built on Core Audio process taps. No driver, no dependencies, no network code.
Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing the engine.

## Layout

| Module | Role | Rules |
|---|---|---|
| `Sources/CDuallyRT` | C11 atomics and the seqlock (`du_seq_write` / `du_seq_read`) shared with the audio thread | Header-only inline functions; keep it free of allocation and locks |
| `Sources/DuallyDSP` | Real-time processing chain: biquads, limiter, compressor, levelling, meters | Runs on the audio IO thread. No allocation, locks, logging, Swift arrays growing, or Objective-C messaging in `process` paths. Parameters arrive through the CDuallyRT seqlock; a torn read keeps the previous block |
| `Sources/DuallyCore` | Settings model, persistence, presets, automation, and the **Planner** | No Core Audio, no AppKit. `Planner.plan` is a pure function of its input: keep it that way, it is what the tests cover |
| `Sources/DuallyAudio` | Engine: devices, processes, taps, aggregates, pipelines, duck exemption | All engine state lives on the engine's serial queue. The engine reconciles the Planner's output against running pipelines; make operations idempotent |
| `Sources/DuallyApp` | AppKit + SwiftUI menu bar app, settings window, hotkeys, safe mode | `AppModel` is `@MainActor`. Closures that run elsewhere are built in `nonisolated static` functions |
| `Sources/DuallyLab` | `dually-lab`, a measurement tool, not shipped | Restricts the engine to its own child processes |
| `Tests/` | Swift Testing suites (108 tests) | DSP is tested with real signals (`SignalTools.swift`) |

## Commands

```bash
scripts/test.sh                      # unit tests (works with the Command Line Tools only)
scripts/build-app.sh [--debug|--universal]   # → .build/app/Dually.app (ad-hoc signed)
scripts/package.sh                   # → dist/ ZIP, DMG, SHA256SUMS
scripts/build-lab.sh                 # → .build/lab/DuallyLab.app
scripts/lab.sh <command> ...         # run a lab command; `scripts/lab.sh` alone prints the commands
.build/debug/Dually --render-ui docs/images   # after `swift build`: UI screenshots, README hero, social preview
```

Lab measurements need a silent loopback device (on the development Mac: "Microsoft Teams Audio",
uid `MSLoopbackDriverDevice_UID`). Never point `tone`, `engine-check`, `perf` or `soak` at the
user's speakers or headphones.

## Invariants

- **Never tap an app that is in a call** for anti-ducking (it breaks echo cancellation), and never
  open a microphone: aggregates switch sub-device inputs off with `kAudioDevicePropertyIOProcStreamUsage`.
- **Don't mute an app until the permission is confirmed.** Probes are non-muting; `renders` is false
  until a probe hears a non-zero sample.
- **No per-pipeline property listeners on real devices.** Core Audio keeps a removed listener block
  alive until its object is destroyed. Device listeners are registered once per device in
  `AudioEngine.refreshDevices`; a pipeline may only listen to its own aggregate.
- **Fail safe.** Taps and aggregates are private, so coreaudiod destroys them when Dually exits.
  Don't make them public or persistent.
- **Clamp everything read from disk or imports** (EQ ranges in `EQBand`/`EQSettings`, file size, band
  counts). Settings files and presets are untrusted input.
- **Undocumented functions are limited to two** (`AudioDeviceDuck`, `responsibility_get_pid_responsible_for_pid`),
  looked up with `dlsym` and optional. Adding another needs a recorded reason in docs/SECURITY.md.
- **Links are untrusted.** `dually://` commands go through `URLCommand.parse` and
  `URLCommandGate.decide` (DuallyCore, tested). Links never unmute the microphone unless the user
  allowed it; keep any new command that weakens a privacy control behind the same kind of gate.
- **The old identity is read-only.** `SettingsStore.legacyDirectory()` (…/Mezzo) and
  `org.mezzo.Mezzo` are only read, to copy settings once and warn if Mezzo runs. Never write or delete there.
- **No network code, no recording.** Audio never leaves the process or touches the disk.
- **No fake UI.** Every visible control works, or it is disabled with an explanation. Meters show
  only real levels.

## Documentation

Docs must describe what the code does now, not plans. When behaviour changes, update the matching
docs in the same change: [FEATURES.md](docs/FEATURES.md) (status matrix),
[KNOWN_LIMITATIONS.md](docs/KNOWN_LIMITATIONS.md), [TESTING.md](docs/TESTING.md), and
`CHANGELOG.md`. Never mark a manual check or scenario as passed without having run it.

## Safety

- Don't run `tccutil reset`, change security settings, install drivers, or use `sudo`.
- Signing: builds are ad-hoc signed. Don't call them signed or notarized.
- Don't publish, push or create releases without the maintainer's approval.

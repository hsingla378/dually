# Mezzo: notes for coding agents

Mezzo is a native macOS menu bar app (Swift 6, SwiftPM, macOS 14.2+) for per-app volume, routing,
EQ and anti-ducking, built on Core Audio process taps. No driver, no dependencies, no network code.
Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing the engine.

## Layout

| Module | Role | Rules |
|---|---|---|
| `Sources/CMezzoRT` | C11 atomics and the seqlock (`mz_seq_write` / `mz_seq_read`) shared with the audio thread | Header-only inline functions; keep it free of allocation and locks |
| `Sources/MezzoDSP` | Real-time processing chain: biquads, limiter, compressor, levelling, meters | Runs on the audio IO thread. No allocation, locks, logging, Swift arrays growing, or Objective-C messaging in `process` paths. Parameters arrive through the CMezzoRT seqlock; a torn read keeps the previous block |
| `Sources/MezzoCore` | Settings model, persistence, presets, automation, and the **Planner** | No Core Audio, no AppKit. `Planner.plan` is a pure function of its input: keep it that way, it is what the tests cover |
| `Sources/MezzoAudio` | Engine: devices, processes, taps, aggregates, pipelines, duck exemption | All engine state lives on the engine's serial queue. The engine reconciles the Planner's output against running pipelines; make operations idempotent |
| `Sources/MezzoApp` | AppKit + SwiftUI menu bar app, settings window, hotkeys, safe mode | `AppModel` is `@MainActor`. Closures that run elsewhere are built in `nonisolated static` functions |
| `Sources/MezzoLab` | `mezzo-lab`, a measurement tool, not shipped | Restricts the engine to its own child processes |
| `Tests/` | Swift Testing suites (93 tests) | DSP is tested with real signals (`SignalTools.swift`) |

## Commands

```bash
scripts/test.sh                      # unit tests (works with the Command Line Tools only)
scripts/build-app.sh [--debug|--universal]   # → .build/app/Mezzo.app (ad-hoc signed)
scripts/package.sh                   # → dist/ ZIP, DMG, SHA256SUMS
scripts/build-lab.sh                 # → .build/lab/MezzoLab.app
scripts/lab.sh <command> ...         # run a lab command; `scripts/lab.sh` alone prints the commands
.build/app/Mezzo.app/Contents/MacOS/Mezzo --render-ui <dir>   # debug build: PNGs of the UI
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
- **Fail safe.** Taps and aggregates are private, so coreaudiod destroys them when Mezzo exits.
  Don't make them public or persistent.
- **Clamp everything read from disk or imports** (EQ ranges in `EQBand`/`EQSettings`, file size, band
  counts). Settings files and presets are untrusted input.
- **Undocumented functions are limited to two** (`AudioDeviceDuck`, `responsibility_get_pid_responsible_for_pid`),
  looked up with `dlsym` and optional. Adding another needs a recorded reason in docs/SECURITY.md.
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

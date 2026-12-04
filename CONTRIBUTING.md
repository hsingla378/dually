# Contributing to Dually

Thanks for helping. Bug reports with a diagnostics report (Settings → Diagnostics → Copy Report)
are the most useful contribution of all.

## Build and test

Requirements: macOS 14.2 or later (development and testing so far on macOS 26.6), Swift 6
(Xcode 16+ or just the Command Line Tools).

```bash
./scripts/test.sh                 # unit tests (DSP, planner, settings, presets, output mapping)
scripts/build-app.sh              # .build/app/Dually.app, ad-hoc signed
open .build/app/Dually.app
```

`scripts/build-app.sh --debug` builds faster for UI work. `.build/debug/Dually --render-ui <folder>`
(debug builds only) renders every screen with sample data to PNGs, without touching audio or your
settings. `.build/debug/Dually --render-ui docs/images` refreshes the README screenshots, the hero
images and the GitHub social preview.

## Where things live

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). In short:

| Module | What | Rules |
|---|---|---|
| `CDuallyRT` | C atomics for the audio thread | no allocation, no locks |
| `DuallyDSP` | filters, limiter, dynamics, meters | pure, testable with synthetic signals |
| `DuallyCore` | settings, presets, the pipeline planner, automation | pure policy, no Core Audio |
| `DuallyAudio` | devices, processes, taps, pipelines, the engine | the only module that talks to Core Audio |
| `DuallyApp` | menu bar app | UI and wiring only |
| `DuallyLab` | measurement tool | experiments; never ships |

## Rules for changes

- **Real-time code** (`pipelineIOProc` and everything it calls) must not allocate, lock, log, call
  Objective-C or Swift runtime functions that may allocate, or block. Use the preallocated buffers
  and the `CDuallyRT` atomics.
- **Policy goes in `DuallyCore`** with unit tests. The engine should only carry out a plan.
- **Never touch the user's real apps in experiments.** The lab drives the engine against its own
  child processes on a silent loopback device. Follow `docs/EXPERIMENTS.md`.
- **Measure, don't guess.** Performance or latency claims need a measurement and how it was taken.
- **No new dependencies** without discussion. No network code.
- **No new undocumented APIs** without discussion; any that are added must be looked up at runtime
  with a fallback.
- Every visible control must work. If something can't be done on a macOS version, disable it and
  say why.

## Pull requests

Keep each pull request to one change, explain the why in the description, and include tests for
policy and DSP changes. For audio-path changes, also include what you measured or listened to and on
which hardware.

# Architecture

Dually is one menu bar app. It is a Swift package with no third-party dependencies and no audio
driver, helper tool or kernel extension. Everything runs in the user's own process.

## Modules

| Module | Lines | What it owns | Depends on |
|---|---:|---|---|
| `CDuallyRT` | ~140 | C11 atomics and the parameter struct shared with the audio thread | (none) |
| `DuallyDSP` | ~750 | Real-time processing chain: biquad EQ, stereo tools, compressor, loudness AGC, look-ahead limiter, meters | CDuallyRT |
| `DuallyCore` | ~1,400 | Settings model and storage (including the one-time copy from Mezzo), the **Planner** (all policy), call detection, EQ presets and AutoEQ parsing, automation rules, volume taper, `dually://` link parsing and the microphone gate | DuallyDSP |
| `DuallyAudio` | ~1,940 | Core Audio: process and device discovery, process taps, private aggregates, IOProcs, duck exemption, the **AudioEngine** control plane | DuallyCore, DuallyDSP |
| `DuallyApp` | ~3,630 | AppKit and SwiftUI: menu bar item, panel, settings window, onboarding, hotkeys, URL scheme, profiles and automation, safe mode | all of the above |
| `DuallyLab` | ~860 | `dually-lab`, a command-line test rig that drives the real engine against its own child processes (never the user's apps) | DuallyAudio, DuallyCore |

The split follows one rule: **everything that decides belongs to `DuallyCore` and is pure; everything
that touches Core Audio belongs to `DuallyAudio` and decides nothing.** The Planner can therefore be
unit-tested without audio hardware, and the engine stays a thin layer that makes Core Audio match
the plan.

## Data flow

```
 User (panel, settings, hotkey, dually:// link, automation rule)
   │
   ▼
 AppModel  (@MainActor, @Observable)  ──── saves ───▶ settings.json (atomic, 0600, debounced)
   │  engine.update(settings:)
   ▼
 AudioEngine  (one serial queue owns all Core Audio state)
   │  ◀── HAL property listeners: process list, process running/devices, device list,
   │      default devices, sample rate, coreaudiod restart
   │
   ├─▶ currentActivities()      group processes into apps (responsible PID → outermost .app)
   ├─▶ CallDetector.evaluate()  which apps are in a call (mic in use, not ignored)
   ├─▶ Planner.plan()           which apps need a pipeline, to which devices, with which parameters
   └─▶ apply(plans)             build / update / replace / destroy AppPipelines
            │
            ▼
       AppPipeline (one per processed app)
         private process tap (mutedWhenTapped) ─▶ private aggregate (clocked by the output)
            ─▶ IOProc (C callback) ─▶ ProcessingChain ─▶ the app's output device(s)
            │
            └─ meters (atomics) ─▶ AppModel at 20 Hz while the panel is open
   │
   └─▶ EngineSnapshot (immutable value) ─▶ AppModel on the main queue ─▶ SwiftUI
```

### Reconcile, not commands

The engine never runs commands like "set Spotify to 40 %". Every change (a setting, a process
starting, a device disappearing, a call ending) schedules one **reconcile**:

1. Read the current processes and group them into apps.
2. Work out the call state.
3. Ask the Planner for the full list of pipelines that *should* exist.
4. Diff that list against the pipelines that *do* exist, and change only the difference.

A pipeline whose plan only changed its parameters (volume, EQ) is updated in place without touching
Core Audio. A pipeline whose devices or processes changed is replaced: the new one is built first,
then the old one fades out over 80 ms, so the app is never heard unprocessed in between.

Reconciling is idempotent: running it twice in a row changes nothing. That makes recovery simple.
After sleep, a coreaudiod restart, a device change or an emergency reset, the engine throws away
what it has and reconciles again.

## Threading

| Thread | What runs there | Rules |
|---|---|---|
| Main | AppKit, SwiftUI, `AppModel`, hotkeys, URL handling | `@MainActor`. Never calls Core Audio directly |
| Engine queue (serial) | Every Core Audio call, listener callbacks, reconcile, watchdog and hold timers | All mutable engine state is confined here. Public engine methods hop onto it |
| Save queue (serial) | Writing `settings.json` | Receives an immutable copy of the settings |
| Core Audio IO threads (one per pipeline) | `ProcessingChain.process` | Real-time: no allocation, locks, logging, Objective-C or Swift reference counting |

How state crosses the boundaries:

- **UI → engine:** `DuallySettings` is a value type. The model hands the engine a copy.
- **Engine → UI:** an immutable `EngineSnapshot`, delivered on the main queue.
- **Engine → audio thread:** a parameter block published through a seqlock. The audio thread
  detects a torn read and keeps the previous block for that buffer, so it never waits.
- **Audio thread → UI:** meters (RMS, peak, limiter reduction) as relaxed atomics. The UI polls them
  at 20 Hz only while the panel is visible.

The IOProc is a plain C function pointer whose context is an `Unmanaged` pointer. The context is
allocated before IO starts and freed only after `AudioDeviceStop` has returned, which Core Audio
guarantees is after the last callback. So the audio thread never touches Swift reference counting.

Swift 6 strict concurrency is on. One lesson from building it: a closure written inside a
`@MainActor` type is main-actor isolated even if it never touches the actor. Swift 6 checks that at
run time, so running such a closure on another queue crashes. `AppModel` therefore builds its save
work item in a `nonisolated static` function.

## The Planner

`Planner.plan(_:)` is a pure function:

```
PlannerInput  { apps, output devices, default output, settings, call state, permission }
     ▼
PlannerOutput { pipelines: [PipelinePlan], skipped: [SkippedApp] }
```

An app gets a pipeline only if it is playing (or within the 30-second hold window) **and** at least
one of these applies:

- its own settings are not neutral: volume, mute, EQ, balance, mono or routing (`appSettings`)
- its output device has settings: software volume, EQ, balance or mono (`deviceProcessing`)
- system-wide EQ or effects are on (`systemProcessing`)
- anti-ducking is active: mode `always`, or `duringCalls` while a call is on (`antiDucking`)

An app with nothing to change is never tapped. That keeps CPU at zero when nothing is adjusted, and
it limits the purple "recording" indicator to apps Dually is actually changing.

Apps are always left alone when:

- **They are in a call** (they use the microphone): only their own explicit settings apply, never
  device or system processing or anti-ducking. Re-rendering a call app's audio would interfere with
  its echo cancellation.
- **They play to an aggregate or multi-output device:** an aggregate can't contain another aggregate.
  The app is listed under Diagnostics → Skipped apps with the reason.
- **They are Dually itself.**

While the capture permission has not been confirmed, every plan is a **probe**: a non-muting tap
that only listens. See [AUDIO_ENGINE.md](AUDIO_ENGINE.md#permission-probe).

### Layering

Each app's chain combines three layers. `Planner.compose` does the combining:

| Parameter | App | Device | System | Combined |
|---|---|---|---|---|
| Gain | volume (0–4×) | software volume | (none) | multiplied, then × the duck level during calls |
| EQ | up to 10 bands | up to 10 bands | up to 10 bands | concatenated. Linear filters commute, so order doesn't matter |
| Balance | yes | yes | (none) | the app's value, unless it is centred; then the device's |
| Mono | yes | yes | (none) | either one |
| Night mode, loudness | yes | (none) | yes | on if the app or the system turns it on |
| Stereo width | yes | (none) | yes | the app's value, unless it is neutral; then the system's |
| Limiter | | | | always on, last in the chain |

## Settings and persistence

- `~/Library/Application Support/Dually/settings.json`: one JSON document, with a schema version.
- Writes are debounced (0.5 s), go through a temporary file and a rename (atomic), and leave the
  file readable by the user only (0600) in a folder that is 0700.
- Every field decodes with a default, so a file from an older version loads, and a missing key never
  breaks loading. A file written by a newer Dually is backed up before this version first overwrites it.
- A file that can't be parsed is moved aside as `settings.corrupt-<date>.json`, never deleted.
- `running.marker` holds the number of unclean launches in a row (see Safe mode).

Apps are remembered by a stable key: the bundle identifier of the responsible app, or of the
process itself. That way settings survive app restarts and changing PIDs, and every helper of a
browser shares one entry.

## Safety layers

| Layer | Where | What it protects against |
|---|---|---|
| Private taps and private aggregates | `TapPrimitives` | If Dually crashes, coreaudiod destroys them, and a `mutedWhenTapped` app becomes audible again immediately (measured, Scenario H) |
| Build order | `AppPipeline.init` | A failure at any step destroys the tap. An app is never left muted by a half-built pipeline |
| Watchdog | `AudioEngine.watchdogTick` | An IOProc that stops running for 3 s (4 s grace at start) is torn down and retried with back-off: 2, 4, 8 … up to 60 s |
| Shutdown | `AudioEngine.shutdown` | On quit: releases every app, drops the duck holds and unmutes the microphone, synchronously |
| Emergency reset | ⌃⌥⌘R, menu, `dually://reset` | Releases everything and turns processing off |
| Safe mode | `SafeMode` | Two unclean exits in a row, Shift held at launch, or `--safe-mode` start Dually with processing paused. Settings are not changed |
| Suspend on sleep and on a fast user switch | `AppDelegate` | Everything is released before sleep or when the user's session goes inactive. It is rebuilt 1.5 s after wake, or 0.5 s after the session becomes active again |
| Mute until ready | `ProcessingChain.primeGain` | The saved volume applies from the first sample, so there is no full-volume burst |
| Sanitising | `ProcessingChain.process` | A NaN or Inf sample from a misbehaving app is replaced with 0 before it reaches the filters |

## App layer

- `AppDelegate`: the status item (left click opens the panel, right click opens a menu), the popover,
  the settings and onboarding windows, sleep and wake, SIGTERM and SIGINT, the URL scheme.
- `AppModel`: the one source of truth for the UI. It owns the settings, the latest snapshot, the
  banners, the profiles and their automation, and the hotkey registrations.
- `HotkeyManager`: Carbon `RegisterEventHotKey`. It needs no Accessibility permission. It pauses
  while a shortcut field is recording.
- `SafeMode`: the launch marker.
- `Views/`: SwiftUI. Every visible control is wired to real state. Where something can't work
  (anti-ducking unavailable, an app on an aggregate device), the UI says so instead of showing a
  dead control.
- `Debug/UIRenderer` (debug builds only): `Dually --render-ui <folder>` draws every screen with sample
  data into PNGs (`docs/images`). It never starts the audio engine.

## Why not…

| Alternative | Why not |
|---|---|
| A HAL audio driver (BlackHole, Background Music style) | Needs an admin install, breaks with OS updates, leaves a device behind after uninstall. It is the top complaint against older tools ([USER_PAIN_POINTS](USER_PAIN_POINTS.md) §3) |
| One global tap with an app-exclusion list | Can't apply per-app volume or EQ, and one failure affects every app |
| Gain compensation for ducking (boost by 30 dB during calls) | Measured in E8: perfect while the call lasts, then a +19.7 dB blast when it ends. The duck lifts faster than any measurement loop can react |
| Mac App Store | Needs the sandbox, which doesn't fit process taps of other apps or the two undocumented lookups |
| Sparkle updater in v0.1 | Would add the only network code and the only dependency. See [RELEASE.md](RELEASE.md#updates) |

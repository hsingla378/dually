# Performance

Targets from the brief: idle CPU under about 0.5 %, memory under 50 MB, real-time-safe audio code,
and an event-driven design (nothing polling when nothing happens).

Every figure here was measured on 2026-12-04 on a MacBook Air (M5), macOS 26.6.2, release build,
unless it says otherwise. CPU is a percentage of **one core**.

## Results

### The app at idle

Dually.app was started in safe mode, so it ran with processing off: menu bar item, engine
listeners, no pipelines.

| Measure | Value | How |
|---|---|---|
| CPU | **0.0 %** | `ps -o %cpu`, several samples |
| Memory (physical footprint) | **21 MB** (peak 27 MB) | `footprint` / Activity Monitor's Memory column |
| Resident size | 41–43 MB | `ps -o rss` (includes shared system frameworks) |

With nothing to process the engine has no timers. It wakes only for Core Audio notifications
(processes starting and stopping, device changes). The meters timer runs only while the panel is
open.

### The engine under load

`scripts/lab.sh perf --device <loopback> --apps N --seconds 15`. This is the production engine in
the lab process, with N tone-playing child apps, each with its own EQ preset. CPU comes from
`getrusage` over the measurement window and covers every thread, including the real-time IO
threads.

| Load | CPU (one core) | Footprint |
|---|---:|---:|
| Processing off (4 apps playing, untouched) | 0.00 % | 4.0 MB |
| 1 app processed (volume + EQ + limiter) | 0.60 % | 5.7 MB |
| 4 apps processed (volume + EQ + limiter) | 2.15 % | 8.9 MB |
| 4 apps + night mode, loudness, stereo width | 2.97 % | 8.8 MB |

That's roughly **0.5–0.75 % of one core per processed app**. The lab's footprint is smaller than the
app's because it has no UI.

**coreaudiod:** `ps -o %cpu` for coreaudiod read about 13.9 % with processing off and about 15.7 %
with 4 apps processed. Most of that baseline is the loopback driver serving four tone apps. The
difference is within the run-to-run noise of that measurement, so treat the per-tap cost in
coreaudiod as **not yet measured precisely**. Other projects report 1–3 % per active tap on an
M1 Pro ([TECHNICAL_FEASIBILITY.md](TECHNICAL_FEASIBILITY.md) §A.2).

### Long running (soak)

`scripts/lab.sh soak` builds and releases 3 apps' pipelines in a loop, with pause, resume and
emergency reset every fourth cycle. After the fix described in [TESTING.md](TESTING.md#scenario-k):

| Measure | Cycle 2 | Cycle 70 |
|---|---:|---:|
| Footprint | 5.6 MB | 5.9 MB |
| Live heap (cycle 10 → 65) | 945 KB | 708 KB |
| Threads | 9 | 10 |
| Leftover taps / aggregates | 0 | 0 |
| `leaks` | | 0 bytes |

### Onset and handover (from [EXPERIMENTS.md](EXPERIMENTS.md))

| Situation | Unprocessed audio before Dually takes over |
|---|---|
| First sound after launch (permission not yet confirmed) | 105–233 ms, once per launch |
| An app starts playing, permission confirmed | ~40 ms, then ~40 ms of silence while the pipeline starts |
| An app resumes within 30 s of pausing | none |
| Replacing a pipeline (new device, new routing) | none: the new one starts before the old one fades out (80 ms) |
| A call starts (During calls mode) | ducked for ~0.9 s, because macOS reports the microphone use late |

## Why it is cheap

- **Only adjusted apps are processed.** An app at 100 % with no EQ, routing or effects is never
  tapped. With default settings and no call, Dually processes nothing.
- **No polling.** Core Audio property listeners drive everything. The watchdog runs only while
  pipelines exist (1 s; 50 ms while confirming the permission).
- **The DSP skips work.** A flat EQ band is skipped, so a neutral chain costs almost nothing. The
  volume stage does nothing at exactly 100 %. Denormals are flushed after filters decay.
- **No allocation, locks or Objective-C on the audio thread.** Nothing on the audio path can block,
  page in memory, or contend with the UI.
- **The UI reads meters only while the panel is open** (20 Hz). Snapshots from the engine are
  immutable values; SwiftUI redraws only what changed.

## Latency

The processed path adds the time it takes to go through Dually's aggregate device: roughly one IO
buffer of the output device (about 10 ms at 512 frames and 48 kHz), plus the limiter's fixed
1.5 ms look-ahead. End-to-end latency through a pipeline **has not been measured yet**. Bluetooth
outputs add their own (large) latency either way. Other projects report about 20–30 ms added for
tap-based mixers.

For video, apps that compensate for output latency (most video players) may drift slightly out of
lip sync when processed. Check this as part of Scenario I.

## Not measured yet

- Energy Impact and battery drain over a working day (Scenario K, manual).
- CPU and memory on Intel and on macOS 14 or 15.
- End-to-end latency per output type (built-in, USB, Bluetooth).
- coreaudiod's per-tap cost, measured precisely (it needs a quieter baseline than the loopback
  driver provides).

## Reproducing

```bash
DUALLY_LAB_CONFIG=release scripts/build-lab.sh
scripts/lab.sh list                                        # find a silent loopback device's UID
scripts/lab.sh perf --device <UID> --apps 4 --seconds 15
scripts/lab.sh perf --device <UID> --apps 4 --seconds 15 --effects 1
scripts/lab.sh soak --device <UID> --cycles 70 --apps 3 --anti-ducking always
```

Only use a device that is silent (a loopback or virtual device), because the lab plays test tones.

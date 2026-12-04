# Audio engine

How Dually changes another app's sound without a driver, and how it keeps that safe. The code is in
`Sources/DuallyAudio` (Core Audio), `Sources/DuallyDSP` (signal processing) and
`Sources/DuallyCore/Planner.swift` (policy). The measurements quoted here are in
[EXPERIMENTS.md](EXPERIMENTS.md).

## One pipeline per app

```
App's processes ──▶ private process tap (muted while tapped, stereo mix-down, 32-bit float)
                         │
                         ▼
                  private aggregate device
                    main sub-device = the app's output device (the clock)
                    more sub-devices = extra outputs, drift-compensated
                         │
                         ▼
                  IOProc (C function, real-time)
                    tap buffer ─▶ ProcessingChain ─▶ each output's preferred stereo pair
```

`AppPipeline.init` builds it in this order:

1. **Check the outputs.** Each output device must exist and use 32-bit float buffers.
2. **Create the tap.** It is a `CATapDescription` over all of the app's process objects. It is
   private, so it is visible to Dually only and destroyed by coreaudiod if Dually exits. Its mute
   behaviour is `mutedWhenTapped` for a rendering pipeline, and `unmuted` for a permission probe.
3. **Create the aggregate.** It is private and holds the output device(s) plus the tap. It runs at
   the output device's sample rate.
4. **Create the chain.** The `ProcessingChain` is primed at the app's saved volume (or at zero if
   the app is muted), so the first buffer is already at the right level.
5. **Map the buffers.** The aggregate's input buffers list each sub-device's own input streams first
   and then the tap (E1). The output buffers are each device's streams concatenated.
   `OutputMapping.slots` finds each device's preferred stereo pair
   (`kAudioDevicePropertyPreferredChannelsForStereo`). A one-channel device gets (L+R)/2.
6. **Set the stream usage.** `kAudioDevicePropertyIOProcStreamUsage` turns on only the tap's input
   stream. The devices' own inputs (microphones) are never opened, so Dually never pushes a Bluetooth
   headset into call mode.
7. **Start the IOProc.**

If any step fails, everything created so far is destroyed in reverse order. Destroying the tap
un-mutes the app, so a failed build leaves the app exactly as it was. The engine logs the error and
retries after 2, 4, 8 … up to 60 seconds. It retries at once if the app starts playing again.

A pipeline is rebuilt when its output changes underneath it:

- Its own aggregate's sample rate changes, for example when a Bluetooth headset switches to call
  mode. The pipeline listens to its aggregate for this.
- An output device dies or its output streams change. The **engine** listens for this, once per
  device, and rebuilds the pipelines on that device.

Why the split: Core Audio keeps a listener block in memory even after it has been removed, until the
object it was registered on goes away. Measured on macOS 26.6.2: 200 blocks registered and removed
on a live device were all still alive afterwards. An aggregate dies with its pipeline, so its
listener is freed. A real device lives on, so a per-pipeline listener there would leak about 2.5 KB
for every pipeline ever built. `dually-lab soak` found this, and the soak is now flat (see
[TESTING.md](TESTING.md#scenario-k)).

### Why a tap only mutes while it is read

E12 showed that a `mutedWhenTapped` tap with nobody reading it does **not** mute the app. That's
why Dually can't "pre-mute" idle apps, and why a pipeline that fails before its IOProc starts never
silences anything. It is also why the first ~40 ms of a cold start play unprocessed (E11b).

## Processing chain

`ProcessingChain.process` works in place on interleaved stereo float samples, in this order:

| Step | What | Notes |
|---|---|---|
| 0 | Sanitise | NaN and Inf become 0. One bad sample would otherwise poison the filter state forever |
| 1 | Preamp and EQ | Up to 32 biquads (app + device + system, 10 bands each). RBJ cookbook coefficients. Bell, low and high shelf, low and high pass, band pass, notch. Changes glide over ~30 ms. A 0 dB bell or shelf is skipped, so a flat EQ is bit-transparent |
| 2 | Stereo | Width (mid/side), mono, balance |
| 3 | Dynamics | Night mode: compressor at −26 dB threshold, 3:1, 8 ms attack, 250 ms release, +6 dB make-up. Loudness: measures a K-weighted (BS.1770 filter) ~3 s level and moves it towards −20 dB, by at most +10 dB, gliding over ~1.5 s, held during silence |
| 4 | Volume | One-pole smoothing (~15 ms). Mute is a ramp to zero, so muting never clicks |
| 5 | Limiter | Look-ahead peak limiter, 1.5 ms look-ahead, 80 ms release, always on and always last. It is what makes boosts of up to 400 % safe |
| 6 | Meter | RMS and peak, plus the limiter's gain reduction, read by the UI |

Rules for real-time safety:

- **No allocation.** All buffers are allocated when the chain is created. A callback larger than
  8,192 frames is processed in 8,192-frame chunks.
- **No locks.** Parameters arrive through a seqlock written by one control thread. If the audio
  thread sees a torn read, it keeps the previous block for that buffer.
- **No logging, no Objective-C, no Swift reference counting.** The IOProc is a C function pointer
  with an unretained context.
- **Denormals are flushed** once a filter has decayed. They are expensive on Intel.

The DSP tests in `Tests/DuallyDSPTests` measure the chain against reference signals. They check, for
example, that a +6 dB bell at 1 kHz measures +6 dB at 1 kHz and about 0 dB at 100 Hz, that the
limiter keeps peaks under its ceiling, and that silence in gives silence out with everything on.

## Anti-ducking

### What macOS does

When an app starts voice processing (`VoiceProcessingIO`, used by FaceTime, Zoom, Teams, WhatsApp,
browsers in a call), coreaudiod lowers every **other** client on that output device. On the test
Mac that was by **30 dB**, ramping in over ~0.3–1 s (E1). It is per output device (E3). Muting the
call app's output doesn't remove it (E4).

### What Dually does

1. **Take over the apps that should not be lowered.** Each playing app gets a pipeline. Its tap
   captures the audio **before** the duck is applied (E2).
2. **Keep Dually's own output from being lowered.** Dually's re-rendered audio would be "other audio"
   and ducked too (E2). So Dually holds `AudioDeviceDuck(device, 0.999, nil, 0)` on every device it
   renders to. coreaudiod treats a process that holds a duck request as a ducker, and never ducks a
   ducker. The cost is 0.999× (−0.009 dB) on other apps, which is inaudible (E9).
3. **Leave the call app alone.** Apps in the call are never tapped for anti-ducking. Their audio
   isn't ducked anyway, and re-rendering it could interfere with echo cancellation.
4. **Release** the duck hold when no rendering pipeline needs it. Releasing is a request of 1.0.

The hold follows the rendering pipelines: it is held on every device that has a rendering pipeline,
whenever anti-ducking is not off. It is not tied to the call itself, so there is no gap when a call
starts on a device Dually already renders to.

### Modes

| Mode | Behaviour | Trade-off (measured) |
|---|---|---|
| Off | macOS ducks as usual. Dually still applies per-app settings | (none) |
| **During calls** (default) | When a call starts, Dually takes over every playing app | Apps are ducked for a moment: about 0.9 s from the start of voice processing to recovery, because macOS reports the microphone use ~0.67 s after voice processing starts (E13a). After that, no ducking for the rest of the call |
| Always | Every playing app is processed all the time | No dip at call start, but more CPU while audio plays. On the virtual test device, ~2 s of dropouts while the call app set up voice processing (E13b). Needs checking on real hardware |

"Other audio during calls" (Settings → Calls) sets a level for non-call apps during a call. 100 %
means unchanged. Each app can override it in its row: use the global level, never lower, or its own
level. A notification app set to "never lower" stays at full level while media is lowered.

### Call detection

An app is **in a call** while any of its processes runs **microphone input**
(`kAudioProcessPropertyIsRunningInput`), unless:

- it is on the ignore list (Siri, dictation and speech recognition by default; editable), or
- its row says "Never counts as a call" (voice recorders, tuners).

The call ends 1.5 s after the last participant closes the microphone. Apps reopen it briefly when
they switch devices. The manual override (Auto / Call on / Call off) wins over detection.

### Why not compensation

The obvious public-API approach is to boost the media by the duck amount during calls. E5 showed
the HAL applies ducking before clipping, so a 30 dB boost is lossless. But E8 showed that when the
call ends, the duck lifts instantly, and a +30 dB boost turns into a **+19.7 dB blast** before any
control loop can react. Dually doesn't do this.

### If `AudioDeviceDuck` goes away

`AudioDeviceDuck` was public API from Mac OS X 10.7. It is still exported by CoreAudio but no longer
in the SDK headers. Dually looks it up with `dlsym`. If the lookup fails:

- `antiDuckingAvailable` is false;
- the panel and Settings → Calls say "Anti-ducking unavailable";
- the call-level controls still work.

Nothing crashes.

## Permission probe

macOS has **no public API** to check or request System Audio Recording. A tap without permission
delivers silence and reports no error. Dually is designed so that this can never mute an app:

1. At each launch the permission is `unknown`. In that state the Planner marks every pipeline as a
   **probe**. A probe's tap is not muting and its IOProc writes nothing to the outputs: the app plays
   normally, and Dually only listens.
2. The first non-zero sample from any probe sets `granted`. The engine reconciles again, and probes
   become rendering pipelines (built new, then the probe removed: E12b showed a clean handover).
3. While a probe waits, the watchdog ticks every 50 ms, so the switch happens fast. The measured
   cost is 105–233 ms of unprocessed audio once per launch (E11a).
4. A probe created before the user answered the prompt may never deliver audio, so probes are
   recreated every 6 s.
5. If 5 s of probing pass with no audio, the panel shows **Waiting for audio access**, with a button
   that opens the Privacy settings.

Dually can't tell "denied" from "this app is playing digital silence". So it never concludes
"denied": it keeps waiting, says so after 5 s, and never mutes anything in the meantime.

**When the prompt appears.** macOS asks when an aggregate device that contains a tap first starts IO.
Onboarding has an "Ask macOS Now" button. It runs a two-second probe on Dually's own silent process,
so the prompt comes at a moment the user chose rather than during a call.

## Engine lifecycle

| Event | What the engine does |
|---|---|
| Start | Reads processes and devices, installs listeners, reconciles |
| Process starts, stops, or changes device | Re-reads that process, reconciles |
| App stops playing | Keeps its pipeline for 30 s (the hold window). A resume within 30 s is processed from the first buffer (E11c). Then it is released |
| Device list changes | Re-reads devices. Applies device priority and "use the Mac's mic with Bluetooth headphones" (only on a real change, not at launch, and never when paused or in safe mode). Reconciles |
| Default output changes | Reconciles. Apps that follow the system move to the new device |
| coreaudiod restarts | Forgets every object ID (they are all new), drops the duck bookkeeping without calling, rebuilds from scratch |
| IOProc stops running | The watchdog notices after 3 s (4 s grace after creation, for slow Bluetooth starts), releases the app, and retries with back-off |
| Sleep, or the session goes inactive | `suspend()`: releases everything |
| Wake, or the session becomes active | `resume()`: rebuilds after 1.5 s (0.5 s after a session switch) |
| Emergency reset | Releases everything at once. The app also turns processing off so nothing is rebuilt |
| Quit (menu, SIGTERM, SIGINT, logout) | `shutdown()`: synchronously releases everything, drops the duck holds, unmutes the microphone if Dually muted it |
| Crash or `kill -9` | coreaudiod destroys the private taps and aggregates. Apps are audible again at once (Scenario H, measured) |

The watchdog runs only while pipelines exist: every 1 s, or every 50 ms while probing. With nothing
processed, the engine has no timers and wakes only on Core Audio notifications.

## Routing

Each app's row has an Output setting:

| Mode | Plays to |
|---|---|
| Follow app (default) | Whatever the app itself chose, usually the system output. Dually remembers the app's last device while it is paused, so a paused app is not moved |
| System output | The current system output, even if the app picked another device |
| Preferred device | The first connected device in the app's list. Falls back down the list, then to the app's own choice |
| Several devices | Every connected device in the list at once, up to 4. The first is the clock and the others are drift-compensated. With none connected, the app's own choice |

Routing works because the pipeline renders wherever the plan says while the tap mutes the app's own
output. An app routed somewhere else is still processed (and its original output muted) when it is
otherwise at neutral settings.

## Groups of processes

Browsers, Electron apps and WebKit play audio from helper processes. Dually groups them under the
**responsible** app: the one macOS attributes the process to, as Activity Monitor and the privacy
indicators do. It then takes the outermost `.app` bundle on that path.

The responsibility lookup is `responsibility_get_pid_responsible_for_pid`, which is not in the
public headers. It is read-only and resolved with `dlsym`. Without it, Dually falls back to each
process's own path. Helpers inside an app bundle still group correctly; audio played through
WebKit's shared service is no longer attributed to the right app. A browser
that starts a new helper mid-playback is added to the existing tap (`updateProcesses`), with no
rebuild.

## Microphone mute

Mute Mic (hotkey, menu, `dually://mute-mic`) uses the default input's hardware mute control if it
has one. Otherwise it sets the input volume to zero and remembers the old value. Unmuting or
quitting Dually restores it. Pausing processing does not change the microphone. See [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md) for what
happens after a crash.

## Tuning constants

| Constant | Value | Where |
|---|---|---|
| Hold window after an app stops playing | 30 s | `AudioEngine.holdSeconds` |
| Call-end debounce | 1.5 s | `AudioEngine.callEndDebounce` |
| Cross-fade when a pipeline is replaced | 80 ms | `AudioEngine.replace` |
| Watchdog: start grace / stall threshold | 4 s / 3 s | `AppPipeline.checkAlive` |
| Watchdog tick: rendering / probing | 1 s / 50 ms | `AudioEngine.updateWatchdog` |
| Probe recreation | every 6 s | `AudioEngine.updateProbeState` |
| Retry back-off | 2ⁿ s, at most 60 s | `AudioEngine.build` |
| Duck hold level | 0.999 | `DuckExemption.holdLevel` |
| Max outputs per app | 4 | `AppPipeline.maxDevices` |
| Max chain block | 8,192 frames | `ProcessingChain.maxFrames` |
| Limiter look-ahead / release | 1.5 ms / 80 ms | `LookaheadLimiter` |
| Volume range | 0–400 % (+12 dB) | `VolumeTaper` |

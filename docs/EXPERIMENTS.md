# Audio engine experiments (proof of concept)

All numbers below were measured, not estimated, on 2026-12-04 with `dually-lab` (`Sources/DuallyLab`).
Reproduce any run with `scripts/build-lab.sh` then `scripts/lab.sh <command> ...`.

These runs were made when the project was still called Mezzo (the tool was `mezzo-lab`). The names
below are the current ones; the code measured is the same.

**Machine:** MacBook Air M5, macOS 26.6.2 (25G83), Swift 6.3.2.

**Measurement rig:** "Microsoft Teams Audio" is a virtual device whose output is looped back to its
input. It is silent, so it never disturbs the user. E0 proved the loopback is exact: a −20 dBFS-peak
tone (−23.0 dB RMS) comes back at −23.0 dB RMS / −20.0 dB peak. Reading that input is a true post-mix
measurement of what the device actually receives.

**What triggers ducking:** a raw `VoiceProcessingIO` unit with input = MacBook microphone and
output = the loopback device. This is the audio unit call apps use. Ducking level was the default
unless stated.

**Signal:** a 440 Hz sine at −20 dBFS peak (−23.0 dB RMS), played by a separate child process
(the "media app").

| # | Setup | Result | Conclusion |
|---|-------|--------|------------|
| E0 | Tone into the loopback device, meter its input | −23.0 dB in, −23.0 dB out | Loopback is bit-accurate |
| E1 | Unmuted process tap on the media app; VPIO on the same device | Loopback **−23 → −53 dB** in ~0.5–1 s ramp; tap also reads −53 dB; recovery ~1 s after VPIO stops | Ducking = **−30.0 dB** at the default level. An *unmuted* tap sees post-duck audio |
| E2 | Media app tapped **muted**, re-rendered by us through a private aggregate | Tap reads **−23 dB (pre-duck)**; our output −23 dB; loopback **−53 dB** | A muting tap captures pre-duck audio, but **our own re-rendered output is ducked too** (we are "other audio") |
| E3 | VPIO on MacBook speakers (rendering silence); tone on the loopback device | Loopback stays −23 dB | **Ducking is per output device**, not system-wide |
| E4 | The VPIO ("call") process tapped muted; tone untouched | Tone still −53 dB | Silencing the call's output does not remove ducking. It is keyed to voice processing running on the device |
| E5 | E2 plus a fixed +30 dB gain on our output | Loopback −23.0 dB RMS / −20.0 dB peak during VPIO, undistorted. **Without VPIO: +7 dB RMS** | The HAL applies ducking in float before clipping, so compensation is lossless. A fixed boost is dangerous when ducking stops |
| E6 | Closed-loop compensation from a self-tap (unaligned, first version) | Startup blast of +7.8 dB; pinned at the +40 dB cap; +20 dB peak after the call | Bug (comp/d instead of 1/d) and no gating. **Rejected** |
| E7 | Closed loop with validity gating | Held −21…−24 dB but hunted (comp 20–37 dB, peaks 7 dB over) | Latency misalignment makes the loop oscillate |
| E8 | Closed loop with **latency-aligned** estimator (lag auto-detected = 6 IO cycles) | Rock steady at **−23.1 dB** (comp 30.0 dB). One window at the end of the call: **+19.7 dB peak** | Steady state is perfect, but ducking is lifted *instantly* when VPIO stops, faster than any measurement loop can react. **Compensation is unsafe as a default** |
| E9 | E2 plus `AudioDeviceDuck(device, 0.999)` held by our process | Loopback **−23.0 dB before, during and after** VPIO; no transients | **Exemption works.** A process holding a (near-neutral) duck request is not ducked by others |
| E10 | E2 plus an initialised-but-not-started VPIO unit at minimum ducking (public-API idea) | Our pipeline's levels collapsed (−35.6 dB, distorted peaks) | Creating VPIO in-process disturbs our own audio. **Rejected** |

## Production engine experiments (E11–E13)

These drive the production `AudioEngine` (`Sources/DuallyAudio`) rather than lab-only code:
`scripts/lab.sh engine-check ...` and `scripts/lab.sh mute-check ...`. The engine is restricted to
the lab's own child processes, so the user's apps are never touched. A separate child process
records the loopback input level every IO cycle; the timelines below are 20 ms bins.

| # | Setup | Result | Conclusion |
|---|-------|--------|------------|
| E11a | App set to 10 % starts playing; first sound of the session (permission not yet verified) | 105–233 ms at full level (−23 dB), then −43.0 dB | The permission probe costs one short unprocessed moment, once per launch |
| E11b | Same, permission already verified, no pipeline yet (cold) | ~40 ms at full level, ~40 ms silence, then −43.0 dB | Detection + tap + aggregate creation takes ~40 ms |
| E11c | App resumes within the 30 s hold window | −43.0 dB from the first cycle | The hold window removes the onset entirely for pauses |
| E11d (bug found) | App paused | Pipeline was rebuilt on the default Bluetooth output and released as "stalled" (BT start > 2 s); the next sound escaped for 3 s | Fixed: remember the app's last device while it is paused; 4 s start grace + 3 s stall threshold; failures retry as soon as the app plays again |
| E12 | Tap with `muteBehavior = .muted`, nobody reading it | App stays fully audible (−23.0 dB) | A tap only mutes while it is read: an idle app cannot be pre-muted without running IO |
| E12b | Rendering pipeline started while that tap exists, then the tap destroyed | 20 ms gap, then −43.0 dB, no glitch on removal | Pipelines can hand over between taps cleanly |
| E12c | Pipeline destroyed | Back to −23.0 dB within one 20 ms bin | Releasing an app is immediate |
| E13a | Anti-ducking `duringCalls` (default): media playing, a call app starts voice processing | Ducking ramps −23 → −53 dB over ~320 ms from VPIO start; Core Audio reports the call app's mic use ~0.67 s after VPIO starts; Dually restores −23.0 dB ~0.9 s after VPIO start and holds it for the rest of the call and after | Works. One short dip at call start, bounded by how late macOS reports the microphone use |
| E13b | Anti-ducking `always`: same | Never ducked. While the call app set up voice processing on the same device, Dually's pipeline had ~2 s of dropouts (device reconfiguration); then −23.0 dB | No dip, but a call-setup glitch on this virtual device. Default stays `duringCalls`; `always` is offered with this trade-off and needs a check on real hardware (docs/TESTING.md) |

Also measured: while a pipeline renders, Dually's own process reports `isRunningInput = true`
(it reads the tap) but lists no input *devices*. The aggregate's sub-device inputs are switched off
with `kAudioDevicePropertyIOProcStreamUsage`, so Dually never opens a microphone.

## Decision: how Dually prevents ducking

1. **Media and notification apps are tapped with `mutedWhenTapped`** and re-rendered by Dually's
   private aggregate pipeline (the same pipeline that provides per-app volume and EQ).
2. **Dually holds an `AudioDeviceDuck(device, 0.999, nil, 0)` request on each output device it renders
   to** while anti-ducking is enabled. 0.999 means others are "ducked" by −0.009 dB, which is
   inaudible. The request makes coreaudiod treat Dually as a ducker, and a ducker is never ducked.
   It is released with `AudioDeviceDuck(device, 1.0, nil, 0)`.
3. **Call apps in a call are never tapped.** Their own audio is never ducked anyway, and leaving it
   alone protects their echo cancellation.
4. **Compensation (E8) is not used for anti-ducking.** The code stays in the lab tool as evidence.
   The self-tap estimator may be used read-only as a diagnostic ("is the exemption working on this
   macOS version?").

### About `AudioDeviceDuck`

- It shipped in the public `AudioHardware.h` from Mac OS X 10.7.
- It has been dropped from recent SDK headers but is still exported from CoreAudio (`_AudioDeviceDuck`
  appears in the macOS 26.5 SDK's `CoreAudio.tbd`).
- Chromium, Firefox and WebKit use it.

Dually looks it up at runtime with `dlsym`, so a future macOS that removes it degrades gracefully:
anti-ducking reports "unavailable" and nothing crashes. It is used because the public-API
alternative (E8) can blast audio at the end of a call. It is one of two undocumented functions in
Dually; the other is a read-only lookup used to group helper processes under their app. Both are
described in `docs/SECURITY.md` and `docs/KNOWN_LIMITATIONS.md`.

## Other facts established

- Tap format: 48 kHz, 2 ch, Float32, interleaved (stereo mixdown).
- In an aggregate, input buffers are ordered as the sub-device's own input streams first, then the
  taps in tap-list order (E1: stream 0 = the device's 1-ch input, stream 1 = the 2-ch tap).
- The first tap creation showed the System Audio Recording prompt, about 10 s of user time.
  The grant survived rebuilds of the ad-hoc signed lab app, because its designated requirement is
  pinned to the bundle identifier.
- Ducking ramps in over ~0.5–1 s and is lifted immediately when the voice-processing unit stops.

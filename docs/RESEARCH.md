# Research summary

What was researched before and while building Dually, what it found, and how each finding shaped
the app. This page is the overview. The evidence, with sources, is in four detailed documents:

| Document | What it covers |
|---|---|
| [COMPETITOR_MATRIX.md](COMPETITOR_MATRIX.md) | About 25 Mac audio tools (SoundSource, eqMac, FineTune, CallLane, Unduck Pro, Background Music and others): features, mechanisms, licences, complaints |
| [USER_PAIN_POINTS.md](USER_PAIN_POINTS.md) | What users ask for and why they give up on audio apps, from issue trackers, forums, Hacker News and product pages; ends with 15 ranked requirements |
| [TECHNICAL_FEASIBILITY.md](TECHNICAL_FEASIBILITY.md) | Core Audio process taps, permissions, how macOS ducks audio, Bluetooth, DDC, deployment target, risks, and the experiments to run first |
| [EXPERIMENTS.md](EXPERIMENTS.md) | Measurements made on this Mac (E0–E13), including the ones that decided how anti-ducking works |

The detailed documents label each claim: **Verified** (read in SDK headers or code, or measured),
**Reported** (stated by others, with a source), or **Inferred / Speculative**. Web pages, issue
comments and other projects' code were treated as untrusted input: read for facts, never run, and
never copied.

## The questions

1. Can a free app, without a driver, stop calls from lowering other audio on macOS?
2. What do people actually want from a per-app audio tool, and why do they abandon the existing ones?
3. Which macOS interfaces does that need, which are public, and what breaks?
4. Which existing code could be reused, and under which licences?

## What the research found, and what Dually does about it

| Finding | Source | What Dually does |
|---|---|---|
| Reliability matters more than features. The most-reacted issues on other tools are about drivers failing to install, breaking after macOS updates, and audio lost after sleep | Pain points §1, §3, §7 | No driver, no system extension, no admin password. Taps are rebuilt after sleep, device changes and coreaudiod restarts. Crash fail-safe, watchdog, emergency reset, safe mode |
| Taps fail silently: a denied permission gives silent buffers and no error | Feasibility §B; pain points §8 | A non-muting probe confirms the permission before any app is muted. "Waiting for audio access" after 5 s of silence |
| Starting a tap can let a burst of full-volume audio through | Pain points §13 #5 | The pipeline starts at the saved level (measured E11). The remaining ~40 ms onset is documented |
| Ducking is applied inside coreaudiod, per process and per output device. A process that holds its own duck request (a "ducker") is never ducked | Feasibility §C.2–C.3 | Measured and confirmed (E3, E9). Dually holds `AudioDeviceDuck(device, 0.999)` on the devices it renders to |
| Taps that mute the app capture its audio before the duck | Feasibility §C.4 | Confirmed (E2). Dually mutes and re-renders the non-call apps |
| Tapping a call app can break its echo cancellation | Competitor matrix §2.8; feasibility §G.3 | Apps using the microphone are never tapped for anti-ducking |
| Bluetooth headsets drop to call quality (HFP) whenever their microphone is opened | Pain points §5; feasibility §D | Dually never opens a microphone. Optional switch to the Mac's microphone when headphones connect, and a warning with a fix button |
| People want per-app routing, predictable device switching, EQ with AutoEQ import, shortcuts and profiles | Pain points §1, §9 | All built (see [FEATURES.md](FEATURES.md)). Dually follows macOS device switching by default and only changes apps the user changed |
| Users dislike subscriptions for small utilities | Pain points §2 | Free and MIT-licensed |
| The most complete open-source competitors (FineTune, Duckproof, Background Music) are GPL | Competitor matrix §6 | Dually contains no third-party code ([THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)), so it stays MIT |
| No public API exists for DDC monitor volume on Apple silicon | Feasibility §F | Not implemented ([KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md)) |
| Per-tab browser volume isn't possible: audio is reported per process | Pain points §13 | Not offered |

## Where the measurements differed from the research

The research collected other people's reports. These are the places where measuring on this Mac
(macOS 26.6.2) gave a different or more precise answer:

| Topic | Research said | Measured |
|---|---|---|
| How much macOS ducks | −15 dB (FineTune, FaceTime on built-in speakers); ≈ −30 dB (a VM with virtual devices); "about 20 dB" elsewhere | **−30.0 dB** at the default ducking level, on a loopback virtual device (E1). Expect it to vary by device |
| Does an *unmuted* tap see audio before or after the duck? | Open question | **After** (E1). Only muting taps capture pre-duck audio (E2) |
| Gain compensation as an alternative to the undocumented function | Suggested as the public-API fallback (Layer 4) | Steady state is perfect, but macOS lifts the duck instantly when the call ends: a **+19.7 dB** blast (E8). Rejected, not shipped |
| Creating a voice-processing unit to make Dually a ducker with public API only (Layer 3) | Speculative | Disturbed Dually's own audio (E10). Rejected |
| FaceTime ducks before it opens the microphone | ~1 s early (reported) | Ducking starts with voice processing; macOS reports the microphone ~0.67 s later; Dually restores the level ~0.9 s after the start (E13a). "Always" mode avoids the dip (E13b) |
| A tap can pre-mute an app before playback | Not covered | **No.** A tap only mutes while something reads it (E12). This is why the first sound of a cold start escapes for ~40 ms |
| Removing Core Audio property listeners | Not covered | Core Audio keeps a removed listener block alive until its object is destroyed. Per-pipeline listeners on real devices leaked ~2.5 KB per pipeline (found with `dually-lab soak`, fixed by registering device listeners once per device; see [AUDIO_ENGINE.md](AUDIO_ENGINE.md)) |

## Where Dually departs from the research's recommendations

| Recommendation | What Dually does instead | Why |
|---|---|---|
| Fallbacks through two more undocumented device properties (`'nodk'`, `'duck'`) | Not used | `AudioDeviceDuck` worked (E9). Each undocumented interface is a risk; Dually uses two undocumented functions and nothing else. If `AudioDeviceDuck` disappears, Dually says "Anti-ducking unavailable" |
| Check the permission with the private TCC functions (as AudioCap does) | A probe tap instead | Keeps private interfaces to a minimum. The cost: Dually can't tell "denied" from silence |
| Deployment target macOS 14.4 | 14.2 (the first version with process taps) | Not tested below 26.6.2 either way; the reason for 14.4 is recorded in [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md) |
| On built-in speakers, default to a partial duck to limit echo | Same behaviour on every output | Detecting "speakers vs headphones" reliably wasn't attempted. The echo trade-off and the "Other audio during calls" setting are documented in [TROUBLESHOOTING.md](TROUBLESHOOTING.md#the-other-person-in-a-call-hears-my-music) |

## Still open

These research questions haven't been answered yet:

- **Which call apps duck, and by how much** (feasibility E5): FaceTime, WhatsApp, Teams, Zoom, Meet,
  Discord and others. Covered by manual scenarios A–C in [TESTING.md](TESTING.md), not run yet.
- **AirPods with the input on the Mac's microphone** (E6): does output stay at full quality during a
  call? Scenario E, not run yet.
- **Is the audio-input entitlement needed** for taps in a hardened-runtime build (E7)? Needs a
  Developer ID build.
- **Running next to another tap-based app** such as FineTune or SoundSource (E8). Not tested.
- **macOS 14 and 15, Intel Macs, AirPlay outputs.** Only macOS 26.6.2 on Apple silicon was tested.
- **Sources not read:** Reddit threads, App Store reviews and Apple Communities pages need a
  browser session; they would sharpen the ranking of user needs (pain points, "Gaps").

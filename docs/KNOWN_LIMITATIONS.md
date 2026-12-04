# Known limitations

What Dually 0.1 can't do, or does with a catch. Each item says why, and whether it can change.

## Platform and distribution

| Limitation | Why | Can it change? |
|---|---|---|
| **Not signed with a Developer ID or notarized.** Builds are ad-hoc signed, so Gatekeeper blocks them on other Macs until the user allows that app | No Apple Developer Program membership yet | Yes: see [RELEASE.md](RELEASE.md) |
| **Tested only on macOS 26.6.2, Apple silicon (M5).** The declared minimum is 14.2, the first version with process taps | Only one test Mac | Yes, with testing. The research recommends 14.4 as the floor ([TECHNICAL_FEASIBILITY.md](TECHNICAL_FEASIBILITY.md) §G.1); 14.2–14.3 may show unexplained tap behaviour |
| **Intel untested.** The universal build compiles for x86_64 but has never run on Intel | No Intel Mac | Yes, with testing |
| **No automatic updates** | A deliberate choice to keep zero network code in 0.1 | Planned with Sparkle 2 once signed ([RELEASE.md](RELEASE.md#updates)) |
| **No native Shortcuts actions** (App Intents) | App Intents need Xcode's build pipeline (metadata extraction); Dually builds with SwiftPM and the Command Line Tools | Yes, with an Xcode project. Until then, Shortcuts can use "Open URLs" with `dually://` links |
| **No Mac App Store version** | The sandbox doesn't allow tapping other apps' processes, and Dually uses two non-public functions | Unlikely |

## Undocumented functions

Dually calls two functions that macOS exports but the SDK no longer declares. Both are looked up at
run time with fallbacks (details in [SECURITY.md](SECURITY.md#undocumented-functions)):

- **`AudioDeviceDuck`**, for anti-ducking. If a future macOS removes it or changes what it does,
  anti-ducking stops working; Dually shows "Anti-ducking unavailable" if it is missing. Call levels
  ("Other audio during calls") keep working.
- **`responsibility_get_pid_responsible_for_pid`**, for grouping helper processes under their app.
  Without it, audio played through WebKit's shared service isn't attributed to the right app.

## Audio

| Limitation | Details |
|---|---|
| **Processed apps are stereo** | Taps deliver a stereo mix-down. An app playing 5.1 or Atmos becomes stereo while Dually processes it. Apps Dually isn't processing keep their channels |
| **The start of a sound can escape processing** | The first sound after each launch plays unprocessed for 105–233 ms while Dually confirms the permission. After that, an app that starts playing is unprocessed for ~40 ms, then silent for ~40 ms (E11). Resuming within 30 s of a pause has no gap |
| **About a second of ducking when a call starts** (During calls mode) | macOS reports the microphone use about 0.67 s after the call's voice processing starts, and the duck lands before that (E13a) |
| **Always mode has costs** | Every playing app is processed all the time (more CPU, and macOS's purple recording indicator is on whenever audio plays). On the virtual test device, ~2 s of dropouts while a call app set up voice processing (E13b). Not yet checked on real hardware |
| **Browser calls** | The browser is the call participant, so audio from its other tabs isn't protected from ducking |
| **Call detection is a heuristic** | "Using the microphone" means "in a call". Dictation and Siri are ignored by default; voice recorders and tuners need "Never counts as a call" in their row. A call that is ringing but hasn't opened the microphone isn't a call yet |
| **Echo on speakers** | With anti-ducking on and no headphones, louder media can leak into your microphone. Dually doesn't change behaviour based on the output type |
| **Apps on aggregate or multi-output devices can't be processed** | Aggregates can't contain aggregates. Diagnostics lists such apps with the reason. Use Dually's own "Several devices" routing instead |
| **Up to 4 outputs per app; 10 EQ bands per layer** | Fixed limits of the pipeline (`AppPipeline.maxDevices`, `EQSettings.maxParametricBands`) |
| **Added latency** | Processing adds roughly one output buffer plus 1.5 ms. Not measured end-to-end yet ([PERFORMANCE.md](PERFORMANCE.md#latency)). Video may drift slightly out of lip sync |
| **A tap that delivers silence isn't detected** | The watchdog catches an IO thread that stops, but not a tap that keeps running while delivering zeros (reported by others on macOS 26.5 beta during long sessions). The app would sound muted until ⌃⌥⌘R or a pause and resume. Dually can't tell this apart from an app playing silence |
| **No precise permission check** | macOS has no public API for it. Dually can't tell "denied" from "playing silence", so it shows "Waiting for audio access" after 5 s of hearing nothing from a probe. That can appear falsely if an app keeps its output open while silent before the permission is confirmed |
| **Other tap-based apps** | Running SoundSource, FineTune or similar on the same apps at the same time can interfere ([TECHNICAL_FEASIBILITY.md](TECHNICAL_FEASIBILITY.md) §A.2). Not tested |
| **AirPlay outputs** | Untested. Other tap-based mixers report AirPlay problems |
| **Per-tab browser volume** | Not supported. macOS reports audio per process, and browsers mix tabs in shared processes |

## Devices

| Limitation | Details |
|---|---|
| **DDC monitor volume is not implemented** | Changing an external display's volume over DDC/CI needs the private `IOAVService` interfaces on Apple silicon. Dually uses no private IOKit services. Software volume on the display's audio output works |
| **Dually can't stop other apps from opening a Bluetooth microphone** | It can move the system input to the Mac's microphone and warn you, but an app that explicitly picks the headset's microphone still switches it to call mode |
| **A microphone muted by Dually stays muted after a crash** | Unmuting happens on quit. After a crash or force quit, reopen Dually and unmute, or raise the input volume in System Settings → Sound if the device had no mute control |
| **Automatic device switching acts only on a change** | Priority lists switch the output or input when a device connects or disconnects, not at launch, so a manual choice in between is respected |

## Interface and features

| Limitation | Details |
|---|---|
| **Meters only for processed apps** | Dually measures levels inside its own pipeline. Apps it isn't processing show no meter rather than a fake one |
| **Profiles don't include the default devices** | A profile stores app, device and system settings and the anti-ducking mode, not which output and input are selected. Device priority lists cover automatic switching |
| **Schedules run only while Dually runs** | A scheduled rule whose time passes while Dually is closed doesn't fire later |
| **Shortcuts that macOS or another app already owns can't be registered** | Dually warns when registration fails |
| **The settings window has only been checked offscreen** | The sidebar doesn't render in offscreen snapshots; the real window needs a manual check ([TESTING.md](TESTING.md) M1) |
| **English only** | No localisations yet |

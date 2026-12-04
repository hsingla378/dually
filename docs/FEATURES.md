# Feature status

Every feature, what state it's in, and how it was checked. Updated 2026-12-04, Dually 0.1.0.

## Status categories

| Mark | Meaning |
|---|---|
| ✅ **Verified** | Implemented and verified: tested automatically, or measured, and passing |
| 🟡 **Needs manual check** | Implemented; its logic is tested, but it still needs a check with real apps, hardware or ears |
| 🟠 **Partial** | Partially implemented; the gap is in the last column |
| ⛔ **Unsupported** | Unsupported by the current architecture |
| 🚫 **Blocked by macOS** | Blocked by OS restrictions: no public API, or one that isn't allowed |
| 📋 **Planned** | Planned but not implemented |

**Automated tests** names the unit test suite (see [TESTING.md](TESTING.md#1-unit-tests)) or the lab
measurement (E-numbers are in [EXPERIMENTS.md](EXPERIMENTS.md)). **Manual** names the procedure in
TESTING.md and whether it has been done. **macOS:** everything needs 14.2 or later, and has been
tested on 26.6.2 (Apple silicon) only, unless the row says otherwise.

## Anti-ducking and calls

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Media stays at its level during calls (During calls mode) | 🟡 | Planner: anti-ducking; lab E9, E13a (−23.0 dB held through a simulated call) | Scenarios A, C: ⏳ | ~0.9 s dip at call start; depends on `AudioDeviceDuck` |
| Always mode (no dip at call start) | 🟡 | Planner; lab E13b | Scenario C step 6: ⏳ | ~2 s of dropouts at call setup on the virtual device; more CPU |
| Off mode (macOS ducks as usual) | ✅ | Planner: `offModeLetsMacOSDuck`, `offModeDoesNotHoldTheExemption…` | n/a | |
| Other audio level during calls (global %) | 🟡 | Planner: `customMediaLevelDuringCalls` | Scenario C: ⏳ | |
| Per-app call behaviour: global, never lower, own level | 🟡 | Planner: `perAppCustomDuckLevel` | Scenario B: ⏳ | |
| Notifications and ringtones audible during calls | 🟡 | Same as above ("never lower") | Scenario B: ⏳ | An app ringing with the microphone open counts as a participant (left alone, so not ducked anyway) |
| Call and media volumes independent | 🟡 | Planner: `callAppWithExplicitVolume…` | Scenario A: ⏳ | The call app's own volume control is often better |
| Automatic call detection (microphone use) | 🟡 | Call detection (4 tests); lab E13a ("Call started") | Scenarios A–C: ⏳ | A heuristic; browser calls protect no other tabs |
| Manual override (Auto / On a call / No call) | ✅ | Call detection: `manualOverride` | ⏳ (UI) | |
| Ignore list and "never counts as a call" | ✅ | Call detection: `ignoredServicesAndNeverRole…` | ⏳ (UI) | |
| Restore after the call (1.5 s debounce) | 🟡 | lab E13a | Scenario C: ⏳ | |
| Call apps never re-rendered for anti-ducking | ✅ | Planner: `theCallAppItselfIsLeftAlone` | n/a | |

## Per-app mixer

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Volume 0–400 % with limiter | ✅ | Processing chain; Limiter guarantees; Volume slider curve; lab E11 (−43 dB at 10 %) | Scenario I listening: ⏳ | Heavy boosts sound compressed |
| Mute (click-free ramp) | ✅ | Processing chain: `Mute ramps to digital silence` | ⏳ (UI) | |
| Level meters | 🟠 | Processing chain: `Meter reports the processed level` | ⏳ (UI) | Only for apps Dually is processing |
| Pin, hide, search, sort | 🟡 | (UI only) | M1: ⏳ | |
| Settings remembered per app (stable ID) | ✅ | Settings persistence | ⏳ | |
| Helper processes grouped under their app | 🟡 | (needs real apps) | ⏳ | Uses an undocumented, read-only lookup |
| No full-volume burst when processing starts | ✅ | lab E11 (starts at the saved level) | n/a | The first ~40 ms of a cold start is unprocessed |
| Neutral apps never touched | ✅ | Planner: `neutralAppsAreNeverTapped` | n/a | |
| Keep turned-down apps ready (no onset) | 🟡 | (setting feeds the Planner's activity) | ⏳ | Keeps a pipeline running while idle |

## Routing and devices

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Per-app output: follow app, system output | ✅ | Planner: routing | Scenario D: ⏳ | |
| Preferred device with fallback | 🟡 | Planner: `preferredPicks…`, `preferredFallsBack…` | Scenarios D, F: ⏳ | |
| Several devices at once (multi-output) | 🟡 | Planner: `multiOutput…`; Output mapping (9 tests) | Scenario D: ⏳ | Up to 4 devices |
| Per-app balance and mono | ✅ | Processing chain: balance, mono | ⏳ (listening) | |
| Per-device software volume, balance, mono | ✅ | Composition | ⏳ | Applies only to apps Dually processes |
| Output and input picker, system volume and mute | 🟡 | (Core Audio calls) | ⏳ | |
| Device priority lists, automatic switching | 🟡 | (engine) | Scenario F: ⏳ | Acts on connect and disconnect only |
| Apps on aggregate devices | ⛔ | Planner: `aggregateOutputsAreSkippedWithAReason` | n/a | Aggregates can't be nested; listed in Diagnostics |
| Surround output for processed apps | ⛔ | n/a | n/a | Taps mix down to stereo |
| AirPlay outputs | 🟡 | n/a | ⏳ | Untested |

## Bluetooth

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Use the Mac's microphone when headphones connect | 🟡 | (engine; startup fix verified: no switch at launch) | Scenario E: ⏳ | Only at connect; an app can still pick the headset microphone |
| Warning when headphones drop to call quality, with a fix button | 🟡 | (UI) | Scenario E: ⏳ | |
| Dually never opens a headset microphone | ✅ | Measured: no input devices in use while processing (EXPERIMENTS) | n/a | |
| Restore the previous input after a call | 📋 | n/a | n/a | Dually switches once at connect, not around calls |

## Equalizer and effects

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| System-wide, per-device and per-app EQ | ✅ | Composition: `gainsMultiplyAndEQLayersConcatenate`; Biquad design | ⏳ (listening) | 10 bands per layer |
| 10-band graphic EQ | ✅ | Biquad design; Processing chain (+6 dB bell measures +6 dB) | ⏳ (UI) | |
| Parametric EQ (bell, shelves, pass, notch, band pass) | ✅ | Biquad design (4 tests) | ⏳ (UI) | |
| Preamp | ✅ | Processing chain: `Preamp attenuates before the EQ` | n/a | |
| 17 built-in presets, plus user presets | ✅ | EQ presets: `builtInsAreTenBandAndNeverClip…` | ⏳ (UI) | |
| Import and export (AutoEQ / Equalizer APO text, Dually JSON) | ✅ | EQ presets (10 tests, including clamping of hostile values) | ⏳ (UI) | 1 MB file limit; 10 filters |
| Night mode (compressor) | ✅ | Processing chain: compressor | ⏳ (listening) | |
| Loudness levelling | ✅ | Processing chain: loudness normaliser | ⏳ (listening) | Slow by design (~1.5 s glide) |
| Stereo width | ✅ | Composition: `effectsMapToDSPStages` | ⏳ (listening) | |

## Profiles, automation and control

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Profiles: save, update, switch, delete | 🟡 | (settings round trip) | ⏳ | Default devices aren't part of a profile |
| Automation: app running, call, device connected, schedule; revert when ended | ✅ | Automation (5 tests, including overlapping rules) | ⏳ (UI) | Schedules fire only while Dually runs |
| Global keyboard shortcuts (reset, panel, mic, anti-ducking, profiles) | 🟡 | (UI) | M3: ⏳ | |
| `dually://` URL scheme (for Shortcuts and scripts) | 🟠 | dually:// links (9 tests: parsing) | M6 ✅ (with the earlier `mezzo://` scheme); M7 ⏳ | Any app or web page can open a link; see the next row |
| Links can't unmute the microphone unless allowed (Settings → Shortcuts) | ✅ | dually:// links (gate: mute always, unmute only when allowed, `toggle-mic` while muted blocked, default off) | M7: ⏳ (banner) | |
| Native Shortcuts actions (App Intents) | 📋 | n/a | n/a | Needs an Xcode build ([KNOWN_LIMITATIONS](KNOWN_LIMITATIONS.md)) |
| Microphone mute (shortcut, menu, link) | 🟡 | (engine) | M3, M7: ⏳ | Stays muted after a crash |

## Reliability and safety

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Crash fail-safe (apps audible immediately) | ✅ | lab: `kill -9` while processing; audio back the next 20 ms; nothing left behind | Scenario H: ⏳ (real app) | |
| Emergency reset (⌃⌥⌘R, menu, link) | ✅ | lab soak: 25 resets with pipelines running, all rebuilt | M3: ⏳ (shortcut) | |
| Safe mode (two unclean exits, or Shift at launch) | 🟡 | (launch logic) | Scenario H step 5: ⏳ | |
| Watchdog: stalled IO released and retried | ✅ | lab E11d (found and fixed a stall on a Bluetooth start) | n/a | Doesn't detect a tap that delivers silence |
| Sleep and wake | 🟡 | (engine) | Scenario G: ⏳ | |
| Device unplugged mid-playback | 🟡 | Planner fallback tests | Scenario F: ⏳ | |
| coreaudiod restart recovery | 🟡 | (engine) | ⏳ | Not testable without admin rights |
| No leaks over long runs | ✅ | lab soak, 70 cycles: heap flat, `leaks` 0 (one leak found and fixed 2026-12-04) | Scenario K: ⏳ (a day of real use) | |
| Settings: atomic writes, migration, corrupt-file recovery | ✅ | Settings persistence (6 tests) | n/a | |
| Settings carried over from Mezzo (the app's earlier name), old folder kept | ✅ | Rename from Mezzo (6 tests) | M14 ✅ | The permission must be granted again ([PERMISSIONS.md](PERMISSIONS.md#after-the-rename-from-mezzo)) |
| Permission never mutes an app silently (probe first) | ✅ | Planner: permission safety; lab E11a | Scenario J: ⏳ | Can't tell "denied" from silence |
| Clean quit (SIGTERM, logout) | ✅ | M8 (2026-12-04) | n/a | |

## Interface

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| Menu bar panel (light and dark) | ✅ | Rendered with `--render-ui` and checked by eye | ⏳ (live) | |
| Settings window (8 tabs) | 🟡 | Tabs rendered | M1: ⏳ | The sidebar doesn't render offscreen |
| Onboarding with a permission request | 🟡 | Rendered | M2: ⏳ | |
| Diagnostics (status, skipped apps, events, copy report) | 🟡 | Rendered | ⏳ | |
| Accessibility (VoiceOver labels, keyboard sliders) | 🟡 | (labels in code) | M1: ⏳ | |
| Open at login | 🟡 | n/a | M4: ⏳ | |
| Support link (Settings → About → Buy Me a Coffee) | 🟡 | Rendered | ⏳ | Opens the page in the default browser; Dually itself makes no request |
| Localisation | 📋 | n/a | n/a | English only |

## Extras

| Feature | Status | Automated tests | Manual | Known limitations |
|---|---|---|---|---|
| DDC/CI external monitor volume | 🚫 | n/a | n/a | Needs private `IOAVService` on Apple silicon |
| Per-tab browser volume | ⛔ | n/a | n/a | macOS reports audio per process, not per tab |
| Recording audio | Not offered | n/a | n/a | By design: Dually never records |

## Distribution

| Item | Status | Checked | Known limitations |
|---|---|---|---|
| `.app` bundle with Info.plist, entitlements, icon, version | ✅ | `codesign --verify --strict`, launched | |
| Debug and Release builds | ✅ | `build-app.sh` and `build-app.sh --debug` | |
| Universal binary (arm64 + x86_64) | 🟡 | `lipo -archs` shows both | Not run on Intel (M12) |
| ZIP, DMG, SHA256SUMS | ✅ | `package.sh`; `hdiutil verify` | |
| CI workflow | 🟡 | Written, actions pinned | Never run (no GitHub repository yet) |
| Release workflow (sign, notarize, draft release) | 🟡 | Written | Never run; needs Developer ID secrets |
| Developer ID signing, hardened runtime, notarization | 🟠 | Scripts ready | Blocked on an Apple Developer account |
| Homebrew cask | 🟠 | `ruby -c` syntax check | Draft; needs a notarized release |
| Automatic updates (Sparkle) | 📋 | n/a | Decision recorded in [RELEASE.md](RELEASE.md#updates) |
| Uninstall: Remove Data and Quit | 🟡 | n/a | M5: ⏳ |

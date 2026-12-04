# Changelog

All notable changes to Dually. The format follows [Keep a Changelog](https://keepachangelog.com/),
and versions follow [Semantic Versioning](https://semver.org/).

## [0.1.0] - Unreleased

First version. Not yet signed with a Developer ID or notarized, so treat it as a development
build (see docs/INSTALLATION.md).

Dually was called Mezzo during development. Development builds of Mezzo move over automatically:
Dually copies their settings once and leaves the old folder in place (see "Moving from Mezzo" in
docs/INSTALLATION.md). macOS asks for the audio permission again because the app's identity changed.

### Added
- Menu bar mixer: per-app volume from 0 to 400 % (boost has a look-ahead limiter), mute, balance,
  mono, level meters, pin, hide, search and sort. Settings are remembered per app and helper
  processes are grouped under their app.
- Anti-ducking: other audio keeps your volume while a call app uses the microphone ("During
  calls", the default), or always. Your own level for other audio during calls, per-app overrides,
  automatic call detection with a manual override, and a list of apps that never count as a call.
- Per-app output routing: follow the app, always the system output, a preferred device with
  fallback, or several devices at once.
- Equalizer: 10-band graphic and 10-band parametric, system-wide, per output device and per app,
  with 17 built-in presets, your own presets, and import/export (Dually JSON, AutoEQ / Equalizer APO
  text). Effects: night mode (compressor), loudness levelling, stereo width.
- Devices: system output and input pickers, output volume and mute, software volume, balance, mono
  and EQ per output device, output and input priority with automatic switching.
- Bluetooth headsets: switches to the Mac's microphone when headphones connect (so they keep
  high-quality playback), and warns when they drop to call quality.
- Profiles with keyboard shortcuts, and automation: while an app is open, during a call, while a
  device is connected, or on a schedule, with "go back when it ends".
- Global shortcuts (no Accessibility permission needed): show panel, mute microphone, anti-ducking
  on/off, emergency reset (⌃⌥⌘R).
- `dually://` URLs for the Shortcuts app and scripts. Links can mute the microphone but can't unmute
  it unless you allow that in Settings → Shortcuts, because any app or web page can open a link.
- Reliability: sleep/wake and user-switch handling, watchdog for stalled pipelines, crash-loop
  safe mode (or hold Shift at launch), emergency reset, clean release of every app on quit.
- Onboarding, diagnostics with a copyable report, open at login, reset all settings, and
  "Remove Data and Quit" for uninstalling (removes the settings folder, preferences and login item).
- Settings → About has an optional "Support Dually" section with a button that opens Dually's Buy
  Me a Coffee page in your browser. Contributing doesn't unlock anything, and the app never asks.
- Imported presets and settings files are treated as untrusted: EQ frequency, gain, Q and preamp
  are limited to the editor's ranges, at most 10 filters are kept, and preset files over 1 MB are
  refused.
- Build, package (ZIP, DMG, SHA256SUMS), CI and a draft-only release workflow ready for
  Developer ID signing and notarization.
- `dually-lab`, a developer tool that measures the engine on a loopback device: onset, anti-ducking,
  CPU and memory, and a soak test for leaks and leftover taps.

### Security
- No network code, analytics or accounts. Audio is processed in memory and never recorded or saved.
- One permission (System Audio Recording) and one entitlement (audio input, for Developer ID builds).
- `dually://` links can't unmute the microphone unless you allow it (Settings → Shortcuts).
- Anti-ducking uses `AudioDeviceDuck`, a function macOS has but doesn't document. If a future macOS
  removes it, Dually says "Anti-ducking unavailable" and the other features keep working.

### Testing status
- 108 automated tests pass (DSP measured with real signals, the pipeline planner, settings, presets,
  links, output mapping). The engine was measured on a loopback device: anti-ducking held the level
  through a simulated call, memory stayed flat over long runs, and a crash released every app.
- Not yet checked with real call apps (FaceTime, Zoom, Teams, WhatsApp), two calls at once,
  Bluetooth headsets, sleep and wake, or a day of normal use. Tested on macOS 26.6.2 on Apple silicon
  only. docs/FEATURES.md lists what has been verified and how.

### Known issues
- Not signed with a Developer ID or notarized: macOS asks you to allow Dually the first time.
- About a second of ducking when a call starts in "During calls" mode.
- See docs/KNOWN_LIMITATIONS.md for the full list.

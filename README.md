# Mezzo

**Per-app volume, routing and EQ for macOS, and music that doesn't duck during calls.**

Mezzo is a free, open-source menu bar app. It works without an audio driver or kernel extension,
using the process taps Apple added in macOS 14.2.

<p align="center">
  <img src="docs/images/panel-light.png" width="360" alt="The Mezzo panel: output device and volume, an active call with FaceTime, and five apps with their own volume sliders and level meters">
  &nbsp;
  <img src="docs/images/panel-dark.png" width="360" alt="The same panel in dark mode">
</p>

> **Status: 0.1.0, development build.** Everything below is implemented. Most of it has been tested
> automatically or measured on a MacBook Air (M5, macOS 26.6.2), but real-call and real-hardware
> checks are still open. The [feature status matrix](docs/FEATURES.md) shows exactly what has been
> verified and how. Builds are **not yet signed with a Developer ID or notarized**.

## What it does

**Calls without ducking.** When an app uses the microphone for a call, macOS lowers ("ducks")
every other app on the same output by about 30 dB. Mezzo keeps the apps it processes at your
volume during calls, or at a level you choose. The call app itself is left completely alone.
→ [How it works](docs/AUDIO_ENGINE.md#anti-ducking)

**A mixer for every app.**
- Volume from 0 to 400 %, with a limiter so boosts don't clip.
- Mute, balance and mono for each app.
- Live level meters.
- Pin, hide, search and sort.

Settings are remembered per app, and helper processes (browser tabs, Electron renderers) count as
their app.

**Send apps where you want.** Each app can follow its own choice, follow the system output, play
on a preferred device with fallback, or play on several devices at once.

**Equalizer.**
- 10-band graphic or 10-band parametric.
- Works system-wide, per output device (correct your headphones once) and per app.
- 17 built-in presets, plus your own.
- Import and export in AutoEQ / Equalizer APO text format.
- Effects: night mode, loudness levelling and stereo width.

**Devices.**
- Pick the output and input, and set output volume and mute.
- Software volume, balance, mono and EQ per output device.
- Priority lists that switch the output or input automatically when devices come and go.
- Bluetooth headsets: Mezzo moves the input to the Mac's microphone when headphones connect, so
  they keep high-quality stereo. It also warns you when they drop to call quality.

**Profiles and automation.** Save the whole mix as a profile. Switch profiles from the menu, a
keyboard shortcut, the Shortcuts app, or a rule: while an app is open, during a call, while a
device is connected, or on a schedule. Rules can return to the previous mix when they end.

**Safe by design.**
- ⌃⌥⌘R releases every app immediately (emergency reset).
- After two unclean exits in a row, Mezzo starts paused. Holding Shift at launch does the same.
- If Mezzo quits or crashes, macOS gives every app its normal audio back at once (measured, see
  [testing](docs/TESTING.md)).

## Privacy

Mezzo has **no network code**, no analytics and no accounts. Audio passes through it in memory and
is never recorded or saved. It needs one permission, **System Audio Recording**, because macOS uses
that permission for any app that changes other apps' sound. See [Permissions](docs/PERMISSIONS.md).

## Install

Requires macOS 14.2 or later (Apple silicon or Intel).

Until there is a signed release, build it yourself. It takes about a minute and needs only Apple's
Command Line Tools:

```bash
xcode-select --install          # if you don't have the tools yet
git clone <this repository> mezzo && cd mezzo
scripts/build-app.sh
cp -R .build/app/Mezzo.app /Applications/
open /Applications/Mezzo.app
```

Details, including how to uninstall: [docs/INSTALLATION.md](docs/INSTALLATION.md).

## Use

Click the slider icon in the menu bar. Apps appear as they play sound. Click **›** on an app for
output, balance, mono, EQ and call behaviour. Right-click the menu bar icon for quick actions.

| Shortcut | Action |
|---|---|
| ⌃⌥⌘R | Emergency reset: release every app, pause processing |
| (set in Settings) | Show panel · Mute microphone · Anti-ducking on/off · Switch to a profile |

Scripts and the Shortcuts app can use `mezzo://` links, for example `open "mezzo://profile/Work"`.
The full list is under Settings → Shortcuts.

## Documentation

| | |
|---|---|
| [Features and status](docs/FEATURES.md) | What works, how it was verified, what's left |
| [Architecture](docs/ARCHITECTURE.md) · [Audio engine](docs/AUDIO_ENGINE.md) | How Mezzo is built |
| [Permissions](docs/PERMISSIONS.md) · [Security](docs/SECURITY.md) | What Mezzo can access, and why |
| [Testing](docs/TESTING.md) · [Performance](docs/PERFORMANCE.md) | Automated tests, manual procedures, measurements |
| [Troubleshooting](docs/TROUBLESHOOTING.md) · [Known limitations](docs/KNOWN_LIMITATIONS.md) | When something isn't right |
| [Installation](docs/INSTALLATION.md) · [Release process](docs/RELEASE.md) | Building, packaging, signing |
| [Research](docs/RESEARCH.md) | Competitors, user pain points, technical feasibility, experiments |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please report security issues privately
([SECURITY.md](SECURITY.md)).

## License

[MIT](LICENSE). No third-party code ([notices](THIRD_PARTY_NOTICES.md)).

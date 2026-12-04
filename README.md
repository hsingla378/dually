<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="Dually app icon">

# Dually

**Every sound. Independently.**

A free menu bar app for macOS that gives every app its own volume, output and EQ,<br>
and stops calls from turning the rest of your audio down.

**[getdually.vercel.app](https://getdually.vercel.app)**

[![CI](https://github.com/hsingla378/dually/actions/workflows/ci.yml/badge.svg)](https://github.com/hsingla378/dually/actions/workflows/ci.yml)
![macOS 14.2 or later](https://img.shields.io/badge/macOS-14.2%2B-blue)
![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-blue)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support-FFDD00?logo=buymeacoffee&logoColor=white)](https://buymeacoffee.com/himanshusingla)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="Dually's menu bar panel during a FaceTime call: Music, Safari and Podcasts each have their own volume while the call is left untouched">
</picture>

## Why Dually exists

I was on a video call with a friend when a Microsoft Teams meeting came in. I joined it, but I
couldn't hear anything in Teams while the other call was still going. That made me wonder why
macOS and each app get to decide what I hear, instead of me.

Dually started there. It has grown into a general audio tool for the Mac, built on one idea: **you
decide what you hear, how loud it is, and where it plays.**

## What it does

- **Per-app volume.** Give every app its own level from 0 to 400 %, mute it, or boost a quiet one.
  A limiter keeps boosted audio from clipping, and live meters show what each app is playing.
- **Calls without ducking.** When an app such as FaceTime, Zoom, Microsoft Teams or WhatsApp uses
  the microphone, macOS lowers every other app by about 30 dB. Dually keeps the apps it manages at
  your level during calls, or at a level you pick, and leaves the call app itself alone.
- **Send each app where you want.** Music to your headphones, a video to the speakers, or one app to
  several outputs at once, with a fallback when a device disconnects.
- **Equalizer and effects.** 10-band graphic or parametric EQ, system-wide, per device or per app,
  with 17 presets and AutoEQ / Equalizer APO import. Night mode, loudness levelling and stereo width.
- **Devices and microphones.** Pick outputs and inputs from the menu bar, set priorities for
  automatic switching, mute the microphone with a shortcut, and keep Bluetooth headphones in
  high-quality stereo by using the Mac's own microphone.
- **Profiles and shortcuts.** Save a whole mix as a profile and switch with a keyboard shortcut, a
  rule (while an app is open, during a call, when a device connects, on a schedule) or the
  Shortcuts app.
- **Native and light.** A SwiftUI menu bar app with no driver, no system extension and no admin
  password. Idle CPU is near zero, and it uses about 21 MB of memory.

Dually is new. Every feature above is implemented and the engine has 108 automated tests, but most
real-world scenarios, such as calls in Teams, WhatsApp and Zoom or Bluetooth headsets, still need
to be checked on real hardware. [Feature status](docs/FEATURES.md) lists what has been verified
and how.

## Screenshots

| <img src="docs/images/panel-light.png" width="360" alt="The mixer panel in light mode"> | <img src="docs/images/panel-dark.png" width="360" alt="The mixer panel in dark mode"> |
|---|---|
| The mixer | The mixer in dark mode |
| <img src="docs/images/app-options.png" width="360" alt="One app's options: output, balance, mono, equalizer and call behaviour"> | <img src="docs/images/settings-calls.png" width="400" alt="Call and anti-ducking settings"> |
| Each app's output, balance, EQ and call behaviour | Calls and anti-ducking |
| <img src="docs/images/settings-equalizer.png" width="400" alt="The equalizer for Music with the Bass Boost preset"> | <img src="docs/images/settings-devices.png" width="400" alt="Output devices and the output and input priority lists"> |
| Equalizer | Devices and priorities |

## Requirements

- macOS 14.2 (Sonoma) or later, the first version with the audio APIs Dually uses
- An Apple silicon or Intel Mac (universal app)
- One permission: **System Audio Recording**, which macOS requires for any app that changes other
  apps' sound

So far Dually has been tested on macOS 26 on Apple silicon only. Reports from other versions and
Intel Macs are very welcome.

## Install

**Download.** Releases are published on the [Releases page](https://github.com/hsingla378/dually/releases)
as a DMG and a ZIP, with SHA-256 checksums. Open the DMG and drag Dually to Applications.

The first releases aren't signed with an Apple Developer ID or notarized yet, so macOS asks you to
confirm the first time you open Dually: open it once, then click **Open Anyway** in System Settings
→ Privacy & Security. You don't need to turn off Gatekeeper. Details are in
[Installation](docs/INSTALLATION.md).

**Build from source.** It takes about a minute and needs only Apple's Command Line Tools:

```bash
git clone https://github.com/hsingla378/dually.git && cd dually
scripts/build-app.sh
cp -R .build/app/Dually.app /Applications/ && open /Applications/Dually.app
```

A Homebrew cask is prepared and will be submitted once releases are signed and notarized.

## Getting started

1. Open Dually. A slider icon appears in the menu bar and a welcome window opens.
2. Click **Ask macOS Now** and allow **System Audio Recording**.
3. Play something. Apps appear in the panel as they make sound; drag a slider to change one app.
4. Click **›** on an app for its output, balance, EQ and call behaviour. Settings live under the
   gear icon.

If something sounds wrong, **⌃⌥⌘R** releases every app at once. Quitting Dually, or a crash, gives
every app its normal sound back immediately.

## Privacy and security

- **Nothing leaves your Mac.** Dually has no network code, no analytics and no account. Audio passes
  through it in memory and is never recorded or saved.
- **One permission**, System Audio Recording, and nothing else. No driver, no helper tool, no admin
  rights.
- **Links can't unmute your microphone.** Shortcuts and scripts control Dually with `dually://`
  links. Because any app or web page can open one, links can mute the microphone but not unmute it,
  unless you allow that in Settings → Shortcuts.
- **Two undocumented macOS functions.** Anti-ducking relies on `AudioDeviceDuck`, which macOS has
  but doesn't document. If a future macOS removes it, Dually says so and everything else keeps
  working. Both functions are listed with the reasons in [Security](docs/SECURITY.md).

## Known limitations

- Not signed with a Developer ID or notarized yet.
- Tested only on macOS 26 and Apple silicon so far.
- When a call starts there's about a second of ducking before Dually restores your level ("Always"
  mode avoids it).
- Processed apps play in stereo, and per-tab browser volume isn't possible.
- English only, for now.

The full list, with reasons and workarounds, is in [Known limitations](docs/KNOWN_LIMITATIONS.md).

## Documentation

| For | Read |
|---|---|
| Installing, updating, uninstalling | [Installation](docs/INSTALLATION.md) |
| Fixing a problem | [Troubleshooting](docs/TROUBLESHOOTING.md) |
| What works and how it was checked | [Feature status](docs/FEATURES.md) · [Testing](docs/TESTING.md) |
| Permissions and privacy | [Permissions](docs/PERMISSIONS.md) · [Security](docs/SECURITY.md) |
| How it works | [Architecture](docs/ARCHITECTURE.md) · [Audio engine](docs/AUDIO_ENGINE.md) · [Performance](docs/PERFORMANCE.md) |
| Background research | [Research](docs/RESEARCH.md) · [Experiments](docs/EXPERIMENTS.md) |
| Making a release | [Release process](docs/RELEASE.md) |

## Roadmap

- Check every call scenario on real hardware: FaceTime, Zoom, Teams, WhatsApp, two calls at once,
  Bluetooth headsets, sleep and wake.
- Sign with a Developer ID and notarize, then publish the Homebrew cask.
- Automatic updates with Sparkle, once releases are signed.
- Native Shortcuts actions (App Intents).
- Testing on macOS 14 and 15 and on Intel Macs.
- Translations.

## Related projects

If Dually doesn't fit, these may: [SoundSource](https://rogueamoeba.com/soundsource/) (commercial,
per-app audio control), [Background Music](https://github.com/kyleneideck/BackgroundMusic) (free,
per-app volume and auto-pause using a virtual audio device), [eqMac](https://github.com/bitgapp/eqMac)
(system-wide equalizer and volume mixer) and [FineTune](https://github.com/ronitsingh10/FineTune)
(open-source per-app volume). How they work is compared in [Research](docs/COMPETITOR_MATRIX.md).

## Contributing

Bug reports with a diagnostics report (Settings → Diagnostics → Copy Report) are the most useful
contribution, especially results from call apps and hardware that hasn't been tested yet. See
[Contributing](CONTRIBUTING.md) for building, testing and the project's rules, and
[Security policy](SECURITY.md) for reporting vulnerabilities privately.

## Support development

Dually is developed independently, in the open. If it's become part of your day and you'd like to
support its development, you can [buy me a coffee](https://buymeacoffee.com/himanshusingla). It's
completely optional: contributing doesn't unlock anything, and Dually never asks. Bug reports and
test results from your Mac help just as much (see [Contributing](#contributing)).

## License

The license will be confirmed before the first public release. See [LICENSE](LICENSE) for the
current terms.

Dually is an independent project. Other products also use the name Dually; this project isn't
affiliated with them.

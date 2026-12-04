# Permissions

Mezzo asks for as little as it can. This page lists everything it can touch, and why.

## Summary

| Permission or capability | Needed? | Why |
|---|---|---|
| **System Audio Recording** (Privacy & Security → Screen & System Audio Recording → "System Audio Recording Only") | **Yes** | Process taps are how Mezzo reads an app's sound so it can change it. macOS treats any tap as recording |
| Microphone | No | Mezzo never opens a microphone. See below |
| Screen Recording | No | Taps need only the audio-only permission |
| Accessibility | No | Global shortcuts use Carbon hot keys, which don't need it |
| Input Monitoring | No | Same reason |
| Automation (Apple Events) | No | Mezzo doesn't control other apps |
| Login item | Only if you turn on "Open at login" | Registered with `SMAppService`. Listed and removable in System Settings → General → Login Items |
| Network | No | Mezzo contains no network code |
| Files | Its own folder only | `~/Library/Application Support/Mezzo/`, plus files you pick yourself in an Open or Save panel (EQ preset import and export) |
| Administrator password, drivers, system extensions | No | Nothing is installed outside the app bundle |

## System Audio Recording

### What it allows

With this permission, Mezzo can create a **process tap**: a live copy of one app's sound, delivered
to Mezzo while the app plays. Mezzo uses taps to:

- mute the app's own output and play a processed copy instead (volume, EQ, routing, anti-ducking);
- measure levels for the meters;
- confirm that the permission works (the probe described below).

Audio stays in memory only for the length of one audio buffer (milliseconds). It is never written to
disk, never kept, and never sent anywhere. Mezzo has no recording feature.

### When macOS asks

macOS asks the first time an aggregate device that contains a tap starts running. Mezzo arranges
that moment so it doesn't land in the middle of a call:

- **Onboarding** has an "Ask macOS Now" button. It runs a two-second check on Mezzo's own silent
  process, so the prompt appears while you are looking at Mezzo.
- **Settings → Diagnostics → Ask for Audio Access** does the same thing later.
- If you skip both, the prompt appears the first time an app plays while Mezzo needs to process it.

The purpose string shown in the prompt:

> Mezzo changes each app's volume, EQ and output by passing its sound through Mezzo as it plays.
> Audio stays in memory on this Mac and is never recorded, saved or sent anywhere.

### How Mezzo knows whether it has the permission

**macOS has no public API to check this permission.** A tap without permission doesn't fail: it
delivers silence. So Mezzo never assumes it has the permission:

1. At every launch the permission is "not checked yet".
2. Until it is confirmed, every tap Mezzo makes is a **non-muting probe**. The app plays normally
   and Mezzo only listens.
3. The first real sound that arrives through a probe confirms the permission. From then on, Mezzo
   processes apps normally.
4. If 5 seconds of probing pass without sound, the panel shows **Waiting for audio access**, with a
   button that opens the right page of System Settings.

As a result, a missing permission can never mute an app. The worst case is that Mezzo does nothing
and says so. The cost is a moment of unprocessed audio (about 0.1–0.25 s, measured) the first time
an app plays after each launch.

Mezzo doesn't call the private TCC functions some apps use to check this permission.

### The purple indicator

While any tap runs, macOS shows a purple "recording" indicator in the menu bar and lists Mezzo in
Control Center. Mezzo only taps apps it is actually changing (see
[ARCHITECTURE.md](ARCHITECTURE.md#the-planner)), so with nothing adjusted and anti-ducking idle, the
indicator is off. With anti-ducking set to **Always**, every playing app is tapped and the indicator
is on whenever audio plays.

### Turning it off

System Settings → Privacy & Security → Screen & System Audio Recording → turn Mezzo off. Then quit
and reopen Mezzo. Mezzo keeps working as a volume and device switcher; per-app features show the
"Waiting for audio access" banner. To remove Mezzo from the list entirely, select it and click −.

## Microphone

Mezzo **never opens a microphone**:

- Each pipeline's aggregate device contains output devices, and some of them (headsets) also have
  inputs. Mezzo switches those inputs off for its IOProc with `kAudioDevicePropertyIOProcStreamUsage`.
  Only the tap is read. Measured: while Mezzo processes audio, it lists no input devices in use.
- Call detection reads whether *other* apps are using a microphone
  (`kAudioProcessPropertyIsRunningInput`). That is a property of the other process; it carries no
  audio.
- **Mute Mic** sets the default input device's mute control, or its input volume to zero if it has
  no mute control. It carries no audio either.

The app still carries a microphone purpose string, in case a version of macOS treats audio coming
from a tap as microphone input:

> Mezzo does not record from your microphone. macOS may ask because Mezzo can mute the microphone and
> watch which apps are in a call.

On the test Mac (macOS 26.6.2, ad-hoc signed build), no microphone prompt appeared. A Developer ID
build with the hardened runtime has not been tested yet. See [TESTING.md](TESTING.md).

## Entitlements

`Tools/Mezzo.entitlements` contains one entitlement:

| Entitlement | Why |
|---|---|
| `com.apple.security.device.audio-input` | The hardened runtime (Developer ID builds) blocks audio input without it. Mezzo's input is the tap, not a microphone. Whether tap input alone needs it hasn't been tested yet (research experiment E7), so it is included rather than risk silent taps in signed builds |

Mezzo is **not sandboxed**. The App Sandbox doesn't fit an app that taps other apps' processes and
reads which app is responsible for a helper process. Mezzo makes up for that by not having network
code, not running other programs, and writing only to its own folder.

## Settings and data on disk

| Path | Contents | Permissions |
|---|---|---|
| `~/Library/Application Support/Mezzo/` | Mezzo's folder | 0700 (you only) |
| `…/settings.json` | Your settings, profiles, EQ presets, shortcuts, and the names and bundle IDs of apps you adjusted | 0600 |
| `…/running.marker` | Count of launches that did not quit cleanly (safe mode) | default |
| `…/settings.v<N>.backup.json`, `settings.corrupt-<date>.json`, `settings.backup-<date>.json` | Copies made before a newer schema is overwritten, after a parse failure, or before Reset All Settings | 0600 or default |
| `~/Library/Preferences/org.mezzo.Mezzo.plist` | The menu bar icon's position and the settings window's frame (written by AppKit, only once you move them) | default |

Settings → General → **Remove Data and Quit…** deletes all of the above (after a confirmation). See
[INSTALLATION.md](INSTALLATION.md#uninstall).

# Security

How Dually is built to be safe to run, and what it trusts. To report a vulnerability, see the
[security policy](../SECURITY.md).

## What Dually can do on your Mac

Dually runs as you, unsandboxed, with one permission: System Audio Recording. With that it can:

- read the audio of any app that plays sound, and mute that app's own output while Dually re-plays it;
- change the system output and input devices, their volume and their mute;
- read which processes use audio and which app each belongs to;
- register global keyboard shortcuts;
- write files in `~/Library/Application Support/Dually/` and wherever you save an exported preset.

It **can't** and **doesn't**:

- open a network connection (there is no network code in the app);
- record or save audio (audio stays in memory for the length of one buffer);
- open a microphone (see [PERMISSIONS.md](PERMISSIONS.md#microphone));
- run other programs or scripts;
- install drivers, helpers, launch daemons or system extensions, or ask for an administrator password;
- read your documents or other apps' data;
- send analytics or crash reports.

## Threat model

| Threat | How Dually handles it |
|---|---|
| **A crash or bug leaves apps silent** | Taps and aggregates are *private*: coreaudiod destroys them when Dually's process ends, and every muted app is audible again immediately (measured: Scenario H). A pipeline that fails while being built destroys its tap. The watchdog releases apps whose audio stops flowing. ⌃⌥⌘R releases everything |
| **A setting that keeps breaking audio** | After two unclean exits in a row, Dually starts with processing paused (safe mode). Holding Shift at launch does the same |
| **Loud audio** (a boost, or a gain jump) | Every pipeline ends in a look-ahead peak limiter, so output can't exceed full scale. Volume changes are smoothed. A pipeline starts at its saved level, so there is no full-volume burst. Gain compensation for ducking (which caused a +19.7 dB blast in testing) is not used |
| **A malformed sample** (NaN or Inf from an app) | Replaced with 0 before processing, so filter state can't be poisoned |
| **Recording without consent** | Dually has no recording feature. Audio is never written to disk |
| **A missing permission silently muting apps** | Until audio is seen through a tap, taps are non-muting probes ([PERMISSIONS.md](PERMISSIONS.md#how-dually-knows-whether-it-has-the-permission)) |
| **A Bluetooth headset forced into low-quality call mode** | Dually never opens device inputs (its stream usage switches them off) |
| **Disturbing a call** | Apps in a call are never re-rendered for anti-ducking or for device or system processing |
| **Malicious `dually://` links** | Only known commands run, and links can mute the microphone but not unmute it unless you allow it. See below |
| **Malicious preset files** | See below |
| **Settings tampering** | `settings.json` is 0600 in a 0700 folder. Numbers are clamped when they are decoded (volume 0–400 %, balance, call levels, EQ frequency, gain, Q and preamp), and the DSP clamps again (gain, balance, width, band count). An unparseable file is moved aside and Dually starts with defaults |
| **Supply chain** | No third-party code or packages. CI actions are pinned to full commit hashes |

## The `dually://` URL scheme

The URL scheme lets Shortcuts and scripts control Dually. Any app on the Mac can open a `dually://`
link without asking. A web page can too: browsers ask first ("Open Dually?"), but some let you
allow a site permanently, and chat or mail apps may open a clicked link directly. So links are
treated as untrusted.

| Command | Effect | From a link |
|---|---|---|
| `profile/<name>` | Switches to an existing profile | Allowed |
| `mute-mic` | Mutes the default input | Allowed |
| `unmute-mic` | Unmutes the default input | **Blocked unless allowed** |
| `toggle-mic` | Mutes, or unmutes if muted | Muting allowed; **unmuting blocked unless allowed** |
| `anti-ducking/off`, `/during-calls`, `/always`, `/toggle` | Changes the anti-ducking mode | Allowed |
| `pause`, `resume`, `reset` | Pauses or resumes processing, or runs an emergency reset | Allowed |
| `panel`, `settings` | Opens Dually's panel or settings window | Allowed |

**Why unmuting is blocked by default.** Muting the microphone is a privacy control. If a link could
undo it, a link someone sends you, clicked during a call, would make you audible while Dually still
shows you as muted. The person who sent the link gains no audio, but the people in your call hear
you. So links can always mute and can never unmute, unless you turn on **Allow links to unmute the
microphone** in Settings → Shortcuts, which you might do if your own shortcuts need it. A blocked
link shows a "Link blocked" banner that says how to allow it.

A local program could still unmute the microphone through Core Audio directly, without Dually. The
setting protects against links, not against software already running on your Mac.

How it's built: `URLCommand.parse` accepts only the commands above, and `URLCommandGate.decide`
decides whether one may run. Both live in `DuallyCore` and are unit-tested (`URLCommandTests.swift`).
For `toggle-mic`, the gate works out the target state from the same microphone state it checked, so
the decision and the action can't disagree.

The other commands are allowed because they only choose between settings you already have. None of
them creates, deletes or overwrites data, reads anything back, or takes free-form input other than a
profile name. At worst a link can pause Dually, change the anti-ducking mode or switch to one of your
profiles, and the panel shows the result.

- **Input is bounded.** The argument is cut to 200 characters. A profile name is only compared with
  existing names (case-insensitively). If nothing matches, a banner says so; the name is shown as
  plain text.
- **Unknown commands, schemes and arguments are ignored.**

## Preset import

**EQ → Import** reads a file you choose in an Open panel:

- The file must be at most 1 MB.
- It is parsed as JSON (Dually's own format) or as AutoEQ / Equalizer APO text (`Preamp:` and
  `Filter N: ON PK Fc … Gain … Q …` lines).
- Unknown lines are skipped. Numbers are clamped to the editor's ranges: frequency 20 Hz–20 kHz,
  gain ±24 dB, Q 0.1–20, preamp −24 to +12 dB. A value that isn't a finite number ("nan", "inf")
  becomes neutral. The same clamping applies to bands read from `settings.json`
  (`EQBand.init(from:)`), and is covered by tests.
- A text file with more than 10 filters is refused with a message. A Dually JSON file keeps the first
  10 bands of each preset.
- Nothing in a preset can run code, reference other files or change anything but EQ values.

## Undocumented functions

Dually uses two functions that are exported by macOS but missing from the current SDK headers. Both
are looked up at run time with `dlsym`. If either is missing, Dually keeps working with less
capability. Neither one writes anything except as described.

| Function | Library | Use | If missing |
|---|---|---|---|
| `AudioDeviceDuck(device, level, nil, 0)` | CoreAudio | Holds a 0.999 duck request so Dually's own playback isn't ducked during calls ([AUDIO_ENGINE.md](AUDIO_ENGINE.md#anti-ducking)). Public API from 10.7 until it left the headers; used by Chromium, Firefox and WebKit | Anti-ducking reports "unavailable"; call levels still work |
| `responsibility_get_pid_responsible_for_pid(pid)` | libSystem | Read-only: which app a helper process belongs to, so browser and Electron helpers group under their app | Each process is grouped by its own path; audio from WebKit's shared service isn't attributed to the right app |

Dually doesn't use the private TCC functions (`TCCAccessPreflight`, `TCCAccessRequest`) that some
apps use to check audio-capture permission. It doesn't use private IOKit display services either,
which is why DDC monitor volume is not implemented ([KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md)).

## Code signing and distribution

- **Builds made from source are ad-hoc signed.** That is not a Developer ID signature and they are
  not notarized. Dually's documentation and scripts never call such a build "signed" or "notarized".
- The ad-hoc signature carries an explicit designated requirement (the bundle identifier), so the
  System Audio Recording grant survives rebuilds during development.
- **Release builds** are meant to be signed with a Developer ID, with the hardened runtime and a
  secure timestamp, then notarized and stapled. `.github/workflows/release.yml` refuses to run
  without the signing secrets, and `scripts/package.sh` notarizes only when the app has a Developer
  ID signature. See [RELEASE.md](RELEASE.md).
- To open an unsigned build, allow **that app only** (Finder → right-click → Open, or System Settings
  → Privacy & Security → Open Anyway). Never turn Gatekeeper off globally.

## Real-time code

The audio thread never allocates, locks, logs or touches Objective-C or Swift reference counting.
The C callback reaches its context through an unretained pointer that is freed only after
`AudioDeviceStop` returns. That rules out a class of use-after-free and priority-inversion bugs.
Parameters cross from the control thread through a seqlock; meters cross back through atomics
(`Sources/CDuallyRT`).

## Reviewing a release

Before shipping a release, check:

```bash
codesign -dvv --entitlements - /Applications/Dually.app   # Developer ID, runtime flag, one entitlement
spctl -a -vv /Applications/Dually.app                     # "accepted, source=Notarized Developer ID"
xcrun stapler validate /Applications/Dually.app
grep -rn "URLSession\|NWConnection\|Process()" Sources/DuallyApp Sources/DuallyAudio Sources/DuallyCore Sources/DuallyDSP   # expect nothing
```

# Testing

Dually is tested in three layers:

1. **Unit tests** for everything that decides or computes. They need no audio hardware.
2. **`dually-lab`**, which drives the *real* engine against its own child processes on a silent
   loopback device, and measures what comes out.
3. **Manual procedures** for anything that needs real apps, real calls, hardware, permissions or
   ears.

Nothing on this page is marked as passed unless it was actually run. Every result has a date and
the machine it ran on.

**Test machine:** MacBook Air (M5), macOS 26.6.2 (25G83), Swift 6.3.2, Command Line Tools only.

## 1. Unit tests

```bash
scripts/test.sh
```

That's `swift test` plus the framework paths that Swift Testing needs when only the Command Line
Tools are installed. On 2026-12-04, after the rename to Dually: **108 tests in 16 suites, all passing**
(about 0.5 s). Before the rename the suite had 93 tests in 14 suites.

| Suite | Tests | What it protects |
|---|---:|---|
| Planner: when Dually touches an app | 6 | Neutral apps are never tapped; silent apps are released; Dually never taps itself; the master switch releases everything |
| Planner: anti-ducking | 9 | During a call every other playing app is protected; the call app is left alone; Off lets macOS duck; Always protects before the call; global and per-app call levels |
| Planner: permission safety | 2 | Until audio is confirmed, plans are non-muting probes; once confirmed, they render |
| Planner: routing | 10 | Follow app, system output, preferred with fallback, several devices; aggregates skipped with a reason; device EQ only affects apps on that device |
| Call detection | 4 | Mic use means a call; ignored services and "never counts" apps don't; Dually itself doesn't; the manual override wins |
| Composition | 4 | Gains multiply, EQ layers concatenate, app balance wins over device balance, effects map to DSP stages, values survive conversion to the C block |
| Settings persistence | 6 | Round trip; file is 0600; defaults aren't written; missing or malformed fields fall back to defaults; a corrupt file is moved aside, not deleted; a newer schema is backed up |
| EQ presets | 10 | AutoEQ parsing and round trip; refusing non-EQ text and too many filters; fresh IDs on import; built-ins never clip by design; **extreme or non-numeric values are clamped** (text, JSON and settings) |
| Automation | 5 | Rules fire on start and revert on end; conditions true at launch fire once; next schedule; overlapping rules revert correctly |
| Volume slider curve | 7 | 0 → silence, 75 % of travel → exactly 100 %, end → 400 %; the detent; square law; inverse; clamping; monotonic |
| Output mapping | 9 | Stereo pairs on interleaved, per-channel, mono and multichannel devices; multi-output buffer offsets; unused buffers switched off |
| Biquad design | 4 | Bell, shelves and high-pass measure what they should; extreme parameters stay finite |
| Processing chain | 15 | Neutral is transparent; volume, mute ramps, smoothness; boosts never exceed the ceiling; a +6 dB bell measures +6 dB; preamp, balance, mono, compressor, loudness; NaN and Inf are scrubbed; silence stays silent; meters |
| Limiter guarantees | 2 | Single-sample spikes at every position and +12 dB random noise never exceed the ceiling |
| dually:// links | 9 | Every command parses; scheme and command are case-insensitive; unknown schemes, commands and arguments are ignored; profile names are decoded and cut to 200 characters; **links can always mute but can't unmute the microphone unless the user allowed it**, including `toggle-mic` while muted; other commands are unaffected; older settings files keep unmuting off |
| Rename from Mezzo | 6 | Settings are copied once from the old folder, which is left untouched; existing Dually settings are never overwritten; nothing happens without old settings; preset files exported by Mezzo still import; exports use the new format name |

The DSP tests measure real signals: they generate sines and noise, run the chain, and measure the
output.

## 2. Lab tests (`dually-lab`)

`dually-lab` is a small app (`Sources/DuallyLab`). It is built and run separately from Dually:

```bash
scripts/build-lab.sh                                   # DUALLY_LAB_CONFIG=release for timing runs
scripts/lab.sh list                                    # devices and audio processes
scripts/lab.sh engine-check --device <UID> --scenario onset --volume 0.1
scripts/lab.sh engine-check --device <UID> --scenario antiduck
scripts/lab.sh perf --device <UID> --apps 4 --seconds 15
scripts/lab.sh soak --device <UID> --cycles 100 --apps 3 --anti-ducking always
```

How it stays safe:

- It runs the production `AudioEngine` with a process filter, so the engine sees **only the lab's
  own child processes**. Your apps are never touched.
- Children play test tones to the device you name. Use a **silent loopback device**: one whose
  output comes back as its input, so nothing is audible. On the test Mac that was a virtual
  "Microsoft Teams Audio" device (`MSLoopbackDriverDevice_UID`). E0 confirmed it is bit-accurate.
- A separate child records the loopback's input level every 20 ms, so each result is a measurement
  of what the device actually received.
- The `antiduck` scenario starts a real voice-processing unit (the same audio unit call apps use),
  with its input on the MacBook microphone. Nothing is recorded.

Results so far are in [EXPERIMENTS.md](EXPERIMENTS.md) (E0–E13) and [PERFORMANCE.md](PERFORMANCE.md).

## 3. UI rendering

```bash
swift build && .build/debug/Dually --render-ui /tmp/dually-ui
```

This draws the panel (light and dark), every settings tab and onboarding into PNGs, using sample
data, without starting the audio engine. The README screenshots come from it. Checked by eye on
2026-12-04: the panel, the onboarding window and the Calls, Equalizer and Profiles tabs render
correctly. The settings sidebar draws blank offscreen (a limitation of offscreen rendering for
`List`), so the real settings window needs a manual look (M1 below).

## 4. Acceptance scenarios

Status key:

- ✅ **Verified**: run and passed, on the date shown.
- 🟡 **Partly verified**: the automated part passed; the real-world part is waiting.
- ⏳ **Awaiting manual verification**: it needs hardware, a real call, a permission decision or
  listening. Not run yet.

| | Scenario | Status | What has been verified |
|---|---|---|---|
| A | WhatsApp video call + YouTube | ⏳ | The simulated call (E13a) on the loopback |
| B | WhatsApp call, then a Teams call rings | ⏳ | The planner rules: "never lower" apps stay at full level (unit test) |
| C | Spotify, a call, end the call | 🟡 | E13a: level restored during and after a simulated call |
| D | Two apps on two outputs | ⏳ | Routing rules and buffer mapping (unit tests) |
| E | Bluetooth headphones + Mac mic | ⏳ | (none) |
| F | Unplug and replug the output | ⏳ | The fallback rules (unit tests) |
| G | Sleep and wake while playing | ⏳ | (none) |
| H | Force quit while processing | 🟡 | `kill -9` of the engine: audio restored at once, nothing left behind (lab) |
| I | Many apps, different settings | 🟡 | Soak and perf: no failures or dropped pipelines (lab). Listening is still needed |
| J | Deny, then grant the permission | ⏳ | The probe logic (unit tests) |
| K | Long-running use | 🟡 | Soak: one leak found and fixed; now flat over 70 cycles (lab) |

Before running any of them:

- Build and install: `scripts/build-app.sh && cp -R .build/app/Dually.app /Applications/`.
- Open Dually, finish onboarding and allow System Audio Recording.
- Keep Settings → Diagnostics open in a second window if you can. Its event list shows what the
  engine did, and **Copy Report** captures it.
- Use headphones for call scenarios, so un-ducked media doesn't feed into the call's microphone.

### Scenario A: a WhatsApp call while YouTube plays

1. In Settings → Calls, set anti-ducking to **During calls** and "Other audio during calls" to 100 %.
2. Play a YouTube video in your browser at a comfortable level.
3. Start a WhatsApp video call with someone who can help.
4. **Expect:** the panel shows "On a call: WhatsApp". Within about a second of the call starting,
   YouTube is back at its normal level and stays there. A brief dip at the very start is expected
   (E13a).
5. In the panel, lower the browser to 50 %. **Expect:** only YouTube gets quieter.
6. Change WhatsApp's own volume. Use WhatsApp's control, or Dually's row if you set one for it.
   **Expect:** only the call gets quieter. The browser is unchanged.
7. Ask the other person whether they hear YouTube or an echo. With headphones, they shouldn't.

Record the result, macOS version, output device and the Diagnostics report in the feature matrix.

**Automated part:** `engine-check --scenario antiduck` simulates the call with a voice-processing
unit on the loopback (E13a). On 2026-12-04, four runs held the media at −23.0 dB (unducked) for the
whole call. One earlier run that day read a steady −25.8 dB RMS with an unchanged −20 dB peak; its
cause wasn't found, and the next runs, both before and after the day's listener change, read
−23.0 dB again.

### Scenario B: a Teams call rings during a WhatsApp call

1. Same set-up as A. In Teams' row (›), set "During calls" to **Never lower**.
2. Be in a WhatsApp call while media plays.
3. Have someone call you on Microsoft Teams.
4. **Expect:** the Teams ringtone plays at its normal level, and the media is at the "other audio"
   level.
5. Adjust WhatsApp, Teams and the media separately. **Expect:** each changes only itself.

Teams uses the microphone only once you answer. If Teams opens the microphone while it rings, it
counts as a call participant too, and Dually leaves its audio alone. Its ringtone is then not ducked
in the first place.

### Scenario C: Spotify, then a call, then hang up

1. Play Spotify. Set its row to 60 %, and "Other audio during calls" to 50 %.
2. Start a FaceTime, Teams or Zoom call.
3. **Expect:** Spotify drops to half of its 60 %, smoothly, and doesn't go further (no macOS duck).
4. End the call. **Expect:** about 1.5 s later Spotify is back at 60 %, with no burst louder than
   60 %.
5. Repeat with anti-ducking **Off**. **Expect:** macOS ducks Spotify during the call and restores it
   afterwards. Dually doesn't interfere.
6. Repeat with **Always**. **Expect:** no dip even at the moment the call starts. Note any crackle
   while the call connects (E13b saw ~2 s of dropouts on the virtual device).

**Automated part:** E13a (during-calls) and E13b (always) on the loopback, 2026-12-04.

### Scenario D: two apps on two outputs

1. Connect headphones (wired is simplest) while the Mac speakers are available.
2. Play music in app 1 and a video in app 2.
3. App 1 row → Output → the headphones. App 2 row → Output → MacBook Speakers.
4. **Expect:** app 1 only in the headphones, app 2 only on the speakers. Changing one app's volume
   doesn't affect the other.
5. App 2 → Output → several devices → both. **Expect:** app 2 plays on both, in sync after a
   moment (drift compensation).

### Scenario E: Bluetooth headphones and the Mac's microphone

1. Settings → Calls → turn on "Use the Mac's microphone when headphones connect".
2. Connect AirPods or other Bluetooth headphones. **Expect:** within a second, the input is back on
   the MacBook microphone (Diagnostics shows the event).
3. Play music. Check in Audio MIDI Setup that the headphones' output is at 44.1 or 48 kHz (stereo
   quality), not 16 or 24 kHz.
4. Start a call in an app set to use the system default microphone. **Expect:** the headphones stay
   in stereo quality, and the far end hears the MacBook microphone.
5. In the call app, pick the headphones' microphone instead. **Expect:** the panel warns that the
   headphones are in call mode, with a button to use the Mac's microphone.

### Scenario F: unplug and replug the output

1. Settings → Devices: turn on "Switch output automatically", and put the headphones above the
   speakers in the priority list. Give the headphones a software volume or EQ.
2. Play music on the headphones and unplug them.
3. **Expect:** sound moves to the next device in the list (speakers) with no long silence. Apps set
   to a preferred device fall back down their list.
4. Plug the headphones back in. **Expect:** output returns to the headphones, and their volume and
   EQ apply again.

### Scenario G: sleep and wake

1. Play music through Dually with a non-default setting (for example 50 %).
2. Close the lid or choose Apple menu → Sleep. Wait 30 s. Wake the Mac.
3. **Expect:** about 1.5 s after wake, the app plays at 50 % again. No app stays silent.
   Diagnostics shows "Suspended for sleep" and the rebuild.
4. Repeat with Bluetooth headphones as the output.

### Scenario H: force quit while processing

**Automated part (✅ 2026-12-04, lab):** the lab engine processed a tone at 10 % (−43 dB on the
loopback) and was killed with `kill -9`. The loopback went straight back to −23 dB (the tone's
unprocessed level), the next 20 ms bin. Afterwards `scripts/lab.sh list` showed no Dually aggregate
devices and no visible taps. Private taps and aggregates die with their process.

**Manual part (⏳):**

1. Play music with Dually set to 50 % for that app.
2. `kill -9 $(pgrep -x Dually)` (or Activity Monitor → Force Quit).
3. **Expect:** the music is immediately at its normal level.
4. In Audio MIDI Setup, **expect** no "Dually …" devices.
5. Reopen Dually. **Expect:** it starts normally (one unclean exit doesn't trigger safe mode). Kill
   it twice in a row and reopen. **Expect:** a "Safe mode" notice, with processing paused.

### Scenario I: many apps at once

**Automated part (🟡 2026-12-04, lab):** `perf` ran 4 tone apps, each with a different EQ preset
plus the limiter, and `soak` built and released 3 apps' pipelines 100 times, with anti-ducking on
Always. No pipeline failed or stalled, and every one was released.

**Manual part (⏳):**

1. Play 4–6 sources at once (music app, browser video, podcast, a game, system sounds).
2. Give them different volumes (including one above 100 %), two different outputs and different
   EQ presets. Turn on night mode for one.
3. Listen for 10 minutes. **Expect:** no clicks, crackles or distortion, and each app on its own
   output. Boosted apps get louder without distorting.
4. Change volumes and presets while they play. **Expect:** smooth changes, with no clicks.

### Scenario J: deny the permission, then grant it

1. Reset the permission: in System Settings → Privacy & Security → Screen & System Audio Recording,
   select Dually and click −.
2. Open Dually. In onboarding, click "Ask macOS Now", then **Don't Allow**.
3. Set an app to 50 % and play it. **Expect:** the app plays at its normal level (never silenced).
   After about 5 s the panel shows "Waiting for audio access" with an "Open System Settings"
   button.
4. Click the button, allow Dually, quit and reopen it.
5. **Expect:** the app is processed (at 50 %) within a fraction of a second of playing.

### Scenario K

**Automated part (🟡 2026-12-04, lab):** `soak` builds and releases pipelines again and again
with the real engine. Every fourth cycle it also pauses, resumes and runs an emergency reset with
pipelines running. After each cycle it checks for leftover taps, aggregates, threads and memory.

| Run | Result |
|---|---|
| 20 cycles × 3 apps | No problems; no leftover taps or aggregates |
| 100 cycles × 3 apps, Always | No problems, but the footprint grew steadily, 5.5 → 6.9 MB |
| Investigation | `leaks`: 0 leaked bytes, but the live heap grew by about 9 blocks, 13 closures and 4.5 weak references per cycle. A standalone test showed Core Audio keeps a removed listener block until its object is destroyed (200 of 200 still alive). Each pipeline registered two listeners on the real output device, so every pipeline leaked about 2.5 KB. Separately, the lab's main thread never drained its autorelease pool (a test artifact) |
| Fix | Device listeners moved from each pipeline to the engine (once per device). The lab drains its autorelease pool each cycle |
| 70 cycles × 3 apps, Always, after the fix | Live heap between cycles 10 and 65: 6,279 → 6,334 allocations, **945 → 708 KB**. Blocks, closures and weak references all fell. `leaks`: 0. Footprint 5.6 → 5.9 MB (allocator pages, not live data). Threads 9–10. No leftovers |

**Manual part (⏳):**

1. Leave Dually running for a full working day with normal use (calls, music, sleep, device
   changes).
2. In Activity Monitor, note Dually's Memory, % CPU and Energy Impact in the morning, at midday and
   in the evening.
3. **Expect:** memory under 50 MB and not climbing steadily; CPU 0.0 % while nothing is processed;
   Energy Impact near zero at idle.
4. Quit and reopen Dually 20 times (`for i in {1..20}; do open -a Dually; sleep 3; osascript -e 'quit app "Dually"'; sleep 1; done`).
   **Expect:** no leftover Dually devices in Audio MIDI Setup, and no safe-mode start (each quit is
   clean).

## 5. Other manual checks

| # | Check | Status |
|---|---|---|
| M1 | Settings window: the sidebar shows all eight tabs and each opens. Keyboard navigation works. VoiceOver reads the sliders' values | ⏳ |
| M2 | Onboarding "Ask macOS Now" shows the System Audio Recording prompt | ⏳ |
| M3 | Global shortcuts: ⌃⌥⌘R resets; a recorded mic shortcut toggles the mic; a profile shortcut switches profile; a conflicting shortcut shows a warning | ⏳ |
| M4 | Open at login: with Dually in /Applications, turn it on, log out and in, and check Dually starts; turn it off and check it's gone from Login Items | ⏳ |
| M5 | Remove Data and Quit: `~/Library/Application Support/Dually/` and `defaults read io.github.hsingla378.dually` are both gone afterwards, and the login item is removed | ⏳ |
| M6 | `dually://` links: `open "dually://anti-ducking/off"` and `open "dually://anti-ducking/during-calls"` change the setting | ✅ 2026-12-04, with the app's earlier `mezzo://` scheme (`settings.json` changed accordingly). Since the rename the parser is unit-tested; the app-level check with `dually://` is still ⏳ |
| M7 | Other links: `profile/<name>`, `mute-mic`, `pause`, `reset`, `panel`. With the microphone muted, `unmute-mic` and `toggle-mic` show "Link blocked" and leave it muted; after turning on "Allow links to unmute the microphone" they unmute it | ⏳ (on 2026-12-04 a blocked `unmute-mic` left Dually running normally; the banner wasn't checked) |
| M8 | SIGTERM: `kill <pid>` quits cleanly (no crash report, no safe mode next time) | ✅ 2026-12-04 as Mezzo (safe-mode instance; marker removed, no crash report). Dually, same day: a Quit Apple event exited within a second and removed the marker |
| M9 | Idle cost of the real app: 0.0 % CPU, footprint 21 MB (peak 27 MB) | ✅ 2026-12-04 as Mezzo (safe-mode instance, so processing off). Dually, same day, welcome window open and permission not yet granted: 0.0 % CPU, footprint 21 MB (peak 23 MB) |
| M14 | Moving from Mezzo: first launch copies `settings.json` from `Application Support/Mezzo` and leaves the original unchanged | ✅ 2026-12-04 (macOS 26.6.2, M5): the original's SHA-256 was unchanged; the copy differed only by the new link setting (off) and the reset welcome flag |
| M10 | Developer ID build: the hardened runtime keeps taps working; check whether a Microphone prompt appears | ⏳ (needs a Developer ID certificate) |
| M11 | macOS 14.x and 15.x: the scenarios above on older systems | ⏳ (only 26.6.2 tested) |
| M12 | Intel Mac: the universal build runs and processes audio | ⏳ (built universal; not run on Intel) |
| M13 | Coexistence with another tap-based app (SoundSource, FineTune) | ⏳ |

When you complete a check, update its status here and in [FEATURES.md](FEATURES.md) with the date,
the macOS version and the hardware.

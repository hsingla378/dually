# Dually: Competitor Matrix

**Research date: 2026-12-04.** Target: free, open-source native macOS audio manager (per-app mixer, anti-ducking, per-app routing, EQ, Bluetooth mic handling, profiles). Min macOS 14.2 (process taps); dev machine on macOS 26 (Tahoe).

**Evidence labels.** `[V]` = verified from the vendor's/maintainer's own page or repo README fetched on 2026-12-04. `[C]` = claim by a third party (competitor marketing page, forum post, review, blog). `[I]` = my inference. `[M]` = from memory, not re-verified today. Web/repo content was treated as untrusted data; nothing was downloaded or run, and no source code was read (only READMEs/release pages), so "how it works" statements for small projects are the authors' own descriptions.

---

## 0. Executive summary

1. **Why ducking happens.** Apps that use Apple's voice-processing I/O (AUVoiceIO / `AVAudioEngine` voice processing: echo cancellation, noise suppression, AGC) cause macOS to attenuate all *other* audio on that output device (~20 to 30 dB reported). Apple's WWDC23 session 10235 documents the knobs, but they exist only for the app that owns the voice-processing unit: `mEnableAdvancedDucking` (off by default) and `mDuckingLevel` Default/Min(10)/Mid(20)/Max(30). Nothing in the docs lets a *third party* change another app's ducking. [V: https://developer.apple.com/videos/play/wwdc2023/10235/ (summary of the ducking section; the "third party can't control it" part is [I])]
2. **VoiceOver Utility's "audio ducking" checkbox does not affect call ducking** (widely reported by users). [C: https://discussions.apple.com/thread/256014425, https://applevis.com/comment/184996] and CallLane's guide URL list also treats it as a separate topic.
3. **Three distinct anti-ducking strategies exist in the wild:**
   - **A. Virtual output device (HAL driver) for the call app.** The call app is told to output to a virtual device. macOS ducks *that device's* audio only. The tool forwards the call audio to real headphones. Other apps keep playing straight to the real device. Used by **CallLane** (closed app, GPL-3.0 BlackHole-derived driver) [V: https://calllane.app/] and **Duckproof** (GPL-3.0, BlackHole unmodified) [V: https://github.com/IV2FI/duckproof]. Drawbacks: user must pick the virtual device as speaker in every call app, driver install needs admin, about 10 to 20 ms added call latency, the call breaks if the helper app is not running.
   - **B. Process taps + a "decoy" device.** **CallGuard** (MIT) routes system output to built-in speakers, hardware-mutes them so ducking lands on a device nobody hears, taps media and call audio *before* ducking/muting as two streams, mixes them, and plays to earbuds through a private aggregate device; restores within 4 s plus extra-gain fallback if an app won't move. [V: https://github.com/notshevvv/CallGuard] Needs headphones to be effective. Only verified with WhatsApp by its author.
   - **C. Process taps + "continuously reset ducking" (mechanism undocumented).** **Unduck Pro** (MIT) says it "continuously resets macOS's ducking" using process taps, no driver, and routes media through a private aggregate device so the call app does not hear it. The README does not say what it resets. [V: https://github.com/MrRockySL/Unduck-Pro] The older **Unduck 0.1** (alecswang) is explicit: it detects the call, restores system/music volume ("FaceTime turns every other app down by 30 dB. Unduck puts it back"), uses blind play/pause to resume media, and is calibrated for built-in speakers. [V: https://github.com/alecswang/unduck/releases] My reading [I]: C is likely *gain compensation* (scale taps up to counter the attenuation), which is why Unduck Pro lists a "hard limiter" and "no digital boost" wording is ambiguous; confirm by reading source before copying.
   - **D. Gain compensation only** (raise other apps above 100%): suggested as a manual workaround by https://promactools.com/guides/mac-lowers-volume-during-calls/ [C]; FineTune users can use 2x/3x/4x boost [V].
4. **FineTune and SoundSource do NOT market anti-ducking.** FineTune's troubleshooting doc says tapping a calling app (FaceTime, WhatsApp) can *break echo cancellation and cause ducking*; the fix is to "ignore" the app (remove its tap). [V: https://raw.githubusercontent.com/ronitsingh10/FineTune/main/guide/troubleshooting.md] Rogue Amoeba's own forum-reported workaround for FaceTime echo with SoundSource is to bypass FaceTime (per user report) [C: https://forums.macrumors.com/threads/disable-facetime-ducking-of-other-sounds.2400923 (search-result summary; page itself returned 403)]. SoundSource's page and manual contain no ducking feature [V].
5. **Name check.** "CallLane", "Duckproof", "Unduck Pro" **exist** (see section 2). "Volumist", "MacMixer", "SoundRadar", "SoundAnchor", "iVolume" (as a current product), "Tapster": **I found no credible product pages**; treated as not found / ambiguous (section 2.19).
6. **Most relevant open-source code for Dually:** FineTune (GPL-3.0, 10.4k stars, process taps, most complete), Fader (MIT, macOS 15+, Apple Silicon only), SonicFlow (MIT, macOS 14.2+, small), Unduck Pro (MIT), CallGuard (MIT), Duckproof (GPL-3.0 driver), AudioCap (BSD-2-Clause sample), eqMac free parts (Apache-2.0, stale, Null-Audio-Server-driver based), Background Music (GPL-2.0+, alpha, HAL driver). **License caution:** reusing FineTune/Duckproof/CallLane-driver/Background Music code would force Dually to GPL; MIT/BSD/Apache sources are freely reusable as reference.
7. **Whitespace for Dually:** nobody combines (a) driverless process-tap mixer with per-app routing/EQ, (b) a *proper* anti-ducking engine, (c) Bluetooth headset-mode (HFP) avoidance, and (d) call-aware profiles, in a notarized free app. CallLane has the Bluetooth fix but is paid/closed; FineTune has the mixer but no ducking story; Unduck Pro/CallGuard are not notarized.

---

## 1. Summary table of products

| # | Product | Price model | OSS / license | Latest version (date) | Min macOS | Architecture | Addresses call ducking? |
|---|---|---|---|---|---|---|---|
| 1 | SoundSource (Rogue Amoeba) | Paid, $49 one-time, $25 upgrade from v4/v5; free trial [V: https://rogueamoeba.com/soundsource/buy.php] | No | 6.2.0 (2026-11-11) [V: https://rogueamoeba.com/soundsource/] | 15 (v6; "15 to 27") | ARK plugin (HAL driver, admin install) + System Audio/Mic access [V: https://rogueamoeba.com/support/manuals/soundsource/?print=true] | No claim. Has Bluetooth Output-Only mode |
| 2 | eqMac / eqMac Pro | Free; Pro $3/mo, $30/yr, $40 lifetime [V: https://eqmac.app] | Free parts Apache-2.0 (v1.3.2 only); newer releases on private fork [V: https://github.com/bitgapp/eqMac] | not stated on site; open code at v1.3.2 | 10.13 per site [V] | Virtual loopback driver derived from Apple Null Audio Server Driver Plug-in sample, user-space [V] | No |
| 3 | Sound Control 3 (Static Z) | Paid (direct + Mac App Store subscription); price not shown on page. Older third-party listing: $25 [C] | No | 3.4.2 [V: https://staticz.com/soundcontrol/] | Page conflicts: "14.6+" vs "11.4 to 27" | Not stated | No. Has "Do Not Disturb" (mute background apps when a chosen app is frontmost) |
| 4 | CallLane | $9 launch (first 50), then $15 one-time, 3 Macs, 14-day refund [V: https://calllane.app/] | App closed; driver GPL-3.0 (rav4nn/calllane-driver) [V] | 1.0.x; call slider since 1.0.7 [V] | 14 | Virtual audio device (BlackHole-derived) + input lock | **Yes**, strategy A |
| 5 | Boom 3D (Global Delight) | Paid; site shows INR 1850 (75% off); 15-day trial; USD varies ($49.99 MacUpdate [C]) | No | 2.3.2 (2026-09-10) [V: https://www.globaldelight.com/boom/] | 11 | Not stated | No |
| 6 | Loopback (Rogue Amoeba) | Paid; price not on page. CallLane page says $99 [C]; I recall $119 [M] | No | 2.5.1 (2026-10-26) [V: https://rogueamoeba.com/loopback/] | 14.5 | ARK virtual devices | Not a ducking tool. Can be used as manual routing [C] |
| 7 | Audio Hijack | Paid; $69 per CallLane [C] | No | 4.6.1 (2026-11-18) [V: https://rogueamoeba.com/audiohijack/] | 14.4 | ARK/app capture | No |
| 8 | Background Music (kyleneideck) | Free | GPL-2.0-or-later [V: https://github.com/kyleneideck/BackgroundMusic] | 0.5.0, still "alpha", date not shown | 10.13 per README | Virtual output device (HAL driver) | No (auto-pause, not ducking) |
| 9 | FineTune (ronitsingh10) | Free (also Homebrew cask) | GPL-3.0 [V: https://github.com/ronitsingh10/FineTune] | v1.9.0 (09 Jul, year not shown) [V: .../releases] | 15.0 | Core Audio process taps, no driver | No; docs say tapping call apps may cause ducking, advise ignoring them |
| 10 | Unduck Pro | Free | MIT [V: https://github.com/MrRockySL/Unduck-Pro] (34 stars; arjunfrog fork 0 stars) | Not shown; v0.x style | 14.2 | Process taps + private aggregate device | **Yes**, strategy C |
| 11 | Unduck 0.1 (alecswang) | Free | License not stated [V: https://github.com/alecswang/unduck/releases] | 0.1 (22 Jul) | 14.4 | Volume restore, no driver | Yes (FaceTime), restore approach |
| 12 | Duckproof | Free | GPL-3.0 [V: https://github.com/IV2FI/duckproof] | 1.2.5 per release tags [C: search results] | 14.2 | BlackHole-based virtual output | **Yes**, strategy A (FaceTime-focused; others need manual output) |
| 13 | CallGuard (notshevvv) | Free | MIT [V: https://github.com/notshevvv/CallGuard] | 3.3 (2026-11-16) | 14.4 | Process taps + aggregate device + decoy hardware mute | **Yes**, strategy B |
| 14 | SonicFlow (altuzar) | Free | MIT [V: https://github.com/altuzar/sonicflow] | v0.1 | 14.2 | Process taps (`CATapMutedWhenTapped`) + private aggregate | Not anti-ducking; *adds* ducking of media when comm apps speak |
| 15 | SoundDial (Eduard Bruch) | Free download + $14.99 unlock (7-day trial) [V: https://apps.apple.com/app/sounddial/id6772792641] (another search summary said $12.99, unverified) | No | 2.1 (Nov 20) | 14.2 | Process taps ("System Audio Recording Only") | Own auto-duck; developer says FaceTime runs via system service and >100% distorts [V, review reply] |
| 16 | Fader (pantafive) | Free OSS app; separate App Store "Fader - System Audio Mixer" Pro $19.99 lifetime [C] | MIT (GitHub) [V: https://github.com/pantafive/fader] | auto-updates | 15, Apple Silicon only | Process taps, no driver | Not mentioned |
| 17 | AppFaders (cheefbird) | Free | Apache-2.0 [V: https://github.com/cheefbird/AppFaders] | Effectively paused, "Not working" | 26, arm64 | HAL driver + XPC LaunchDaemon + host app | No |
| 18 | MonitorControl | Free | MIT [V: https://github.com/MonitorControl/MonitorControl] | Releases page empty in capture; macOS 27 needs >= 4.4.0 | 11 (Catalina limited) | DDC / Apple native display protocol | n/a |
| 19 | BetterDisplay | Free tier + Pro ($21.99 per README) [V: https://github.com/waydabber/BetterDisplay] | Source-available repo for landing; app not OSS (see note) | 5.x (v5.1.1 seen) | not checked | Display management; DDC volume in free tier [V: https://github.com/waydabber/BetterDisplay/wiki/List-of-free-and-Pro-features] | n/a |
| 20 | Airfoil (Rogue Amoeba) | Paid; trial; price not on page | No | 5.13.1 (2026-12-01) [V: https://rogueamoeba.com/airfoil/mac/] | 14.4 | App capture + streaming | n/a |
| 21 | AudioCap (insidegui) | Free sample | BSD-2-Clause [C: search summary of https://github.com/insidegui/AudioCap] | last push Feb 2025 [C] | 14.4 | Reference for process taps + TCC permission handling | n/a |

Others found (brief): **VolumeHub** (App Store, process taps, reviewer says it failed on FaceTime) [C: https://apps.apple.com/us/app/volumehub/id6758415969]; **Volume Mixer** ($2.99, App Store, needs System Audio Access) [C: https://apps.apple.com/app/id6759479050]; **Fabar** (App Store per-app volume; page fetch rate-limited, details unverified) https://apps.apple.com/us/app/fabar/id6789618146; **AudioDucker** ($10, ducks music when you talk, the opposite use case) [C: via https://calllane.app/mac-apps-that-stop-audio-ducking]; **ToothFairy** (Bluetooth connect/hotkeys, can restore input after connect) [C: https://apps.apple.com/app/toothfairy/id1191449274]; **AudioSwitcher** ($1.99 menu bar switcher) [C]; **Instant Audio Switcher** (OSS, j-f1) https://github.com/j-f1/audio-switcher [C]; **Glued** (keeps AirPods connected) https://github.com/wjm99/Glued [C]; **MACA - Master Audio Control** https://apps.apple.com/app/id6759258773 (not examined); **suya-unduck** https://github.com/Aayuss/suya-unduck (not examined); catap / audiotee / audiograb (process-tap libraries/CLIs, https://pypi.org/project/catap/, https://github.com/makeusabrew/audiotee, https://github.com/obsfx/audiograb) [C].

---

## 2. Per-product notes

### 2.1 SoundSource 6.2.0 (Rogue Amoeba)
- Price/OS: $49, $25 upgrade; "macOS 15 to 27". [V: https://rogueamoeba.com/soundsource/buy.php, https://rogueamoeba.com/soundsource/]
- Features [V: manual https://rogueamoeba.com/support/manuals/soundsource/?print=true]: per-app volume/mute/relative volume; per-app output routing; 10-band EQ + Audio Unit hosting per app or system-wide; Headphone EQ powered by AutoEq (thousands of models, custom profiles); Volume Overdrive/Magic Boost; Super Volume Keys (needs Accessibility); AirPlay 2 per-app streaming (Local Network); output groups; Quick Configs; Shortcuts actions; input device controls with metering (Passive/Active/Disabled; metering triggers the mic-in-use indicator); input locks (stop other apps changing volume/sample rate/mute); per-app volume shortcuts that work while hidden; Bypass Effects (Option-Command-B).
- Bluetooth [V]: optional Bluetooth Access; headsets with mic get a Mode dropdown: "Input & Output" vs "Output Only" (Output Only allows higher-quality codecs but needs a separate mic). This is the SoundSource answer to HFP degradation.
- Architecture [V]: ARK (Audio Routing Kit) plugin, requires admin password, System Audio Access and Microphone Access.
- Ducking: no feature [V]. FaceTime handling: 5.8.8 uses an alternate capture method for FaceTime, Messenger, WhatsApp, Phone app; 5.8.6 fixed FaceTime silence when default output was external [C: search summary of https://weblog.rogueamoeba.com/ release notes, not fetched directly].
- Complaints [C]: FaceTime echo while SoundSource running, support workaround is to bypass FaceTime (https://forums.macrumors.com/threads/disable-facetime-ducking-of-other-sounds.2400923 and https://forums.macrumors.com/threads/i-finally-tracked-down-my-problem-with-sequoia-soundsource.2438130; both returned 403 so only search-result summaries). Paid; admin driver install.

### 2.2 eqMac / eqMac Pro
- Free: basic/10-band/headphone presets, volume and balance, booster, HDMI volume; Pro: expert EQ (unlimited bands, spectrum), **App Mixer**, spatial audio, L/R EQ, Audio Unit hosting. [V: https://eqmac.app, https://github.com/bitgapp/eqMac]
- Repo: Apache-2.0, 6.8k stars, open code corresponds to v1.3.2; maintainers say newer releases are on a private fork because splitting open/closed was too much work. [V]
- Architecture: user-space virtual device based on Apple's Null Audio Server Driver Plug-in example, written in Swift, shared-memory tunnel to the app. [V]
- Per-app volume is Pro-only. 90 open issues. Roadmap items (hotkeys, recorder, virtual output) still "roadmap". [V]

### 2.3 Sound Control 3 (Static Z Software)
- Per-app volume/mute, per-app and per-device effects (AU hosting, 10/31-band EQ, AutoEQ into AUNBandEQ), per-app routing, balance/mono, hotkeys + MIDI, priority devices that set defaults, Virtual Volume (software volume for HDMI/DP), Prevent Sleep, Do Not Disturb (mute background apps while a chosen app is frontmost). [V: https://staticz.com/soundcontrol/]
- AU effects require in-process-loadable Audio Units. MAS and direct purchases are not interchangeable. Architecture not stated; price not on page.

### 2.4 CallLane
- Menu-bar app; installs virtual device "CallLane"; user selects it as speaker in each call app once; macOS ducks only that device; CallLane forwards to real output. Call slider 0 to 400% with limiter, call mute, call meter, alert sounds stay on real output, input lock to built-in/USB mic so AirPods stay out of headset mode. [V: https://calllane.app/, https://calllane.app/disable-audio-ducking-mac, https://github.com/rav4nn/calllane]
- ~10 to 15 ms added latency; Spatial Audio/head tracking may not apply to calls; AirPods fix only works in apps that use the system mic; Macs without built-in mic need a USB mic. No account; license check via Dodo Payments. [V]
- Driver GPL-3.0 (rav4nn/calllane-driver); app itself closed ("paid, closed-source"); repo has 0 stars, 2 commits. [V]
- Marketing page is by the vendor and compares itself to competitors: treat comparisons as [C].
- The page says it was tested on macOS 27.0.1 and 26 (internal inconsistency with an "October 2026" pricing date is not material).

### 2.5 Boom 3D
- 3D surround, 31-band EQ (FAQ mentions 10-band too), headphone EQ (5,000+ models), bass boost, Apps Volume Controller, Volume Booster, internet radio. 15-day trial, 4 devices per license, 2.3.2 (2026-09-10), macOS 11+. [V: https://www.globaldelight.com/boom/] Architecture not stated. No ducking mention.

### 2.6 Loopback / Audio Hijack / Airfoil
- Loopback 2.5.1 (2026-10-26, macOS 14.5+): virtual devices combining apps and inputs, up to 64 channels, pass-thru devices. [V: https://rogueamoeba.com/loopback/]
- Audio Hijack 4.6.1 (2026-11-18, macOS 14.4+): app/system/device capture, recording, streaming, local transcription, sessions. [V: https://rogueamoeba.com/audiohijack/]
- Airfoil 5.13.1 (2026-12-01, macOS 14.4+): stream any app to AirPlay/Chromecast/Sonos/Bluetooth, EQ. [V: https://rogueamoeba.com/airfoil/mac/]
- FineTune's docs list Rogue Amoeba apps as conflicting with process taps. [V]
- Loopback + FaceTime: AppleVis thread about sending mic and screen-reader audio into FaceTime [C: https://applevis.com/comment/198486].

### 2.7 Background Music (kyleneideck)
- GPL-2.0+; 0.5.0 "still alpha"; per-app volume incl. boost, auto-pause music players when other audio plays, system audio recording via its virtual input device. Known issues: stereo-only, clipping above 50% per-app, plug/unplug headphones can cause silence. [V: https://github.com/kyleneideck/BackgroundMusic] Setapp's guide says some users report problems on Tahoe [C: https://setapp.com/app-reviews/volume-mixer-alternatives-for-mac]. README makes no macOS 14+/Apple Silicon claim.

### 2.8 FineTune (most relevant OSS competitor)
- GPL-3.0, 10.4k stars, 433 forks, 191 issues, 56 PRs; v1.9.0 (09 Jul); macOS 15+; Homebrew cask. [V: https://github.com/ronitsingh10/FineTune, .../releases, https://formulae.brew.sh/cask/finetune]
- Features [V]: per-app volume, mute, 2x/3x/4x boost; global hotkeys; multi-device output + per-app routing with device priority and auto-restore; 10-band EQ with 20 presets; AutoEQ import (ParametricEQ.txt); loudness compensation (ISO 226:2023); input device control, alert volume, device inspector with software-volume override; monitor DDC volume; opt-in F10 to F12 media keys with HUD; URL schemes (`finetune://reset`).
- Permissions [V: troubleshooting.md]: Screen & System Audio Recording (app audio), Microphone (input monitoring), Accessibility (media keys only).
- Release themes: v1.9.0 DDC crash fix; v1.8.0 smoother Bluetooth music/call profile switch (crackle); v1.6.0 Tahoe HUD; v1.4.0 connect paired Bluetooth devices; v1.3.2 crash recovery for orphaned aggregate devices, distortion with voice apps. [V]
- Ducking: not a feature; docs warn taps on call apps may break echo cancellation and cause ducking; users must "ignore" those apps. This is Dually's clearest differentiation opportunity. [V]
- Known conflict apps: DAWs, audio processors, VoIP tools with custom engines, Rogue Amoeba apps. [V]

### 2.9 Unduck Pro (and Unduck)
- **Unduck Pro** (MrRockySL; arjunfrog is a fork): MIT, Swift/SwiftUI, Swift Package, universal, macOS 14.2+; process taps, no driver/kext; "continuously resets macOS's ducking, with no digital boost"; media goes via private aggregate device the call app doesn't capture (claim); per-app mixer with limiter, independent call volume, auto call detection, output switcher, favorites, update notifications; asks for **microphone** permission (README says it doesn't record). Not notarized; first launch needs "Open Anyway"; ad-hoc signing breaks mic access so builds use a self-signed cert. 34 stars, 3 open issues. [V: https://github.com/MrRockySL/Unduck-Pro, https://github.com/arjunfrog/Unduck-Pro]
- Issue #12 (opened 2026-10-27): echo on one side when both parties run Unduck Pro (macOS 15 vs 26); no repro detail or replies visible. [V: https://github.com/MrRockySL/Unduck-Pro/issues/12] This is a plausible symptom of the tap interfering with the call app's echo cancellation [I].
- **Unduck 0.1** (alecswang): restores volume after FaceTime ducks ("30 dB"); auto-starts on call connect, Music and Call faders, "Duck compensation" slider, persists original volume to disk for crash recovery, resumes paused media via blind play/pause key (can pick wrong app), calibrated for built-in speakers, no driver, macOS 14.4+, signed not notarized, license not stated. [V: https://github.com/alecswang/unduck/releases]

### 2.10 Duckproof
- GPL-3.0; BlackHole driver "unmodified, only configured at build time" (runs in a separate sandboxed process, not inside coreaudiod); FaceTime-first; others need output manually set to Duckproof; optional "duck others" -6/-12/-20/-30 dB; FaceTime boost 100 to 300% with soft limiter; sleeps until macOS signals a call; ~20 ms added to call; microphone permission needed because reading the virtual channel counts as mic use; admin password to copy driver into `/Library/Audio/Plug-Ins/HAL`; daily GitHub API update check; notarized. If app not running, FaceTime audio goes to the virtual output and is silent. Bluetooth: manual workaround (choose another mic in FaceTime's Video menu). 5 stars, 11 commits. [V: https://github.com/IV2FI/duckproof] Release tags up to 1.2.5 [C: search listing].

### 2.11 CallGuard
- MIT, v3.3 (2026-11-16), macOS 14.4+, Swift 6, 0 stars; files: Engine.swift (taps, aggregate, DSP), Decoy.swift (No Ducking), MicLock.swift, CallMonitor.swift, Studio Master, effects, 8D. Needs Screen & System Audio Recording only. Mic Lock hardware-mutes all mics (global, not per-app), push-to-talk hotkeys via Carbon (no Accessibility). "Hi-Fi Buds" routes calls to the built-in mic so Bluetooth stays out of 16 kHz mono mode. Not notarized. Verified only with WhatsApp (author's statement). Self-reported 0.6% CPU. [V: https://github.com/notshevvv/CallGuard]
- Fragility [I]: depends on hardware mute of built-in speakers and on volume-key mirroring; behaviour on Macs without built-in speakers (Mac mini/Studio) is unspecified.

### 2.12 SonicFlow, SoundDial, Fader, AppFaders, VolumeHub, Volume Mixer
- **SonicFlow** (MIT, v0.1, 5 stars): process-object-list + `kAudioProcessPropertyIsRunningOutput` listener + 1 Hz poll for detection; one process tap per app (`CATapMutedWhenTapped`) into a private aggregate device; IOProc applies gain, SPSC lock-free ring buffer to default-output IOProc; per-app gain ~10 ms; <1% CPU idle, 1 to 2% active. Auto-ducks media when comm apps output voice (detection details not documented). No microphone permission. [V: https://github.com/altuzar/sonicflow, https://altuzar.github.io/sonicflow] This is the cleanest public description of the tap + ring buffer pattern.
- **SoundDial**: 0 to 200% per app, per-app 10-band EQ, per-app routing, balance, profiles, Auto-Duck lowers others in call apps (Zoom/Teams/FaceTime/Slack/Discord), shortcuts + `sounddial://`, "System Audio Recording Only" permission. Reviews: 1-star says no FaceTime support and distortion above 100% (dev reply: FaceTime audio goes through a system service). [V: https://apps.apple.com/app/sounddial/id6772792641]
- **Fader**: MIT, macOS 15+, Apple Silicon, Swift 6, real-time callback avoids allocation/locks/logging, per-app volume/mute/routing, device priority, mic gain and "which apps are listening", System Audio Recording only for per-app volume. [V: https://github.com/pantafive/fader]
- **AppFaders**: HAL driver + XPC LaunchDaemon + host app; paused/not working; macOS 26+. [V: https://github.com/cheefbird/AppFaders]
- **VolumeHub / Volume Mixer / Fabar**: App Store taps-based mixers; limited verification (see section 1 notes).

### 2.13 MonitorControl, BetterDisplay
- MonitorControl: MIT; DDC + Apple native protocol + gamma/shade dimming; Apple Silicon DDC works over USB-C/DisplayPort, not built-in HDMI on M1 Macs; macOS 27 needs >= 4.4.0; Tahoe issue: OSD percentage not shown/updating. [V: https://github.com/MonitorControl/MonitorControl]
- BetterDisplay: DDC volume control listed in both Free and Pro columns; Pro $21.99/EUR 19.99; HDMI-CEC TV volume needs Pro; business use requires license after trial. [V: https://github.com/waydabber/BetterDisplay, https://github.com/waydabber/BetterDisplay/wiki/List-of-free-and-Pro-features] FineTune already includes DDC monitor volume [V].

### 2.14 Menu-bar switchers
- AudioSwitcher ($1.99), Instant Audio Switcher (OSS), ToothFairy (BT connect + hotkeys + restore input after connect), Glued (OSS AirPods keepalive), Raycast "Set Audio Device" (re-enforce default about once a minute). None offers a true priority list plus input lock in one place [C summary of search results; see links in section 1].

### 2.15 Not found / ambiguous names
- **Volumist, MacMixer, SoundRadar**: searched; no product page, App Store listing or repo found. Treat as non-existent or too obscure; do not rely on them.
- **SoundAnchor, iVolume, Tapster**: no relevant current product found in searches. (iVolume historically was an iTunes volume normalizer [M].)
- "Sound Control" and "SoundSource" are distinct products (Static Z vs Rogue Amoeba).
- There are two GitHub repos named Unduck Pro (MrRockySL appears original; arjunfrog is a fork) and a separate older "Unduck" by alecswang.

---

## 3. Feature matrix

Legend: Y = yes, N = no, P = partial, ? = not stated/unverified, $ = paid tier only. "Ducking" row = anti-ducking (preventing/compensating macOS call ducking). Basis: vendor pages cited above; "?" where pages were silent.

| Feature | SoundSource | eqMac (Pro) | Sound Control 3 | CallLane | Boom 3D | Loopback | Audio Hijack | Background Music | FineTune | Unduck Pro | Duckproof | CallGuard | SonicFlow | SoundDial | Fader |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Per-app volume | Y | $ | Y | N (call only) | Y | N | N | Y | Y | Y | N (FaceTime only) | N (call + media) | Y | Y | Y |
| Per-app mute | Y | ? | Y | P (call mute) | ? | N | N | ? | Y | ? | N | N | Y | Y | Y |
| >100% boost | Y (Overdrive) | Y (booster) | ? | Y (call 400%) | Y | N | N | Y (boost quiet apps) | Y (to 4x) | P (no digital boost claim) | Y (FaceTime 300%) | Y (300%) | ? | Y (200%) | ? |
| Per-app output routing | Y | $ ("advanced routing" paid per Setapp [C]) | Y | N | ? | Y (virtual) | Y | N | Y | P (output switcher) | N | N | N | Y | Y |
| Per-app EQ | Y | N | Y | N | ? | N | Y (blocks) | N | Y | N | N | N | N | Y | N |
| System EQ | Y | Y | Y | N | Y | N | Y | N | P (per app) | N | N | N | N | N | N |
| Anti-ducking | N | N | N | **Y** | N | N | N | N | N (warns) | **Y** | **Y** | **Y** | N (adds ducking) | N (own auto-duck) | ? |
| Call detection | N | N | N | Y | N | N | N | N | N | Y | Y (macOS signal) | Y | Y (speech output) | Y | N |
| Bluetooth mic/quality mgmt | Y (Output Only mode) | N | ? | **Y** (input lock) | N | N | N | N | P (call-mode crackle fix) | N | P (manual) | **Y** (Hi-Fi Buds) | N | N | P |
| Device priority/auto-switch | N | N | Y | N | N | N | N | N | **Y** | N | N | N | N | P | Y |
| Profiles/automation | Y (Quick Configs, Shortcuts) | ? | P (hotkeys, MIDI) | N | P (presets) | N | Y (sessions) | N | P (URL schemes) | N | N | N | N | Y (profiles, Shortcuts) | ? |
| Keyboard shortcuts | Y | N (roadmap) | Y (+MIDI) | ? | ? | N | ? | N | Y | ? | N | Y (mic lock) | N | Y | Y |
| DDC monitor volume | N | N | N | N | N | N | N | N | **Y** | N | N | N | N | N | N |
| Input level meter | Y | N | ? | Y (call meter) | N | Y | Y | N | P (input monitoring) | N | N | N | N | Y (levels) | ? |
| Mic mute hotkey | Y | N | ? | N | N | N | N | N | N | N | N | **Y** | N | N | ? |
| AudioUnit plugin hosting | Y | $ | Y | N | N | N | Y | N | N | N | N | N | N | N | N |
| Headphone correction / AutoEQ | Y | Y (free) | Y | N | Y | N | N | N | **Y** | N | N | N | N | N | N |
| Recording | N | N | N | N | N | Y (Hijack companion) | Y | Y (via virtual input) | N | N | N | N | N | N | N |
| Virtual devices / loopback | via ARK | Y (core) | ? | Y (driver) | ? | Y | Y | Y | N | N | Y (driver) | N | N | N | N |

Notes: eqMac per-app mixer is Pro [V]. Fader/SoundDial/FineTune statuses from their own pages [V]. "?" cells were not stated on the pages I read; do not treat them as "N".

---

## 4. Feature planning table for Dually

Complexity: S (days), M (1 to 3 weeks), L (1 to 2 months), XL (multi-month/high risk). APIs: "taps" = `AudioHardwareCreateProcessTap` + aggregate device (macOS 14.2+), "HAL" = AudioObject properties (`kAudioDevicePropertyVolumeScalar`, default-device selectors, `kAudioHardwarePropertyProcessObjectList`, `kAudioProcessPropertyIsRunningOutput`). Process-tap permission is TCC "System Audio Recording" (Info.plist `NSAudioCaptureUsageDescription`). Apple's tap documentation page did not render for my fetch; the API/permission facts here come from the repos above (SonicFlow, Fader, FineTune, AudioCap) and are [C] until checked against the SDK headers.

| Feature | Free/paid elsewhere | Dually? | Public API? | Virtual driver? | Permissions | Complexity | Perf impact | Known limitations |
|---|---|---|---|---|---|---|---|---|
| Per-app volume | Free: FineTune, Fader, SonicFlow, Background Music. Paid: SoundSource, SoundDial, Sound Control, eqMac Pro | **Yes (MVP)** | taps | No | System Audio Recording | M | Low (<1 to 2% CPU per SonicFlow's own numbers [C]) | One tap+aggregate per app; orphaned aggregate cleanup after crash (FineTune v1.3.2 added recovery [V]); apps with custom engines conflict [V] |
| Per-app mute | Same | **Yes (MVP)** | taps (mute behavior) | No | System Audio Recording | S | None | Same as above |
| >100% boost | FineTune free to 4x; SoundSource Overdrive paid | **Yes**, with limiter | taps (gain in IOProc) | No | same | S | Low | Clipping/distortion above 100% (SoundDial dev reply [V], FineTune troubleshooting [V]); needs soft limiter |
| Per-app output routing | FineTune, Fader free; SoundSource/SoundDial paid | **Yes (MVP)** | taps + aggregate/IOProc to chosen device | No | same | M to L | Medium (ring buffer, clock drift, resampling) | Drift between tap clock and output device; Bluetooth latency; AirPlay not exposed |
| Per-app EQ | FineTune free; SoundSource/SoundDial paid | **Later** (v1.1) | taps + AVAudioUnitEQ/biquads in IOProc | No | same | M | Low to medium | 10-band is standard; FineTune notes no preamp on manual EQ [V] |
| System EQ | eqMac free, SoundSource | **Later** (apply EQ on master bus of Dually's own mix) | taps of all processes + own output | No | same | M | Low | Taps are per-process; system sounds/unlisted processes need care |
| Anti-ducking | Free: Unduck Pro, Duckproof, CallGuard. Paid: CallLane | **Yes (headline feature)**; ship strategy B/C first, driverless | taps; call detection via process list + `IsRunningOutput`; mic usage; no public API to change another app's ducking | **No for B/C; Yes for A** | System Audio Recording (+ Microphone only if you need input metering) | L to XL | Low to medium | See section 5. Interference with echo cancellation (FineTune [V], Unduck Pro issue #12 [V]); app coverage; Bluetooth |
| Call detection | Unduck Pro, Duckproof, CallLane, SoundDial | **Yes** | HAL process object list + `kAudioProcessPropertyIsRunningOutput`/`...IsRunningInput` listeners (SonicFlow uses these [V]); optional bundle-ID allowlist | No | None for detection itself | M | Negligible | False positives (browser tabs, dictation); output-running is not the same as "voice processing active" [I] |
| Bluetooth mic/quality management | CallLane paid, CallGuard free, SoundSource "Output Only" mode | **Yes (v1)** | HAL: default input device setter, device-change listeners; Bluetooth transport detection via `kAudioDevicePropertyTransportType` [I] | No | Microphone not needed to *set* default input; Bluetooth access optional for battery/connect | M | None | Only helps apps that follow the system default input; apps that open the headset mic explicitly still force HFP; Macs without built-in mic need USB mic [V CallLane] |
| Device priority / auto-switch | FineTune, Sound Control | **Yes** | HAL default-device get/set + device list listeners | No | None | S to M | None | Interaction with macOS auto-switching on reconnect; separate input and output lists [V FineTune] |
| Profiles / automation | SoundSource, SoundDial | **Yes** (basic profiles; rules on app/device/call state; Shortcuts + URL scheme) | App-level; App Intents/Shortcuts, URL scheme | No | None | M | None | Needs a state-reconciliation design to avoid fighting macOS |
| Keyboard shortcuts | FineTune, SoundSource, Sound Control | **Yes** | Carbon `RegisterEventHotKey` (CallGuard uses it, avoiding Accessibility [V]); media keys need Accessibility | No | None (global hotkeys) / Accessibility (media keys) | S | None | Media-key interception needs Accessibility (FineTune opt-in [V]) |
| DDC monitor volume | FineTune free; MonitorControl free; BetterDisplay free tier | **Later / maybe no** | None public (private IOAVService / DDC) | No | none | L | Low | M1 HDMI port no DDC [V MonitorControl]; FineTune crashed on DDC volume until v1.9.0 [V]; consider integrating MonitorControl-style code (MIT) or skip |
| Input level meter | SoundSource, SoundDial | **Later** | taps/HAL input capture | No | Microphone (and mic-in-use indicator while metering [V SoundSource]) | S to M | Low | Metering turns on the orange mic indicator |
| Mic mute hotkey | CallGuard free; SoundSource | **Yes (small, high value)** | HAL `kAudioDevicePropertyMute`/volume on input device | No | None for mute; none for hotkey | S | None | CallGuard mutes at hardware level globally (not per app) [V]; some devices lack mute property |
| AudioUnit plugin hosting | SoundSource, Sound Control, eqMac Pro | **Later** | AudioToolbox AU hosting (in-process; some AUv3 need out-of-process) | No | None | L | Medium to high | In-process-loadable AUs only [V Sound Control]; plugin crashes can take down the audio path |
| Headphone correction / AutoEQ | FineTune free, eqMac free, SoundSource, Sound Control, Boom | **Later** (import ParametricEQ.txt like FineTune) | Own biquads | No | None | M | Low | Licensing of AutoEq data (check repo licence) [I] |
| Recording | Audio Hijack (paid), Background Music | **No** (out of scope; point to Audio Hijack) | taps | No | System Audio Recording | M | Medium | Legal/consent; scope creep |
| Virtual devices / loopback | Loopback (paid), BlackHole (free GPL-3.0), eqMac | **No for MVP** (driverless is the pitch); revisit only for "call app speaker device" fallback | HAL plug-in (AudioServerPlugIn) | **Yes** | Admin install; Microphone prompt (Duckproof [V]) | XL | Medium (extra hop, 10 to 20 ms [V]) | Notarization + driver signing; install friction; mic-permission side effects |

---

## 5. Anti-ducking: what we know vs. what Dually should verify

**Known (verified):**
- Ducking is triggered by the call app's voice processing and applies to other audio on the same output device. Apple documents app-side control only (`AUVoiceIO`/`AVAudioEngine` ducking config). [V: https://developer.apple.com/videos/play/wwdc2023/10235/]
- Virtual-device strategy works because ducking is per output device. [V: CallLane, Duckproof pages]
- Process taps capture each app's audio *before* ducking/muting (CallGuard's design depends on it) [V: https://github.com/notshevvv/CallGuard] but tapping a call app can break its echo cancellation (FineTune [V], Unduck Pro #12 [V]). Dually must therefore tap the *non-call* apps and leave the call app's I/O untouched (or tap it read-only/unmuted).
- Bluetooth: opening a headset's mic forces HFP/headset profile and degrades *all* output; fix is to keep default input on another mic (CallLane, CallGuard, SoundSource Output Only mode) [V].

**Unknown / must prototype before committing the design:**
1. What exactly "continuously resets ducking" means in Unduck Pro (read the Swift source; license is MIT so reading is safe). Hypothesis: gain compensation on the tapped media streams. [I]
2. Whether the tap mute-behavior can bypass ducking: does the tap see pre-duck samples, and is the duck applied at the device (post-mix) or per-stream? CallGuard's claim says pre-duck. Verify on macOS 26 with FaceTime, Zoom, Teams, Meet (Chrome/Safari), Discord, WhatsApp.
3. Behaviour on macOS 26/27 changes (CallLane's page cites macOS 27.0.1 testing; SoundSource 5.8.x notes list FaceTime capture quirks).
4. Effect of "Advanced ducking" (dynamic ducking, as in SharePlay) vs fixed ducking on any compensation approach: gain must follow a time-varying attenuation. [I from WWDC23]
5. Devices where hardware-mute decoys are impossible (Mac mini/Studio without internal speakers).

**Recommended phasing [I]:** (1) driverless taps + call detection + compensation/limiter (Unduck Pro/CallGuard class); (2) Bluetooth input lock and device-priority; (3) optional virtual-device fallback only if tests show taps cannot beat ducking for some apps.

---

## 6. Licensing guide for reuse

| Project | License | Can Dually copy code under a permissive license? |
|---|---|---|
| FineTune | GPL-3.0 | No (derivative would be GPL-3.0); study behaviour only |
| Duckproof / CallLane driver / BlackHole | GPL-3.0 | No unless Dually is GPL-3.0 |
| Background Music | GPL-2.0-or-later | No |
| Unduck Pro, CallGuard, Fader, SonicFlow | MIT | Yes with notice |
| AppFaders, eqMac (free parts) | Apache-2.0 | Yes with notice |
| AudioCap | BSD-2-Clause [C] | Yes with notice |
| MonitorControl | MIT | Yes with notice |
| Unduck 0.1 (alecswang) | none stated | No (all rights reserved by default) |

Decide Dually's own license first; GPL-3.0 would open the whole FineTune/BlackHole family for reuse, MIT/Apache keeps options for later commercial add-ons.

---

## 7. Notable complaints and risks (with sources)

- SoundSource: FaceTime echo/capture issues needing bypass [C: MacRumors threads above]; admin driver install, paid.
- eqMac: Pro features closed and newer builds private; stale OSS repo [V: https://github.com/bitgapp/eqMac].
- Background Music: alpha, stereo-only, clipping, headphone plug quirks, Tahoe compatibility reports [V README, C Setapp].
- FineTune: calling apps/DAWs must be ignored; 191 open issues; macOS 15+ only [V].
- Unduck Pro/CallGuard: not notarized, Gatekeeper friction; echo issue #12; Unduck Pro asks for mic permission [V].
- Duckproof: FaceTime-first, per-app manual device selection, silent call if helper isn't running, hidden input twin could be opened by any mic-authorized app [V].
- CallLane: paid, closed app; per-call-app setup; latency 10 to 15 ms [V].
- SoundDial/VolumeHub: reviews report FaceTime not working through taps [V/C].
- Many of these projects have 0 to 40 stars and 1 to 17 commits; treat their technical claims as unreviewed.
- Reddit/Hacker News/Product Hunt: my searches returned no usable threads for r/macapps or r/MacOS on these products; Product Hunt has SonicFlow and VolumeHub entries (https://www.producthunt.com/p/sonicflow-mac-app, https://www.producthunt.com/products/volumehub). Community sentiment is therefore thin; gather it separately.

---

## 8. Gaps in this research

- Apple's official tap documentation (`AudioHardwareCreateProcessTap`, `CATapDescription`, mute behavior) did not render via fetch; verify names and permission strings against the SDK.
- SoundSource/Rogue Amoeba release notes fetched only via search summaries; Sound Control, Boom 3D, Loopback, Audio Hijack, Airfoil USD prices not confirmed from official pages (Loopback/Audio Hijack from CallLane's page only).
- No source-code inspection of any project. FineTune's actual handling of Bluetooth call profile and Unduck Pro's reset mechanism are open questions.
- Fabar, VolumeHub, Volume Mixer, MACA, suya-unduck only skimmed.

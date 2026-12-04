# Dually: User Pain Points Research

**Research date:** 2026-12-04
**Scope:** Mac audio management (per-app volume, anti-ducking, routing, EQ, Bluetooth mic quality, profiles), macOS 14 to 26.

## 0. Method, source coverage and honesty notes

Read this first, because it limits how far the findings can be trusted.

| Source | Coverage | Notes |
|---|---|---|
| GitHub issues (BackgroundMusic, eqMac, FineTune, MonitorControl) | **Strong.** Read via the GitHub API: issue lists sorted by reactions and comments, plus issue bodies. | Best quantitative evidence. Reactions and comment counts are a rough proxy for demand, and the samples are small (most issues have under 20 reactions). |
| Hacker News | **Moderate.** Comment search through the HN Algolia API. | One strong thread: Show HN for a paid AirPods fixer. SoundSource and eqMac appear only in passing comments. No large launch threads for FineTune or Background Music: the HN posts are 1 to 2 points with 0 comments. |
| Apple Support Communities, MacRumors, AppleVis | **Thin to moderate.** Search results and a few fetched pages. | Apple Communities pages redirected to support.apple.com when fetched. Their content is known only from search-result summaries, so I flag those claims as "snippet only". AppleVis returned 403. |
| Reddit (r/MacOS, r/macapps, r/mac, r/apple, r/opensource, r/AirPods) | **Not obtained.** | The fetch tool is blocked on reddit.com and the search tool did not return any Reddit URLs. Nothing here is attributed to Reddit. Blog posts that claim to quote Reddit are not linked to real posts, so I treat them as unverified. |
| App Store reviews | **Not obtained.** | No review text retrieved. |
| Product Hunt | **Very thin.** | Only the SonicFlow page was readable. It has one comment and no price complaints. |
| Vendor pages (Rogue Amoeba, Apple developer docs) | Good for facts (prices, APIs). | Not user sentiment. |

**Frequency labels used below:**
- **Frequent** = multiple independent reports across at least two projects or sources, or a thread with roughly 10 or more reactions or comments.
- **Recurring** = several reports in one project, or one well-discussed thread.
- **Anecdotal** = one or two reports.

**Caveat on bias:** GitHub issues over-represent people with problems and people willing to file bugs. They say little about what silent users value. Treat the "what users want" ranking as demand among technical users, not the whole market.

All web content was treated as data. Nothing was downloaded or run.

---

## 1. What users want most (ranked by evidence)

Ranking is by how often the need shows up across sources, using GitHub reactions and comments as a proxy. It is not a survey.

| Rank | Want | Strength | Evidence |
|---|---|---|---|
| 1 | **It must just work and survive OS updates.** Reliability comes before features. | Frequent | BackgroundMusic: the most-reacted open issues are installs failing and breaking on macOS updates, e.g. [Big Sur #388](https://github.com/kyleneideck/BackgroundMusic/issues/388) (+25), [brew uninstall #727](https://github.com/kyleneideck/BackgroundMusic/issues/727) (+24), [distorted audio #626](https://github.com/kyleneideck/BackgroundMusic/issues/626) (+19). eqMac: [#870](https://github.com/bitgapp/eqMac/issues/870) (+8). FineTune: "Doesn't Open" [#88](https://github.com/ronitsingh10/FineTune/issues/88) (15 comments) and [#193](https://github.com/ronitsingh10/FineTune/issues/193). |
| 2 | **Per-app volume** (the core job). | Frequent | It is the headline feature of every tool. People keep asking for apps that do not respond: [BackgroundMusic #376 "not working for some apps"](https://github.com/kyleneideck/BackgroundMusic/issues/376) (+17), [Safari #42](https://github.com/kyleneideck/BackgroundMusic/issues/42) (21 comments), [Teams #268](https://github.com/kyleneideck/BackgroundMusic/issues/268) (+8). Even the SonicFlow Product Hunt commenter said it should be built into macOS ([source](https://www.producthunt.com/p/sonicflow-mac-app/sonicflow-mac-app)). |
| 3 | **Per-app output device routing.** | Frequent | [BackgroundMusic #831](https://github.com/kyleneideck/BackgroundMusic/issues/831) (+9) and [#571](https://github.com/kyleneideck/BackgroundMusic/issues/571) (+9), where a user wants one app on a HomePod and notifications elsewhere. [FineTune AirPlay support #101](https://github.com/ronitsingh10/FineTune/issues/101) (+15, the top FineTune request) and [#265](https://github.com/ronitsingh10/FineTune/issues/265). SoundSource 6 markets exactly this ([Rogue Amoeba](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)). |
| 4 | **Stop calls from lowering other audio (anti-ducking).** | Frequent (Apple forums and issue trackers), but no single big thread | See section 4. |
| 5 | **Fix Bluetooth headset quality when the mic is used.** | Frequent | See section 5. HN, MacRumors, Apple forums and three open-source trackers all report it. |
| 6 | **Predictable device switching** (new device becomes output, AirPods hand off normally). | Frequent in FineTune | [#185](https://github.com/ronitsingh10/FineTune/issues/185) (+9), [#111](https://github.com/ronitsingh10/FineTune/issues/111), [#326](https://github.com/ronitsingh10/FineTune/issues/326), [#316](https://github.com/ronitsingh10/FineTune/issues/316), [#255](https://github.com/ronitsingh10/FineTune/issues/255), [#411](https://github.com/ronitsingh10/FineTune/issues/411) (+5), [#7](https://github.com/ronitsingh10/FineTune/issues/7). |
| 7 | **EQ** (system-wide, per-device, saved presets, AutoEq). | Recurring | FineTune: [presets #64](https://github.com/ronitsingh10/FineTune/issues/64) (+8), [AutoEq #121](https://github.com/ronitsingh10/FineTune/issues/121) (+4), [system-wide EQ #138](https://github.com/ronitsingh10/FineTune/issues/138) (+3), [EQ on external headphones #179](https://github.com/ronitsingh10/FineTune/issues/179) (+7). eqMac is mostly known as an EQ (HN comments: [1](https://news.ycombinator.com/item?id=43128778), [2](https://news.ycombinator.com/item?id=36114891)). |
| 8 | **Hardware volume keys and monitor speaker volume (DDC/HDMI).** | Recurring | [MonitorControl #1745 "Volume control does not work"](https://github.com/MonitorControl/MonitorControl/issues/1745) (+9, 29 comments). [FineTune DDC #26](https://github.com/ronitsingh10/FineTune/issues/26) and [#172](https://github.com/ronitsingh10/FineTune/issues/172). Show HN: [HDMI volume driver](https://github.com/chenjy16/SoundBridge) (HN item [47422178](https://news.ycombinator.com/item?id=47422178), 6 points). HN user who bought eqMac2 mainly for external-display speakers: [comment](https://news.ycombinator.com/item?id=31288259). |
| 9 | **Keyboard shortcuts / global hotkeys.** | Recurring | [FineTune #163](https://github.com/ronitsingh10/FineTune/issues/163), [#76](https://github.com/ronitsingh10/FineTune/issues/76), [#223](https://github.com/ronitsingh10/FineTune/issues/223), [#341 mic mute key](https://github.com/ronitsingh10/FineTune/issues/341), [eqMac #338 preset hotkey](https://github.com/bitgapp/eqMac/issues/338), [BackgroundMusic #615](https://github.com/kyleneideck/BackgroundMusic/issues/615) (+6). |
| 10 | **Saved setups / profiles.** | Anecdotal to recurring | [SonicFlow PH comment asking for saved profiles](https://www.producthunt.com/p/sonicflow-mac-app/sonicflow-mac-app). SoundSource 6 added "Quick Configs" ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)). [FineTune #206 per-device volume memory](https://github.com/ronitsingh10/FineTune/issues/206). [eqMac #924](https://github.com/bitgapp/eqMac/issues/924) (volume spikes on device switch, no per-device memory). |

---

## 2. What people pay for and price sensitivity

**Evidence is thin.** I found almost no first-hand "too expensive" posts. What exists:

- **SoundSource list price:** $49 for a new SoundSource 6 license, $25 upgrade for existing owners, and a free upgrade for SoundSource 5 purchases on or after 2025-09-01 ([Rogue Amoeba](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/), [heise](https://heise.de/-11187437)). SoundSource 6 needs macOS 15 or later, so macOS 14 users are left on v5. An HN commenter in 2022 cited it at $39 ([comment](https://news.ycombinator.com/item?id=34072528)).
- **No direct SoundSource price outrage found.** The only "SoundSource is expensive if you only need basic volume" claim comes from a vendor blog for a competing app ([dev.to](https://dev.to/appish/soundsource-alternative-for-mac-cheaper-volume-mixer-options-that-work-51fc)). Its Reddit quotes are not linked to real posts. **Treat as unverified marketing.**
- **Subscriptions are the strongest price signal.** The Show HN thread for an AirPods quality fixer sold at about $20 per year drew many complaints that a small utility should be a one-time purchase, with the author defending maintenance costs ([HN item 41695756](https://news.ycombinator.com/item?id=41695756), e.g. comments [41697384](https://news.ycombinator.com/item?id=41697384), [41697580](https://news.ycombinator.com/item?id=41697580), [41698170](https://news.ycombinator.com/item?id=41698170)). Same thread: several commenters said free workarounds exist, which undercuts willingness to pay ([41697371](https://news.ycombinator.com/item?id=41697371), [41697555](https://news.ycombinator.com/item?id=41697555), [41697574](https://news.ycombinator.com/item?id=41697574)).
- **eqMac Pro:** A TidBITS forum user called eqMac subscription-based and not very mature, and recommended SoundSource instead ([TidBITS Talk](https://talk.tidbits.com/t/eqmac-pro-users/28320), snippet only). eqMac's FAQ discusses a three-license minimum for subscriptions ([FAQ](https://eqmac.app/faq), snippet only; I could not confirm the price or the exact rule). One Product Hunt reviewer said they happily subscribed ([Product Hunt reviews](https://www.producthunt.com/products/eqmac-2/reviews?page=2), snippet only). **I found no GitHub or HN thread with a documented eqMac Pro revolt**, so "eqMac Pro price backlash" is not supported by what I could see.
- **Free alternatives are the norm.** At least BackgroundMusic, eqMac (free tier), FineTune (GPL-3.0, [README](https://raw.githubusercontent.com/ronitsingh10/FineTune/main/README.md)), SonicFlow (MIT), Fader and FreeAudio are free ([AlternativeTo](https://alternativeto.net/software/soundsource/)). FineTune has about 10k GitHub stars and BackgroundMusic about 19k (GitHub API, 2026-12-04), which shows demand for free tools.

**Features people visibly value enough to pay for (from what vendors charge for, not from user quotes):** per-app EQ and effects chains, AirPlay and multi-output groups, Audio Unit plugin hosting, device presets (Quick Configs), and a fix for the Bluetooth quality drop. Rogue Amoeba's own "Output Only" Bluetooth mode in SoundSource 6 shows the Bluetooth fix is a paid feature elsewhere.

**Takeaway:** For a free open-source app, price sensitivity is mostly about avoiding subscriptions for small utilities. Evidence for specific willingness-to-pay numbers is weak.

---

## 3. Why people uninstall or abandon audio apps

Ordered by how often it appears.

| Cause | Strength | Evidence |
|---|---|---|
| **Breaks after a macOS update** | Frequent | BackgroundMusic: [Sonoma #698](https://github.com/kyleneideck/BackgroundMusic/issues/698), [Sequoia #762](https://github.com/kyleneideck/BackgroundMusic/issues/762), [Tahoe #833](https://github.com/kyleneideck/BackgroundMusic/issues/833), [Tahoe sliders #838](https://github.com/kyleneideck/BackgroundMusic/issues/838), [Tahoe choppiness #856](https://github.com/kyleneideck/BackgroundMusic/issues/856), with a Tahoe compat PR [#852](https://github.com/kyleneideck/BackgroundMusic/pull/852) open since April 2026. eqMac: [Sonoma #870](https://github.com/bitgapp/eqMac/issues/870), [M3 Sonoma #966](https://github.com/bitgapp/eqMac/issues/966). MonitorControl: [Sequoia crash #1570](https://github.com/MonitorControl/MonitorControl/issues/1570), [Tahoe OSD #1782](https://github.com/MonitorControl/MonitorControl/issues/1782) (+41). |
| **Driver install and uninstall trouble** | Frequent | [BackgroundMusic #727](https://github.com/kyleneideck/BackgroundMusic/issues/727) (brew uninstall fails, +24), [#143](https://github.com/kyleneideck/BackgroundMusic/issues/143) (device stays in Sound settings after removal), [#576](https://github.com/kyleneideck/BackgroundMusic/issues/576) (install fails, 26 comments), [#753](https://github.com/kyleneideck/BackgroundMusic/issues/753). eqMac: [#854](https://github.com/bitgapp/eqMac/issues/854). |
| **Distortion and crackle** | Frequent | See section 6. |
| **Audio dies after sleep or device change** | Frequent | See section 7. |
| **Interference with other audio behaviour** (AirPods handoff, call apps) | Frequent in FineTune | See sections 4 and 5. |
| **Mic indicator or privacy alarm** | Recurring | [BackgroundMusic #562](https://github.com/kyleneideck/BackgroundMusic/issues/562) (+22): the orange mic dot stays on because the virtual device looks like an input; the title asks whether it is using the mic constantly. FineTune users see the purple recording indicator ([#468](https://github.com/ronitsingh10/FineTune/issues/468), +4). |
| **Keeps the Mac awake / power use** | Recurring | [eqMac #941](https://github.com/bitgapp/eqMac/issues/941) (blocks sleep), [eqMac #823](https://github.com/bitgapp/eqMac/issues/823) (about 100% CPU with AirPods), [BackgroundMusic #189](https://github.com/kyleneideck/BackgroundMusic/issues/189), [FineTune #465](https://github.com/ronitsingh10/FineTune/issues/465) (permanent `PreventUserIdleSystemSleep` assertion), [FineTune #245](https://github.com/ronitsingh10/FineTune/issues/245) (startup CPU). |
| **Stalled maintenance** | Recurring | BackgroundMusic's last release before v0.5.0 (2026-06-10) was v0.4.3 in 2024-04, and 550 issues are open (GitHub API). Tahoe fixes sat in a PR for months. Users file "thanks for nothing" style issues ([#444](https://github.com/kyleneideck/BackgroundMusic/issues/444), +31). |
| **Subscription or pricing changes** | Anecdotal | Section 2. No documented mass uninstall event found. |
| **Permission prompts** | Recurring | Section 8. |

---

## 4. Call ducking complaints

**What happens:** When a call app opens the microphone with voice processing, macOS lowers other apps' audio so the voice is clear. Users see music, YouTube or Netflix drop sharply, sometimes stay low after the call ends.

**Evidence of the complaint:**
- **Frequent (Apple forums, snippet-only).** Many Apple Communities threads about FaceTime lowering other apps, including [255623339](https://discussions.apple.com/thread/255623339), [256191893](https://discussions.apple.com/thread/256191893), [253768860](https://discussions.apple.com/thread/253768860), [256014425](https://discussions.apple.com/thread/256014425), [254842145](https://discussions-jp-prz.apple.com/thread/254842145), [AppleVis](https://applevis.com/comment/184996). A search summary of these pages reports a drop of roughly 20 dB, and one user saw ducking stick after the call ended. **I could not open these pages, so the numbers are unverified.** I also did not read the pages for Teams, Zoom, WhatsApp, Discord or Meet specifically. Discord and FaceTime were named in a result summary as ducking even with the VoiceOver Utility toggle off.
- **Called intended behaviour, long ignored.** An HN commenter in 2023 said design-driven complaints like FaceTime ducking linger because Apple treats them as intended ([comment](https://news.ycombinator.com/item?id=34372180)). A 2019 HN comment lists it among long-running annoyances ([comment](https://news.ycombinator.com/item?id=21757049)). So the problem is at least 7 years old.
- **Third-party apps suffer too.** [FineTune #113](https://github.com/ronitsingh10/FineTune/issues/113): the call is very quiet and the other person hears themselves. [FineTune #200](https://github.com/ronitsingh10/FineTune/issues/200): the reporter wanted FineTune to fix ducking in FaceTime and WhatsApp, but FineTune's slider showed the same reduced level, so the call and other audio stayed low. [FineTune #292](https://github.com/ronitsingh10/FineTune/issues/292): duplicated audio when screen sharing in Discord. [BackgroundMusic #350](https://github.com/kyleneideck/BackgroundMusic/issues/350) (+12): distorted Zoom audio with AirPods when Zoom outputs to Background Music. [eqMac #862](https://github.com/bitgapp/eqMac/issues/862): FaceTime mic very low while eqMac runs.

**Workarounds users found:**
1. **Virtual device routing.** One Apple forum user routed FaceTime to a separate virtual channel so only that channel ducks (snippet only; the tool named was the discontinued Soundflower).
2. **Raising the call volume.** Partial fix: louder call, but other audio stays low (snippet only).
3. **A Terminal command run before each call.** One user shared it and another said it fails mid-call (snippet only, command not verified).
4. **VoiceOver Utility "audio ducking" checkbox.** Old advice from the Mojave/Catalina era ([Apple thread 251264880](https://discussions.apple.com/thread/251264880), snippet only). Reported not to work for Discord or FaceTime.
5. **Zoom's own audio settings.** Zoom per-app volume can be set separately in SoundSource ([Rogue Amoeba blog](https://weblog.rogueamoeba.com/2020/08/03/adjusting-zoom-volume-without-affecting-your-system-volume-with-soundsource/)). I could not confirm that Zoom's "original sound" setting avoids ducking, and I found no user report that tests this.
6. **Dedicated tools.** [Unduck](https://github.com/alecswang/unduck) (free, MIT, needs macOS 14.4 or later, driver-free, audio capture permission): compensates the roughly 30 dB FaceTime cut, restores volume after the call, but is an unnotarized DMG, has 0 stars and 8 commits, and may resume the wrong app via the play/pause key. Others named in search results: SonicFlow, VolumeHub, SoundDial (all per-app mixers with call-time ducking features; I did not verify their quality). SoundSource's App Store listing mentions auto-ducking ([listing](https://apps.apple.com/app/id6772792641), snippet only). **I found no real project called "Duckproof".**

**Did macOS 14+ change it?**
- Apple added a developer API in macOS 14 for choosing the ducking level of other audio during voice processing: `voiceProcessingOtherAudioDuckingConfiguration` with levels default, min, mid and max ([Apple docs](https://developer.apple.com/documentation/avfaudio/avaudioinputnode/voiceprocessingotheraudioduckingconfiguration.md), [WWDC23 session 10235](https://developer.apple.com/videos/play/wwdc2023/10235)). Apps must opt in. It does not give users a system setting. Whether Zoom, Teams, FaceTime, WhatsApp, Discord and Meet use it, I could not establish.
- A developer forum post from 2026-07 asks whether other-audio ducking can be fully disabled and says minimum is still not enough for professional use. It has no replies ([thread 839831](https://developer.apple.com/forums/thread/839831)).
- Unduck's author describes a current (macOS 14.4+) FaceTime cut of about 30 dB, so the behaviour was still present in recent versions ([README](https://github.com/alecswang/unduck)).
- **Conclusion:** The complaint persists through macOS 14 to 26 as far as the evidence shows, but I have no controlled test. Per-app compensation is the only user-side fix. A mixer that sees the ducked app's level can offset it, as the FineTune issue above shows this is harder than it looks when the mixer's own volume stacks with the system cut.

---

## 5. Bluetooth headset quality drop when the mic is active

This is the best-documented problem in this report.

- **Cause (well agreed).** Using the headset mic switches Bluetooth from the high-quality A2DP profile to the hands-free profile, which lowers playback quality too. A MacRumors thread quotes Apple's own note that audio quality drops while the mic is in use ([MacRumors, 2022](https://forums.macrumors.com/threads/very-low-quality-playback-on-macos-good-on-ios.2353222/)). An HN commenter identifies it as a Bluetooth profile limit and says Linux lets users pick codecs ([HN 41700554](https://news.ycombinator.com/item?id=41700554)). One reader in the MacRumors thread reported AirPods Max limited to 8 kHz in this mode. A BackgroundMusic user measured the switch as 2-channel 48 kHz to 1-channel about 34 kHz ([#677](https://github.com/kyleneideck/BackgroundMusic/issues/677), +15).
- **How long it has lasted.** Apple Communities threads from 2017 to macOS 26.2 ([2017 thread](https://discussions.apple.com/thread/7814292), [AirPods 4 on a Mac mini](https://communities.apple.com/de/thread/256230929)), snippet-level. A 2022 poster called it a known issue for over 4 years ([thread](https://discussions.apple.com/thread/253607372), snippet only).
- **Workarounds users found (all frequent):**
  1. Set the input to the MacBook mic or another mic so AirPods stay in listening mode (Apple threads above; [HN 41697555](https://news.ycombinator.com/item?id=41697555), [41700439](https://news.ycombinator.com/item?id=41700439), [41697663](https://news.ycombinator.com/item?id=41697663): Option-click the sound menu to choose input).
  2. An aggregate device that locks the input to the built-in mic ([HN 41697371](https://news.ycombinator.com/item?id=41697371)).
  3. A Hammerspoon script ([HN 41697574](https://news.ycombinator.com/item?id=41697574)).
  4. A USB mic, webcam or display mic; ToothFairy; closing mic-using apps; Audio MIDI Setup sample-rate fixes ([MacRumors](https://forums.macrumors.com/threads/very-low-quality-playback-on-macos-good-on-ios.2353222/)).
  5. Paid fixers, such as the subscription app in the HN thread ([HN 41695756](https://news.ycombinator.com/item?id=41695756)), and SoundSource 6 "Output Only" mode ([Rogue Amoeba](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)).
- **Auto-switch annoyances.** macOS keeps switching the input back to the AirPods (a Mac mini report: [Apple thread](https://communities.apple.com/de/thread/256230929), snippet only). Third-party mixers make handoff worse: FineTune blocks AirPods automatic switching to other Apple devices ([#185](https://github.com/ronitsingh10/FineTune/issues/185), +9, and [#111](https://github.com/ronitsingh10/FineTune/issues/111), [#326](https://github.com/ronitsingh10/FineTune/issues/326), [#316](https://github.com/ronitsingh10/FineTune/issues/316)) and forces a manual output pick after connecting ([#255](https://github.com/ronitsingh10/FineTune/issues/255)). FineTune audio sounds like heavy compression when a headset mic opens ([#52](https://github.com/ronitsingh10/FineTune/issues/52)). eqMac has an AirPods interruption bug ([#904](https://github.com/bitgapp/eqMac/issues/904)) and reconnect issues ([#957](https://github.com/bitgapp/eqMac/issues/957)).
- **Future relief:** HN commenters mention LE Audio as a possible fix ([HN 41697871](https://news.ycombinator.com/item?id=41697871)). I did not check Mac support.

---

## 6. Crackling, distortion and latency: driver-based vs tap-based apps

**Driver-based (BackgroundMusic, eqMac, Soundflower-style):**
- Distortion is a standing complaint: [BM #445](https://github.com/kyleneideck/BackgroundMusic/issues/445) (15 comments), [#626](https://github.com/kyleneideck/BackgroundMusic/issues/626) (+19), [#674](https://github.com/kyleneideck/BackgroundMusic/issues/674), [#211](https://github.com/kyleneideck/BackgroundMusic/issues/211), [#137](https://github.com/kyleneideck/BackgroundMusic/issues/137), [#519 after sleep](https://github.com/kyleneideck/BackgroundMusic/issues/519). Tahoe made it worse: [#856](https://github.com/kyleneideck/BackgroundMusic/issues/856).
- Latency and drift: [BM #667](https://github.com/kyleneideck/BackgroundMusic/issues/667) (a user stopped using it), [#595](https://github.com/kyleneideck/BackgroundMusic/issues/595), [#699 MOTU drivers](https://github.com/kyleneideck/BackgroundMusic/issues/699).
- eqMac: distortion grows over hours until the app is toggled ([#994](https://github.com/bitgapp/eqMac/issues/994), 14 comments, Spotify, M1 and M4 Mac mini), stutter ([#866](https://github.com/bitgapp/eqMac/issues/866)), dangerously loud output on device switch ([#594](https://github.com/bitgapp/eqMac/issues/594), [#924](https://github.com/bitgapp/eqMac/issues/924)).

**Tap-based (FineTune):**
- Crackling is still reported: [#363](https://github.com/ronitsingh10/FineTune/issues/363) (+5, Safari/YouTube and Qobuz), loudness equalisation glitches ([#253](https://github.com/ronitsingh10/FineTune/issues/253), 28 comments), buzzing on device switch ([#2](https://github.com/ronitsingh10/FineTune/issues/2)).
- **A new failure mode: a brief burst at full volume before settings apply** ([#170](https://github.com/ronitsingh10/FineTune/issues/170), [#273](https://github.com/ronitsingh10/FineTune/issues/273)). This is a tap start-up race, and it matters for safety. A "prewarm taps" fix is in a PR ([#409](https://github.com/ronitsingh10/FineTune/pull/409)).
- Bluetooth latency far above what the maintainers document (roughly 10 to 13 ms per [#98](https://github.com/ronitsingh10/FineTune/issues/98)) is reported in [#424](https://github.com/ronitsingh10/FineTune/issues/424) (A/V desync in the hundreds of ms, gone when FineTune quits), [#379](https://github.com/ronitsingh10/FineTune/issues/379) and [#95](https://github.com/ronitsingh10/FineTune/issues/95).
- Capture side effects: echo in OBS ([#118](https://github.com/ronitsingh10/FineTune/issues/118)), doubled audio in Discord screen share ([#292](https://github.com/ronitsingh10/FineTune/issues/292)).
- Developer-side evidence: a process tap must be wrapped in an aggregate device; Bluetooth profile changes can change the default output mid-setup; hosting the aggregate on built-in speakers kept one author's setup stable ([dev.to](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8), single author).

**Honest comparison:** I found no head-to-head measurement. Tap-based apps avoid the driver install and uninstall problems, and FineTune's issue list has fewer "can't uninstall" reports. They are not free of crackle and latency. The evidence does not support saying taps are glitch-free. FineTune is also much newer (issues from 2026-01), so fewer bug reports could just mean less history.

---

## 7. Audio loss after sleep/wake or device reconnect; leftover virtual devices

- **eqMac:** [disabled after sleeping #1023](https://github.com/bitgapp/eqMac/issues/1023) (2026-05, 13 comments), [not responding after sleep #971](https://github.com/bitgapp/eqMac/issues/971) (+5), [output forgotten after sleep #972](https://github.com/bitgapp/eqMac/issues/972), [auto-select fails after wake #829](https://github.com/bitgapp/eqMac/issues/829), [dual monitor loses output #834](https://github.com/bitgapp/eqMac/issues/834), [keys stop after wake #712](https://github.com/bitgapp/eqMac/issues/712), [manual "reload" on device change #870](https://github.com/bitgapp/eqMac/issues/870) (+8).
- **BackgroundMusic:** [disappears in sleep #85](https://github.com/kyleneideck/BackgroundMusic/issues/85) (open since 2016, 13 comments), [distorted after sleep #519](https://github.com/kyleneideck/BackgroundMusic/issues/519), [quits after sleep #394](https://github.com/kyleneideck/BackgroundMusic/issues/394), [stops after device switch on macOS 15 beta #748](https://github.com/kyleneideck/BackgroundMusic/issues/748).
- **FineTune:** sleep and wake is not a visible top-level theme in the issue titles I searched (no title matches other than the power assertion issue [#465](https://github.com/ronitsingh10/FineTune/issues/465)). This suggests either fewer problems or fewer long-running users. **Not enough evidence to claim taps solve it.**
- **Leftover virtual devices:** [BM #143](https://github.com/kyleneideck/BackgroundMusic/issues/143) (device cannot be removed from Sound settings), [#727](https://github.com/kyleneideck/BackgroundMusic/issues/727) (uninstall fails), [#626](https://github.com/kyleneideck/BackgroundMusic/issues/626) (distortion on all outputs). I did not find reports about leftover aggregate devices from tap apps in these trackers, but tap apps create aggregate devices by design ([dev.to](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8)), so cleanup after a crash is a real risk to design for. **This is an inference, not an observed complaint.**

---

## 8. Permission problems

- **System audio capture shows as screen recording.** ScreenCaptureKit needs Screen Recording permission, which is broader than the app needs ([Apple forum 832345](https://developer.apple.com/forums/thread/832345), where Apple's answer recommends Core Audio taps; [RecordKit guide](https://nonstrict.eu/recordkit/guides/system-audio-recording.html), snippet only).
- **"System Audio Recording Only" (Core Audio taps).** There is no public API to request or check this permission. The prompt appears only when audio first starts flowing, and needs `NSAudioCaptureUsageDescription` in Info.plist ([Apple forum 771864](https://developer.apple.com/forums/thread/771864), [Apple forum 743947](https://developer.apple.com/forums/thread/743947), snippet-level). If denied or missing, apps get silence with no error ([dev.to](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8)). Once denied, macOS will not ask again, so users must be sent to Settings ([Recall.ai docs](https://docs.recall.ai/docs/macos-permissions)). **This silent failure is the most important design risk for a tap-based app.** Users will see "no sound" or "slider does nothing" ([FineTune #273 "invalid without any warnings or errors"](https://github.com/ronitsingh10/FineTune/issues/273) looks like this).
- **Monthly re-authorization on macOS 15.** Sequoia betas asked weekly, then monthly, with an "Allow For One Month" button and no permanent option ([MacRumors](https://www.macrumors.com/2024/08/15/macos-sequoia-screen-recording-app-permissions/), [TidBITS](https://tidbits.com/2024/09/23/how-to-avoid-sequoias-repetitive-screen-recording-permissions-prompts/)). TidBITS complains the wording is jargon, the buttons are confusing, and the prompts train users to click through. TidBITS and MacRumors cover screen-recording apps (Zoom, CleanShot X). **I did not find evidence that audio-only taps trigger the monthly prompt**; this is an open question to test on macOS 15 and 26. Apple reduced the prompt frequency in 15.1 ([MacRumors](https://macrumors.com/2024/10/07/apple-screen-recording-popup-update)). Workarounds users shared (clock changes, plist edits) are fragile and risky, and we should not rely on or recommend them.
- **Mic permission for drivers.** BackgroundMusic needed "microphone" access on Mojave ([#177](https://github.com/kyleneideck/BackgroundMusic/issues/177), +12), then showed the orange dot ([#562](https://github.com/kyleneideck/BackgroundMusic/issues/562), +22).
- **Recording indicator for taps.** FineTune users dislike the purple indicator staying on ([#468](https://github.com/ronitsingh10/FineTune/issues/468)).
- **Unsigned or un-notarized downloads** block on first open ([Unduck README](https://github.com/alecswang/unduck)).
- **Accessibility permission** is optional in Unduck, for resuming music.

---

## 9. Missing functionality people ask for

| Request | Strength | Evidence |
|---|---|---|
| Per-app output routing | Frequent | Section 1 |
| Per-app EQ | Recurring | SoundSource 6 sells per-app EQ ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)); FineTune users ask for EQ on more devices ([#179](https://github.com/ronitsingh10/FineTune/issues/179)). User requests specifically for **per-app** EQ were thin. |
| AirPlay and Sonos targets | Frequent | [FineTune #101](https://github.com/ronitsingh10/FineTune/issues/101) (+15), [#265](https://github.com/ronitsingh10/FineTune/issues/265), [#137](https://github.com/ronitsingh10/FineTune/issues/137) |
| DDC monitor speaker volume | Recurring | [MonitorControl #1745](https://github.com/MonitorControl/MonitorControl/issues/1745), [FineTune #26](https://github.com/ronitsingh10/FineTune/issues/26), [#172](https://github.com/ronitsingh10/FineTune/issues/172), [#445](https://github.com/ronitsingh10/FineTune/pull/445), [SoundBridge HN](https://news.ycombinator.com/item?id=47422178) |
| Volume above 100% | Recurring | FineTune ships boost presets ([README](https://raw.githubusercontent.com/ronitsingh10/FineTune/main/README.md)); eqMac and others list it. I found no complaint thread that is *only* about boost. |
| Keyboard shortcuts | Recurring | Section 1, rank 9 |
| Notification volume / sounds | Recurring (old) | [BM #11](https://github.com/kyleneideck/BackgroundMusic/issues/11) (+14): short sounds should not trigger auto-pause. [BM #5 ignored apps](https://github.com/kyleneideck/BackgroundMusic/issues/5) (+16). I found nothing on separate notification volume on macOS 14 to 26. |
| Per-tab browser volume | **Anecdotal / no direct user evidence.** | Several browser extensions do per-tab volume ([VolumeMod](https://chromewebstore.google.com/detail/pnachejhiahagliallkmhnecmodapmac), [Tab Volume Controller](https://chromewebstore.google.com/detail/ekkngbondlkledolljkhkkoenejoflbn), [Earmix Tabs](https://addons.mozilla.org/firefox/addon/earmix-tabs/), which can show each tab in a macOS mixer). I found no Safari extension, and no GitHub request from mixer users. Browser audio is hard to control in BM ([#42 Safari](https://github.com/kyleneideck/BackgroundMusic/issues/42), [#258 Chrome](https://github.com/kyleneideck/BackgroundMusic/issues/258), [eqMac #923](https://github.com/bitgapp/eqMac/issues/923)). |
| Save and load EQ presets and AutoEq | Recurring | [FineTune #64](https://github.com/ronitsingh10/FineTune/issues/64), [#121](https://github.com/ronitsingh10/FineTune/issues/121), [#180](https://github.com/ronitsingh10/FineTune/issues/180) |
| Hide unused devices, device order and memory | Recurring | [FineTune #59](https://github.com/ronitsingh10/FineTune/issues/59), [#206](https://github.com/ronitsingh10/FineTune/issues/206); SoundSource 6 now has device order and hiding ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)) |
| Balance control | Anecdotal | [FineTune #16](https://github.com/ronitsingh10/FineTune/issues/16) (+7) |
| Automation / external control (Stream Deck, URL scheme, API) | Anecdotal | [FineTune #87](https://github.com/ronitsingh10/FineTune/issues/87), [#104](https://github.com/ronitsingh10/FineTune/issues/104), [PR #476](https://github.com/ronitsingh10/FineTune/pull/476) |
| Older macOS support | Anecdotal | [FineTune #198 Monterey](https://github.com/ronitsingh10/FineTune/issues/198). SoundSource 6 drops macOS 14 ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)), leaving a gap for macOS 14 users. |

---

## 10. UI/UX patterns users praise and dislike

**Evidence here is mostly indirect.** I found few direct statements of UI preference.

**Praised or implied as good:**
- **Menu bar tool with per-app controls**, described by Macworld as the audio control app Apple should have made ([review of SoundSource 4](https://www.macworld.com/article/3407902/soundsource-4-review-the-mac-audio-control-app-apple-should-have-made.html), a 2019 review, not user feedback).
- HN users repeatedly name SoundSource as the macOS answer for per-app volume, effects and routing ([1](https://news.ycombinator.com/item?id=32360916), [2](https://news.ycombinator.com/item?id=47464396), [3](https://news.ycombinator.com/item?id=37216625)).
- eqMac's UI is held up as a better example than GNOME's Easy Effects ([HN 36114891](https://news.ycombinator.com/item?id=36114891)).
- FineTune and SonicFlow wins are attributed to native feel and no driver, but that comes from the maintainers' own pages, not users.
- SoundSource 6's added menu bar items (per-app controls in the menu bar, customisable icon, accent colours) suggest where its users wanted more ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)).

**Disliked (direct):**
- **Clipped or hard-to-reach menus:** [FineTune #430](https://github.com/ronitsingh10/FineTune/issues/430) (menu not fully visible while routing, macOS 26.2), [#194](https://github.com/ronitsingh10/FineTune/issues/194) (app not in the menu bar).
- **Custom HUD that does not match macOS:** [FineTune #294](https://github.com/ronitsingh10/FineTune/issues/294) asks for the native Liquid Glass HUD or an option to disable the custom one. MonitorControl users asked to restore or disable the native OSD on macOS 26 ([#1778](https://github.com/MonitorControl/MonitorControl/issues/1778), [#1832](https://github.com/MonitorControl/MonitorControl/issues/1832), [#1782](https://github.com/MonitorControl/MonitorControl/issues/1782), +41).
- **Web-view UI that fails:** eqMac's menu was a white box ([#578](https://github.com/bitgapp/eqMac/issues/578), 10 comments) and "UI cannot be loaded" ([#445](https://github.com/bitgapp/eqMac/issues/445)). Whether the cause is its web-based UI layer is my inference (eqMac #578 mentions it failing to connect to the website); I did not find an explicit "Electron is bad" complaint about audio apps. **The "non-native / Electron" complaint is not supported by direct quotes here.**
- **Small things people care about:** double-click a slider to reset to 100% ([FineTune #34](https://github.com/ronitsingh10/FineTune/issues/34)), menu bar icon shows mute ([#168](https://github.com/ronitsingh10/FineTune/issues/168)), volume keys jump from 0 to 25% ([#277](https://github.com/ronitsingh10/FineTune/issues/277)).
- **Unexplained failure:** apps that stop working with no message ([FineTune #273](https://github.com/ronitsingh10/FineTune/issues/273), [#194](https://github.com/ronitsingh10/FineTune/issues/194)).

---

## 11. Accessibility complaints

**Evidence is very thin.** No user complained about VoiceOver support in a mixer app in anything I could read.
- Keyboard-only control is the nearest proxy: [BM #615](https://github.com/kyleneideck/BackgroundMusic/issues/615), [#426](https://github.com/kyleneideck/BackgroundMusic/issues/426), [FineTune #163](https://github.com/ronitsingh10/FineTune/issues/163), [#223](https://github.com/ronitsingh10/FineTune/issues/223).
- Interaction with macOS accessibility features: BackgroundMusic crashes and loses sound when Spoken Content "speak item under pointer" interrupts speech quickly ([#765](https://github.com/kyleneideck/BackgroundMusic/issues/765), 0 reactions, 1 report).
- The ducking threads on AppleVis suggest blind users care about FaceTime ducking and screen-reader audio, but AppleVis returned 403 and the comment content could not be read ([AppleVis](https://applevis.com/comment/184996)). **Worth targeted outreach rather than assuming.**

---

## 12. Unresolved GitHub issues that are product opportunities

All were open on 2026-12-04 per the GitHub API (list queried 2026-12-04).

| Opportunity | Issue | Why it matters |
|---|---|---|
| Per-app output device in a tool that has none | [BM #831](https://github.com/kyleneideck/BackgroundMusic/issues/831), [#571](https://github.com/kyleneideck/BackgroundMusic/issues/571) | Both +9; shows Background Music users want routing |
| AirPlay / Sonos as targets | [FineTune #101](https://github.com/ronitsingh10/FineTune/issues/101) (+15), [#265](https://github.com/ronitsingh10/FineTune/issues/265) | Top FineTune request |
| Do not break AirPods auto-switching | [FineTune #185](https://github.com/ronitsingh10/FineTune/issues/185), [#326](https://github.com/ronitsingh10/FineTune/issues/326), [#316](https://github.com/ronitsingh10/FineTune/issues/316), [#255](https://github.com/ronitsingh10/FineTune/issues/255) | A mixer must not fight macOS handoff |
| Call-time volume handling | [FineTune #113](https://github.com/ronitsingh10/FineTune/issues/113), [#200](https://github.com/ronitsingh10/FineTune/issues/200), [#292](https://github.com/ronitsingh10/FineTune/issues/292), [#52](https://github.com/ronitsingh10/FineTune/issues/52) | No tool handles ducking and Bluetooth well yet |
| Bluetooth A/V desync with a tap | [FineTune #424](https://github.com/ronitsingh10/FineTune/issues/424), [#379](https://github.com/ronitsingh10/FineTune/issues/379), [#95](https://github.com/ronitsingh10/FineTune/issues/95) | Needs latency design and a latency setting |
| Full-volume burst on startup | [FineTune #170](https://github.com/ronitsingh10/FineTune/issues/170), [#273](https://github.com/ronitsingh10/FineTune/issues/273) | Safety, hearing damage risk; mute-until-ready design |
| Sleep assertion kept forever | [FineTune #465](https://github.com/ronitsingh10/FineTune/issues/465), [eqMac #941](https://github.com/bitgapp/eqMac/issues/941) | Release it when idle |
| Recording indicator / mic dot | [FineTune #468](https://github.com/ronitsingh10/FineTune/issues/468), [BM #562](https://github.com/kyleneideck/BackgroundMusic/issues/562) | Create taps only for apps that need them, and explain the indicator |
| Sleep/wake and device-change recovery | [eqMac #1023](https://github.com/bitgapp/eqMac/issues/1023), [#971](https://github.com/bitgapp/eqMac/issues/971), [#972](https://github.com/bitgapp/eqMac/issues/972), [#870](https://github.com/bitgapp/eqMac/issues/870), [#829](https://github.com/bitgapp/eqMac/issues/829), [BM #85](https://github.com/kyleneideck/BackgroundMusic/issues/85) | Long-lived, many reports, still open |
| Distortion after hours | [eqMac #994](https://github.com/bitgapp/eqMac/issues/994), [BM #445](https://github.com/kyleneideck/BackgroundMusic/issues/445) | Needs soak testing |
| Tahoe compatibility gap | [BM #856](https://github.com/kyleneideck/BackgroundMusic/issues/856), [PR #852](https://github.com/kyleneideck/BackgroundMusic/pull/852) | Largest free tool is struggling on macOS 26 |
| Native-looking HUD / OSD | [FineTune #294](https://github.com/ronitsingh10/FineTune/issues/294), [MonitorControl #1782](https://github.com/MonitorControl/MonitorControl/issues/1782) | Liquid Glass |
| DDC monitor speaker volume | [MonitorControl #1745](https://github.com/MonitorControl/MonitorControl/issues/1745), [FineTune #172](https://github.com/ronitsingh10/FineTune/issues/172) | Could be integrated or coexist |
| Per-device volume memory | [eqMac #924](https://github.com/bitgapp/eqMac/issues/924), [FineTune #206](https://github.com/ronitsingh10/FineTune/issues/206) | Prevents loud spikes |
| macOS 14 support after SoundSource 6 drops it | SoundSource 6 needs macOS 15 ([source](https://weblog.rogueamoeba.com/2025/12/04/soundsource-6-is-here/)); [FineTune #198](https://github.com/ronitsingh10/FineTune/issues/198) | Market gap |
| AudioCap (insidegui) | The GitHub search returned no issues for insidegui/AudioCap, so there is nothing to report from it. | n/a |

---

## 13. Implications for Dually: top 15 requirements

Priority is by strength of evidence and by how much the issue could sink the product. P0 = launch blocker, P1 = launch goal, P2 = soon after.

| # | Priority | Requirement | Pain point it addresses |
|---|---|---|---|
| 1 | P0 | **No kernel or HAL driver by default.** Use Core Audio process taps for per-app control. Keep a clean uninstall story and no leftover devices. | Driver install, uninstall and OS-update breakage: BM [#727](https://github.com/kyleneideck/BackgroundMusic/issues/727), [#143](https://github.com/kyleneideck/BackgroundMusic/issues/143), [#576](https://github.com/kyleneideck/BackgroundMusic/issues/576); eqMac [#854](https://github.com/bitgapp/eqMac/issues/854). |
| 2 | P0 | **Never fail silently.** Detect denied or missing audio capture permission (silence with no error is the norm), show an in-menu status banner with a deep link to Settings, and add a "diagnose" action. | Silent tap failure ([dev.to](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8)); [FineTune #273](https://github.com/ronitsingh10/FineTune/issues/273), [#88](https://github.com/ronitsingh10/FineTune/issues/88). |
| 3 | P0 | **Sleep/wake, device-change and crash recovery**: re-create taps and aggregates on wake and on device list change, clean up orphaned aggregate devices at launch, and never require a manual reload. | eqMac [#1023](https://github.com/bitgapp/eqMac/issues/1023), [#971](https://github.com/bitgapp/eqMac/issues/971), [#870](https://github.com/bitgapp/eqMac/issues/870); BM [#85](https://github.com/kyleneideck/BackgroundMusic/issues/85). |
| 4 | P0 | **Glitch-free audio path**: real-time-safe render code, soak tests of 8 or more hours, a CPU and latency budget, and a visible latency figure for Bluetooth outputs. | BM [#445](https://github.com/kyleneideck/BackgroundMusic/issues/445); eqMac [#994](https://github.com/bitgapp/eqMac/issues/994); FineTune [#363](https://github.com/ronitsingh10/FineTune/issues/363), [#424](https://github.com/ronitsingh10/FineTune/issues/424). |
| 5 | P0 | **Mute-until-ready taps.** Apply saved volume before any audio passes, so there is no full-volume burst on start, device switch or reconnect. | [FineTune #170](https://github.com/ronitsingh10/FineTune/issues/170), [#273](https://github.com/ronitsingh10/FineTune/issues/273); eqMac [#594](https://github.com/bitgapp/eqMac/issues/594), [#924](https://github.com/bitgapp/eqMac/issues/924). |
| 6 | P0 | **Per-app volume, mute and boost** in a compact menu-bar popover: one row per app with icon, slider, mute; only apps currently producing sound on top; double-click to reset. | Core job (section 1 rank 2); [FineTune #34](https://github.com/ronitsingh10/FineTune/issues/34). |
| 7 | P1 | **Anti-ducking during calls**: detect call apps (FaceTime, Teams, Zoom, WhatsApp, Discord, Meet) and compensate other apps, with a per-app opt-in, a smooth restore, and a "restore all" panic button. Test it per macOS version (14, 15, 26) before promising it. Make sure our own slider does not double-reduce the call. | Section 4; [FineTune #113](https://github.com/ronitsingh10/FineTune/issues/113), [#200](https://github.com/ronitsingh10/FineTune/issues/200). |
| 8 | P1 | **Bluetooth "keep high quality" mode**: when a headset connects, default the input to the built-in or a chosen mic, with a clear per-device toggle and an explanation of the trade-off. Must not break AirPods auto-switching to other Apple devices. | Section 5; HN [41695756](https://news.ycombinator.com/item?id=41695756); FineTune [#185](https://github.com/ronitsingh10/FineTune/issues/185), [#52](https://github.com/ronitsingh10/FineTune/issues/52). |
| 9 | P1 | **Respect macOS device switching.** Follow the system default by default, apply routing only to apps the user changed, and offer "auto-switch to new device" as a setting. | FineTune [#7](https://github.com/ronitsingh10/FineTune/issues/7), [#411](https://github.com/ronitsingh10/FineTune/issues/411), [#255](https://github.com/ronitsingh10/FineTune/issues/255), [#316](https://github.com/ronitsingh10/FineTune/issues/316). |
| 10 | P1 | **Per-app output routing**, including multi-output and, later, AirPlay targets. | BM [#831](https://github.com/kyleneideck/BackgroundMusic/issues/831), [#571](https://github.com/kyleneideck/BackgroundMusic/issues/571); FineTune [#101](https://github.com/ronitsingh10/FineTune/issues/101). |
| 11 | P1 | **Power and privacy hygiene**: release sleep assertions when idle, create taps only for apps with active audio, explain the recording indicator in onboarding, and keep idle CPU near zero. | FineTune [#465](https://github.com/ronitsingh10/FineTune/issues/465), [#468](https://github.com/ronitsingh10/FineTune/issues/468); eqMac [#941](https://github.com/bitgapp/eqMac/issues/941); BM [#562](https://github.com/kyleneideck/BackgroundMusic/issues/562). |
| 12 | P1 | **Permission onboarding that is honest and tested on macOS 15 and 26**: explain "System Audio Recording" in plain words, never ask for Screen Recording if taps suffice, verify whether monthly re-authorization applies to audio-only taps, and handle re-prompts gracefully. | Section 8; [TidBITS](https://tidbits.com/2024/09/23/how-to-avoid-sequoias-repetitive-screen-recording-permissions-prompts/). |
| 13 | P2 | **EQ with saved presets and AutoEq import**, per device first and per app second. | FineTune [#64](https://github.com/ronitsingh10/FineTune/issues/64), [#121](https://github.com/ronitsingh10/FineTune/issues/121), [#179](https://github.com/ronitsingh10/FineTune/issues/179). Per-app EQ demand is thin, so build it after per-device EQ. |
| 14 | P2 | **Profiles (Quick-Config-style)** that bundle volumes, routing, EQ and default devices, with per-device volume memory, switchable by hotkey, menu and Shortcuts. | SoundSource 6 Quick Configs; [SonicFlow PH comment](https://www.producthunt.com/p/sonicflow-mac-app/sonicflow-mac-app); eqMac [#924](https://github.com/bitgapp/eqMac/issues/924); FineTune [#206](https://github.com/ronitsingh10/FineTune/issues/206). |
| 15 | P2 | **Native, accessible UI plus keyboard control**: native SwiftUI/AppKit look including the macOS 26 HUD, global hotkeys, full VoiceOver labels, and keyboard operation of every slider. Add optional DDC monitor volume, which has recurring demand. | FineTune [#294](https://github.com/ronitsingh10/FineTune/issues/294), [#430](https://github.com/ronitsingh10/FineTune/issues/430), [#163](https://github.com/ronitsingh10/FineTune/issues/163), [#76](https://github.com/ronitsingh10/FineTune/issues/76); MonitorControl [#1745](https://github.com/MonitorControl/MonitorControl/issues/1745); a11y evidence is thin. |

**Also decide:**
- **macOS 14 support.** SoundSource 6 requires macOS 15, and process taps need macOS 14.2 or later (SonicFlow lists 14.2+, [site](https://altuzar.github.io/sonicflow)). Supporting 14 is an opening, but test the permission and ducking behaviour there.
- **Keep it free and avoid subscriptions.** The only strong price signal in the evidence is hostility to subscriptions for small utilities.
- **Per-tab browser volume** has no direct demand evidence in these sources. Treat it as a later idea, and do not promise it.

## Gaps to close with more research
1. Reddit threads (r/macapps, r/MacOS, r/AirPods): needs a browser session or manual reading. This would be the best source for price sensitivity and ranking.
2. App Store reviews for SoundSource, Fader and similar apps.
3. Apple Communities page text for ducking threads, so the dB figures and app names can be confirmed.
4. A hands-on test matrix: ducking behaviour with FaceTime, Teams, Zoom, WhatsApp, Discord and Meet on macOS 14, 15 and 26, and whether audio-only taps trigger the monthly prompt.
5. Accessibility feedback from VoiceOver users (AppleVis).

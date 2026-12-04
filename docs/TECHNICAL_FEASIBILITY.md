# Dually: Technical Feasibility (Core Audio)

Research date: 2026-12-04. Target: free, open-source, driverless macOS app in Swift. It covers per-app volume, mute and boost, per-app output routing, per-app EQ and, as the top priority, **keeping other audio from being ducked during calls**.

**Evidence labels used throughout**

| Label | Meaning |
|---|---|
| **Verified** | Apple SDK header on this machine, Apple documentation, WWDC session, or Apple support/newsroom page |
| **Verified (code)** | I read it in the named project's source code. That proves what the code does, not that it works |
| **Reported** | A forum post, GitHub issue or PR, blog, or vendor page. Not confirmed by Apple |
| **Speculative** | My inference. It needs a proof-of-concept (PoC) test |

**Local SDK used as the authority for availability:** `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk` → `MacOSX26.5.sdk`. I also diffed it against `MacOSX15.4.sdk`. The host runs macOS 26.6.2 (25G83). Note that macOS 27 shipped in autumn 2026. Several reports below already come from it.

---

## 0. Executive summary

1. **Ducking happens inside coreaudiod as a per-client, per-device volume scalar.** When an app runs voice processing (VPIO), coreaudiod lowers every *other* HAL client on that output device. On macOS 26.6.2, the log shows a combined scalar of **0.177828, which is exactly −15 dB** ([FineTune PR #482](https://github.com/ronitsingh10/FineTune/pull/482), Reported with coreaudiod logs). A client that holds a duck request of its own is a **"ducker"**, and coreaudiod never ducks a ducker.
2. **There is no public API to stop another app's ducking.** The public `AUVoiceIOOtherAudioDuckingConfiguration` controls only the ducking that *your own* VPIO instance imposes. Its lowest setting is not zero (Verified header and WWDC23, plus Reported measurements).
3. **A driverless approach works today, but it uses an undocumented call.** Tap every non-call app with `.mutedWhenTapped`, play the audio back through our own private aggregate device, and hold `AudioDeviceDuck(device, 0.999, nil, 0)` on each output device. The 0.999 request makes our process a ducker, so our playback is not ducked. `AudioDeviceDuck` is exported by CoreAudio but missing from the public headers. Chromium, Firefox (cubeb), WebKit and Mumble have called it for years to undo VPIO ducking. Three independent apps report that this approach works: FineTune PR #482 on 26.6.2, ShutTheDuckOff on 15.7, and SoundU (Reported).
4. **Process taps capture audio before the duck is applied.** Three projects report this when using `.mutedWhenTapped` (Reported). Our own playback *is* ducked unless we are exempt, because our process is just another HAL client of the physical device (Reported with logs).
5. **The audio capture permission has no public check or request API.** The prompt appears the first time an aggregate device that contains a tap starts IO (Verified Apple sample). If permission is denied, you get **silent buffers and `noErr`**, not an error (Reported by several sources). AudioCap uses the private TCC functions `TCCAccessPreflight` and `TCCAccessRequest` with `kTCCServiceAudioCapture` (Verified code).
6. **Recommended floor: macOS 14.4**, with conditional use of 15.0 and 26.0 APIs. Distribute with Developer ID, hardened runtime and notarization, without the sandbox. Mac App Store distribution is not viable because of the private functions (SPI) we need. See §G.

---

## A. Process taps

### A.1 API surface and availability (Verified, local SDK headers)

Sources: `CoreAudio.framework/Headers/CATapDescription.h`, `AudioHardwareTapping.h` and `AudioHardware.h` in the 26.5 SDK, and the Swift overlay `usr/lib/swift/CoreAudio.swiftmodule/arm64e-apple-macos.swiftinterface`.

| Symbol | Availability as declared | Notes |
|---|---|---|
| `AudioHardwareCreateProcessTap(CATapDescription*, AudioObjectID*)` | `API_AVAILABLE(macos(14.2)) API_UNAVAILABLE(ios, watchos, tvos)` | **This is the real floor for taps.** Declared inside `#ifdef __OBJC__`, so Swift sees it through the ObjC importer |
| `AudioHardwareDestroyProcessTap(AudioObjectID)` | `API_AVAILABLE(macos(14.2))` | |
| `@interface CATapDescription` | `API_AVAILABLE(macos(12.0), ios(15.0))` | The class is older than the public create function. It is only usable through 14.2+ |
| `CATapMuteBehavior` (`CATapUnmuted=0`, `CATapMuted=1`, `CATapMutedWhenTapped=2`) | `API_AVAILABLE(macos(13.0), ios(16.0))` | |
| `bundleIDs` (`NSArray<NSString*>`) | `API_AVAILABLE(macos(26.0))` | "bundle ID of a process to tap or exclude." Not in the 15.4 SDK (diffed) |
| `processRestoreEnabled` (getter `isProcessRestoreEnabled`) | `API_AVAILABLE(macos(26.0))` | "save tapped processes by bundle ID when they exit, and restore them to the tap when they start up again." Not in 15.4 |
| Swift convenience inits on `CATapDescription` (`stereoMixdownOfProcesses:` and others) | `@available(macOS 14.0, …)` in the Swift overlay | The ObjC initializers are `NS_REFINED_FOR_SWIFT` |
| Swift object model: `AudioHardwareSystem.shared`, `.processes`, `.makeProcessTap(description:)`, `.makeAggregateDevice(description:)`, `AudioHardwareProcess`, `AudioHardwareTap`, `AudioHardwareAggregateDevice` | `@available(macOS 15.0, *)` | A convenient Swift wrapper. On 14.x you must use the C `AudioObject*` API |

**`CATapDescription` initializers** (ObjC names; Swift drops the `init`/`initWith` prefixes):

- `initStereoMixdownOfProcesses:`: mix the given processes to stereo. Mono sources are duplicated to both channels.
- `initMonoMixdownOfProcesses:`
- `initStereoGlobalTapButExcludeProcesses:`: every process except those listed. This sets `exclusive`.
- `initMonoGlobalTapButExcludeProcesses:`
- `initWithProcesses:andDeviceUID:withStream:`: only audio "destined for the selected device stream". The tap's format matches that stream.
- `initExcludingProcesses:andDeviceUID:withStream:`

**`CATapDescription` properties:** `name`, `UUID` (`NSUUID`), `processes` (`NSArray<NSNumber*>` of process `AudioObjectID`s), `bundleIDs` (26.0), `mono` (`isMono`), `exclusive` (`isExclusive`: "tap all processes except the process listed"), `mixdown` (`isMixdown`), `privateTap` (getter `isPrivate`, setter `setPrivate:`: "only visible to the client process that created the tap"), `processRestoreEnabled` (26.0), `muteBehavior`, `deviceUID` (nullable), `stream` (nullable).

**Mute behaviors (header text):**

- `Unmuted`: audio goes to both the tap and the hardware.
- `Muted`: audio goes to the tap only.
- `MutedWhenTapped`: audio goes to the hardware "until the tap is read by another audio client. For the duration of the read activity on the tap no audio is sent to the audio hardware."

**→ Use `.mutedWhenTapped`.** If Dually crashes or stops reading, the app plays directly again. SoundU's ARCHITECTURE.md describes exactly this behavior as its "Never silent" guarantee (Reported).

**System object properties** (all in `AudioHardware.h`; enum constants have **no per-constant availability macro**, Verified):

- `kAudioHardwarePropertyProcessObjectList` `'prs#'`: Process objects "for all client processes currently connected". A process only appears once it has opened audio (Reported, [zernonia](https://dev.to/zernonia/per-app-volume-on-macos-without-an-audio-driver-fnb)).
- `kAudioHardwarePropertyTranslatePIDToProcessObject` `'id2p'`: pass the PID as the qualifier. Returns `kAudioObjectUnknown`, not an error, for an unknown PID.
- `kAudioHardwarePropertyTapList` `'tps#'` and `kAudioHardwarePropertyTranslateUIDToTap` `'uidt'`.
- `kAudioHardwarePropertyServiceRestarted` `'srst'`: re-create all listeners, taps, aggregates and duck requests when this fires.

**Process class** `kAudioProcessClassID = 'clnt'`:

- `kAudioProcessPropertyPID` `'ppid'`
- `kAudioProcessPropertyBundleID` `'pbid'`
- `kAudioProcessPropertyDevices` `'pdv#'` (the scope selects input or output)
- `kAudioProcessPropertyIsRunning` `'pir?'`
- `kAudioProcessPropertyIsRunningInput` `'piri'`
- `kAudioProcessPropertyIsRunningOutput` `'piro'`

**Tap class** `kAudioTapClassID = 'tcls'`:

- `kAudioTapPropertyUID` `'tuid'`
- `kAudioTapPropertyDescription` `'tdsc'`: the header says it "can be used to modify and set the description of an existing tap". So you can change processes or mute behavior without destroying the tap.
- `kAudioTapPropertyFormat` `'tfmt'`: an ASBD, "the format of that data that will be accessible in any aggregate device that contains the tap."

**Aggregate-device composition keys:**

- `kAudioAggregateDeviceTapListKey` `"taps"`: an array of dicts that use `kAudioSubTapUIDKey` `"uid"` (the tap's UUID string).
- `kAudioSubTapDriftCompensationKey` `"drift"`
- `kAudioSubTapDriftCompensationQualityKey` `"drift quality"`
- `kAudioSubTapExtraInputLatencyKey` and `kAudioSubTapExtraOutputLatencyKey`
- `kAudioAggregateDeviceTapAutoStartKey` `"tapautostart"`: the start waits for the first tapped audio. The header says "The composition must also include the private key."
- `kAudioAggregateDeviceIsPrivateKey` `"private"`: private to the creating process and not persistent across launches. **If this key is absent, the aggregate is published system-wide.**
- `kAudioAggregateDeviceMainSubDeviceKey` (string value is still `"master"`)
- `kAudioAggregateDeviceClockDeviceKey` `"clock"`
- `kAudioAggregateDeviceIsStackedKey` `"stacked"`

Runtime properties:

- `kAudioAggregateDevicePropertyTapList` `'tap#'`
- `kAudioAggregateDevicePropertySubTapList` `'atap'`
- `kAudioSubTapClassID` `'stap'`, with properties `kAudioSubTapPropertyExtraLatency`, `…DriftCompensation`, `…DriftCompensationQuality` (0–128)

**SDK 15.4 → 26.5 diff (Verified):**

- No tap or process constants changed in `AudioHardware.h`. The only changes are `CA_REALTIME_API` annotations and `kAudioDevicePropertyWantsControlsRestored`/`WantsStreamFormatsRestored`.
- `CATapDescription.h` gained only `bundleIDs` and `processRestoreEnabled`.
- I could not inspect a macOS 27 SDK on this machine.

**Canonical setup** (Verified [Apple sample](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps), Verified code [AudioCap ProcessTap.swift](https://github.com/insidegui/AudioCap/blob/main/AudioCap/ProcessTap/ProcessTap.swift)):

1. Translate the PID to a process object.
2. Build the `CATapDescription` and set `uuid`, `isPrivate = true` and `muteBehavior = .mutedWhenTapped`.
3. Call `AudioHardwareCreateProcessTap`.
4. Create the aggregate with `{uid, name, private: 1, stacked: 0, tapautostart: 1, master: <output UID>, subdevices: [{uid: <output UID>}], taps: [{uid: <tap UUID>, drift: 1}]}`.
5. Read `kAudioTapPropertyFormat`.
6. Call `AudioDeviceCreateIOProcIDWithBlock`, then `AudioDeviceStart`.

In the IOProc, the tap arrives as *input*. The physical device appears as *output*. Write the processed tap audio to the output buffers.

### A.2 Known quirks by macOS version

| Version | Quirk | Label / source |
|---|---|---|
| 14.2 | Tap API introduced | Verified (header) |
| 14.2+ | A global stereo-mixdown tap on a device with more than 2 channels comes out at about half volume. The poster reports it is absent on 14.1 and earlier. A forum post reports about −12 dB that scales with the number of stereo pairs | Reported ([sudara gist](https://gist.github.com/sudara/34f00efad69a7e8ceafa078ea0f76f6f), [forums tag page](https://developer.apple.com/forums/tags/core-audio/?sortBy=newest)) |
| 14.4 | AudioCap documents the API as "introduced with macOS 14.4". SoundU ships `LSMinimumSystemVersion 14.4`. I found no Apple note explaining a 14.2 to 14.4 difference | Reported ([AudioCap README](https://github.com/insidegui/AudioCap)); the reason is unverified |
| 15.0 | Swift `AudioHardwareSystem` object model added | Verified (swiftinterface) |
| 15.0.1, 26 | Listeners on `kAudioProcessPropertyIsRunningInput`/`IsRunningOutput` **never fire**. Only `IsRunning` and `Devices` notify, so listen to `IsRunning` and re-read the others | Reported ([forum 770348](https://developer.apple.com/forums/thread/770348), [zernonia](https://dev.to/zernonia/per-app-volume-on-macos-without-an-audio-driver-fnb)) |
| all | `kAudioProcessPropertyDevices` in input scope returns the *output* device after a mid-stream mic switch | Reported ([forum 748257](https://developer.apple.com/forums/thread/748257)) |
| 26.0 | `bundleIDs` and `processRestoreEnabled` added. These help with multi-process browsers and app restarts. I found no documentation on whether helper processes with *different* bundle IDs match | Verified (header); helper matching is Speculative |
| 26.5 beta | In long sessions, the IOProc keeps firing but delivers **all-zero** buffers for 53 s to 16 min. Only a full rebuild (stop, destroy IOProc, destroy aggregate, destroy tap, recreate) fixes it. The poster suspects sample-rate changes and AirPods sleep/wake | Reported ([forum 825780](https://developer.apple.com/forums/thread/825780)) |
| 27 | coreaudiod refuses tap IO without the TCC grant ("Client is not granted access to the tap"). A project that worked without declaring the permission broke | Reported ([diarize PR #3](https://github.com/elien666/diarize/pull/3)) |
| all | **A Bluetooth device in the same aggregate raises tap latency.** The poster saw 300–400 ms. An Apple engineer replied: "If so, it would be expected for the tap's latency to increase." | Reported, Apple staff reply ([forum 770218](https://developer.apple.com/forums/thread/770218)) |
| all | **Two taps on the same device from different processes interfere:** "AudioDeviceStart blocks until the other tap is torn down." This is a coexistence risk with FineTune, SoundSource and similar apps | Reported ([forum 848578](https://developer.apple.com/forums/thread/848578)), single source |
| all | Taps deliver IOProc callbacks only while some process renders. At idle there are none | Reported (forum 848578) |
| all | A force-killed process can leave a tap and aggregate behind. New taps then deliver zero bytes for a while | Reported ([dev.to baur](https://dev.to/baur_442c4cd/5-weird-bugs-i-hit-capturing-system-audio-cross-platform-rust-tauri-5el8)) |
| all | AirPlay outputs stop working while FineTune runs (15.7.1, 26.4.1, 27.0.1) | Reported ([FineTune #188](https://github.com/ronitsingh10/FineTune/issues/188)) |
| all | A purple recording indicator shows in the menu bar while any tap runs. Tap lazily | Reported (zernonia) |
| all | Tapping a call app (`avconferenced`, WhatsApp) breaks or ducks the call: the call audio becomes very quiet and may echo. **Never tap call apps** | Reported ([FineTune #156](https://github.com/ronitsingh10/FineTune/issues/156), [#113](https://github.com/ronitsingh10/FineTune/issues/113), [#426](https://github.com/ronitsingh10/FineTune/issues/426)) |
| all | Helper processes (Chrome Helper, the WebKit GPU process, Electron renderers) play the audio. FineTune and SoundU group them by "responsible PID", which uses the SPI `responsibility_get_pid_responsible_for_pid` | Reported ([PR #482 text](https://github.com/ronitsingh10/FineTune/pull/482), [SoundU](https://github.com/atavada/SoundU)) |
| all | coreaudiod turns on drift correction for the sub-tap ("Turning on drift correction for tap") | Reported (log in [FineTune #113](https://github.com/ronitsingh10/FineTune/issues/113)) |

**CPU and latency (Reported):**

- About 0.3 % CPU in the app plus **1–3 % in coreaudiod per active tap** on an M1 Pro. At a 1024-frame buffer, latency is about 21 ms ([zernonia](https://dev.to/zernonia/per-app-volume-on-macos-without-an-audio-driver-fnb)).
- SoundU reports about **27 ms** added (128-frame buffer plus the safety offset).
- ShutTheDuckOff reports about **0.1 s**, plus about 0.1 s of silence at handover.

---

## B. Permissions

| Question | Answer | Label / source |
|---|---|---|
| Info.plist key | `NSAudioCaptureUsageDescription` (enter it manually; it is not in Xcode's dropdown). Xcode's `INFOPLIST_KEY_NSAudioCaptureUsageDescription` build setting reportedly does **not** inject it, so check with `plutil -p` | Verified ([Apple sample](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)); the build-setting claim is Reported ([dev.to nickdelv](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8)) |
| When the prompt appears | "The first time you start recording from an aggregate device that contains a tap." Creating the tap does not prompt; `AudioDeviceStart` does | Verified (Apple sample, [forum 771864](https://developer.apple.com/forums/thread/771864)); the AudioDeviceStart detail is Reported (nickdelv) |
| TCC service | `kTCCServiceAudioCapture`. A coreaudiod log shows it checking `kTCCServiceMicrophone`, then `kTCCServiceScreenCapture`, then `kTCCServiceAudioCapture` (granted) when a tap starts | Reported (log in [FineTune #113](https://github.com/ronitsingh10/FineTune/issues/113)); Verified (code) in AudioCap |
| Settings UI | Privacy & Security → Screen & System Audio Recording. Apple: "You can allow apps to record both your screen and audio, or just your audio." The audio-only list is shown as "System Audio Recording Only" | Verified ([Mac User Guide 15](https://support.apple.com/guide/mac-help/mchld6aa7d23/15.0/mac/15.0), [26](https://support.apple.com/en-gb/guide/mac-help/mchld6aa7d23/26/mac)); the list label is Reported |
| Public check or request API | **None.** Apple staff pointed only to the implicit prompt | Reported ([forum 771864](https://developer.apple.com/forums/thread/771864), AudioCap README) |
| AudioCap's SPI | Confirmed. It `dlopen`s `/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC` and calls `TCCAccessPreflight("kTCCServiceAudioCapture", nil)` and `TCCAccessRequest(…)`, behind the build flag `ENABLE_TCC_SPI`. Calling TCC without the usage string aborts the process | Verified (code: [AudioRecordingPermission.swift](https://github.com/insidegui/AudioCap/blob/main/AudioCap/ProcessTap/AudioRecordingPermission.swift)); the abort is Reported (zernonia) |
| Denied or missing permission | Every call returns `noErr`, the IOProc fires, and **every buffer is zeros**. A permission switched off in Settings reads as "not determined". On macOS 27 coreaudiod logs "Client is not granted access to the tap" | Reported ([nickdelv](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8), [forum 771864](https://developer.apple.com/forums/thread/771864), [diarize](https://github.com/elien666/diarize/pull/3)) |
| Consequence | A `.mutedWhenTapped` tap without permission **silences the app**. Never create muting taps before the grant is confirmed (SPI preflight, or a probe tap that sees non-zero samples) | Reported (zernonia); design rule |
| Takes effect | Users report the grant needs an app relaunch | Reported ([FineTune troubleshooting](https://github.com/ronitsingh10/FineTune/blob/main/guide/troubleshooting.md)) |
| Hardened runtime | Notarization requires the hardened runtime | Verified ([Apple: Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime)) |
| Entitlement | `com.apple.security.device.audio-input` is used by AudioCap (sandboxed), SoundU and Unduck Pro (hardened). A forum post says taps work in the App Sandbox with it, "no microphone usage string is required for a tap". **Whether taps fail without it is untested.** Apple DTS says that with this entitlement, `AudioDeviceCreateIOProcID` on a device **that has inputs** shows the mic prompt. So never include headset inputs in the aggregate | Verified (code); Reported ([848578](https://developer.apple.com/forums/thread/848578), [743077](https://developer.apple.com/forums/thread/743077)); need is Speculative → PoC E7 |
| Sandbox | Taps work sandboxed (AudioCap). Dually's other needs push toward **no sandbox**: TCC SPI, `AudioDeviceDuck`, private IOKit for DDC, and an Accessibility event tap for media keys | Reported; Speculative for the IOKit-in-sandbox part |
| Monthly re-auth (15+) | Sequoia's monthly "Allow for one month" prompt targets screen-capture APIs. I found **no report** of it for audio-only taps, and FineTune (10k stars) has no such issue | Reported ([9to5Mac](https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/)); absence is not proof → keep watching |

---

## C. Ducking mechanics (most important)

### C.1 What Apple documents (Verified)

- **The ducking configuration property.** `kAUVoiceIOProperty_OtherAudioDuckingConfiguration = 2108` has value type `AUVoiceIOOtherAudioDuckingConfiguration { Boolean mEnableAdvancedDucking; AUVoiceIOOtherAudioDuckingLevel mDuckingLevel; }` and is declared `API_AVAILABLE(ios(17.0), macos(14.0)) API_UNAVAILABLE(watchos, tvos)`. The levels are `Default = 0`, `Min = 10`, `Mid = 20`, `Max = 30`. The default is advanced ducking off, level Default (`AudioUnitProperties.h`).
- **The AVAudioEngine equivalent.** `AVAudioInputNode.voiceProcessingOtherAudioDuckingConfiguration` (`AVAudioVoiceProcessingOtherAudioDuckingConfiguration { BOOL enableAdvancedDucking; …Level duckingLevel; }`) is `API_AVAILABLE(macos(14.0), ios(17.0))` (`AVAudioIONode.h`).
- **What WWDC23 says.** From [What's new in voice processing](https://developer.apple.com/videos/play/wwdc2023/10235/): "we applied a fixed amount of ducking to other audio". Default keeps that amount. Min "minimizes" and Max "maximizes" it. Advanced ducking adjusts dynamically "based on the presence of voice activity from either side". **Apple gives no dB values**; 0/10/20/30 are identifiers.
- **The old iOS switch is gone and never existed on macOS.** `kAUVoiceIOProperty_DuckNonVoiceAudio = 2102` is `API_DEPRECATED("not longer supported", ios(3.0, 7.0)) API_UNAVAILABLE(macos)`.
- **This property only governs the ducking imposed by the VPIO instance you own.** A third-party tool cannot set it on WhatsApp's or FaceTime's VPIO. That conclusion is mine, but it follows directly from the API shape.

### C.2 Where the attenuation is applied (Reported, strong)

- **Per HAL client, per output device, inside coreaudiod.** FineTune PR #482 quotes coreaudiod on macOS 26.6.2: `HALS_Device::_GetCombinedVolumeScalar: BuiltInSpeakerDevice client 2458 (pid 40318) … is ducked with a combined volume scalar of 0.177828`, while the VPIO owner (`avconferenced`, pid 787) gets `1.000000`. Other log lines include `_DuckClientVolumeScalar` and `_UpdateClientVolumeScalarDucking: client … is a ducker so its ducked volume scalar … is 1.000000` ([PR #482](https://github.com/ronitsingh10/FineTune/pull/482)). An earlier FineTune issue independently found the same 0.177828 ([#113](https://github.com/ronitsingh10/FineTune/issues/113)).
- **The VPIO requests the duck from inside the calling app's process.** Two code comments show this:
  - Mumble says the "compulsory" VPIO ducking can be undone with `AudioDeviceDuck`. It also says a "popular variant of this hack" patches `AudioDeviceDuck` to `ret` inside FaceTime with lldb (x86 only, SIP off) ([Mumble CoreAudio.mm](https://github.com/mumble-voip/mumble/blob/master/src/mumble/CoreAudio.mm)).
  - Firefox's cubeb says: "The VPIO AudioUnit automatically ducks other audio streams on the VPIO output device. Its ramp duration is 0.5s … On MacOS 14 the ducking happens on creation of the VPIO AudioUnit. On MacOS 10.15 it happens on both creation and initialization" ([cubeb mod.rs](https://github.com/mozilla/cubeb-coreaudio-rs/blob/master/src/backend/mod.rs)).
- **Scope is the VPIO's output device**, not the whole system:
  - Duckproof and CallLane send the call to a separate virtual device precisely because "macOS ducks only that device" (Reported, vendor pages: [Duckproof](https://github.com/IV2FI/duckproof), [CallLane](https://github.com/rav4nn/calllane)).
  - Background Music users saw the same in 2018: "choosing a virtual/different output device restores regular volume levels for other apps/devices" ([BGM #139](https://github.com/kyleneideck/BackgroundMusic/issues/139)).
  - Contrary datum: an unanswered forum post asks whether attenuating an app on a *different* device is expected ([forum 839831](https://developer.apple.com/forums/thread/839831)). Treat cross-device ducking as possible in some setups.
- **Amount** (Reported):

  | Source | Setup | Measured |
  |---|---|---|
  | FineTune PR #482 | FaceTime, built-in speakers, 26.6.2 | −15.0 dB (0.177828) |
  | [speecher PR #274](https://github.com/firemonster612/speecher/pull/274) | macOS 26.7 x86 VM, BlackHole devices; tone RMS 0.354 baseline | Default → 0.011 (**≈ −30 dB**) |
  | speecher PR #274 | same | Min → 0.141 (**≈ −8 dB**) |
  | speecher PR #274 | same | Min + advanced → 0.056 (≈ −16 dB) |
  | SoundU docs | unspecified | "about 18 % (−15 dB)" |
  | CallLane, FineTune PR #311 | unspecified | "about 20 dB" |

  Apple's iOS-era header said the amount "is dependent on the audio route", so expect variation by device.
- **Which call apps duck.** FaceTime (`avconferenced`) and WhatsApp duck clearly. A FineTune user saw the problem "only for WhatsApp", not Slack, Teams or Zoom ([#426](https://github.com/ronitsingh10/FineTune/issues/426)). One explanation is that Chromium, and so Electron apps and Chrome-based Meet, **call `AudioDeviceDuck(output, 1.0, nullptr, 0.5)` right after initializing a VPIO to undo the duck** ([Chromium audio_low_latency_input.cc](https://github.com/chromium/chromium/blob/main/media/audio/apple/audio_low_latency_input.cc)). Electron strips that call from Mac App Store builds ([electron mas patch](https://github.com/electron/electron/blob/main/patches/chromium/mas_avoid_private_macos_api_usage.patch.patch), Verified code). Zoom and Teams may simply not use VPIO. That part is Speculative → PoC E5.

### C.3 `AudioDeviceDuck()`

- **Status.** It is exported by CoreAudio but **not declared in any public header**. I verified `_AudioDeviceDuck` in `CoreAudio.tbd` in both the 15.4 and 26.5 SDKs, and grep finds no declaration in either SDK's headers. The user's premise that it is "in AudioHardware.h" is out of date. WebKit declares it in `CoreAudioSPI.h` from the private `AudioHardwarePriv.h` ([opensource.apple.com](https://opensource.apple.com/source/WebCore/WebCore-7604.5.6/platform/spi/cf/CoreAudioSPI.h.auto.html)). Per cubeb, it has existed since macOS 10.13.
- **Signature** (Verified code, identical in Chromium, cubeb, Mumble and WebKit): `OSStatus AudioDeviceDuck(AudioDeviceID inDevice, Float32 inDuckedLevel, const AudioTimeStamp* inStartTime, Float32 inRampDuration)`. The level is a linear scalar: 1.0 means no duck. The ramp is in seconds.
- **What it does** (Reported, with logs in PR #482):
  - It registers a duck request for *the calling process* on that device.
  - `1.0` withdraws the request. Chromium, Firefox and Mumble call it this way after starting VPIO to undo their own duck.
  - **Any value below 1.0 (FineTune and ShutTheDuckOff use 0.999, about −0.01 dB) makes the process a "ducker", and coreaudiod never ducks a ducker.**
  - The request is bound to the **process ↔ device pair, not to an IOProc**. It survives aggregate teardown and recreation, and it works when made before any IO.
- **Relation to VPIO ducking.** It is the mechanism VPIO ducking uses: the VPIO calls it inside the call app's process. That is why patching it in FaceTime used to disable FaceTime's ducking (Reported, Mumble comment).

### C.4 Is tap audio pre- or post-duck? Is our re-rendered audio ducked?

- **Tap capture is pre-duck** for `.mutedWhenTapped` taps (Reported by three independent projects):
  - SoundU: "the process tap captures each app *before* the duck is applied" ([ARCHITECTURE.md](https://github.com/atavada/SoundU/blob/main/docs/ARCHITECTURE.md)).
  - ShutTheDuckOff: "The call can duck the original apps as much as it likes, they are muted anyway. The replay is not ducked." ([README](https://github.com/anegoda1995/ShutTheDuckOff)).
  - FineTune PR #482 live test: tapped Spotify and Chrome stayed at full level once FineTune was exempt.
  - Open question: Unduck Pro includes a harness that compares `.unmuted` and `.mutedWhenTapped` tap peaks during a call. That suggests an `.unmuted` tap *might* see post-duck audio. No results are published → PoC E1.
- **Audio we render through a private aggregate *is* ducked.** Our process is a HAL client of the physical sub-device. The log shows FineTune's client (pid 40318) at 0.177828. This is the cause of the "FaceTime is quiet while FineTune runs" reports (Reported, PR #482, #426, #156).

### C.5 How the existing products handle it

| Product | Mechanism | License | Label |
|---|---|---|---|
| ShutTheDuckOff | When a mic opens, taps all non-call apps (`.mutedWhenTapped`), replays them to the same device and holds `AudioDeviceDuck(dev, 0.999)`. Tested on 15.7. The first second of a FaceTime call stays quiet, because FaceTime ducks before it opens the mic | GPL-3.0 | Reported ([repo](https://github.com/anegoda1995/ShutTheDuckOff)) |
| FineTune PR #482 (open, not merged) | Holds 0.999 on every output device whenever the engine runs. Re-holds in a 2 s health loop to survive coreaudiod restarts. Releases with 1.0. Verified with coreaudiod logs on 26.6.2 | GPL-3.0 | Reported ([PR #482](https://github.com/ronitsingh10/FineTune/pull/482)) |
| FineTune PR #311 (open) | Public-API-only fallback: +12 dB counter-boost on tapped apps during detected calls, with a limiter. Leaves residual error of 3–4 dB | GPL-3.0 | Reported ([PR #311](https://github.com/ronitsingh10/FineTune/pull/311)) |
| SoundU | Sets an undocumented device property **`'nodk'`** (output scope, UInt32 1/0), described as a per-client opt-out from ducking. Falls back to `AudioDeviceDuck(dev, 0.9999999)`. Skips the opt-out while VoiceOver runs, so VoiceOver can still duck | GPL-3.0 | Reported/Verified (code) ([SoundU](https://github.com/atavada/SoundU)) |
| Unduck Pro | Every 0.5 s writes an undocumented 16-byte device property **`'duck'`** = `[1.0, 0, 0, 0]` (Float32×4) to the output device and its aggregates. It stopped calling `AudioDeviceDuck` because running it twice a second "put an audible tick" into media. Its comments claim SoundSource uses `AudioDeviceDuck`; unverified | MIT | Verified (code: `PerAppTapEngine.swift`, `TapEngine.swift`) ([repo](https://github.com/MrRockySL/Unduck-Pro)) |
| winmix | `AudioDeviceDuck(dev, 1.0, nil, 0.25)` plus `'duck'` property writes | MIT | Verified (code) ([repo](https://github.com/exa31/winmix)) |
| Duckproof, CallLane | Virtual AudioServerPlugIn (BlackHole-derived). The call app outputs to it, so only that device is ducked. Needs a driver and a manual per-app output choice. Adds 10–20 ms | GPL-3.0 (driver); CallLane app is paid and closed | Reported (vendor) |
| SoundSource | Closed source. Its release notes mention alternate capture for FaceTime and WhatsApp. I found no public statement on how it handles ducking | proprietary | Unknown |

### C.6 Recommended ducking strategy for Dually

1. **Always:** never tap call apps. During a call, make sure every audible non-call app is routed through Dually: a per-app `.mutedWhenTapped` tap, or one global "exclude {call apps, self}" tap.
2. **Layer 1 (SPI, default on, detected at runtime):**
   - Resolve `AudioDeviceDuck` with `dlsym`.
   - Hold `AudioDeviceDuck(physicalOutput, 0.999, nil, 0)` on every device we render to.
   - Re-hold on device add or default-device change and on `kAudioHardwarePropertyServiceRestarted`.
   - Release with `1.0` when the feature is turned off.
   - If the symbol is missing, degrade silently.
3. **Layer 2 (SPI fallback):** set `'nodk'` = 1 if `AudioObjectIsPropertySettable` says yes.
4. **Layer 3 (public API only, experimental):** create, but never initialize or start, a `kAudioUnitSubType_VoiceProcessingIO` instance with ducking level Min. Per cubeb, the duck happens at *creation* on 14, which should make Dually a ducker using only public API. Its side effect would be about −8 dB on non-ducker clients that are not routed through us. **Speculative → PoC E3.** We must check whether creation alone opens the mic, shows the indicator, prompts TCC or forces HFP.
5. **Layer 4 (public API only):** a gain-compensation fallback with a limiter (the #311 approach).
6. **UX caveat (Speculative):** on built-in *speakers*, full-level media during a call feeds the mic and burdens the call app's echo canceller. Default to "keep full volume" on headphones. On speakers, offer a user-chosen partial duck (for example −6 dB).

---

## D. Bluetooth (HFP/SCO vs A2DP)

- **Apple's description of the two modes.** "The first mode is for listening to higher-quality audio. The second mode is for both speaking through the microphone and listening." If you open "an app that uses the Bluetooth headphones' microphone, audio quality and volume are reduced" until the mic is no longer in use (Verified, [Apple Support 102217](https://support.apple.com/102217)).
- **Using a different mic keeps the high-quality mode.** That follows from Apple's wording ("uses the Bluetooth headphones' microphone"). Utilities such as CallLane, Duckproof, MicLock and SoundSource 6's "Output Only" mode keep the *system default input* on the built-in mic. **Limitation:** an app that explicitly selects the AirPods mic still forces HFP. One user report says HFP can engage even when AirPods aren't the selected input (Reported, [CallLane comparison](https://calllane.app/mac-apps-that-keep-airpods-in-high-quality), Apple Community).
  - Public API to do this: setting `kAudioHardwarePropertyDefaultInputDevice` (Verified header).
- **Dually's own aggregates must never open a headset's input streams.** Opening them triggers HFP and a mic TCC prompt. Use `kAudioDevicePropertyIOProcStreamUsage` (`'suse'`) to enable only the tap's input stream (Reported: [zernonia](https://dev.to/zernonia/per-app-volume-on-macos-without-an-audio-driver-fnb), SoundU; header semantics Verified).
  - Caveat: DTS says the mic prompt fires at `AudioDeviceCreateIOProcID`, which happens *before* stream usage can be set ([743077](https://developer.apple.com/forums/thread/743077), Reported). Test this with AirPods and USB headsets (PoC E6).
- **Detection APIs** (Verified header, `AudioHardwareBase.h`):
  - `kAudioDevicePropertyTransportType` `'tran'`, returning `kAudioDeviceTransportTypeBluetooth = 'blue'` or `kAudioDeviceTransportTypeBluetoothLE = 'blea'`.
  - Listen to `kAudioDevicePropertyNominalSampleRate`, `kAudioDevicePropertyStreamConfiguration` and the stream format.
  - **There is no public "HFP active" property.** Infer it: in headset mode the output drops to **mono 16 or 24 kHz**, compared with stereo 48 kHz (Reported: [JUCE forum](https://forum.juce.com/t/macos-wireless-headphones-at-some-sample-rates/54478), [Apple forum 770232](https://developer.apple.com/forums/thread/770232)).
  - Find *who* opened the headset mic with `kAudioProcessPropertyIsRunningInput` on each process. `kAudioProcessPropertyDevices` in input scope is buggy (see §A.2).
- **Sample-rate flips break taps.** A rate change (48k ↔ 24k) is a prime suspect for the all-zero tap state (forum 825780). Rebuild the aggregate on any rate or format change of a sub-device (Speculative but cheap).
- **macOS 26 "studio-quality recording" for AirPods.** Apple lists AirPods 4, AirPods 4 with ANC and AirPods Pro 2, in a firmware update "with iOS 26, iPadOS 26, and macOS Tahoe 26". It covers Voice Memos, dictation and apps like Webex, and promises clearer CallKit and FaceTime calls (Verified, [Apple Newsroom](https://www.apple.com/newsroom/2025/06/airpods-now-more-versatile-with-studio-quality-audio-recording-and-camera-remote/)).
  - The developer opt-in `AVAudioSessionCategoryOptionBluetoothHighQualityRecording` ("full-bandwidth audio in both input & output directions") is `API_AVAILABLE(ios(26.0)) … API_UNAVAILABLE(… macos)` (Verified header). **macOS offers no app-level control.**
  - Whether a Mac call app gets full-bandwidth playback with AirPods Pro 2/3 on Tahoe is **unknown → PoC E6.**

---

## E. Open-source landscape and licenses

Licenses come from the GitHub API (`spdx_id`) and the LICENSE files, read on 2026-12-04.

| Project | URL | License (SPDX) | Activity | What to learn | Reuse in MIT/Apache Dually? |
|---|---|---|---|---|---|
| FineTune | https://github.com/ronitsingh10/FineTune | **GPL-3.0** | active; last push 2026-07; 10.3k stars; macOS 15+ | Closest feature match: per-app volume, routing, EQ, AutoEQ, DDC. Its issues are a quirk catalogue; PR #482 covers ducking | **Ideas only.** No copied or closely paraphrased code |
| AudioCap (insidegui) | https://github.com/insidegui/AudioCap | **BSD-2-Clause** | last push 2025-08 | Canonical tap and aggregate setup; TCC SPI preflight/request | Yes, keep the copyright notice |
| Background Music | https://github.com/kyleneideck/BackgroundMusic | **GPL-2.0-or-later** (file headers say "either version 2 … or (at your option) any later version") | v0.5.0 released 2026-06 | Driver-based per-app volume and auto-pause; #139 on FaceTime ducking | Ideas only |
| eqMac | https://github.com/bitgapp/eqMac | **Apache-2.0** (since 2021-07-10; briefly GPL-3.0 from May to Jul 2021; MIT in 2017). **Not GPL today** | repo frozen at v1.3.2; newer releases closed source | Swift AudioServerPlugIn driver, EQ UI | Allowed with Apache-2.0 notice and change marking, but it is driver-based and dated |
| AudioTee | https://github.com/makeusabrew/audiotee | **MIT** per README (no LICENSE file, so GitHub shows "none") | 2026-03 | Minimal tap capture CLI | Yes. Ask the author to add a LICENSE file before copying |
| Unduck Pro | https://github.com/MrRockySL/Unduck-Pro | **MIT** | 2026-08 | `'duck'` property, AudioDeviceDuck experiments, per-app tap engine, duck-factor harness | Yes, with notice. Its code is experimental |
| ShutTheDuckOff | https://github.com/anegoda1995/ShutTheDuckOff | **GPL-3.0-or-later** | 2026-10 | Cleanest ducker-exemption design | Ideas only |
| SoundU | https://github.com/atavada/SoundU | **GPL-3.0** | 2026-11, 2 stars | `'nodk'`, Call Guard, IOProcStreamUsage, watchdog | Ideas only |
| Fader, sonicflow, winmix | https://github.com/pantafive/fader, https://github.com/altuzar/sonicflow, https://github.com/exa31/winmix | **MIT** | active | Small tap-based mixers | Yes, with notice |
| CAAudioHardware | https://github.com/sbooth/CAAudioHardware | **MIT** | active | Swift HAL wrapper that works on 14.x | Yes |
| BlackHole | https://github.com/ExistentialAudio/BlackHole | **GPL-3.0** plus a trademark restriction on the name | active | Only relevant if a driver is ever added | Ideas only |
| MonitorControl | https://github.com/MonitorControl/MonitorControl | **MIT** | 2026-10, 34.9k stars | DDC on Apple Silicon via IOAVService | Yes, with notice |
| m1ddc, Lunar, MonitorKeys | https://github.com/waydabber/m1ddc, https://github.com/alin23/Lunar, https://github.com/mevlut-geredeli/MonitorKeys | **MIT** (all three) | active | DDC CLI; HDMI software volume via taps | Yes |
| AutoEq | https://github.com/jaakkopasanen/AutoEq | **MIT for the code only.** The maintainer says the MIT license "was intended to cover only the code, and not the data", and "I don't own the measurement data" (oratory1990, crinacle, Rtings and others) | very active | Headphone correction targets and results | Code yes. **Do not bundle the results or measurements.** Fetch them on user request with attribution, or ask the data owners ([#790](https://github.com/jaakkopasanen/AutoEq/issues/790), [#1101](https://github.com/jaakkopasanen/AutoEq/issues/1101), Reported) |
| Sparkle | https://github.com/sparkle-project/Sparkle | **MIT** for Sparkle itself (GitHub shows NOASSERTION because of bundled parts: bsdiff BSD-2, sais-lite MIT, orlp/ed25519 zlib, SUSignatureVerifier BSD-2) | 2.10.1 released 2026-10-25; 2.x needs macOS 12+ | EdDSA (ed25519) update signing: `generate_keys` stores the private key in the login Keychain, `SUPublicEDKey` goes in Info.plist, `generate_appcast` signs ([docs](https://sparkle-project.org/documentation/)) | Yes, include the license file |

**License implications (not legal advice):**

- If you **copy or adapt code** from GPL projects (FineTune, Background Music, SoundU, ShutTheDuckOff, BlackHole, Duckproof, the CallLane driver), the combined work must be distributed under the GPL. That is incompatible with an MIT or Apache-2.0 Dually.
- API facts are not copyrightable expression: selector names, call order, the fact that 0.999 exempts a process, the logged scalar. Re-implement from headers and from these notes, and do not keep GPL source open beside you while writing.
- Apache-2.0 code (eqMac) can be included in either an MIT or an Apache-2.0 project if you keep its LICENSE and NOTICE and mark your changes.
- Choose Apache-2.0 for Dually if you want an explicit patent grant.

---

## F. DDC/CI monitor volume and HDMI audio

- **MonitorControl uses private IOKit functions** (Verified code, [Bridging-Header.h](https://github.com/MonitorControl/MonitorControl/blob/main/MonitorControl/Support/Bridging-Header.h), [Arm64DDC.swift](https://github.com/MonitorControl/MonitorControl/blob/main/MonitorControl/Support/Arm64DDC.swift)):
  - It declares by hand `IOAVServiceCreate`, `IOAVServiceCreateWithService`, `IOAVServiceReadI2C` and `IOAVServiceWriteI2C`, plus CoreDisplay, DisplayServices and CGS functions. **These are not in the public SDK.**
  - It finds the service through the IORegistry (`DCPAVServiceProxy`, `AppleCLCD2`, `IOMobileFramebufferShim`) and matches it to displays by EDID UUID and location.
  - It uses I²C address `0x37` and sleeps 10–50 ms per write and read, with retries.
  - VCP codes: `audioSpeakerVolume = 0x62`, `audioMuteScreenBlank = 0x8D` ([Command.swift](https://github.com/MonitorControl/MonitorControl/blob/main/MonitorControl/Enums/Command.swift)).
- **Risks** (Reported, [MonitorControl README](https://github.com/MonitorControl/MonitorControl)):
  - A private API can break with any macOS release. The README says "For macOS 27 … v4.4.0 or newer is required."
  - It is **not supported over the built-in HDMI port of M1 Macs and the entry M2 Mac mini**, nor over DisplayLink.
  - It probably won't work in the sandbox (Speculative), and it is not allowed in the App Store.
  - Writes are slow, so debounce slider changes.
- **HDMI/DisplayPort audio devices expose no `kAudioDevicePropertyVolumeScalar` or `kAudioDevicePropertyMute`.** System Settings disables the slider and the volume keys do nothing. A public-API fix works: tap with `.mutedWhenTapped`, use a private aggregate whose main sub-device is the display, and scale in the IOProc. It also works sandboxed with `audio-input` (Reported, [forum 848578](https://developer.apple.com/forums/thread/848578), FB24965962). FineTune adds that some HDMI devices advertise a slider that doesn't actually work, and offers "force software volume" (Reported).
- **Recommendation for Dually:** software volume via taps first, because it is public and already part of our engine. DDC is an optional, off-by-default extra, isolated in its own module.

---

## G. Recommended architecture and minimum deployment target

### G.1 Deployment target: **macOS 14.4** (hard API floor 14.2)

- **14.2 is the hard floor**: `AudioHardwareCreateProcessTap` is `API_AVAILABLE(macos(14.2))` (Verified).
- **Why 14.4 rather than 14.2:**
  - Community tools converge on it: AudioCap documents "14.4", SoundU ships `LSMinimumSystemVersion 14.4`, Fader says 14.4.
  - Every Mac on 14.2 or 14.3 can update to 14.8 for free, so the users lost are essentially zero.
  - Unexplained early-Sonoma behaviour is not worth testing for.
  - The reason AudioCap chose 14.4 is not documented (Reported/Speculative).
- **Use newer APIs behind `#available`:**
  - Swift `AudioHardwareSystem` (15.0). Or simply use CAAudioHardware or C everywhere so one code path covers 14.x.
  - `CATapDescription.bundleIDs` and `processRestoreEnabled` (26.0).
- **Alternative: 15.0** (FineTune's choice). It shrinks the test matrix and gives the Swift object model. Sonoma probably dropped out of Apple's usual "latest three" security window when macOS 27 shipped (Speculative). Choose 15.0 if you cannot test on 14.
- **Test on:** 14.x (best effort), 15.7, 26.6 (primary) and 27.x.

### G.2 Architecture (driverless, single app)

**Packaging:**

- One menu-bar app (SwiftUI and AppKit), **Developer ID signed, hardened runtime, notarized, not sandboxed.**
- Sparkle 2 with EdDSA for updates. Login item via `SMAppService`.
- No helper processes and no driver.

**Data flow:**

```
UI (menu bar)
 → AppModel (@MainActor; settings per bundle ID, persisted)
 → ProcessMonitor   (process-object list + per-process IsRunning listeners, debounced;
                     group helper processes under their app; CallDetector = IsRunningInput
                     plus known call bundle IDs plus grace periods)
 → RoutingPlanner   (pure function: which apps to tap, on which device, with which gain/EQ;
                     unit-testable)
 → AudioEngine      (one serial queue that owns all HAL objects)
     per output device: one private aggregate
       (main sub-device = physical output; tap drift compensation on;
        tapautostart; physical input streams disabled via IOProcStreamUsage)
       N sub-taps: private, .mutedWhenTapped, stereo mixdown, one per tapped app
       one IOProc: per-app gain ramp → per-app biquad EQ → sum → soft limiter → output
     DuckGuard     (Layer 1 / 2 / 3 / 4 from §C.6, one request per physical device)
     Watchdog      (IO stalls; sustained exact-zero input while the process reports output;
                    sample-rate or format change → full rebuild; ServiceRestarted → rebuild everything)
 → PermissionGate   (optional TCC SPI preflight; otherwise a probe tap that checks for non-zero samples;
                     never create a muting tap before the grant is confirmed)
```

**Optional modules:**

- `DDCController`: private IOAVService, off by default.
- `BluetoothQualityGuard`: when a Bluetooth headset becomes the default output, set the default input to the built-in mic.

**Lazy tapping:**

- Outside calls, tap only apps whose settings differ from neutral (volume ≠ 100 %, muted, EQ on, routed elsewhere). This saves CPU (1–3 % of coreaudiod per tap), avoids latency, and hides the recording indicator when nothing is changed.
- During a call, tap every audible non-call app.

**Real-time rules for the IOProc:**

- No allocation, locks, Swift ARC traffic on shared objects, or ObjC messaging.
- Parameters go through atomics. Use Swift `Synchronization.Atomic`, or a small C module like SoundU's `CSoundUDSP`.
- Ramp gain changes across the buffer.

**Per-aggregate vs per-app aggregates:**

- One aggregate per device keeps a single IO thread and one mix point. Changing its tap list at runtime may glitch.
- One aggregate per app (FineTune, Unduck Pro, AudioCap) is simpler but costs more threads.
- **Decide in the PoC** by measuring CPU and glitches when taps are added and removed.

### G.3 Risks (in priority order)

1. **SPI dependence for the headline feature.** `AudioDeviceDuck`, `'nodk'` and `'duck'` are undocumented. Apple could change ducker semantics in any release. Mitigation: runtime detection, the layered fallbacks, a settings toggle, and a per-macOS PoC test (E2).
2. **No public permission API.** Denial shows up as silence. Mitigation: SPI preflight behind a flag, silence heuristics, and onboarding that triggers the prompt with a probe tap.
3. **Tap reliability:** all-zero states, Bluetooth latency, sample-rate changes, stale taps, AirPlay breakage, and interference when another tap app (FineTune, SoundSource) runs. Mitigation: watchdog and rebuild, detect and warn about conflicting apps, an "ignore app" list.
4. **Call-app interaction:** tapping call apps breaks echo cancellation, browser calls look like ordinary browser audio, and FaceTime ducks about a second before it opens the mic. Mitigation: never tap known call processes, hold the duck guard whenever the engine runs (not only during calls), and let users mark apps.
5. **Speakers and echo:** un-ducked media on speakers leaks into the call. Mitigation: a headphone-aware default (§C.6).
6. **Bluetooth HFP:** Dually must never open headset inputs. Other apps naming the AirPods mic still force HFP.
7. **macOS 27 and later drift:** stricter TCC enforcement already reported; private IOKit DDC breakage.
8. **Licensing:** no GPL code; AutoEq data rights are unclear.
9. **No Mac App Store distribution** because of the SPI. Notarization alone is fine: Electron strips `AudioDeviceDuck` only for MAS builds.

### G.4 PoC experiments to run first

| # | Experiment | Pass criterion |
|---|---|---|
| E1 | During a FaceTime or WhatsApp call, compare RMS from an `.unmuted` tap and a `.mutedWhenTapped` tap of the same steady source | Both equal the pre-call level, which confirms capture is pre-duck in both modes |
| E2 | Re-render a tapped app through a private aggregate, with and without `AudioDeviceDuck(dev, 0.999, nil, 0)`, during FaceTime and WhatsApp calls. Watch `log stream --level debug --predicate 'process == "coreaudiod" AND eventMessage CONTAINS[c] "duck"'` (that the log level is sufficient is Speculative) | Our client shows `is a ducker … 1.000000`; the level is audibly unchanged |
| E3 | Create a VPIO `AudioComponentInstance` and never initialize it. Check: ducker status? mic indicator? TCC prompt? HFP? | Ducker with no mic side effects (Speculative) |
| E4 | Is `'nodk'` settable on built-in, USB, Bluetooth and HDMI devices, and what does it do? | Exemption confirmed or rejected |
| E5 | Matrix of FaceTime, WhatsApp, Teams, Zoom, Meet (Chrome and Safari), Discord, Slack, Telegram, Webex: does each duck, by how much, and is the call audio itself quiet? | A table of which apps need the guard |
| E6 | AirPods Pro 2/3 on 26.6: with the input forced to the built-in mic, does output stay stereo 48 kHz during a call? Does a tap aggregate that includes AirPods trigger HFP or a mic prompt? | Stays A2DP; no prompt |
| E7 | Hardened-runtime build **without** `com.apple.security.device.audio-input`: do taps deliver audio? | Decides the entitlement set |
| E8 | Run FineTune at the same time: do our `AudioDeviceStart` calls block (forum 848578)? | Coexistence behaviour known |

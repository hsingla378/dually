import Foundation
import DuallyDSP
import Testing
@testable import DuallyCore

private let speakers = OutputDevice(uid: "BuiltInSpeakerDevice", name: "MacBook Speakers")
private let headphones = OutputDevice(uid: "BT-Headphones", name: "Headphones", isBluetooth: true)
private let hdmi = OutputDevice(uid: "HDMI-1", name: "Display")
private let multi = OutputDevice(uid: "Multi-1", name: "Multi-Output Device", isAggregate: true)

private func app(_ key: String, playing: Bool = true, mic: Bool = false, device: String = speakers.uid,
                 isSelf: Bool = false, objects: [UInt32] = [100]) -> AppActivity {
    AppActivity(key: AppKey(key), name: key, processObjectIDs: objects, isOutputActive: playing,
                isRunningOutput: playing, isRunningInput: mic, outputDeviceUIDs: [device], isSelf: isSelf)
}

private func input(_ apps: [AppActivity], settings: DuallySettings = DuallySettings(), call: CallState = .none,
                   permission: CapturePermission = .granted, devices: [OutputDevice] = [speakers, headphones, hdmi, multi],
                   defaultUID: String? = speakers.uid) -> PlannerInput {
    PlannerInput(apps: apps, outputDevices: devices, defaultOutputUID: defaultUID, settings: settings, call: call, permission: permission)
}

private func settings(_ configure: (inout DuallySettings) -> Void) -> DuallySettings {
    var s = DuallySettings()
    configure(&s)
    return s
}

@Suite("Planner: when Dually touches an app")
struct PlannerWhenTests {
    @Test func neutralAppsAreNeverTapped() {
        let out = Planner.plan(input([app("com.spotify.client"), app("com.apple.Music")]))
        #expect(out.pipelines.isEmpty)
    }

    @Test func adjustedVolumeCreatesAPipeline() {
        let s = settings { $0.mix.apps[AppKey("com.spotify.client")] = { var a = AppSettings(); a.volume = 0.3; return a }() }
        let out = Planner.plan(input([app("com.spotify.client"), app("com.apple.Music")], settings: s))
        #expect(out.pipelines.map(\.key) == [AppKey("com.spotify.client")])
        #expect(out.pipelines[0].reasons == .appSettings)
        #expect(abs(out.pipelines[0].parameters.gain - 0.3) < 1e-6)
        #expect(out.pipelines[0].renders)
    }

    @Test func silentAppsAreReleased() {
        let s = settings { $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.muted = true; return a }() }
        #expect(Planner.plan(input([app("a", playing: false)], settings: s)).pipelines.isEmpty)
    }

    @Test func duallyNeverTapsItself() {
        let s = settings { $0.mix.system.eq = EQPresets.builtIn[1].applied(to: EQSettings()) }
        #expect(Planner.plan(input([app("io.github.hsingla378.dually", isSelf: true)], settings: s)).pipelines.isEmpty)
    }

    @Test func masterSwitchOffReleasesEverything() {
        let s = settings {
            $0.general.processingEnabled = false
            $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.volume = 0.5; return a }()
        }
        #expect(Planner.plan(input([app("a")], settings: s)).pipelines.isEmpty)
    }

    @Test func appWithoutProcessesIsIgnored() {
        let s = settings { $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.volume = 0.5; return a }() }
        #expect(Planner.plan(input([app("a", objects: [])], settings: s)).pipelines.isEmpty)
    }
}

@Suite("Planner: anti-ducking")
struct PlannerAntiDuckingTests {
    let call = CallState(isActive: true, participants: [AppKey("net.whatsapp.WhatsApp")])
    var apps: [AppActivity] {
        [app("net.whatsapp.WhatsApp", mic: true), app("com.spotify.client"), app("com.microsoft.teams2")]
    }

    @Test func duringACallEveryOtherPlayingAppIsProtected() {
        let out = Planner.plan(input(apps, call: call))
        #expect(Set(out.pipelines.map(\.key)) == [AppKey("com.spotify.client"), AppKey("com.microsoft.teams2")])
        #expect(out.pipelines.allSatisfy { $0.reasons == .antiDucking && $0.exemptFromDucking })
        #expect(out.pipelines.allSatisfy { abs($0.parameters.gain - 1) < 1e-6 })
    }

    @Test func theCallAppItselfIsLeftAlone() {
        let out = Planner.plan(input(apps, call: call))
        #expect(!out.pipelines.contains { $0.key == AppKey("net.whatsapp.WhatsApp") })
    }

    @Test func noCallNoPipelines() {
        #expect(Planner.plan(input(apps, call: .none)).pipelines.isEmpty)
    }

    @Test func offModeLetsMacOSDuck() {
        let s = settings { $0.mix.antiDucking.mode = .off }
        #expect(Planner.plan(input(apps, settings: s, call: call)).pipelines.isEmpty)
    }

    @Test func offModeDoesNotHoldTheExemptionForOtherPipelines() {
        let s = settings {
            $0.mix.antiDucking.mode = .off
            $0.mix.apps[AppKey("com.spotify.client")] = { var a = AppSettings(); a.volume = 0.5; return a }()
        }
        let out = Planner.plan(input(apps, settings: s, call: call))
        #expect(out.pipelines.count == 1)
        #expect(out.pipelines[0].exemptFromDucking == false)
    }

    @Test func alwaysModeProtectsBeforeTheCallStarts() {
        let s = settings { $0.mix.antiDucking.mode = .always }
        let out = Planner.plan(input([app("com.spotify.client")], settings: s))
        #expect(out.pipelines.map(\.key) == [AppKey("com.spotify.client")])
    }

    @Test func customMediaLevelDuringCalls() {
        let s = settings {
            $0.mix.antiDucking.mediaLevelDuringCalls = 0.5
            $0.mix.apps[AppKey("com.microsoft.teams2")] = { var a = AppSettings(); a.duckPolicy = .never; return a }()
            $0.mix.apps[AppKey("com.spotify.client")] = { var a = AppSettings(); a.volume = 0.8; return a }()
        }
        let out = Planner.plan(input(apps, settings: s, call: call))
        let gains = Dictionary(uniqueKeysWithValues: out.pipelines.map { ($0.key.rawValue, $0.parameters.gain) })
        #expect(abs(gains["com.spotify.client"]! - 0.4) < 1e-6)   // 0.8 volume x 0.5 call level
        #expect(abs(gains["com.microsoft.teams2"]! - 1.0) < 1e-6) // notifications: never lowered
    }

    @Test func perAppCustomDuckLevel() {
        let s = settings { $0.mix.apps[AppKey("com.spotify.client")] = { var a = AppSettings(); a.duckPolicy = .custom(0.25); return a }() }
        let out = Planner.plan(input(apps, settings: s, call: call))
        #expect(abs(out.pipelines.first { $0.key == AppKey("com.spotify.client") }!.parameters.gain - 0.25) < 1e-6)
    }

    @Test func callAppWithExplicitVolumeIsProcessedWithoutSharedLayers() {
        let s = settings {
            $0.mix.apps[AppKey("net.whatsapp.WhatsApp")] = { var a = AppSettings(); a.volume = 0.6; return a }()
            $0.mix.system.eq = EQPresets.builtIn.first { $0.id == "builtin.bass-boost" }!.applied(to: EQSettings())
        }
        let out = Planner.plan(input(apps, settings: s, call: call))
        let whatsapp = out.pipelines.first { $0.key == AppKey("net.whatsapp.WhatsApp") }!
        #expect(whatsapp.reasons == .appSettings)
        #expect(whatsapp.parameters.bands.isEmpty)          // system EQ is not applied to the call
        #expect(abs(whatsapp.parameters.gain - 0.6) < 1e-6) // and it is never ducked by Dually
    }
}

@Suite("Planner: permission safety")
struct PlannerPermissionTests {
    let s = settings { $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.volume = 0.2; return a }() }

    @Test func unverifiedPermissionOnlyProbes() {
        let out = Planner.plan(input([app("a")], settings: s, permission: .unknown))
        #expect(out.pipelines.count == 1)
        #expect(out.pipelines[0].renders == false)
    }

    @Test func confirmedPermissionRenders() {
        let out = Planner.plan(input([app("a")], settings: s, permission: .granted))
        #expect(out.pipelines.count == 1)
        #expect(out.pipelines[0].renders == true)
    }
}

@Suite("Planner: routing")
struct PlannerRoutingTests {
    let devices = Dictionary(uniqueKeysWithValues: [speakers, headphones, hdmi].map { ($0.uid, $0) })

    @Test func followAppUsesTheAppsOwnDevice() {
        let r = Planner.resolveOutputs(app: app("a", device: hdmi.uid), route: AppRoute(), devices: devices, defaultUID: speakers.uid)
        #expect(r == [hdmi.uid])
    }

    @Test func followAppFallsBackToDefaultWhenAppsDeviceIsGone() {
        let r = Planner.resolveOutputs(app: app("a", device: "unplugged"), route: AppRoute(), devices: devices, defaultUID: speakers.uid)
        #expect(r == [speakers.uid])
    }

    @Test func preferredPicksFirstConnectedInPriorityOrder() {
        let route = AppRoute(mode: .preferred, deviceUIDs: ["unplugged", headphones.uid, hdmi.uid])
        #expect(Planner.resolveOutputs(app: app("a"), route: route, devices: devices, defaultUID: speakers.uid) == [headphones.uid])
    }

    @Test func preferredFallsBackToFollowingTheApp() {
        let route = AppRoute(mode: .preferred, deviceUIDs: ["unplugged"])
        #expect(Planner.resolveOutputs(app: app("a", device: hdmi.uid), route: route, devices: devices, defaultUID: speakers.uid) == [hdmi.uid])
    }

    @Test func multiOutputUsesEveryConnectedDeviceOnce() {
        let route = AppRoute(mode: .multiOutput, deviceUIDs: [headphones.uid, "unplugged", hdmi.uid, headphones.uid])
        #expect(Planner.resolveOutputs(app: app("a"), route: route, devices: devices, defaultUID: speakers.uid) == [headphones.uid, hdmi.uid])
    }

    @Test func systemDefaultOverridesTheAppsChoice() {
        let r = Planner.resolveOutputs(app: app("a", device: hdmi.uid), route: AppRoute(mode: .systemDefault), devices: devices, defaultUID: speakers.uid)
        #expect(r == [speakers.uid])
    }

    @Test func nothingConnectedMeansNoOutput() {
        #expect(Planner.resolveOutputs(app: app("a"), route: AppRoute(), devices: [:], defaultUID: nil).isEmpty)
    }

    @Test func routedAppGetsAPipelineEvenAtFullVolume() {
        let s = settings { $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.route = AppRoute(mode: .preferred, deviceUIDs: [headphones.uid]); return a }() }
        let out = Planner.plan(input([app("a")], settings: s))
        #expect(out.pipelines.first?.outputUIDs == [headphones.uid])
    }

    @Test func aggregateOutputsAreSkippedWithAReason() {
        let s = settings { $0.mix.apps[AppKey("a")] = { var a = AppSettings(); a.volume = 0.5; return a }() }
        let out = Planner.plan(input([app("a", device: multi.uid)], settings: s, defaultUID: multi.uid))
        #expect(out.pipelines.isEmpty)
        #expect(out.skipped.first?.reason.contains("aggregate") == true)
    }

    @Test func deviceEQProcessesEveryAppOnThatDeviceOnly() {
        let s = settings { $0.mix.devices[headphones.uid] = { var d = DeviceSettings(); d.eq = EQPresets.builtIn[1].applied(to: EQSettings()); return d }() }
        let out = Planner.plan(input([app("onHeadphones", device: headphones.uid), app("onSpeakers")], settings: s))
        #expect(out.pipelines.map(\.key) == [AppKey("onHeadphones")])
        #expect(out.pipelines[0].reasons == .deviceProcessing)
    }
}

@Suite("Call detection")
struct CallDetectionTests {
    @Test func microphoneUseMeansCall() {
        let state = CallDetector.evaluate(apps: [app("us.zoom.xos", mic: true), app("com.spotify.client")], settings: DuallySettings(), override: .auto)
        #expect(state.isActive)
        #expect(state.participants == [AppKey("us.zoom.xos")])
    }

    @Test func ignoredServicesAndNeverRoleDoNotCount() {
        let s = settings { $0.mix.apps[AppKey("com.voice.recorder")] = { var a = AppSettings(); a.callRole = .never; return a }() }
        let apps = [app("com.apple.SpeechRecognitionCore.speechrecognitiond", mic: true), app("com.voice.recorder", mic: true)]
        #expect(CallDetector.evaluate(apps: apps, settings: s, override: .auto).isActive == false)
    }

    @Test func duallyItselfNeverCounts() {
        #expect(CallDetector.evaluate(apps: [app("io.github.hsingla378.dually", mic: true, isSelf: true)], settings: DuallySettings(), override: .auto).isActive == false)
    }

    @Test func manualOverride() {
        let apps = [app("us.zoom.xos", mic: true)]
        #expect(CallDetector.evaluate(apps: apps, settings: DuallySettings(), override: .forceOff).isActive == false)
        let forced = CallDetector.evaluate(apps: [app("x")], settings: DuallySettings(), override: .forceOn)
        #expect(forced.isActive && forced.isManual)
    }
}

@Suite("Composition of app, device and system settings")
struct ComposeTests {
    @Test func gainsMultiplyAndEQLayersConcatenate() {
        var a = AppSettings()
        a.volume = 0.5
        a.eq = EQSettings(enabled: true, mode: .parametric, preampDB: -2, bands: [EQBand(frequency: 100, gainDB: 3)])
        var d = DeviceSettings()
        d.softwareVolume = 0.5
        d.eq = EQSettings(enabled: true, mode: .parametric, preampDB: -1, bands: [EQBand(frequency: 2000, gainDB: -4), EQBand(frequency: 500, gainDB: 0)])
        var sys = SystemSettings()
        sys.eq = EQSettings(enabled: false, mode: .parametric, preampDB: -6, bands: [EQBand(frequency: 8000, gainDB: 6)])
        let p = Planner.compose(app: a, device: d, system: sys, extraGain: 0.5)
        #expect(abs(p.gain - 0.125) < 1e-6)
        #expect(p.preampDB == -3)
        #expect(p.bands.map(\.frequency) == [100, 2000])   // 0 dB band dropped, disabled system EQ ignored
        #expect(p.limiterEnabled)
    }

    @Test func appBalanceWinsOverDeviceBalance() {
        var a = AppSettings()
        var d = DeviceSettings()
        d.balance = -0.5
        #expect(Planner.compose(app: a, device: d, system: SystemSettings()).balance == -0.5)
        a.balance = 0.25
        #expect(Planner.compose(app: a, device: d, system: SystemSettings()).balance == 0.25)
    }

    @Test func effectsMapToDSPStages() {
        var a = AppSettings()
        a.effects.nightMode = true
        var sys = SystemSettings()
        sys.effects.loudnessNormalization = true
        let p = Planner.compose(app: a, device: nil, system: sys)
        #expect(p.compressor != nil)
        #expect(p.loudness != nil)
    }

    @Test func parametersSurviveConversionToTheCBlock() {
        var p = ChainParameters()
        p.gain = 9   // clamped to the 400 % maximum
        p.bands = (0..<40).map { EQBand(frequency: Float(100 + $0), gainDB: 1) }
        let c = p.cValue()
        #expect(c.gain == 4)
        #expect(c.band_count == 32)
        #expect(c.eq_enabled == 1)
    }
}

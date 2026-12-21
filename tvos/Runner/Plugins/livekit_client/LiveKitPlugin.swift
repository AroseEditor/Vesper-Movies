/*
 * Copyright 2025 LiveKit
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import AVFoundation
import WebRTC

#if os(macOS)
import Cocoa
import FlutterMacOS
#else
import Combine
import Flutter
import UIKit
#endif

let trackIdKey = "trackId"
let visualizerIdKey = "visualizerId"
let rendererIdKey = "rendererId"
let formatKey = "format"

let commonFormatKey = "commonFormat"
let sampleRateKey = "sampleRate"
let channelsKey = "channels"

class AudioProcessors {
    var track: AudioTrack
    var visualizers: [String: Visualizer] = [:]
    var renderers: [String: AudioRenderer] = [:]

    init(track: AudioTrack) {
        self.track = track
    }
}

@available(iOS 13.0, *)
public class LiveKitPlugin: NSObject, FlutterPlugin {
    var audioProcessors: [String: AudioProcessors] = [:]

    var binaryMessenger: FlutterBinaryMessenger?

    var channel: FlutterMethodChannel?
    var audioEngineObserver: LKAudioEngineObserver?
    private static var sharedAudioEngineObserver: LKAudioEngineObserver?

    #if os(iOS)
    var cancellable = Set<AnyCancellable>()
    #endif

    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(macOS)
        let messenger = registrar.messenger
        #else
        let messenger = registrar.messenger()
        #endif

        let channel = FlutterMethodChannel(name: "livekit_client", binaryMessenger: messenger)
        let instance = LiveKitPlugin()
        instance.binaryMessenger = messenger
        registrar.addMethodCallDelegate(instance, channel: channel)

        FlutterWebRTCPlugin.setAudioSessionManagementEnabled(false)

        instance.channel = channel
        let audioEngineObserver = sharedAudioEngineObserver ?? LKAudioEngineObserver(channel: channel)
        audioEngineObserver.updateChannel(channel)
        sharedAudioEngineObserver = audioEngineObserver
        instance.audioEngineObserver = audioEngineObserver
        FlutterWebRTCPlugin.setAudioDeviceModuleObserver(audioEngineObserver)

        applyPendingEngineAvailabilityIfNeeded()

        #if os(iOS)
        BroadcastManager.shared.isBroadcastingPublisher
            .sink { isBroadcasting in
                channel.invokeMethod("broadcastStateChanged", arguments: isBroadcasting)
            }
            .store(in: &instance.cancellable)
        #endif
    }

    #if !os(macOS)
    let categoryMap: [String: AVAudioSession.Category] = [
        "ambient": .ambient,
        "multiRoute": AVAudioSession.Category(rawValue: "AVAudioSessionCategoryMultiRoute"),
        "playAndRecord": AVAudioSession.Category(rawValue: "AVAudioSessionCategoryPlayAndRecord"),
        "playback": .playback,
        "record": AVAudioSession.Category(rawValue: "AVAudioSessionCategoryRecord"),
        "soloAmbient": .soloAmbient,
    ]

    let categoryOptionsMap: [String: AVAudioSession.CategoryOptions] = [
        "mixWithOthers": .mixWithOthers,
        "duckOthers": .duckOthers,
        "interruptSpokenAudioAndMixWithOthers": .interruptSpokenAudioAndMixWithOthers,
        "allowBluetooth": AVAudioSession.CategoryOptions(rawValue: 0x4),
        "allowBluetoothA2DP": .allowBluetoothA2DP,
        "allowAirPlay": .allowAirPlay,
        "defaultToSpeaker": [],
    ]

    let modeMap: [String: AVAudioSession.Mode] = [
        "default": .default,
        "gameChat": AVAudioSession.Mode(rawValue: "AVAudioSessionModeGameChat"),
        "measurement": AVAudioSession.Mode(rawValue: "AVAudioSessionModeMeasurement"),
        "moviePlayback": .moviePlayback,
        "spokenAudio": .spokenAudio,
        "videoChat": AVAudioSession.Mode(rawValue: "AVAudioSessionModeVideoChat"),
        "videoRecording": AVAudioSession.Mode(rawValue: "AVAudioSessionModeVideoRecording"),
        "voiceChat": AVAudioSession.Mode(rawValue: "AVAudioSessionModeVoiceChat"),
        "voicePrompt": AVAudioSession.Mode(rawValue: "AVAudioSessionModeVoicePrompt"),
    ]

    private func categoryOptions(fromFlutter options: [String]) -> AVAudioSession.CategoryOptions {
        var result: AVAudioSession.CategoryOptions = []
        for option in categoryOptionsMap {
            if options.contains(option.key) {
                result.insert(option.value)
            }
        }
        return result
    }
    #endif

    private func audioProcessors(for trackId: String) -> AudioProcessors? {
        if let existing = audioProcessors[trackId] {
            return existing
        }

        let webrtc = FlutterWebRTCPlugin.sharedSingleton()

        var audioTrack: AudioTrack?
        if let track = webrtc?.localTracks![trackId] as? LocalAudioTrack {
            audioTrack = LKLocalAudioTrack(name: trackId, track: track)
        } else if let track = webrtc?.remoteTrack(forId: trackId) as? RTCAudioTrack {
            audioTrack = LKRemoteAudioTrack(name: trackId, track: track)
        }

        guard let audioTrack else {
            return nil
        }

        let processor = AudioProcessors(track: audioTrack)
        audioProcessors[trackId] = processor
        return processor
    }

    public func handleStartAudioVisualizer(args: [String: Any?], result: @escaping FlutterResult) {
        let trackId = args[trackIdKey] as? String
        let visualizerId = args[visualizerIdKey] as? String

        guard let trackId else {
            result(FlutterError(code: trackIdKey, message: "\(trackIdKey) is required", details: nil))
            return
        }

        guard let visualizerId else {
            result(FlutterError(code: visualizerIdKey, message: "\(visualizerIdKey) is required", details: nil))
            return
        }

        let barCount = args["barCount"] as? Int ?? 7
        let isCentered = args["isCentered"] as? Bool ?? true
        let smoothTransition = args["smoothTransition"] as? Bool ?? true

        guard let processors = audioProcessors(for: trackId) else {
            result(FlutterError(code: trackIdKey, message: "No such track", details: nil))
            return
        }

        if processors.visualizers[visualizerId] != nil {
            result(true)
            return
        }

        let visualizer = Visualizer(track: processors.track,
                                    binaryMessenger: binaryMessenger!,
                                    bandCount: barCount,
                                    isCentered: isCentered,
                                    smoothTransition: smoothTransition,
                                    visualizerId: visualizerId)
        processors.visualizers[visualizerId] = visualizer

        result(true)
    }

    public func handleStopAudioVisualizer(args: [String: Any?], result: @escaping FlutterResult) {
        let visualizerId = args[visualizerIdKey] as? String

        guard let visualizerId else {
            result(FlutterError(code: visualizerIdKey, message: "\(visualizerIdKey) is required", details: nil))
            return
        }

        for processors in audioProcessors.values {
            processors.visualizers[visualizerId]?.stop()
            processors.visualizers.removeValue(forKey: visualizerId)
        }

        result(true)
    }

    public func parseAudioFormat(args: [String: Any?]) -> AVAudioFormat? {
        guard let commonFormatString = args[commonFormatKey] as? String,
              let sampleRate = args[sampleRateKey] as? Int,
              let channels = args[channelsKey] as? Int
        else {
            return nil
        }

        let commonFormat: AVAudioCommonFormat
        switch commonFormatString {
        case "float32":
            commonFormat = .pcmFormatFloat32
        case "int16":
            commonFormat = .pcmFormatInt16
        default:
            return nil
        }

        return AVAudioFormat(commonFormat: commonFormat,
                             sampleRate: Double(sampleRate),
                             channels: AVAudioChannelCount(channels),
                             interleaved: false)
    }

    public func handleStartAudioRenderer(args: [String: Any?], result: @escaping FlutterResult) {
        let trackId = args[trackIdKey] as? String
        let rendererId = args[rendererIdKey] as? String

        let formatMap = args[formatKey] as? [String: Any?]

        guard let formatMap else {
            result(FlutterError(code: formatKey, message: "\(formatKey) is required", details: nil))
            return
        }

        guard let format = parseAudioFormat(args: formatMap) else {
            result(FlutterError(code: formatKey, message: "Failed to parse format", details: nil))
            return
        }

        guard let trackId else {
            result(FlutterError(code: trackIdKey, message: "\(trackIdKey) is required", details: nil))
            return
        }

        guard let rendererId else {
            result(FlutterError(code: rendererIdKey, message: "\(rendererIdKey) is required", details: nil))
            return
        }

        guard let processors = audioProcessors(for: trackId) else {
            result(FlutterError(code: trackIdKey, message: "No such track", details: nil))
            return
        }

        if processors.renderers[rendererId] != nil {
            result(true)
            return
        }

        let renderer = AudioRenderer(track: processors.track,
                                     binaryMessenger: binaryMessenger!,
                                     rendererId: rendererId,
                                     format: format)
        processors.renderers[rendererId] = renderer

        result(true)
    }

    public func handleStopAudioRenderer(args: [String: Any?], result: @escaping FlutterResult) {
        let rendererId = args[rendererIdKey] as? String

        guard let rendererId else {
            result(FlutterError(code: rendererIdKey, message: "\(rendererIdKey) is required", details: nil))
            return
        }

        for processors in audioProcessors.values {
            if let renderer = processors.renderers[rendererId] {
                renderer.detach()
                processors.renderers.removeValue(forKey: rendererId)
            }
        }

        result(true)
    }

    public func handleConfigureNativeAudio(args: [String: Any?], result: @escaping FlutterResult) {
        #if os(macOS)
        result(FlutterMethodNotImplemented)
        #else

        let configuration = RTCAudioSessionConfiguration.webRTC()

        if let string = args["appleAudioCategory"] as? String,
           let category = categoryMap[string]
        {
            configuration.category = category.rawValue
        }

        if let strings = args["appleAudioCategoryOptions"] as? [String] {
            configuration.categoryOptions = categoryOptions(fromFlutter: strings)
        }

        if let string = args["appleAudioMode"] as? String,
           let mode = modeMap[string]
        {
            configuration.mode = mode.rawValue
        }

        let automatic = args["automatic"] as? Bool ?? false
        let selectCategoryByEngineState = args["selectCategoryByEngineState"] as? Bool ?? false
        let forceSpeakerOutput = args["forceSpeakerOutput"] as? Bool ?? false
        audioEngineObserver?.updatePolicy(configuration,
                                          automaticManagementEnabled: automatic,
                                          selectCategoryByEngineState: selectCategoryByEngineState,
                                          forceSpeakerOutput: forceSpeakerOutput)

        let shouldApplyNow = !automatic || (audioEngineObserver?.isSessionActive ?? false)
        guard shouldApplyNow else {
            result(true)
            return
        }

        if let error = audioEngineObserver?.applyCachedConfiguration() {
            print("[LiveKit] Configure audio error: ", error)
            result(FlutterError(code: "configure", message: error.localizedDescription, details: nil))
        } else {
            result(true)
        }
        #endif
    }

    public func handleSetAppleAudioSessionAutomaticManagementEnabled(args: [String: Any?], result: @escaping FlutterResult) {
        #if os(macOS)
        result(FlutterMethodNotImplemented)
        #else
        let enabled = (args["enabled"] as? Bool) ?? true
        let sessionActivationEnabled = (args["sessionActivationEnabled"] as? Bool) ?? true
        audioEngineObserver?.setAutomaticManagementEnabled(enabled, sessionActivationEnabled: sessionActivationEnabled)
        result(true)
        #endif
    }

    public func handleDeactivateAppleAudioSession(result: @escaping FlutterResult) {
        #if os(macOS)
        result(FlutterMethodNotImplemented)
        #else
        if let error = LiveKitPlugin.deactivateAudioSession() {
            print("[LiveKit] Deactivate audio session error: ", error)
            result(FlutterError(code: "deactivateAudioSession", message: error.localizedDescription, details: nil))
        } else {
            result(true)
        }
        #endif
    }

    private static let processInfo = ProcessInfo()

    private static func osVersionString() -> String {
        let osVersion = processInfo.operatingSystemVersion
        var versions = [osVersion.majorVersion]
        if osVersion.minorVersion != 0 || osVersion.patchVersion != 0 {
            versions.append(osVersion.minorVersion)
        }
        if osVersion.patchVersion != 0 {
            versions.append(osVersion.patchVersion)
        }
        return versions.map { String($0) }.joined(separator: ".")
    }

    public func handleSetAudioProcessingOptions(args: [String: Any?], result: @escaping FlutterResult) {
        guard let trackId = args["trackId"] as? String else {
            result(FlutterError(code: "setAudioProcessingOptions", message: "trackId is required", details: nil))
            return
        }

        let webrtc = FlutterWebRTCPlugin.sharedSingleton()
        guard let localTrack = webrtc?.localTracks?[trackId] as? LocalAudioTrack,
              let audioTrack = localTrack.track() as? RTCAudioTrack
        else {
            result(FlutterError(code: "setAudioProcessingOptions", message: "track is not a local audio track", details: nil))
            return
        }

        let options = LiveKitPlugin.audioProcessingOptions(from: args)
        let processingResult = audioTrack.setAudioProcessingOptions(options)
        result([
            "result": processingResult.isSuccess,
            "code": LiveKitPlugin.audioProcessingResultCodeString(processingResult.code),
            "message": processingResult.message,
        ])
    }


    private static let engineAvailabilityLock = NSLock()
    private static var pendingEngineAvailability: RTCAudioEngineAvailability?

    @objc @discardableResult
    public static func setEngineAvailability(isInputAvailable: Bool, isOutputAvailable: Bool) -> Bool {
        let availability = RTCAudioEngineAvailability(isInputAvailable: ObjCBool(isInputAvailable),
                                                      isOutputAvailable: ObjCBool(isOutputAvailable))
        engineAvailabilityLock.lock()
        pendingEngineAvailability = availability
        engineAvailabilityLock.unlock()

        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            return false
        }
        return adm.setEngineAvailability(availability) == 0
    }

    private static func applyPendingEngineAvailabilityIfNeeded() {
        engineAvailabilityLock.lock()
        let pending = pendingEngineAvailability
        engineAvailabilityLock.unlock()
        guard let pending else { return }

        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            print("[LiveKit] engine availability pending but audio device module is unavailable")
            return
        }
        if adm.setEngineAvailability(pending) != 0 {
            print("[LiveKit] failed to apply pending engine availability")
        }
    }

    public func handleSetEngineAvailability(args: [String: Any?], result: @escaping FlutterResult) {
        let isInputAvailable = (args["isInputAvailable"] as? Bool) ?? true
        let isOutputAvailable = (args["isOutputAvailable"] as? Bool) ?? true

        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            result(FlutterError(code: "setEngineAvailability", message: "audio device module is unavailable", details: nil))
            return
        }

        let availability = RTCAudioEngineAvailability(isInputAvailable: ObjCBool(isInputAvailable),
                                                      isOutputAvailable: ObjCBool(isOutputAvailable))

        LiveKitPlugin.engineAvailabilityLock.lock()
        LiveKitPlugin.pendingEngineAvailability = availability
        LiveKitPlugin.engineAvailabilityLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async {
            let admResult = adm.setEngineAvailability(availability)
            DispatchQueue.main.async {
                if admResult == 0 {
                    result(nil)
                } else {
                    result(LiveKitPlugin.flutterError(forAudioEngineResult: admResult,
                                                      fallbackCode: "setEngineAvailability"))
                }
            }
        }
    }


    public func handleEnsureMicrophoneAccess(result: @escaping FlutterResult) {
        LiveKitPlugin.engineAvailabilityLock.lock()
        let pendingAvailability = LiveKitPlugin.pendingEngineAvailability
        LiveKitPlugin.engineAvailabilityLock.unlock()
        if let pendingAvailability, !pendingAvailability.isInputAvailable.boolValue {
            result(nil)
            return
        }

        let denied = { (message: String) in
            result(FlutterError(code: LiveKitPlugin.deviceAccessDeniedErrorCode, message: message, details: nil))
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            result(nil)
        case .notDetermined:
            #if !os(macOS)
            guard UIApplication.shared.applicationState == .active else {
                denied("Microphone permission could not be requested because the app is not in the foreground. Request it while the app is active before enabling recording.")
                return
            }
            #endif
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    if granted {
                        result(nil)
                    } else {
                        denied("Microphone permission was denied.")
                    }
                }
            }
        case .denied, .restricted:
            denied("Microphone permission is not granted.")
        @unknown default:
            denied("Microphone permission is not granted.")
        }
    }


    static func muteModeString(_ mode: RTCAudioEngineMuteMode) -> String {
        switch mode {
        case .voiceProcessing: return "voiceProcessing"
        case .restartEngine: return "restart"
        case .inputMixer: return "inputMixer"
        default: return "unknown"
        }
    }

    static func muteMode(from string: String) -> RTCAudioEngineMuteMode {
        switch string {
        case "voiceProcessing": return .voiceProcessing
        case "restart": return .restartEngine
        case "inputMixer": return .inputMixer
        default: return .unknown
        }
    }

    public func handleSetMicrophoneMuteMode(args: [String: Any?], result: @escaping FlutterResult) {
        let modeString = args["mode"] as? String ?? ""
        let mode = LiveKitPlugin.muteMode(from: modeString)
        if mode == .unknown {
            result(FlutterError(code: "setMicrophoneMuteMode", message: "invalid mute mode: \(modeString)", details: nil))
            return
        }

        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            result(FlutterError(code: "setMicrophoneMuteMode", message: "audio device module is unavailable", details: nil))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let admResult = adm.setMuteMode(mode)
            DispatchQueue.main.async {
                if admResult == 0 {
                    result(nil)
                } else {
                    result(LiveKitPlugin.flutterError(forAudioEngineResult: admResult,
                                                      fallbackCode: "setMicrophoneMuteMode"))
                }
            }
        }
    }

    public func handleGetMicrophoneMuteMode(result: @escaping FlutterResult) {
        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            result(FlutterError(code: "getMicrophoneMuteMode", message: "audio device module is unavailable", details: nil))
            return
        }
        result(LiveKitPlugin.muteModeString(adm.muteMode))
    }

    public func handleStartLocalRecording(args: [String: Any?], result: @escaping FlutterResult) {
        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            result(FlutterError(code: "rejectedPlatformUnavailable", message: "audio device module is unavailable", details: nil))
            return
        }

        let options = LiveKitPlugin.audioProcessingOptions(from: args)
        DispatchQueue.global(qos: .userInitiated).async {
            let admResult = adm.initAndStartRecording(audioProcessingOptions: options)
            DispatchQueue.main.async {
                if admResult == 0 {
                    result(nil)
                } else {
                    result(LiveKitPlugin.flutterError(forAudioEngineResult: admResult,
                                                      fallbackCode: "applyFailed"))
                }
            }
        }
    }

    public func handleStopLocalRecording(result: @escaping FlutterResult) {
        guard let adm = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory?.audioDeviceModule else {
            result(FlutterError(code: "stopLocalRecording", message: "audio device module is unavailable", details: nil))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let admResult = adm.stopRecording()
            DispatchQueue.main.async {
                if admResult == 0 {
                    result(nil)
                } else {
                    result(LiveKitPlugin.flutterError(forAudioEngineResult: admResult,
                                                      fallbackCode: "stopLocalRecording"))
                }
            }
        }
    }

    static func audioProcessingOptions(from args: [String: Any?]) -> RTCAudioProcessingOptions {
        RTCAudioProcessingOptions(
            echoCancellationOptions: RTCAudioProcessingComponentOptions(
                enabled: (args["echoCancellation"] as? Bool) ?? true,
                mode: LiveKitPlugin.audioProcessingMode(from: args["echoCancellationMode"] as? String)
            ),
            noiseSuppressionOptions: RTCAudioProcessingComponentOptions(
                enabled: (args["noiseSuppression"] as? Bool) ?? true,
                mode: LiveKitPlugin.audioProcessingMode(from: args["noiseSuppressionMode"] as? String)
            ),
            autoGainControlOptions: RTCAudioProcessingComponentOptions(
                enabled: (args["autoGainControl"] as? Bool) ?? true,
                mode: LiveKitPlugin.audioProcessingMode(from: args["autoGainControlMode"] as? String)
            ),
            highPassFilterOptions: RTCAudioProcessingComponentOptions(
                enabled: (args["highPassFilter"] as? Bool) ?? false,
                mode: LiveKitPlugin.audioProcessingMode(from: args["highPassFilterMode"] as? String)
            )
        )
    }

    static func audioProcessingMode(from string: String?) -> RTCAudioProcessingMode {
        switch string {
        case "platform": return .platform
        case "software": return .software
        default: return .automatic
        }
    }

    static func audioProcessingResultCodeString(_ code: RTCAudioProcessingOptionsResultCode) -> String {
        switch code {
        case .applied: return "applied"
        case .stored: return "stored"
        case .rejectedRemoteTrack: return "unknown"
        case .rejectedInvalidCombination: return "rejectedInvalidCombination"
        case .rejectedPlatformUnavailable: return "rejectedPlatformUnavailable"
        case .applyFailed: return "applyFailed"
        @unknown default: return "unknown"
        }
    }

    public func handleGetAudioProcessingState(result: @escaping FlutterResult) {
        guard let factory = FlutterWebRTCPlugin.sharedSingleton()?.peerConnectionFactory else {
            result(nil)
            return
        }
        result(LiveKitPlugin.toMap(state: factory.audioProcessingState))
    }

    static func audioProcessingModeString(_ mode: RTCAudioProcessingMode) -> String {
        switch mode {
        case .platform: return "platform"
        case .software: return "software"
        default: return "auto"
        }
    }

    static func audioProcessingImplementationString(_ implementation: RTCAudioProcessingImplementation) -> String {
        switch implementation {
        case .disabled: return "disabled"
        case .software: return "software"
        case .platform: return "platform"
        case .softwareAndPlatform: return "softwareAndPlatform"
        default: return "unknown"
        }
    }

    static func toMap(component state: RTCAudioProcessingComponentState) -> [String: Any] {
        var map: [String: Any] = [
            "isSoftwareResolved": state.isSoftwareResolved,
            "isSoftwareActive": state.isSoftwareActive,
            "isPlatformAvailable": state.isPlatformAvailable,
            "isPlatformResolved": state.isPlatformResolved,
            "isPlatformActive": state.isPlatformActive,
            "effective": audioProcessingImplementationString(state.effective),
        ]
        if let requested = state.requested {
            map["requested"] = [
                "enabled": requested.isEnabled,
                "mode": audioProcessingModeString(requested.mode),
            ]
        }
        return map
    }

    static func toMap(state: RTCAudioProcessingState) -> [String: Any] {
        [
            "hasAudioProcessingModule": state.hasAudioProcessingModule,
            "echoCancellation": toMap(component: state.echoCancellation),
            "noiseSuppression": toMap(component: state.noiseSuppression),
            "autoGainControl": toMap(component: state.autoGainControl),
            "highPassFilter": toMap(component: state.highPassFilter),
        ]
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any?] else {
            print("[LiveKit] arguments must be a dictionary")
            result(FlutterMethodNotImplemented)
            return
        }

        switch call.method {
        case "configureNativeAudio":
            handleConfigureNativeAudio(args: args, result: result)
        case "setAppleAudioSessionAutomaticManagementEnabled":
            handleSetAppleAudioSessionAutomaticManagementEnabled(args: args, result: result)
        case "deactivateAppleAudioSession":
            handleDeactivateAppleAudioSession(result: result)
        case "startVisualizer":
            handleStartAudioVisualizer(args: args, result: result)
        case "stopVisualizer":
            handleStopAudioVisualizer(args: args, result: result)
        case "startAudioRenderer":
            handleStartAudioRenderer(args: args, result: result)
        case "stopAudioRenderer":
            handleStopAudioRenderer(args: args, result: result)
        case "setMicrophoneMuteMode":
            handleSetMicrophoneMuteMode(args: args, result: result)
        case "getMicrophoneMuteMode":
            handleGetMicrophoneMuteMode(result: result)
        case "startLocalRecording":
            handleStartLocalRecording(args: args, result: result)
        case "stopLocalRecording":
            handleStopLocalRecording(result: result)
        case "setEngineAvailability":
            handleSetEngineAvailability(args: args, result: result)
        case "ensureMicrophoneAccess":
            handleEnsureMicrophoneAccess(result: result)
        case "setAudioProcessingOptions":
            handleSetAudioProcessingOptions(args: args, result: result)
        case "getAudioProcessingState":
            handleGetAudioProcessingState(result: result)
        case "osVersionString":
            result(LiveKitPlugin.osVersionString())
        #if os(iOS)
        case "broadcastRequestActivation":
            BroadcastManager.shared.requestActivation()
            result(true)
        case "broadcastRequestStop":
            BroadcastManager.shared.requestStop()
            result(true)
        #endif
        default:
            print("[LiveKit] method not found: ", call.method)
            result(FlutterMethodNotImplemented)
        }
    }
}

extension LiveKitPlugin {
    static let kAudioEngineErrorFailedToConfigureAudioSession = -4100

    static let kAudioEngineErrorInsufficientDevicePermission = -9000
    static let kAudioEngineErrorAudioSessionInvalidCategory = -9001

    static let deviceAccessDeniedErrorCode = "deviceAccessDenied"

    static func flutterError(forAudioEngineResult result: Int, fallbackCode: String) -> FlutterError {
        switch result {
        case kAudioEngineErrorInsufficientDevicePermission:
            return FlutterError(code: deviceAccessDeniedErrorCode,
                                message: "Microphone permission is not granted (audio engine error \(result))",
                                details: result)
        case kAudioEngineErrorAudioSessionInvalidCategory:
            return FlutterError(code: "audioSessionInvalidCategory",
                                message: "Audio session category does not support recording (audio engine error \(result))",
                                details: result)
        case kAudioEngineErrorFailedToConfigureAudioSession:
            return FlutterError(code: "audioSessionConfigureFailed",
                                message: "Failed to configure the audio session (audio engine error \(result))",
                                details: result)
        default:
            return FlutterError(code: fallbackCode,
                                message: "Audio engine returned error code: \(result)",
                                details: result)
        }
    }
}

#if !os(macOS)
@available(iOS 13.0, *)
extension LiveKitPlugin {
    static func applyAudioSessionConfiguration(_ configuration: RTCAudioSessionConfiguration,
                                               forceSpeakerOutput: Bool,
                                               isActive: Bool) -> Error? {
        let rtcSession = RTCAudioSession.sharedInstance()
        rtcSession.lockForConfiguration()
        defer { rtcSession.unlockForConfiguration() }
        do {
            if isActive {
                try rtcSession.setConfiguration(configuration, active: true)
            } else {
                try rtcSession.setConfiguration(configuration)
            }
            if configuration.category == AVAudioSession.Category(rawValue: "AVAudioSessionCategoryPlayAndRecord").rawValue {
                do {
                } catch {
                    guard !isActive else { throw error }
                    print("[LiveKit] overrideOutputAudioPort skipped, session not active yet: \(error)")
                }
            }
            return nil
        } catch {
            return error
        }
    }

    static func deactivateAudioSession() -> Error? {
        let rtcSession = RTCAudioSession.sharedInstance()
        rtcSession.lockForConfiguration()
        defer { rtcSession.unlockForConfiguration() }
        do {
            try rtcSession.setActive(false)
            return nil
        } catch {
            return error
        }
    }
}
#endif

@available(iOS 13.0, macOS 10.15, *)
class LKAudioEngineObserver: NSObject, RTCAudioDeviceModuleDelegate {
    private let lock = NSLock()
    private weak var channel: FlutterMethodChannel?

    #if !os(macOS)
    private var cachedConfiguration: RTCAudioSessionConfiguration?
    private var selectCategoryByEngineState = false
    private var forceSpeakerOutput = false
    private var isAutomaticManagementEnabled = true
    private var isSessionActivationEnabled = true
    private var sessionActive = false
    private var lastIsRecordingEnabled = false
    #endif

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        super.init()
    }

    func updateChannel(_ channel: FlutterMethodChannel) {
        lock.lock()
        self.channel = channel
        lock.unlock()
    }

    #if !os(macOS)
    var isSessionActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return sessionActive
    }

    func setAutomaticManagementEnabled(_ enabled: Bool, sessionActivationEnabled: Bool = true) {
        lock.lock()
        isAutomaticManagementEnabled = enabled
        isSessionActivationEnabled = sessionActivationEnabled
        lock.unlock()
    }

    func updatePolicy(_ configuration: RTCAudioSessionConfiguration,
                      automaticManagementEnabled: Bool,
                      selectCategoryByEngineState: Bool,
                      forceSpeakerOutput: Bool) {
        let cachedConfiguration = copyConfiguration(configuration)
        lock.lock()
        self.cachedConfiguration = cachedConfiguration
        self.isAutomaticManagementEnabled = automaticManagementEnabled
        self.selectCategoryByEngineState = selectCategoryByEngineState
        self.forceSpeakerOutput = forceSpeakerOutput
        lock.unlock()
    }

    func applyCachedConfiguration() -> Error? {
        lock.lock()
        let resolved = effectiveConfigurationLocked(isRecordingEnabled: lastIsRecordingEnabled)
        let forceSpeakerOutput = self.forceSpeakerOutput
        let isActive = isSessionActivationEnabled
        lock.unlock()
        guard let resolved else { return nil }
        return LiveKitPlugin.applyAudioSessionConfiguration(resolved.configuration,
                                                            forceSpeakerOutput: forceSpeakerOutput,
                                                            isActive: isActive)
    }

    private func applyManagedConfiguration(isRecordingEnabled: Bool) -> Error? {
        lock.lock()
        let shouldManageSession = isAutomaticManagementEnabled
        let resolved = effectiveConfigurationLocked(isRecordingEnabled: isRecordingEnabled)
        let forceSpeakerOutput = self.forceSpeakerOutput
        let isActive = isSessionActivationEnabled
        lock.unlock()

        guard shouldManageSession, let resolved else { return nil }
        guard let error = LiveKitPlugin.applyAudioSessionConfiguration(resolved.configuration,
                                                                       forceSpeakerOutput: forceSpeakerOutput,
                                                                       isActive: isActive)
        else { return nil }
        if resolved.isDefaultPreset {
            print("[LiveKit] AudioEngine: default audio session preset not applied, continuing: \(error)")
            return nil
        }
        return error
    }

    private func recordEngineState(isPlayoutEnabled: Bool, isRecordingEnabled: Bool) {
        lock.lock()
        lastIsRecordingEnabled = isRecordingEnabled
        sessionActive = isPlayoutEnabled || isRecordingEnabled
        lock.unlock()
    }

    private func effectiveConfigurationLocked(isRecordingEnabled: Bool)
        -> (configuration: RTCAudioSessionConfiguration, isDefaultPreset: Bool)?
    {
        let usesDefaultPreset = cachedConfiguration == nil
        guard let configuration = cachedConfiguration
            ?? (isAutomaticManagementEnabled ? defaultRecordingConfigurationLocked() : nil)
        else { return nil }
        guard usesDefaultPreset || selectCategoryByEngineState, !isRecordingEnabled else {
            return (configuration, usesDefaultPreset)
        }

        let playback = copyConfiguration(configuration)
        playback.category = AVAudioSession.Category.playback.rawValue
        playback.categoryOptions = [.mixWithOthers]
        playback.mode = AVAudioSession.Mode.spokenAudio.rawValue
        return (playback, usesDefaultPreset)
    }

    private func defaultRecordingConfigurationLocked() -> RTCAudioSessionConfiguration {
        let configuration = copyConfiguration(RTCAudioSessionConfiguration.webRTC())
        configuration.category = AVAudioSession.Category(rawValue: "AVAudioSessionCategoryPlayAndRecord").rawValue
        configuration.categoryOptions = [AVAudioSession.CategoryOptions(rawValue: 0x4), .allowBluetoothA2DP, .allowAirPlay]
        configuration.mode = AVAudioSession.Mode(rawValue: "AVAudioSessionModeVideoChat").rawValue
        return configuration
    }

    private func copyConfiguration(_ configuration: RTCAudioSessionConfiguration) -> RTCAudioSessionConfiguration {
        let copy = RTCAudioSessionConfiguration()
        copy.category = configuration.category
        copy.categoryOptions = configuration.categoryOptions
        copy.mode = configuration.mode
        copy.sampleRate = configuration.sampleRate
        copy.ioBufferDuration = configuration.ioBufferDuration
        copy.inputNumberOfChannels = configuration.inputNumberOfChannels
        copy.outputNumberOfChannels = configuration.outputNumberOfChannels
        return copy
    }
    #endif


    func audioDeviceModule(_: RTCAudioDeviceModule,
                           willEnableEngine _: AVAudioEngine,
                           isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool) -> Int {
        var resultCode = 0
        #if !os(macOS)
        if isPlayoutEnabled || isRecordingEnabled {
            if let error = applyManagedConfiguration(isRecordingEnabled: isRecordingEnabled) {
                print("[LiveKit] AudioEngine willEnable: failed to configure audio session: \(error)")
                resultCode = LiveKitPlugin.kAudioEngineErrorFailedToConfigureAudioSession
            }
            if resultCode == 0 {
                recordEngineState(isPlayoutEnabled: isPlayoutEnabled, isRecordingEnabled: isRecordingEnabled)
            }
        }
        #endif
        if resultCode == 0 {
            notifyEngineState(isPlayoutEnabled: isPlayoutEnabled, isRecordingEnabled: isRecordingEnabled)
        }
        return resultCode
    }

    func audioDeviceModule(_: RTCAudioDeviceModule,
                           didDisableEngine _: AVAudioEngine,
                           isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool) -> Int {
        var resultCode = 0
        #if !os(macOS)
        if isPlayoutEnabled || isRecordingEnabled {
            if let error = applyManagedConfiguration(isRecordingEnabled: isRecordingEnabled) {
                print("[LiveKit] AudioEngine didDisable: failed to configure audio session: \(error)")
                resultCode = LiveKitPlugin.kAudioEngineErrorFailedToConfigureAudioSession
            }
        } else {
            lock.lock()
            let shouldManageSession = isAutomaticManagementEnabled && isSessionActivationEnabled
            lock.unlock()

            if shouldManageSession, let error = LiveKitPlugin.deactivateAudioSession() {
                print("[LiveKit] AudioEngine didDisable: failed to deactivate audio session: \(error)")
                resultCode = LiveKitPlugin.kAudioEngineErrorFailedToConfigureAudioSession
            }
        }
        if resultCode == 0 {
            recordEngineState(isPlayoutEnabled: isPlayoutEnabled, isRecordingEnabled: isRecordingEnabled)
        }
        #endif
        if resultCode == 0 {
            notifyEngineState(isPlayoutEnabled: isPlayoutEnabled, isRecordingEnabled: isRecordingEnabled)
        }
        return resultCode
    }

    func audioDeviceModule(_: RTCAudioDeviceModule, didCreateEngine _: AVAudioEngine) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, willStartEngine _: AVAudioEngine, isPlayoutEnabled _: Bool, isRecordingEnabled _: Bool) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, didStopEngine _: AVAudioEngine, isPlayoutEnabled _: Bool, isRecordingEnabled _: Bool) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, willReleaseEngine _: AVAudioEngine) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, engine _: AVAudioEngine, configureInputFromSource _: AVAudioNode?, toDestination _: AVAudioNode, format _: AVAudioFormat, context _: [AnyHashable: Any]) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, engine _: AVAudioEngine, configureOutputFromSource _: AVAudioNode, toDestination _: AVAudioNode?, format _: AVAudioFormat, context _: [AnyHashable: Any]) -> Int { 0 }
    func audioDeviceModule(_: RTCAudioDeviceModule, didReceiveSpeechActivityEvent _: RTCSpeechActivityEvent) {}
    func audioDeviceModuleDidUpdateDevices(_ audioDeviceModule: RTCAudioDeviceModule) {
        FlutterWebRTCPlugin.sharedSingleton()?.audioDeviceModuleDidUpdateDevices(audioDeviceModule)
    }

    private func notifyEngineState(isPlayoutEnabled: Bool, isRecordingEnabled: Bool) {
        lock.lock()
        let channel = channel
        lock.unlock()
        guard let channel else { return }
        DispatchQueue.main.async {
            channel.invokeMethod("onAudioEngineState", arguments: [
                "isPlayoutEnabled": isPlayoutEnabled,
                "isRecordingEnabled": isRecordingEnabled,
            ])
        }
    }
}

import AVFoundation
import Foundation
import UIKit

/// Manages `AVAudioSession` hardware AEC configuration, speaker/earpiece routing,
/// background playback continuity, and screen idle-timer lock during live calls.
@MainActor
final class AudioSessionManager {
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private(set) var isSpeakerEnabled: Bool = true
    var onSessionInterrupted: (() -> Void)?

    init() {
        registerNotifications()
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    func requestMicrophonePermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Configures `.playAndRecord` + `.voiceChat` to enable Apple's hardware AEC.
    func configureVoiceChat(speakerOutput: Bool = true) throws {
        isSpeakerEnabled = speakerOutput
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP]
        if #available(iOS 26.0, *) {
            options.insert(.allowBluetoothHFP)
        } else {
            options.insert(.allowBluetooth)
        }
        if speakerOutput {
            options.insert(.defaultToSpeaker)
        }
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        try session.setActive(true)
        try session.overrideOutputAudioPort(speakerOutput ? .speaker : .none)
    }

    /// Configures playback-capable session supporting lock-screen background audio.
    func configurePlaybackOnly(backgroundEnabled: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP]
        if backgroundEnabled {
            options.insert(.mixWithOthers)
        }
        try session.setCategory(.playback, mode: .spokenAudio, options: options)
        try session.setActive(true)
    }

    func setSpeakerOutput(_ enabled: Bool) throws {
        isSpeakerEnabled = enabled
        let session = AVAudioSession.sharedInstance()
        try session.overrideOutputAudioPort(enabled ? .speaker : .none)
    }

    func setIdleTimerDisabled(_ disabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = disabled
    }

    private func registerNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let info = notification.userInfo,
                let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: rawType)
            else { return }

            if type == .began {
                Task { @MainActor [weak self] in
                    self?.onSessionInterrupted?()
                }
            } else if type == .ended {
                let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                if options.contains(.shouldResume) {
                    try? AVAudioSession.sharedInstance().setActive(true)
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let session = AVAudioSession.sharedInstance()
                let hasHeadset = session.currentRoute.outputs.contains {
                    $0.portType == .bluetoothA2DP ||
                    $0.portType == .bluetoothHFP ||
                    $0.portType == .bluetoothLE ||
                    $0.portType == .headphones
                }
                if !hasHeadset && self.isSpeakerEnabled && session.category == .playAndRecord {
                    try? session.overrideOutputAudioPort(.speaker)
                }
            }
        }
    }
}

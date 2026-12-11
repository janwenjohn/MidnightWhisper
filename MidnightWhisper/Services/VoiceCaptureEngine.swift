import AVFoundation
import Foundation
import os

/// Pure Swift PCM16 WAV header encoder (`16kHz / 16-bit / Mono`).
enum WAVEncoder {
    static func encodePCM16(
        _ pcmData: Data,
        sampleRate: UInt32 = 16_000,
        channels: UInt16 = 1
    ) -> Data {
        let bitsPerSample: UInt16 = 16
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = sampleRate * UInt32(blockAlign)
        let dataSize = UInt32(pcmData.count)
        let riffSize = 36 + dataSize

        var wav = Data(capacity: 44 + pcmData.count)
        wav.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        wav.appendLittleEndian(riffSize)
        wav.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        wav.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        wav.appendLittleEndian(UInt32(16))               // Subchunk1Size (PCM)
        wav.appendLittleEndian(UInt16(1))                // AudioFormat = 1 (PCM)
        wav.appendLittleEndian(channels)
        wav.appendLittleEndian(sampleRate)
        wav.appendLittleEndian(byteRate)
        wav.appendLittleEndian(blockAlign)
        wav.appendLittleEndian(bitsPerSample)
        wav.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        wav.appendLittleEndian(dataSize)
        wav.append(pcmData)
        return wav
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { ptr in
            append(contentsOf: ptr)
        }
    }
}

/// Captures microphone audio via `AVAudioEngine`, resamples to `16kHz / 16-bit / Mono`,
/// computes real-time RMS dBFS, and runs local energy VAD + 150ms barge-in detection.
final class VoiceCaptureEngine: @unchecked Sendable {
    enum CaptureMode: Sendable {
        case idle
        case holdToTalk
        case liveCall
    }

    private struct TapState: @unchecked Sendable {
        var mode: CaptureMode = .idle
        var isMuted: Bool = false
        var vadSilenceMs: Int = 600
        var autoBargeIn: Bool = true
        var isAIPlayingProvider: @Sendable () -> Bool = { false }

        // Hold-to-talk PCM accumulator
        var holdBuffer = Data()

        // Live call VAD state
        var preRollBuffer = Data()
        var speechBuffer = Data()
        var isCapturingSpeech = false
        var speechStartTime: TimeInterval = 0
        var lastSpeechTime: TimeInterval = 0
        var bargeInOnsetTime: TimeInterval?
        var bargeInTriggeredForBurst = false
        var lastLevelEmitTime: TimeInterval = 0
    }

    private let engine = AVAudioEngine()
    private let stateLock = OSAllocatedUnfairLock(initialState: TapState())
    private let callbackQueue = DispatchQueue(label: "com.midnightwhisper.voicecapture.callbacks", qos: .userInitiated)
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!

    private var converter: AVAudioConverter?
    private var isEngineRunning = false

    // Thresholds tuned for `.voiceChat` hardware AEC input
    private let speechOnsetThresholdDB: Float = -38.0
    private let bargeInThresholdDB: Float = -33.0
    private let bargeInMinDurationSec: TimeInterval = 0.150
    private let minUtteranceBytes = 16_000 * 2 / 4 // 250ms at 16kHz 16-bit mono
    private let maxPreRollBytes = 16_000 * 2 / 4   // 250ms rolling pre-roll

    var onLevelChanged: (@Sendable (Float) -> Void)?
    var onBargeInDetected: (@Sendable () -> Void)?
    var onUtteranceCaptured: (@Sendable (Data) -> Void)?

    // MARK: - Hold-to-Talk

    func startHoldRecording() throws {
        stateLock.withLock { state in
            state.mode = .holdToTalk
            state.isMuted = false
            state.holdBuffer.removeAll(keepingCapacity: true)
        }
        try startEngineIfNeeded()
    }

    func finishHoldRecording() -> Data? {
        let pcm = stateLock.withLock { state -> Data in
            state.mode = .idle
            let copy = state.holdBuffer
            state.holdBuffer.removeAll(keepingCapacity: false)
            return copy
        }
        stopEngine()
        guard pcm.count >= minUtteranceBytes else { return nil }
        return WAVEncoder.encodePCM16(pcm)
    }

    func cancelHoldRecording() {
        stateLock.withLock { state in
            state.mode = .idle
            state.holdBuffer.removeAll(keepingCapacity: false)
        }
        stopEngine()
    }

    // MARK: - Live Call VAD & Barge-In

    func startLiveCapture(
        vadSilenceMs: Int,
        autoBargeIn: Bool,
        isAIPlayingProvider: @escaping @Sendable () -> Bool
    ) throws {
        stateLock.withLock { state in
            state.mode = .liveCall
            state.isMuted = false
            state.vadSilenceMs = max(400, min(1200, vadSilenceMs))
            state.autoBargeIn = autoBargeIn
            state.isAIPlayingProvider = isAIPlayingProvider
            state.preRollBuffer.removeAll(keepingCapacity: true)
            state.speechBuffer.removeAll(keepingCapacity: true)
            state.isCapturingSpeech = false
            state.bargeInOnsetTime = nil
            state.bargeInTriggeredForBurst = false
        }
        try startEngineIfNeeded()
    }

    func updateLiveSettings(vadSilenceMs: Int, autoBargeIn: Bool) {
        stateLock.withLock { state in
            state.vadSilenceMs = max(400, min(1200, vadSilenceMs))
            state.autoBargeIn = autoBargeIn
        }
    }

    func setMuted(_ muted: Bool) {
        stateLock.withLock { state in
            state.isMuted = muted
            if muted {
                state.isCapturingSpeech = false
                state.speechBuffer.removeAll(keepingCapacity: false)
                state.bargeInOnsetTime = nil
                state.bargeInTriggeredForBurst = false
            }
        }
    }

    func stopLiveCapture() {
        stateLock.withLock { state in
            state.mode = .idle
            state.isCapturingSpeech = false
            state.speechBuffer.removeAll(keepingCapacity: false)
            state.preRollBuffer.removeAll(keepingCapacity: false)
            state.bargeInOnsetTime = nil
            state.bargeInTriggeredForBurst = false
        }
        stopEngine()
    }

    // MARK: - AVAudioEngine Lifecycle

    private func startEngineIfNeeded() throws {
        if isEngineRunning { return }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "VoiceCaptureEngine",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "麦克风输入格式不可用"]
            )
        }

        converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.processInputBuffer(buffer)
        }

        engine.prepare()
        try engine.start()
        isEngineRunning = true
    }

    private func stopEngine() {
        guard isEngineRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        converter = nil
        isEngineRunning = false
    }

    // MARK: - Realtime Tap Processing

    private func processInputBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let pcmData = convertToTargetPCM16(buffer), !pcmData.isEmpty else { return }
        let dbfs = computeRMSdBFS(pcm16Data: pcmData)
        let normalizedLevel = max(0, min(1, (dbfs + 55.0) / 45.0))
        let now = ProcessInfo.processInfo.systemUptime

        var shouldEmitLevel = false
        var triggerBargeIn = false
        var finalizedUtterancePCM: Data?

        stateLock.withLock { state in
            if now - state.lastLevelEmitTime >= 0.05 {
                state.lastLevelEmitTime = now
                shouldEmitLevel = true
            }

            switch state.mode {
            case .idle:
                break

            case .holdToTalk:
                state.holdBuffer.append(pcmData)

            case .liveCall:
                if state.isMuted {
                    return
                }

                // Rolling pre-roll so the first syllable is preserved.
                state.preRollBuffer.append(pcmData)
                if state.preRollBuffer.count > maxPreRollBytes {
                    state.preRollBuffer.removeFirst(state.preRollBuffer.count - maxPreRollBytes)
                }

                let aiSpeaking = state.isAIPlayingProvider()

                if aiSpeaking && !state.isCapturingSpeech {
                    if state.autoBargeIn {
                        if dbfs >= bargeInThresholdDB {
                            if state.bargeInOnsetTime == nil {
                                state.bargeInOnsetTime = now
                            } else if let onset = state.bargeInOnsetTime,
                                      !state.bargeInTriggeredForBurst,
                                      (now - onset) >= bargeInMinDurationSec {
                                state.bargeInTriggeredForBurst = true
                                state.isCapturingSpeech = true
                                state.speechStartTime = onset
                                state.lastSpeechTime = now
                                state.speechBuffer = state.preRollBuffer
                                triggerBargeIn = true
                            }
                        } else {
                            state.bargeInOnsetTime = nil
                            state.bargeInTriggeredForBurst = false
                        }
                    }
                    return
                }

                // Clear barge-in burst latch once AI is no longer speaking.
                if !aiSpeaking {
                    state.bargeInOnsetTime = nil
                    state.bargeInTriggeredForBurst = false
                }

                if dbfs >= speechOnsetThresholdDB {
                    if !state.isCapturingSpeech {
                        state.isCapturingSpeech = true
                        state.speechStartTime = now
                        state.speechBuffer = state.preRollBuffer
                    } else {
                        state.speechBuffer.append(pcmData)
                    }
                    state.lastSpeechTime = now
                } else if state.isCapturingSpeech {
                    state.speechBuffer.append(pcmData)
                    let silenceThresholdSec = TimeInterval(state.vadSilenceMs) / 1000.0
                    if (now - state.lastSpeechTime) >= silenceThresholdSec {
                        state.isCapturingSpeech = false
                        if state.speechBuffer.count >= minUtteranceBytes {
                            finalizedUtterancePCM = state.speechBuffer
                        }
                        state.speechBuffer.removeAll(keepingCapacity: true)
                    }
                }
            }
        }

        if shouldEmitLevel, let levelCallback = onLevelChanged {
            let levelToEmit = stateLock.withLock { $0.isMuted ? Float(0) : normalizedLevel }
            callbackQueue.async {
                levelCallback(levelToEmit)
            }
        }

        if triggerBargeIn, let bargeCallback = onBargeInDetected {
            callbackQueue.async {
                bargeCallback()
            }
        }

        if let pcm = finalizedUtterancePCM, let utteranceCallback = onUtteranceCaptured {
            let wav = WAVEncoder.encodePCM16(pcm)
            callbackQueue.async {
                utteranceCallback(wav)
            }
        }
    }

    private func convertToTargetPCM16(_ inputBuffer: AVAudioPCMBuffer) -> Data? {
        guard let converter else { return nil }
        let ratio = targetFormat.sampleRate / inputBuffer.format.sampleRate
        let outputCapacity = max(128, AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio) + 64)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return nil
        }

        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: outBuffer, error: &conversionError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        guard status != .error, conversionError == nil, outBuffer.frameLength > 0 else {
            return nil
        }
        guard let int16Ptr = outBuffer.int16ChannelData?[0] else {
            return nil
        }
        let byteCount = Int(outBuffer.frameLength) * MemoryLayout<Int16>.size
        return Data(bytes: int16Ptr, count: byteCount)
    }

    private func computeRMSdBFS(pcm16Data: Data) -> Float {
        let sampleCount = pcm16Data.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return -90.0 }

        var sumSquares: Double = 0
        pcm16Data.withUnsafeBytes { rawPtr in
            let samples = rawPtr.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                let normalized = Double(samples[i]) / 32768.0
                sumSquares += normalized * normalized
            }
        }

        let rms = sqrt(sumSquares / Double(sampleCount))
        guard rms > 1e-6 else { return -90.0 }
        return Float(20.0 * log10(rms))
    }
}

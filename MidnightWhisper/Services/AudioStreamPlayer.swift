import AVFoundation
import Foundation
import UIKit
import os

/// Ordered streaming audio player actor with strict `activeTurnID` gating and 0ms `interrupt()`.
actor AudioStreamPlayer {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 44_100,
        channels: 1,
        interleaved: false
    )!

    private let playingStateLock = OSAllocatedUnfairLock(initialState: false)
    private var isEngineConfigured = false

    private(set) var activeTurnID: String = UUID().uuidString
    private var pendingChunks: [Int: Data] = [:]
    private var nextExpectedSeq: Int = 0
    private var scheduledBufferCount: Int = 0
    private var turnFinishedReceiving = false

    private var cachedTurnAudio: [String: [Int: Data]] = [:]
    private var activeReplayKey: String?
    private var replayTask: Task<Void, Never>?

    var onPlaybackStateChanged: (@Sendable (Bool) -> Void)?
    var onReplayStateChanged: (@Sendable (String?) -> Void)?

    /// Safe to read synchronously from realtime audio threads (e.g. `VoiceCaptureEngine` VAD tap).
    nonisolated var isPlayingNow: Bool {
        playingStateLock.withLock { $0 }
    }

    func setCallbacks(
        onPlaybackStateChanged: @escaping @Sendable (Bool) -> Void,
        onReplayStateChanged: @escaping @Sendable (String?) -> Void
    ) {
        self.onPlaybackStateChanged = onPlaybackStateChanged
        self.onReplayStateChanged = onReplayStateChanged
    }

    func beginTurn(_ turnId: String) {
        stopReplayInternal()
        resetPlayerNode()
        activeTurnID = turnId
        pendingChunks.removeAll()
        nextExpectedSeq = 0
        scheduledBufferCount = 0
        turnFinishedReceiving = false
        cachedTurnAudio[turnId] = [:]
        setPlayingFlag(false)
    }

    /// Enqueues an incoming `audio_chunk`. Chunks from stale turns are discarded immediately.
    /// Returns the decoded clip duration if scheduled immediately or queued.
    @discardableResult
    func enqueueChunk(turnId: String, seq: Int, format: String, data: Data) -> TimeInterval? {
        guard turnId == activeTurnID, !data.isEmpty else {
            return nil
        }

        cachedTurnAudio[turnId, default: [:]][seq] = data
        pendingChunks[seq] = data

        var addedDuration: TimeInterval = 0
        while let orderedData = pendingChunks.removeValue(forKey: nextExpectedSeq) {
            if let buffer = decodeAudioData(orderedData, fileExtension: format) {
                addedDuration += TimeInterval(buffer.frameLength) / buffer.format.sampleRate
                scheduleBuffer(buffer, turnId: turnId)
            }
            nextExpectedSeq += 1
        }
        return addedDuration > 0 ? addedDuration : nil
    }

    /// Immediately schedules a raw 16-bit signed little-endian mono PCM frame from WebSocket live TTS
    /// directly onto `AVAudioPlayerNode` with zero disk I/O or MP3 decoding latency.
    @discardableResult
    func enqueuePCM16(turnId: String, sampleRate: Double = 44_100, data: Data) -> TimeInterval? {
        guard turnId == activeTurnID, data.count >= 2 else {
            return nil
        }

        let sampleCount = data.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return nil }

        let buffer: AVAudioPCMBuffer?
        if abs(sampleRate - playbackFormat.sampleRate) < 1.0 {
            guard let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: playbackFormat,
                frameCapacity: AVAudioFrameCount(sampleCount)
            ), let floatChannel = pcmBuffer.floatChannelData?[0] else {
                return nil
            }
            pcmBuffer.frameLength = AVAudioFrameCount(sampleCount)
            data.withUnsafeBytes { rawPtr in
                let samples = rawPtr.bindMemory(to: Int16.self)
                for i in 0..<sampleCount {
                    floatChannel[i] = Float(Int16(littleEndian: samples[i])) / 32768.0
                }
            }
            buffer = pcmBuffer
        } else {
            guard let srcFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: true
            ),
            let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(sampleCount)),
            let int16Ptr = srcBuffer.int16ChannelData?[0],
            let converter = AVAudioConverter(from: srcFormat, to: playbackFormat) else {
                return nil
            }
            srcBuffer.frameLength = AVAudioFrameCount(sampleCount)
            _ = data.withUnsafeBytes { rawPtr in
                memcpy(int16Ptr, rawPtr.baseAddress!, sampleCount * MemoryLayout<Int16>.size)
            }
            let ratio = playbackFormat.sampleRate / sampleRate
            let outCap = max(256, AVAudioFrameCount(Double(sampleCount) * ratio) + 64)
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: outCap) else {
                return nil
            }
            var provided = false
            var convertError: NSError?
            let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return srcBuffer
            }
            buffer = (status != .error && convertError == nil && outBuffer.frameLength > 0) ? outBuffer : nil
        }

        guard let readyBuffer = buffer else { return nil }
        let duration = TimeInterval(readyBuffer.frameLength) / readyBuffer.format.sampleRate
        scheduleBuffer(readyBuffer, turnId: turnId)
        return duration
    }

    /// Stores a completed WAV/MP3 archive in the in-memory replay cache for instant bubble replay.
    func cacheCompletedTurnClip(turnId: String, data: Data) {
        guard !data.isEmpty else { return }
        cachedTurnAudio[turnId] = [0: data]
    }

    func markTurnComplete(turnId: String) {
        guard turnId == activeTurnID else { return }
        turnFinishedReceiving = true
        if scheduledBufferCount == 0 {
            setPlayingFlag(false)
        }
    }

    /// Immediately cuts off audio playback, invalidates stale chunks, triggers haptic feedback,
    /// and returns the interrupted `oldTurnID` so the caller can send `abort` to Windows.
    @discardableResult
    func interrupt() -> String {
        let oldTurnID = activeTurnID
        activeTurnID = UUID().uuidString

        resetPlayerNode()
        pendingChunks.removeAll()
        nextExpectedSeq = 0
        scheduledBufferCount = 0
        turnFinishedReceiving = false
        setPlayingFlag(false)

        Task { @MainActor in
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.prepare()
            generator.impactOccurred()
        }

        return oldTurnID
    }

    func cachedClips(forTurnId turnId: String) -> [Data] {
        guard let dict = cachedTurnAudio[turnId] else { return [] }
        return dict.keys.sorted().compactMap { dict[$0] }
    }

    func playReplayClips(turnKey: String, clips: [Data], fileExtension: String = "mp3") {
        stopReplayInternal()
        resetPlayerNode()

        guard !clips.isEmpty else {
            onReplayStateChanged?(nil)
            return
        }

        activeReplayKey = turnKey
        onReplayStateChanged?(turnKey)

        let buffers = clips.compactMap { decodeAudioData($0, fileExtension: fileExtension) }
        guard !buffers.isEmpty else {
            activeReplayKey = nil
            onReplayStateChanged?(nil)
            return
        }

        do {
            try ensureEngineStarted()
        } catch {
            activeReplayKey = nil
            onReplayStateChanged?(nil)
            return
        }

        let replayToken = turnKey
        scheduledBufferCount = buffers.count
        setPlayingFlag(true)

        for (index, buffer) in buffers.enumerated() {
            let isLast = index == buffers.count - 1
            playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task {
                    await self?.handleReplayBufferFinished(token: replayToken, isLast: isLast)
                }
            }
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func stopReplay() {
        stopReplayInternal()
        resetPlayerNode()
        setPlayingFlag(false)
    }

    func clearCache() {
        cachedTurnAudio.removeAll()
    }

    // MARK: - Private Audio Pipeline

    private func ensureEngineStarted() throws {
        if !isEngineConfigured {
            engine.attach(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: playbackFormat)
            isEngineConfigured = true
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private func resetPlayerNode() {
        if isEngineConfigured {
            playerNode.stop()
            playerNode.reset()
        }
    }

    private func scheduleBuffer(_ buffer: AVAudioPCMBuffer, turnId: String) {
        do {
            try ensureEngineStarted()
        } catch {
            return
        }

        scheduledBufferCount += 1
        setPlayingFlag(true)

        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task {
                await self?.handleStreamBufferFinished(turnId: turnId)
            }
        }

        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    private func handleStreamBufferFinished(turnId: String) {
        guard turnId == activeTurnID else { return }
        scheduledBufferCount = max(0, scheduledBufferCount - 1)
        if scheduledBufferCount == 0 && turnFinishedReceiving {
            setPlayingFlag(false)
        }
    }

    private func handleReplayBufferFinished(token: String, isLast: Bool) {
        guard activeReplayKey == token else { return }
        scheduledBufferCount = max(0, scheduledBufferCount - 1)
        if isLast || scheduledBufferCount == 0 {
            activeReplayKey = nil
            setPlayingFlag(false)
            onReplayStateChanged?(nil)
        }
    }

    private func stopReplayInternal() {
        replayTask?.cancel()
        replayTask = nil
        if activeReplayKey != nil {
            activeReplayKey = nil
            onReplayStateChanged?(nil)
        }
    }

    private func setPlayingFlag(_ playing: Bool) {
        let previous = playingStateLock.withLock { current -> Bool in
            let old = current
            current = playing
            return old
        }
        if previous != playing {
            onPlaybackStateChanged?(playing)
        }
    }

    private func decodeAudioData(_ data: Data, fileExtension: String) -> AVAudioPCMBuffer? {
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let safeExt = ext.isEmpty ? "mp3" : ext
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wl-\(UUID().uuidString)")
            .appendingPathExtension(safeExt)

        do {
            try data.write(to: tempURL, options: .atomic)
        } catch {
            return nil
        }

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        guard let audioFile = try? AVAudioFile(forReading: tempURL) else {
            return nil
        }

        let sourceFormat = audioFile.processingFormat
        let sourceFrameCount = AVAudioFrameCount(audioFile.length)
        guard sourceFrameCount > 0,
              let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceFrameCount) else {
            return nil
        }

        do {
            try audioFile.read(into: sourceBuffer)
        } catch {
            return nil
        }

        if sourceFormat == playbackFormat {
            return sourceBuffer
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: playbackFormat) else {
            return nil
        }

        let ratio = playbackFormat.sampleRate / sourceFormat.sampleRate
        let outCapacity = max(256, AVAudioFrameCount(Double(sourceBuffer.frameLength) * ratio) + 128)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: outCapacity) else {
            return nil
        }

        var provided = false
        var convertError: NSError?
        let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }

        guard status != .error, convertError == nil, outBuffer.frameLength > 0 else {
            return nil
        }
        return outBuffer
    }
}

import Foundation
import Speech

enum SpeechASRResultError: LocalizedError, Sendable {
    case permissionDenied
    case recognizerUnavailable
    case emptyTranscript

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "请在系统设置中允许语音识别权限"
        case .recognizerUnavailable:
            return "当前设备语音识别不可用"
        case .emptyTranscript:
            return "未识别到清晰语音"
        }
    }
}

/// Native iOS `SFSpeechRecognizer` service (`zh-CN`) for zero-cost local speech-to-text
/// on WAV audio captured by `VoiceCaptureEngine`.
final class SpeechRecognizerService: @unchecked Sendable {
    func requestAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }

        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func transcribeWAV(_ wavData: Data, localeIdentifier: String = "zh-CN") async throws -> String {
        let authorized = await requestAuthorization()
        guard authorized else {
            throw SpeechASRResultError.permissionDenied
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              recognizer.isAvailable else {
            throw SpeechASRResultError.recognizerUnavailable
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wl-asr-\(UUID().uuidString).wav")
        try wavData.write(to: tempURL, options: .atomic)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let request = SFSpeechURLRecognitionRequest(url: tempURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = false
        }

        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            let task = recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let error {
                    resumed = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal {
                    resumed = true
                    let text = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        continuation.resume(throwing: SpeechASRResultError.emptyTranscript)
                    } else {
                        continuation.resume(returning: text)
                    }
                }
            }

            Task {
                try? await Task.sleep(for: .seconds(15))
                if !resumed {
                    resumed = true
                    task.cancel()
                    continuation.resume(throwing: SpeechASRResultError.emptyTranscript)
                }
            }
        }
    }
}

import Foundation

/// Outgoing WebSocket frames sent from iOS to the Windows FastAPI gateway.
enum WSOutgoingMessage: Sendable {
    case textInput(turnId: String, text: String, ttsEnabled: Bool)
    case audioInput(turnId: String, format: String = "wav", dataB64: String, ttsEnabled: Bool)
    case abort(turnId: String)

    func encodeJSONString() throws -> String {
        let payload: [String: Any]
        switch self {
        case .textInput(let turnId, let text, let ttsEnabled):
            payload = [
                "type": "text_input",
                "turn_id": turnId,
                "text": text,
                "tts_enabled": ttsEnabled
            ]
        case .audioInput(let turnId, let format, let dataB64, let ttsEnabled):
            payload = [
                "type": "audio_input",
                "turn_id": turnId,
                "format": format,
                "data_b64": dataB64,
                "tts_enabled": ttsEnabled
            ]
        case .abort(let turnId):
            payload = [
                "type": "abort",
                "turn_id": turnId
            ]
        }

        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let string = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "WSOutgoingMessage", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode UTF-8 JSON"])
        }
        return string
    }
}

/// Payload carried by `audio_chunk` frames from the Windows gateway.
struct AudioChunkPayload: Sendable, Equatable {
    let turnId: String
    let seq: Int
    let format: String
    let dataB64: String?
    let audioUrl: String?
}

/// Payload carried by `turn_done` frames from the Windows gateway.
struct TurnDonePayload: Sendable, Equatable {
    let turnId: String
    let contentRaw: String?
    let contentDisplay: String?
    let audioFiles: [AudioFileItem]
    let ttfbMs: Int?
    let tokPerSec: Double?
    let aborted: Bool
}

/// Incoming WebSocket events sent from the Windows FastAPI gateway to iOS.
enum WSIncomingEvent: Sendable {
    case asrResult(turnId: String, text: String)
    case textDelta(turnId: String, delta: String)
    case audioChunk(AudioChunkPayload)
    case turnDone(TurnDonePayload)
    case error(turnId: String?, message: String)
    case pong
    case unknown(type: String)

    static func parse(from text: String) throws -> WSIncomingEvent {
        guard let data = text.data(using: .utf8) else {
            return .unknown(type: "invalid_utf8")
        }
        return try parse(from: data)
    }

    static func parse(from data: Data) throws -> WSIncomingEvent {
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unknown(type: "non_object")
        }

        let type = (dict["type"] as? String ?? "").lowercased()
        let turnId = dict["turn_id"] as? String ?? ""

        switch type {
        case "asr_result":
            let text = dict["text"] as? String
                ?? dict["transcript"] as? String
                ?? ""
            return .asrResult(turnId: turnId, text: text)

        case "text_delta":
            let delta = dict["delta"] as? String
                ?? dict["text"] as? String
                ?? dict["content"] as? String
                ?? ""
            return .textDelta(turnId: turnId, delta: delta)

        case "audio_chunk":
            let seq = (dict["seq"] as? NSNumber)?.intValue ?? 0
            let format = dict["format"] as? String ?? "mp3"
            let dataB64 = dict["data_b64"] as? String
            let audioUrl = dict["audio_url"] as? String ?? dict["url"] as? String
            return .audioChunk(
                AudioChunkPayload(
                    turnId: turnId,
                    seq: seq,
                    format: format,
                    dataB64: dataB64,
                    audioUrl: audioUrl
                )
            )

        case "turn_done":
            let contentRaw = dict["content_raw"] as? String ?? dict["text"] as? String
            let contentDisplay = dict["content_display"] as? String
            let ttfbMs = (dict["ttfb_ms"] as? NSNumber)?.intValue
            let tokPerSec = (dict["tok_per_sec"] as? NSNumber)?.doubleValue
                ?? (dict["tokens_per_sec"] as? NSNumber)?.doubleValue
            let aborted = dict["aborted"] as? Bool ?? false

            var audioFiles: [AudioFileItem] = []
            if let rawFiles = dict["audio_files"],
               JSONSerialization.isValidJSONObject(rawFiles),
               let filesData = try? JSONSerialization.data(withJSONObject: rawFiles),
               let decoded = try? JSONDecoder().decode([AudioFileItem].self, from: filesData) {
                audioFiles = decoded.sorted { $0.seq < $1.seq }
            }

            return .turnDone(
                TurnDonePayload(
                    turnId: turnId,
                    contentRaw: contentRaw,
                    contentDisplay: contentDisplay,
                    audioFiles: audioFiles,
                    ttfbMs: ttfbMs,
                    tokPerSec: tokPerSec,
                    aborted: aborted
                )
            )

        case "error":
            let message = dict["message"] as? String
                ?? dict["detail"] as? String
                ?? dict["error"] as? String
                ?? "未知服务端错误"
            return .error(turnId: turnId.isEmpty ? nil : turnId, message: message)

        case "pong":
            return .pong

        default:
            return .unknown(type: type)
        }
    }
}

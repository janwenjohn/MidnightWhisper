import Foundation

enum FishTTSError: LocalizedError, Sendable {
    case missingAPIKey
    case missingVoiceId
    case invalidURL(String)
    case httpStatus(Int, String)
    case liveStreamFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 Fish Audio API Key"
        case .missingVoiceId:
            return "当前语音角色未设置 Reference ID"
        case .invalidURL(let url):
            return "无效的 Fish Audio 地址：\(url)"
        case .httpStatus(let code, let detail):
            switch code {
            case 401, 403:
                return "Fish Audio 鉴权失败 (\(code))，请检查 API Key"
            case 402:
                return "Fish Audio 余额不足 (402)：请确认模型 Header 为 s3-pro-free"
            case 404:
                return "音色 Reference ID 不存在 (404)"
            case 429:
                return "Fish Audio 请求过频 (429)，稍后重试"
            default:
                return detail.isEmpty ? "Fish Audio 错误 (\(code))" : "Fish Audio 错误 (\(code))：\(detail)"
            }
        case .liveStreamFailed(let detail):
            return "Fish Audio 实时语音流中断：\(detail)"
        }
    }
}

// MARK: - Pure Swift MessagePack Codec (for wss://api.fish.audio/v1/tts/live)

enum MsgPackValue: Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case binary(Data)
    case array([MsgPackValue])
    case map([String: MsgPackValue])

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var binaryValue: Data? {
        if case .binary(let d) = self { return d }
        return nil
    }

    var mapValue: [String: MsgPackValue]? {
        if case .map(let m) = self { return m }
        return nil
    }
}

enum MsgPackCodec {
    static func encode(_ value: MsgPackValue) -> Data {
        var out = Data()
        encode(value, into: &out)
        return out
    }

    private static func encode(_ value: MsgPackValue, into out: inout Data) {
        switch value {
        case .null:
            out.append(0xc0)
        case .bool(let b):
            out.append(b ? 0xc3 : 0xc2)
        case .int(let i):
            if i >= 0 && i <= 127 {
                out.append(UInt8(i))
            } else if i >= -32 && i < 0 {
                out.append(UInt8(bitPattern: Int8(i)))
            } else if i >= Int64(Int8.min) && i <= Int64(Int8.max) {
                out.append(0xd0)
                out.append(UInt8(bitPattern: Int8(i)))
            } else if i >= Int64(Int16.min) && i <= Int64(Int16.max) {
                out.append(0xd1)
                appendBigEndian(Int16(i), to: &out)
            } else if i >= Int64(Int32.min) && i <= Int64(Int32.max) {
                out.append(0xd2)
                appendBigEndian(Int32(i), to: &out)
            } else {
                out.append(0xd3)
                appendBigEndian(i, to: &out)
            }
        case .uint(let u):
            if u <= 127 {
                out.append(UInt8(u))
            } else if u <= UInt64(UInt8.max) {
                out.append(0xcc)
                out.append(UInt8(u))
            } else if u <= UInt64(UInt16.max) {
                out.append(0xcd)
                appendBigEndian(UInt16(u), to: &out)
            } else if u <= UInt64(UInt32.max) {
                out.append(0xce)
                appendBigEndian(UInt32(u), to: &out)
            } else {
                out.append(0xcf)
                appendBigEndian(u, to: &out)
            }
        case .double(let d):
            out.append(0xcb)
            appendBigEndian(d.bitPattern, to: &out)
        case .string(let s):
            let utf8 = Data(s.utf8)
            let count = utf8.count
            if count <= 31 {
                out.append(0xa0 | UInt8(count))
            } else if count <= Int(UInt8.max) {
                out.append(0xd9)
                out.append(UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xda)
                appendBigEndian(UInt16(count), to: &out)
            } else {
                out.append(0xdb)
                appendBigEndian(UInt32(count), to: &out)
            }
            out.append(utf8)
        case .binary(let data):
            let count = data.count
            if count <= Int(UInt8.max) {
                out.append(0xc4)
                out.append(UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xc5)
                appendBigEndian(UInt16(count), to: &out)
            } else {
                out.append(0xc6)
                appendBigEndian(UInt32(count), to: &out)
            }
            out.append(data)
        case .array(let items):
            let count = items.count
            if count <= 15 {
                out.append(0x90 | UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xdc)
                appendBigEndian(UInt16(count), to: &out)
            } else {
                out.append(0xdd)
                appendBigEndian(UInt32(count), to: &out)
            }
            for item in items {
                encode(item, into: &out)
            }
        case .map(let dict):
            let count = dict.count
            if count <= 15 {
                out.append(0x80 | UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xde)
                appendBigEndian(UInt16(count), to: &out)
            } else {
                out.append(0xdf)
                appendBigEndian(UInt32(count), to: &out)
            }
            for (k, v) in dict {
                encode(.string(k), into: &out)
                encode(v, into: &out)
            }
        }
    }

    static func decode(_ data: Data) -> MsgPackValue? {
        var offset = 0
        return decodeValue(from: data, offset: &offset)
    }

    private static func decodeValue(from data: Data, offset: inout Int) -> MsgPackValue? {
        guard offset < data.count else { return nil }
        let byte = data[offset]
        offset += 1

        switch byte {
        case 0x00...0x7f:
            return .uint(UInt64(byte))
        case 0x80...0x8f:
            return decodeMap(count: Int(byte & 0x0f), from: data, offset: &offset)
        case 0x90...0x9f:
            return decodeArray(count: Int(byte & 0x0f), from: data, offset: &offset)
        case 0xa0...0xbf:
            return decodeString(count: Int(byte & 0x1f), from: data, offset: &offset)
        case 0xc0:
            return .null
        case 0xc2:
            return .bool(false)
        case 0xc3:
            return .bool(true)
        case 0xc4:
            guard let len = readUInt8(from: data, offset: &offset) else { return nil }
            return decodeBinary(count: Int(len), from: data, offset: &offset)
        case 0xc5:
            guard let len = readUInt16(from: data, offset: &offset) else { return nil }
            return decodeBinary(count: Int(len), from: data, offset: &offset)
        case 0xc6:
            guard let len = readUInt32(from: data, offset: &offset) else { return nil }
            return decodeBinary(count: Int(len), from: data, offset: &offset)
        case 0xca:
            guard let bits = readUInt32(from: data, offset: &offset) else { return nil }
            return .double(Double(Float(bitPattern: bits)))
        case 0xcb:
            guard let bits = readUInt64(from: data, offset: &offset) else { return nil }
            return .double(Double(bitPattern: bits))
        case 0xcc:
            guard let v = readUInt8(from: data, offset: &offset) else { return nil }
            return .uint(UInt64(v))
        case 0xcd:
            guard let v = readUInt16(from: data, offset: &offset) else { return nil }
            return .uint(UInt64(v))
        case 0xce:
            guard let v = readUInt32(from: data, offset: &offset) else { return nil }
            return .uint(UInt64(v))
        case 0xcf:
            guard let v = readUInt64(from: data, offset: &offset) else { return nil }
            return .uint(v)
        case 0xd0:
            guard let v = readUInt8(from: data, offset: &offset) else { return nil }
            return .int(Int64(Int8(bitPattern: v)))
        case 0xd1:
            guard let v = readUInt16(from: data, offset: &offset) else { return nil }
            return .int(Int64(Int16(bitPattern: v)))
        case 0xd2:
            guard let v = readUInt32(from: data, offset: &offset) else { return nil }
            return .int(Int64(Int32(bitPattern: v)))
        case 0xd3:
            guard let v = readUInt64(from: data, offset: &offset) else { return nil }
            return .int(Int64(bitPattern: v))
        case 0xd9:
            guard let len = readUInt8(from: data, offset: &offset) else { return nil }
            return decodeString(count: Int(len), from: data, offset: &offset)
        case 0xda:
            guard let len = readUInt16(from: data, offset: &offset) else { return nil }
            return decodeString(count: Int(len), from: data, offset: &offset)
        case 0xdb:
            guard let len = readUInt32(from: data, offset: &offset) else { return nil }
            return decodeString(count: Int(len), from: data, offset: &offset)
        case 0xdc:
            guard let len = readUInt16(from: data, offset: &offset) else { return nil }
            return decodeArray(count: Int(len), from: data, offset: &offset)
        case 0xdd:
            guard let len = readUInt32(from: data, offset: &offset) else { return nil }
            return decodeArray(count: Int(len), from: data, offset: &offset)
        case 0xde:
            guard let len = readUInt16(from: data, offset: &offset) else { return nil }
            return decodeMap(count: Int(len), from: data, offset: &offset)
        case 0xdf:
            guard let len = readUInt32(from: data, offset: &offset) else { return nil }
            return decodeMap(count: Int(len), from: data, offset: &offset)
        case 0xe0...0xff:
            return .int(Int64(Int8(bitPattern: byte)))
        default:
            return nil
        }
    }

    private static func decodeString(count: Int, from data: Data, offset: inout Int) -> MsgPackValue? {
        guard count >= 0, offset + count <= data.count else { return nil }
        let slice = data.subdata(in: offset..<(offset + count))
        offset += count
        return .string(String(data: slice, encoding: .utf8) ?? "")
    }

    private static func decodeBinary(count: Int, from data: Data, offset: inout Int) -> MsgPackValue? {
        guard count >= 0, offset + count <= data.count else { return nil }
        let slice = data.subdata(in: offset..<(offset + count))
        offset += count
        return .binary(slice)
    }

    private static func decodeArray(count: Int, from data: Data, offset: inout Int) -> MsgPackValue? {
        var result: [MsgPackValue] = []
        result.reserveCapacity(count)
        for _ in 0..<count {
            guard let item = decodeValue(from: data, offset: &offset) else { return nil }
            result.append(item)
        }
        return .array(result)
    }

    private static func decodeMap(count: Int, from data: Data, offset: inout Int) -> MsgPackValue? {
        var result: [String: MsgPackValue] = [:]
        result.reserveCapacity(count)
        for _ in 0..<count {
            guard let keyVal = decodeValue(from: data, offset: &offset),
                  let val = decodeValue(from: data, offset: &offset) else {
                return nil
            }
            if let keyStr = keyVal.stringValue {
                result[keyStr] = val
            }
        }
        return .map(result)
    }

    private static func readUInt8(from data: Data, offset: inout Int) -> UInt8? {
        guard offset + 1 <= data.count else { return nil }
        let v = data[offset]
        offset += 1
        return v
    }

    private static func readUInt16(from data: Data, offset: inout Int) -> UInt16? {
        guard offset + 2 <= data.count else { return nil }
        let v = (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
        offset += 2
        return v
    }

    private static func readUInt32(from data: Data, offset: inout Int) -> UInt32? {
        guard offset + 4 <= data.count else { return nil }
        let v = (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
        offset += 4
        return v
    }

    private static func readUInt64(from data: Data, offset: inout Int) -> UInt64? {
        guard offset + 8 <= data.count else { return nil }
        var v: UInt64 = 0
        for i in 0..<8 {
            v = (v << 8) | UInt64(data[offset + i])
        }
        offset += 8
        return v
    }

    private static func appendBigEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { ptr in
            data.append(contentsOf: ptr)
        }
    }
}

// MARK: - Realtime WebSocket TTS Session (`wss://api.fish.audio/v1/tts/live`)

/// Bidirectional realtime Fish Audio WebSocket TTS session.
/// Streams LLM text tokens directly via `sendText` + `flush`, and yields raw 44.1kHz PCM16LE
/// audio frames in real time as Fish Audio synthesizes them.
actor FishAudioLiveSession {
    static let pcmSampleRate: Int = 44_100

    private let task: URLSessionWebSocketTask
    private var receiveTask: Task<Void, Never>?
    private var finishContinuation: CheckedContinuation<Void, Error>?
    private var isClosed = false
    private var trailingOddByte: UInt8?

    init(
        baseURL: String,
        apiKey: String,
        model: String,
        referenceId: String,
        lowLatencyForPaidModel: Bool,
        session: URLSession
    ) throws {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else {
            throw FishTTSError.missingAPIKey
        }
        let cleanRef = referenceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRef.isEmpty else {
            throw FishTTSError.missingVoiceId
        }
        guard let wsURL = FishAudioTTSClient.liveWebSocketURL(baseURL: baseURL) else {
            throw FishTTSError.invalidURL(baseURL)
        }

        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? FishTTSModelOption.s3ProFree.rawValue
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        var req = URLRequest(url: wsURL)
        req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        req.setValue(cleanModel, forHTTPHeaderField: "model")

        let wsTask = session.webSocketTask(with: req)
        wsTask.maximumMessageSize = 16 * 1024 * 1024
        self.task = wsTask
        wsTask.resume()

        var requestMap: [String: MsgPackValue] = [
            "text": .string(""),
            "reference_id": .string(cleanRef),
            "language": .string("zh"),
            "format": .string("pcm"),
            "sample_rate": .int(Int64(Self.pcmSampleRate)),
            "chunk_length": .int(100),
            "temperature": .double(0.7),
            "top_p": .double(0.7),
            "normalize": .bool(true)
        ]

        if lowLatencyForPaidModel && cleanModel != FishTTSModelOption.s3ProFree.rawValue {
            requestMap["latency"] = .string("low")
        } else {
            requestMap["latency"] = .string("balanced")
        }

        let startFrame = MsgPackCodec.encode(.map([
            "event": .string("start"),
            "request": .map(requestMap)
        ]))
        wsTask.send(.data(startFrame)) { _ in }
    }

    func startReceiving(onPCMChunk: @escaping @Sendable (Data) async -> Void) {
        receiveTask = Task { [weak self] in
            guard let self else { return }
            await self.receiveLoop(onPCMChunk: onPCMChunk)
        }
    }

    func sendText(_ text: String) async throws {
        guard !isClosed, !text.isEmpty else { return }
        let frame = MsgPackCodec.encode(.map([
            "event": .string("text"),
            "text": .string(text)
        ]))
        try await task.send(.data(frame))
    }

    func sendFlush() async throws {
        guard !isClosed else { return }
        let frame = MsgPackCodec.encode(.map([
            "event": .string("flush")
        ]))
        try await task.send(.data(frame))
    }

    func sendStopAndWait() async throws {
        if !isClosed {
            let frame = MsgPackCodec.encode(.map([
                "event": .string("stop")
            ]))
            try? await task.send(.data(frame))
        }
        guard !isClosed else { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            if isClosed {
                cont.resume()
            } else {
                finishContinuation = cont
            }
        }
    }

    func cancel() {
        isClosed = true
        receiveTask?.cancel()
        receiveTask = nil
        task.cancel(with: .goingAway, reason: nil)
        if let cont = finishContinuation {
            finishContinuation = nil
            cont.resume()
        }
    }

    private func receiveLoop(onPCMChunk: @escaping @Sendable (Data) async -> Void) async {
        while !Task.isCancelled && !isClosed {
            do {
                let message = try await task.receive()
                let rawData: Data
                switch message {
                case .data(let d):
                    rawData = d
                case .string(let s):
                    rawData = Data(s.utf8)
                @unknown default:
                    continue
                }

                guard let decoded = MsgPackCodec.decode(rawData)?.mapValue,
                      let event = decoded["event"]?.stringValue else {
                    continue
                }

                switch event {
                case "audio":
                    if let audioBytes = decoded["audio"]?.binaryValue, !audioBytes.isEmpty {
                        let aligned = alignPCM16Bytes(audioBytes)
                        if !aligned.isEmpty {
                            await onPCMChunk(aligned)
                        }
                    }
                case "finish":
                    complete(error: nil)
                    return
                case "error":
                    let msg = decoded["message"]?.stringValue ?? "服务端返回错误"
                    complete(error: FishTTSError.liveStreamFailed(msg))
                    return
                default:
                    break
                }
            } catch {
                if !isClosed && !Task.isCancelled {
                    complete(error: error)
                }
                return
            }
        }
    }

    /// Ensures every chunk passed to `AudioStreamPlayer` has an even byte count (16-bit PCM sample alignment).
    private func alignPCM16Bytes(_ incoming: Data) -> Data {
        var combined = Data()
        if let carry = trailingOddByte {
            combined.append(carry)
            trailingOddByte = nil
        }
        combined.append(incoming)
        if combined.count % 2 != 0 {
            trailingOddByte = combined.removeLast()
        }
        return combined
    }

    private func complete(error: Error?) {
        isClosed = true
        task.cancel(with: .normalClosure, reason: nil)
        if let cont = finishContinuation {
            finishContinuation = nil
            if let error {
                cont.resume(throwing: error)
            } else {
                cont.resume()
            }
        }
    }
}

// MARK: - Direct Fish Audio Client (WebSocket Realtime + HTTP Fallback)

final class FishAudioTTSClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    static func ttsEndpointURL(baseURL: String) -> URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.isEmpty {
            trimmed = AppConfigStore.defaultFishAudioBaseURL
        }
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        if trimmed.lowercased().hasSuffix("/v1/tts") {
            return URL(string: trimmed)
        }
        return URL(string: "\(trimmed)/v1/tts")
    }

    static func liveWebSocketURL(baseURL: String) -> URL? {
        guard let httpURL = ttsEndpointURL(baseURL: baseURL),
              var components = URLComponents(url: httpURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = (components.scheme?.lowercased() == "http") ? "ws" : "wss"
        components.path = "/v1/tts/live"
        return components.url
    }

    /// Opens a bidirectional realtime WebSocket TTS session (`wss://api.fish.audio/v1/tts/live`).
    func openLiveSession(
        referenceId: String,
        model: String,
        apiKey: String,
        baseURL: String,
        lowLatencyForPaidModel: Bool
    ) throws -> FishAudioLiveSession {
        try FishAudioLiveSession(
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            referenceId: referenceId,
            lowLatencyForPaidModel: lowLatencyForPaidModel,
            session: session
        )
    }

    /// HTTP fallback `POST /v1/tts` tuned for low-latency conversational synthesis.
    func synthesize(
        text: String,
        referenceId: String,
        model: String,
        apiKey: String,
        baseURL: String,
        lowLatencyForPaidModel: Bool
    ) async throws -> Data {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else {
            throw FishTTSError.missingAPIKey
        }
        let cleanRef = referenceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRef.isEmpty else {
            throw FishTTSError.missingVoiceId
        }
        guard let url = Self.ttsEndpointURL(baseURL: baseURL) else {
            throw FishTTSError.invalidURL(baseURL)
        }

        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? FishTTSModelOption.s3ProFree.rawValue
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        var body: [String: Any] = [
            "text": text,
            "reference_id": cleanRef,
            "language": "zh",
            "format": "mp3",
            "mp3_bitrate": 128,
            "temperature": 0.7,
            "top_p": 0.7,
            "chunk_length": 100,
            "normalize": true
        ]

        if lowLatencyForPaidModel && cleanModel != FishTTSModelOption.s3ProFree.rawValue {
            body["latency"] = "low"
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(cleanModel, forHTTPHeaderField: "model")

        let (data, response) = try await session.data(for: req)
        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse else {
            throw FishTTSError.invalidURL(url.absoluteString)
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw FishTTSError.httpStatus(http.statusCode, detail)
        }
        return data
    }
}

import Foundation

enum APIError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpStatus(Int, String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "无效的服务端地址：\(url)"
        case .httpStatus(let code, let detail):
            return detail.isEmpty ? "服务器返回错误 (\(code))" : "服务器错误 (\(code))：\(detail)"
        case .decodingFailed(let detail):
            return "响应解析失败：\(detail)"
        }
    }
}

/// Pure URLSession REST client for the Windows FastAPI companion gateway.
final class APIClient: Sendable {
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(timeoutSeconds: TimeInterval = 12) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = max(timeoutSeconds, 30)
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    /// Normalizes user-entered LAN / Tailscale base URLs (e.g. `192.168.1.100:8080/` -> `http://192.168.1.100:8080`).
    static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        return trimmed
    }

    /// Converts an HTTP(S) gateway base URL into the corresponding WebSocket URL for `/ws/{session_id}`.
    static func webSocketURL(baseURL: String, sessionId: String) -> URL? {
        let normalized = normalizeBaseURL(baseURL)
        guard var components = URLComponents(string: normalized) else { return nil }
        if components.scheme?.lowercased() == "https" {
            components.scheme = "wss"
        } else {
            components.scheme = "ws"
        }
        let encodedSession = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        let existingPath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(existingPath)/ws/\(encodedSession)"
        return components.url
    }

    // MARK: - Health

    func checkHealth(baseURL: String) async throws -> HealthStatus {
        let clock = ContinuousClock()
        let start = clock.now
        let data = try await request(baseURL: baseURL, path: "/api/health", method: "GET")
        let elapsed = start.duration(to: clock.now)
        let rttMs = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return HealthStatus(
                isHealthy: true,
                status: "ok",
                splashStatus: "ready",
                modelName: "Qwen4",
                tokensPerSecond: nil,
                rttMs: rttMs
            )
        }

        let status = (obj["status"] as? String ?? "ok")
        let splashStatus = (obj["splash_status"] as? String)
            ?? (obj["splash"] as? String)
            ?? (obj["llm_status"] as? String)
            ?? "ready"
        let modelName = (obj["model"] as? String)
            ?? (obj["model_name"] as? String)
            ?? "Qwen4"
        let tps = (obj["tokens_per_sec"] as? NSNumber)?.doubleValue
            ?? (obj["tok_per_sec"] as? NSNumber)?.doubleValue
        let healthy = status.lowercased() == "ok" || status.lowercased() == "healthy" || (obj["ok"] as? Bool == true)

        return HealthStatus(
            isHealthy: healthy,
            status: status,
            splashStatus: splashStatus,
            modelName: modelName,
            tokensPerSecond: tps,
            rttMs: rttMs
        )
    }

    // MARK: - Personas

    func fetchPersonas(baseURL: String) async throws -> [Persona] {
        let data = try await request(baseURL: baseURL, path: "/api/personas", method: "GET")
        return try decodeCollection(Persona.self, from: data, wrapperKeys: ["personas", "items", "data"])
    }

    func createPersona(baseURL: String, payload: PersonaPayload) async throws -> Persona {
        let body = try encoder.encode(payload)
        let data = try await request(baseURL: baseURL, path: "/api/personas", method: "POST", body: body)
        return try decodeSingle(Persona.self, from: data, wrapperKeys: ["persona", "data"])
    }

    func updatePersona(baseURL: String, id: String, payload: PersonaPayload) async throws -> Persona {
        let body = try encoder.encode(payload)
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let data = try await request(baseURL: baseURL, path: "/api/personas/\(encodedId)", method: "PUT", body: body)
        return try decodeSingle(Persona.self, from: data, wrapperKeys: ["persona", "data"])
    }

    func deletePersona(baseURL: String, id: String) async throws {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        _ = try await request(baseURL: baseURL, path: "/api/personas/\(encodedId)", method: "DELETE")
    }

    // MARK: - Sessions & Messages

    func fetchSessions(baseURL: String) async throws -> [ChatSession] {
        let data = try await request(baseURL: baseURL, path: "/api/sessions", method: "GET")
        return try decodeCollection(ChatSession.self, from: data, wrapperKeys: ["sessions", "items", "data"])
    }

    func createSession(baseURL: String, personaId: String, title: String? = nil) async throws -> ChatSession {
        var dict: [String: Any] = ["persona_id": personaId]
        if let title, !title.isEmpty {
            dict["title"] = title
        }
        let body = try JSONSerialization.data(withJSONObject: dict)
        let data = try await request(baseURL: baseURL, path: "/api/sessions", method: "POST", body: body)
        return try decodeSingle(ChatSession.self, from: data, wrapperKeys: ["session", "data"])
    }

    func deleteSession(baseURL: String, id: String) async throws {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        _ = try await request(baseURL: baseURL, path: "/api/sessions/\(encodedId)", method: "DELETE")
    }

    func fetchMessages(baseURL: String, sessionId: String) async throws -> [ChatMessage] {
        let encodedId = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        let data = try await request(baseURL: baseURL, path: "/api/sessions/\(encodedId)/messages", method: "GET")
        return try decodeCollection(ChatMessage.self, from: data, wrapperKeys: ["messages", "items", "data"])
    }

    func fetchAudio(baseURL: String, sessionId: String, item: AudioFileItem) async throws -> Data {
        if let direct = item.url, !direct.isEmpty {
            if direct.hasPrefix("http://") || direct.hasPrefix("https://") {
                return try await rawGet(urlString: direct)
            }
            let path = direct.hasPrefix("/") ? direct : "/\(direct)"
            return try await request(baseURL: baseURL, path: path, method: "GET")
        }
        let encodedSession = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        let encodedFile = item.filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.filename
        return try await request(baseURL: baseURL, path: "/api/audio/\(encodedSession)/\(encodedFile)", method: "GET")
    }

    func deleteAllData(baseURL: String) async throws {
        _ = try await request(baseURL: baseURL, path: "/api/data/all", method: "DELETE")
    }

    // MARK: - Helpers

    private func request(
        baseURL: String,
        path: String,
        method: String,
        body: Data? = nil
    ) async throws -> Data {
        let normalized = Self.normalizeBaseURL(baseURL)
        guard !normalized.isEmpty, let url = URL(string: "\(normalized)\(path)") else {
            throw APIError.invalidURL(baseURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidURL(url.absoluteString)
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = extractErrorMessage(from: data)
            throw APIError.httpStatus(http.statusCode, detail)
        }
        return data
    }

    private func rawGet(urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL(urlString)
        }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidURL(urlString)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpStatus(http.statusCode, extractErrorMessage(from: data))
        }
        return data
    }

    private func extractErrorMessage(from data: Data) -> String {
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let detail = dict["detail"] as? String { return detail }
            if let message = dict["message"] as? String { return message }
            if let error = dict["error"] as? String { return error }
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func decodeCollection<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        wrapperKeys: [String]
    ) throws -> [T] {
        if let direct = try? decoder.decode([T].self, from: data) {
            return direct
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in wrapperKeys {
                if let sub = obj[key], JSONSerialization.isValidJSONObject(sub) {
                    let subData = try JSONSerialization.data(withJSONObject: sub)
                    return try decoder.decode([T].self, from: subData)
                }
            }
        }
        do {
            return try decoder.decode([T].self, from: data)
        } catch {
            throw APIError.decodingFailed(error.localizedDescription)
        }
    }

    private func decodeSingle<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        wrapperKeys: [String]
    ) throws -> T {
        if let direct = try? decoder.decode(T.self, from: data) {
            return direct
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in wrapperKeys {
                if let sub = obj[key], JSONSerialization.isValidJSONObject(sub) {
                    let subData = try JSONSerialization.data(withJSONObject: sub)
                    return try decoder.decode(T.self, from: subData)
                }
            }
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decodingFailed(error.localizedDescription)
        }
    }
}

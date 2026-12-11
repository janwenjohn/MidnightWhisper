import Foundation

enum SplashLLMError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpError(Int, String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "无效的 Mac Splash 地址：\(raw)"
        case .httpError(let code, let detail):
            return detail.isEmpty ? "Splash 接口错误 (\(code))" : "Splash 错误 (\(code))：\(detail)"
        case .cancelled:
            return "已中止生成"
        }
    }
}

struct SplashDeltaEvent: Sendable {
    let contentDelta: String?
    let reasoningDelta: String?
}

struct SplashModelInfo: Identifiable, Hashable, Sendable {
    let id: String
}

/// Direct OpenAI-compatible SSE client talking straight to Mac mini Splash (`http://<MAC_IP>:8000/v1`).
final class SplashLLMClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        if !trimmed.lowercased().hasSuffix("/v1") {
            trimmed += "/v1"
        }
        return trimmed
    }

    // MARK: - Models & Connectivity Check

    func fetchModelsAndHealth(baseURL: String, apiKey: String?) async throws -> (HealthStatus, [SplashModelInfo]) {
        let normalized = Self.normalizeBaseURL(baseURL)
        guard !normalized.isEmpty, let url = URL(string: "\(normalized)/models") else {
            throw SplashLLMError.invalidURL(baseURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 8
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let clock = ContinuousClock()
        let start = clock.now
        let (data, response) = try await session.data(for: req)
        let elapsed = start.duration(to: clock.now)
        let rttMs = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))

        guard let http = response as? HTTPURLResponse else {
            throw SplashLLMError.invalidURL(url.absoluteString)
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw SplashLLMError.httpError(http.statusCode, detail)
        }

        var models: [SplashModelInfo] = []
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = obj["data"] as? [[String: Any]] {
            models = list.compactMap { item in
                guard let id = item["id"] as? String, !id.isEmpty else { return nil }
                return SplashModelInfo(id: id)
            }
        }

        let firstModel = models.first?.id ?? "Qwen4-35B-A3B"
        let health = HealthStatus(
            isHealthy: true,
            status: "ok",
            splashStatus: "ready",
            modelName: firstModel,
            tokensPerSecond: nil,
            rttMs: rttMs
        )
        return (health, models)
    }

    // MARK: - Direct SSE Streaming Chat Completion

    func streamChat(
        baseURL: String,
        apiKey: String?,
        model: String,
        messages: [[String: String]],
        temperature: Double,
        reasoningEffort: String,
        onDelta: @escaping @Sendable (SplashDeltaEvent) async -> Void
    ) async throws {
        let normalized = Self.normalizeBaseURL(baseURL)
        guard !normalized.isEmpty, let url = URL(string: "\(normalized)/chat/completions") else {
            throw SplashLLMError.invalidURL(baseURL)
        }

        var payload: [String: Any] = [
            "model": model.isEmpty ? "default" : model,
            "messages": messages,
            "stream": true,
            "temperature": temperature
        ]

        let normalizedEffort = reasoningEffort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedEffort.isEmpty {
            payload["reasoning_effort"] = normalizedEffort
        }

        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw SplashLLMError.invalidURL(url.absoluteString)
        }
        guard (200..<300).contains(http.statusCode) else {
            var errorBody = ""
            for try await line in bytes.lines {
                errorBody += line
                if errorBody.count > 400 { break }
            }
            throw SplashLLMError.httpError(http.statusCode, errorBody)
        }

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let jsonPart = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonPart == "[DONE]" {
                break
            }
            guard let data = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any] else {
                continue
            }

            let contentDelta = delta["content"] as? String
            let reasoningDelta = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String)
            if (contentDelta != nil && !(contentDelta?.isEmpty ?? true)) ||
                (reasoningDelta != nil && !(reasoningDelta?.isEmpty ?? true)) {
                await onDelta(SplashDeltaEvent(contentDelta: contentDelta, reasoningDelta: reasoningDelta))
            }
        }
    }
}

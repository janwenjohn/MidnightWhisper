import Foundation

enum WSConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case reconnecting(attempt: Int)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .connecting:
            return "连接中"
        case .connected:
            return "已连接"
        case .reconnecting(let attempt):
            return "重连中(\(attempt))"
        }
    }
}

/// Full-duplex WebSocket client over `URLSessionWebSocketTask` with 15s keep-alive ping
/// and exponential backoff auto-reconnect.
actor WebSocketClient {
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var currentBaseURL: String = ""
    private var currentSessionId: String = ""
    private var shouldReconnect = false
    private var reconnectAttempt = 0
    private var connectionToken = UUID()

    private var eventHandler: (@Sendable (WSIncomingEvent) -> Void)?
    private var stateHandler: (@Sendable (WSConnectionState) -> Void)?

    init() {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    func setCallbacks(
        onEvent: @escaping @Sendable (WSIncomingEvent) -> Void,
        onStateChange: @escaping @Sendable (WSConnectionState) -> Void
    ) {
        self.eventHandler = onEvent
        self.stateHandler = onStateChange
    }

    func connect(baseURL: String, sessionId: String) {
        currentBaseURL = baseURL
        currentSessionId = sessionId
        shouldReconnect = true
        reconnectAttempt = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        openSocket(isReconnect: false)
    }

    func disconnect() {
        shouldReconnect = false
        reconnectAttempt = 0
        connectionToken = UUID()
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSocket()
        stateHandler?(.disconnected)
    }

    func send(_ message: WSOutgoingMessage) async throws {
        guard let task else {
            throw NSError(
                domain: "WebSocketClient",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "WebSocket 未连接"]
            )
        }
        let text = try message.encodeJSONString()
        try await task.send(.string(text))
    }

    // MARK: - Internals

    private func openSocket(isReconnect: Bool) {
        teardownSocket()

        guard let url = APIClient.webSocketURL(baseURL: currentBaseURL, sessionId: currentSessionId) else {
            stateHandler?(.disconnected)
            return
        }

        let token = UUID()
        connectionToken = token
        stateHandler?(isReconnect ? .reconnecting(attempt: reconnectAttempt) : .connecting)

        let wsTask = session.webSocketTask(with: url)
        wsTask.maximumMessageSize = 32 * 1024 * 1024
        self.task = wsTask
        wsTask.resume()

        // Mark connected once initial ping succeeds or first frame flows; proactively test with initial ping.
        wsTask.sendPing { [weak self] error in
            Task {
                await self?.handleInitialPingResult(token: token, error: error)
            }
        }

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: wsTask, token: token)
        }

        heartbeatTask = Task { [weak self] in
            await self?.heartbeatLoop(task: wsTask, token: token)
        }
    }

    private func handleInitialPingResult(token: UUID, error: Error?) {
        guard token == connectionToken else { return }
        if error == nil {
            reconnectAttempt = 0
            stateHandler?(.connected)
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, token: UUID) async {
        while !Task.isCancelled && token == connectionToken {
            do {
                let message = try await task.receive()
                if token == connectionToken, reconnectAttempt != 0 {
                    reconnectAttempt = 0
                }
                if token == connectionToken {
                    stateHandler?(.connected)
                }
                switch message {
                case .string(let text):
                    if let event = try? WSIncomingEvent.parse(from: text) {
                        eventHandler?(event)
                    }
                case .data(let data):
                    if let event = try? WSIncomingEvent.parse(from: data) {
                        eventHandler?(event)
                    }
                @unknown default:
                    break
                }
            } catch {
                if token == connectionToken {
                    handleConnectionFailure()
                }
                break
            }
        }
    }

    private func heartbeatLoop(task: URLSessionWebSocketTask, token: UUID) async {
        while !Task.isCancelled && token == connectionToken {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, token == connectionToken else { break }
            let pingFailed = await withCheckedContinuation { continuation in
                task.sendPing { error in
                    continuation.resume(returning: error != nil)
                }
            }
            if pingFailed && token == connectionToken {
                handleConnectionFailure()
                break
            }
        }
    }

    private func handleConnectionFailure() {
        teardownSocket()
        guard shouldReconnect else {
            stateHandler?(.disconnected)
            return
        }

        reconnectAttempt += 1
        let delaySeconds = min(30, 1 << min(reconnectAttempt - 1, 4))
        stateHandler?(.reconnecting(attempt: reconnectAttempt))

        let scheduledToken = connectionToken
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            await self?.performScheduledReconnect(token: scheduledToken)
        }
    }

    private func performScheduledReconnect(token: UUID) {
        guard shouldReconnect, token == connectionToken else { return }
        openSocket(isReconnect: true)
    }

    private func teardownSocket() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }
}

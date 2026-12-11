import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import UIKit

enum CallState: Equatable, Sendable {
    case listening
    case thinking
    case speaking
    case interrupted

    var title: String {
        switch self {
        case .listening: return "正在聆听"
        case .thinking: return "正在思考"
        case .speaking: return "正在说话"
        case .interrupted: return "已秒级打断 · 聆听中"
        }
    }

    var hint: String {
        switch self {
        case .listening: return "直接开口说话 · 停顿自动发送"
        case .thinking: return "正在直连 Mac Splash..."
        case .speaking: return "点击头像光球或直接开口打断"
        case .interrupted: return "0ms 清空队列 · 已中止生成"
        }
    }
}

enum AppLockMode: Equatable, Sendable {
    case setup
    case password
    case biometric
}

/// Limits concurrent Fish Audio TTS requests to 2 so audio streams smoothly without rate-limit spikes.
private actor TTSConcurrencyGate {
    private var activeCount = 0
    private let maxConcurrent: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int = 2) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async {
        if activeCount < maxConcurrent {
            activeCount += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            activeCount = max(0, activeCount - 1)
        }
    }
}

/// Coordinates per-turn streaming text metrics, live WebSocket TTS flushing, and PCM archiving safely under Swift concurrency.
private actor TurnStreamCoordinator {
    private var firstTokenRecorded = false
    private var firstAudioRecorded = false
    private var charCount = 0
    private var liveFlusher = LiveTTSStreamFlusher()
    private var pcmArchive = Data()

    func markFirstTokenIfNeeded() -> Bool {
        if firstTokenRecorded { return false }
        firstTokenRecorded = true
        return true
    }

    func markFirstAudioIfNeeded() -> Bool {
        if firstAudioRecorded { return false }
        firstAudioRecorded = true
        return true
    }

    func appendContent(_ content: String, forwardToLiveTTS: Bool) -> LiveTTSStreamFlusher.Output? {
        charCount += content.count
        guard forwardToLiveTTS else { return nil }
        return liveFlusher.append(content)
    }

    func flushLiveRemainder() -> String? {
        liveFlusher.flushRemainder()
    }

    func appendPCM(_ chunk: Data) {
        pcmArchive.append(chunk)
    }

    func pcmSnapshot() -> Data {
        pcmArchive
    }

    func totalCharCount() -> Int {
        charCount
    }
}

@MainActor
@Observable
final class ChatViewModel {
    private enum DefaultsKey {
        static let splashBaseURL = "wl_splash_base_url"
        static let splashModelId = "wl_splash_model_id"
        static let fishBaseURL = "wl_fish_base_url"
        static let fishLowLatencyPaid = "wl_fish_low_latency_paid"
        static let autoPlayVoice = "wl_auto_play_voice"
        static let hideTTSTags = "wl_hide_tts_tags"
        static let autoBargeIn = "wl_auto_barge_in"
        static let backgroundAudio = "wl_background_audio"
        static let vadSilenceMs = "wl_vad_silence_ms"
        static let faceIDLock = "wl_face_id_lock"
        static let lastPersonaId = "wl_last_persona_id"
        static let lastSessionId = "wl_last_session_id"
        static let ttsSystemPrompt = "wl_global_tts_prompt"
        static let loginPasswordHash = "wl_login_password_hash"
    }

    // MARK: - Persisted Direct Connection Settings

    var splashBaseURL: String {
        didSet { UserDefaults.standard.set(splashBaseURL, forKey: DefaultsKey.splashBaseURL) }
    }

    var splashModelId: String {
        didSet { UserDefaults.standard.set(splashModelId, forKey: DefaultsKey.splashModelId) }
    }

    var fishBaseURL: String {
        didSet { UserDefaults.standard.set(fishBaseURL, forKey: DefaultsKey.fishBaseURL) }
    }

    var fishLowLatencyForPaid: Bool {
        didSet { UserDefaults.standard.set(fishLowLatencyForPaid, forKey: DefaultsKey.fishLowLatencyPaid) }
    }

    var ttsSystemPrompt: String {
        didSet { UserDefaults.standard.set(ttsSystemPrompt, forKey: DefaultsKey.ttsSystemPrompt) }
    }

    var autoPlayVoice: Bool {
        didSet { UserDefaults.standard.set(autoPlayVoice, forKey: DefaultsKey.autoPlayVoice) }
    }

    var hideTTSTags: Bool {
        didSet { UserDefaults.standard.set(hideTTSTags, forKey: DefaultsKey.hideTTSTags) }
    }

    var autoBargeInEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoBargeInEnabled, forKey: DefaultsKey.autoBargeIn)
            voiceCapture.updateLiveSettings(vadSilenceMs: vadSilenceMs, autoBargeIn: autoBargeInEnabled)
        }
    }

    var backgroundAudioEnabled: Bool {
        didSet { UserDefaults.standard.set(backgroundAudioEnabled, forKey: DefaultsKey.backgroundAudio) }
    }

    var vadSilenceMs: Int {
        didSet {
            let clamped = max(400, min(1200, vadSilenceMs))
            if vadSilenceMs != clamped {
                vadSilenceMs = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.vadSilenceMs)
            voiceCapture.updateLiveSettings(vadSilenceMs: clamped, autoBargeIn: autoBargeInEnabled)
        }
    }

    static let minimumPasswordLength: Int = 4

    var faceIDLockEnabled: Bool {
        didSet { UserDefaults.standard.set(faceIDLockEnabled, forKey: DefaultsKey.faceIDLock) }
    }

    var hasConfiguredPassword: Bool {
        !(UserDefaults.standard.string(forKey: DefaultsKey.loginPasswordHash) ?? "").isEmpty
    }

    var isAppLocked: Bool = true
    var lockMode: AppLockMode = .setup
    var hasCompletedInitialLogin: Bool = false
    var isAuthenticatingBiometric: Bool = false
    var lockErrorMessage: String? = nil

    // MARK: - Personas, Multi-Sessions & Messages

    var personas: [Persona] = []
    var selectedPersona: Persona = Persona.presets[0]
    var sessions: [ChatSession] = []
    var currentSession: ChatSession?
    var messages: [ChatMessage] = []

    // Global TTS Models & Voice Presets
    var ttsModels: [FishTTSModelConfig] = []
    var voicePresets: [FishVoicePreset] = []

    var availableModels: [SplashModelInfo] = []
    var healthStatus: HealthStatus?
    var isTestingHealth = false
    var storageSummaryText: String = "0 KB"

    // Composer
    var draftText: String = ""
    var isVoiceInputMode: Bool = false
    var isHoldRecording: Bool = false
    var isHoldCancelZone: Bool = false
    var activeStreamingTurnId: String?

    // Playback & Replay
    var isAudioPlaying: Bool = false
    var replayingMessageId: String?

    // Live Call
    var isCallActive: Bool = false
    var isLiveCallPresented: Bool = false
    var callState: CallState = .listening
    var callSubtitle: String = "“你好呀，我一直在听，随时跟我说。”"
    var micLevel: Float = 0
    var isMuted: Bool = false
    var isSpeakerEnabled: Bool = true
    var lastTtfbSeconds: Double?
    var lastTokensPerSec: Double?

    // Sheets & Toast
    var isPersonaSheetPresented: Bool = false
    var isSettingsPresented: Bool = false
    var toastMessage: String?

    // MARK: - Direct Services (Zero Windows Backend)

    private let store = LocalStore.shared
    private let splashClient = SplashLLMClient()
    private let fishClient = FishAudioTTSClient()
    private let speechRecognizer = SpeechRecognizerService()
    private let audioSession = AudioSessionManager()
    private let voiceCapture = VoiceCaptureEngine()
    private let audioPlayer = AudioStreamPlayer()

    private var currentTurnTask: Task<Void, Never>?
    private var activeLiveSession: FishAudioLiveSession?
    private var toastDismissTask: Task<Void, Never>?
    private var interruptedResetTask: Task<Void, Never>?
    private var hasBootstrapped = false

    init() {
        let defaults = UserDefaults.standard
        self.splashBaseURL = defaults.string(forKey: DefaultsKey.splashBaseURL) ?? AppConfigStore.defaultSplashBaseURL
        self.splashModelId = defaults.string(forKey: DefaultsKey.splashModelId) ?? ""
        self.fishBaseURL = defaults.string(forKey: DefaultsKey.fishBaseURL) ?? AppConfigStore.defaultFishAudioBaseURL
        self.fishLowLatencyForPaid = defaults.object(forKey: DefaultsKey.fishLowLatencyPaid) as? Bool ?? false
        if let savedTTSPrompt = defaults.string(forKey: DefaultsKey.ttsSystemPrompt) {
            self.ttsSystemPrompt = savedTTSPrompt
        } else {
            self.ttsSystemPrompt = Persona.defaultGlobalTTSPrompt
        }
        self.autoPlayVoice = defaults.object(forKey: DefaultsKey.autoPlayVoice) as? Bool ?? true
        self.hideTTSTags = defaults.object(forKey: DefaultsKey.hideTTSTags) as? Bool ?? true
        self.autoBargeInEnabled = defaults.object(forKey: DefaultsKey.autoBargeIn) as? Bool ?? true
        self.backgroundAudioEnabled = defaults.object(forKey: DefaultsKey.backgroundAudio) as? Bool ?? true
        let savedVad = defaults.object(forKey: DefaultsKey.vadSilenceMs) as? Int ?? 600
        self.vadSilenceMs = max(400, min(1200, savedVad))
        self.faceIDLockEnabled = defaults.object(forKey: DefaultsKey.faceIDLock) as? Bool ?? false
        // 首次启动未设置口令则进入引导设密，已设置口令则冷启动校验口令
        let hasPassword = !(defaults.string(forKey: DefaultsKey.loginPasswordHash) ?? "").isEmpty
        self.isAppLocked = true
        self.lockMode = hasPassword ? .password : .setup
        self.hasCompletedInitialLogin = false

        loadLocalState()
        configureCallbacks()
    }

    // MARK: - Computed Helpers

    var defaultTTSModelId: String {
        if ttsModels.contains(where: { $0.id == FishTTSModelConfig.defaultModelId }) {
            return FishTTSModelConfig.defaultModelId
        }
        return ttsModels.first?.id ?? FishTTSModelConfig.defaultModelId
    }

    func voiceDisplayName(for persona: Persona) -> String {
        persona.displayVoiceName(in: voicePresets)
    }

    func resetTTSSystemPromptToDefault() {
        ttsSystemPrompt = Persona.defaultGlobalTTSPrompt
        showToast("已恢复默认 TTS Prompt")
    }

    /// Structurally merges the persona role prompt and global TTS synthesis prompt into a single
    /// two-section `system_prompt` when voice synthesis is active; returns only the persona prompt otherwise.
    static func buildMergedSystemPrompt(
        personaPrompt: String,
        ttsPrompt: String,
        includeTTSPrompt: Bool
    ) -> String {
        let cleanPersona = personaPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard includeTTSPrompt else {
            return cleanPersona
        }
        let cleanTTS = ttsPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (cleanPersona.isEmpty, cleanTTS.isEmpty) {
        case (true, true):
            return ""
        case (false, true):
            return "## 角色设定\n\(cleanPersona)"
        case (true, false):
            return "## 音色合成与语音演绎规范\n\(cleanTTS)"
        case (false, false):
            return """
            ## 角色设定
            \(cleanPersona)

            ## 音色合成与语音演绎规范
            \(cleanTTS)
            """
        }
    }

    var sessionsForSelectedPersona: [ChatSession] {
        sessions(for: selectedPersona.id)
    }

    func sessions(for personaId: String) -> [ChatSession] {
        sessions
            .filter { $0.personaId == personaId }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    // MARK: - Lifecycle & Biometric Lock

    func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        try? audioSession.configurePlaybackOnly(backgroundEnabled: backgroundAudioEnabled)
        refreshStorageSummary()
        await testSplashConnection(showToastOnResult: false)
    }

    static func hashPassword(_ raw: String) -> String {
        let salted = "wl.passcode.v1::" + raw
        let digest = SHA256.hash(data: Data(salted.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    func setupInitialPassword(_ password: String, confirm: String) -> Bool {
        guard password.count >= Self.minimumPasswordLength else {
            lockErrorMessage = "口令至少需要 \(Self.minimumPasswordLength) 位字符"
            return false
        }
        guard password == confirm else {
            lockErrorMessage = "两次输入的口令不一致"
            return false
        }
        UserDefaults.standard.set(Self.hashPassword(password), forKey: DefaultsKey.loginPasswordHash)
        hasCompletedInitialLogin = true
        isAppLocked = false
        lockMode = .password
        lockErrorMessage = nil
        return true
    }

    @discardableResult
    func unlockWithPassword(_ input: String) -> Bool {
        guard let savedHash = UserDefaults.standard.string(forKey: DefaultsKey.loginPasswordHash),
              !savedHash.isEmpty else {
            lockMode = .setup
            lockErrorMessage = "请先设置你的登录口令"
            return false
        }
        if Self.hashPassword(input) == savedHash {
            hasCompletedInitialLogin = true
            isAppLocked = false
            lockErrorMessage = nil
            return true
        } else {
            lockErrorMessage = "口令不正确，再试一次~"
            return false
        }
    }

    /// Updates the user's saved login passcode from Settings. Returns an error message on failure, or `nil` on success.
    func updateLoginPassword(current: String, newPassword: String, confirm: String) -> String? {
        guard let savedHash = UserDefaults.standard.string(forKey: DefaultsKey.loginPasswordHash),
              !savedHash.isEmpty else {
            guard newPassword.count >= Self.minimumPasswordLength else {
                return "新口令至少需要 \(Self.minimumPasswordLength) 位字符"
            }
            guard newPassword == confirm else { return "两次输入的新口令不一致" }
            UserDefaults.standard.set(Self.hashPassword(newPassword), forKey: DefaultsKey.loginPasswordHash)
            showToast("已设置新的登录口令")
            return nil
        }
        guard Self.hashPassword(current) == savedHash else {
            return "当前口令不正确"
        }
        guard newPassword.count >= Self.minimumPasswordLength else {
            return "新口令至少需要 \(Self.minimumPasswordLength) 位字符"
        }
        guard newPassword == confirm else {
            return "两次输入的新口令不一致"
        }
        UserDefaults.standard.set(Self.hashPassword(newPassword), forKey: DefaultsKey.loginPasswordHash)
        showToast("登录口令已更新")
        return nil
    }

    func lockForBackgroundReturn() {
        isAppLocked = true
        lockErrorMessage = nil
        if !hasConfiguredPassword {
            lockMode = .setup
        } else if hasCompletedInitialLogin && faceIDLockEnabled {
            lockMode = .biometric
        } else {
            lockMode = .password
        }
    }

    func switchLockToPasswordFallback() {
        lockMode = hasConfiguredPassword ? .password : .setup
        lockErrorMessage = nil
    }

    func switchLockToBiometricIfAllowed() {
        guard hasConfiguredPassword && hasCompletedInitialLogin && faceIDLockEnabled else { return }
        lockMode = .biometric
        lockErrorMessage = nil
    }

    func authenticateIfNeeded() async {
        guard isAppLocked, lockMode == .biometric, !isAuthenticatingBiometric else { return }
        isAuthenticatingBiometric = true
        lockErrorMessage = nil
        defer { isAuthenticatingBiometric = false }

        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            lockMode = .password
            lockErrorMessage = "当前设备暂不可用 Face ID，请输入口令解锁"
            return
        }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "通过 Face ID 回到夜半私语私密空间"
            )
            if success {
                isAppLocked = false
                lockErrorMessage = nil
            }
        } catch {
            lockErrorMessage = "Face ID 未通过，点击重试或改用口令"
        }
    }

    func refreshStorageSummary() {
        storageSummaryText = store.formattedMediaStorageSize()
    }

    private func loadLocalState() {
        ttsModels = store.loadTTSModels()
        voicePresets = store.loadVoicePresets()

        let loadedPersonas = store.loadPersonas()
        personas = loadedPersonas

        let lastPersonaId = UserDefaults.standard.string(forKey: DefaultsKey.lastPersonaId)
        if let match = loadedPersonas.first(where: { $0.id == lastPersonaId }) {
            selectedPersona = match
        } else if let first = loadedPersonas.first {
            selectedPersona = first
        }

        autoPlayVoice = selectedPersona.enableVoice && selectedPersona.ttsEnabledDefault
        hideTTSTags = selectedPersona.hideTTSTags

        sessions = store.loadSessions()
        let lastSessionId = UserDefaults.standard.string(forKey: DefaultsKey.lastSessionId)
        if let lastId = lastSessionId,
           let match = sessions.first(where: { $0.id == lastId && $0.personaId == selectedPersona.id }) {
            currentSession = match
            messages = store.loadMessages(sessionId: match.id)
        } else {
            ensureSessionForSelectedPersona()
        }
    }

    // MARK: - Mac Splash Direct Connectivity

    func testSplashConnection(showToastOnResult: Bool = true) async {
        isTestingHealth = true
        defer { isTestingHealth = false }

        do {
            let (status, models) = try await splashClient.fetchModelsAndHealth(
                baseURL: splashBaseURL,
                apiKey: AppConfigStore.splashAPIKey
            )
            healthStatus = status
            availableModels = models
            if splashModelId.isEmpty, let first = models.first?.id {
                splashModelId = first
            }
            if showToastOnResult {
                showToast("Mac Splash 已连通 · \(status.rttMs)ms · \(status.modelName)")
            }
        } catch {
            healthStatus = nil
            if showToastOnResult {
                showToast("Mac Splash 未连通：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Personas CRUD & Custom Avatar

    func selectPersona(_ persona: Persona) async {
        if activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }
        selectedPersona = persona
        UserDefaults.standard.set(persona.id, forKey: DefaultsKey.lastPersonaId)
        autoPlayVoice = persona.enableVoice && persona.ttsEnabledDefault
        hideTTSTags = persona.hideTTSTags
        callSubtitle = "“你好，我是\(persona.name)。”"

        if isCallActive && !persona.enableVoice {
            await endLiveCall()
        }

        ensureSessionForSelectedPersona()
        showToast("已切换角色：\(persona.name)")
    }

    func createPersona(_ payload: PersonaPayload, avatarImage: UIImage?) async {
        let newId = UUID().uuidString
        var savedAvatarPath = payload.avatarImagePath
        if let avatarImage {
            savedAvatarPath = store.saveAvatarImage(avatarImage, personaId: newId)
        }

        let created = Persona(
            id: newId,
            name: payload.name,
            avatar: payload.avatar,
            avatarImagePath: savedAvatarPath,
            description: payload.description,
            systemPrompt: payload.systemPrompt,
            enableVoice: payload.enableVoice,
            voiceId: payload.enableVoice ? payload.voiceId : "",
            ttsModel: payload.ttsModel,
            ttsEnabledDefault: payload.enableVoice ? payload.ttsEnabledDefault : false,
            hideTTSTags: payload.hideTTSTags,
            reasoningEffort: payload.reasoningEffort,
            temperature: payload.temperature,
            sortOrder: personas.count
        )

        personas.append(created)
        store.savePersonas(personas)
        refreshStorageSummary()
        await selectPersona(created)
        showToast("已新建角色：\(created.name)")
    }

    func updatePersona(
        id: String,
        payload: PersonaPayload,
        newAvatarImage: UIImage?,
        removeAvatarImage: Bool
    ) async {
        guard let idx = personas.firstIndex(where: { $0.id == id }) else { return }
        var updated = personas[idx]

        if removeAvatarImage {
            store.deleteAvatarImage(filename: updated.avatarImagePath)
            updated.avatarImagePath = nil
        } else if let newAvatarImage {
            store.deleteAvatarImage(filename: updated.avatarImagePath)
            updated.avatarImagePath = store.saveAvatarImage(newAvatarImage, personaId: id)
        }

        updated.name = payload.name
        updated.avatar = payload.avatar
        updated.description = payload.description
        updated.systemPrompt = payload.systemPrompt
        updated.enableVoice = payload.enableVoice
        updated.voiceId = payload.enableVoice ? payload.voiceId : ""
        updated.ttsModel = payload.ttsModel
        updated.ttsEnabledDefault = payload.enableVoice ? payload.ttsEnabledDefault : false
        updated.hideTTSTags = payload.hideTTSTags
        updated.reasoningEffort = payload.reasoningEffort
        updated.temperature = payload.temperature

        personas[idx] = updated
        store.savePersonas(personas)
        refreshStorageSummary()

        if selectedPersona.id == id {
            selectedPersona = updated
            autoPlayVoice = updated.enableVoice && updated.ttsEnabledDefault
            hideTTSTags = updated.hideTTSTags
            if isCallActive && !updated.enableVoice {
                await endLiveCall()
            }
        }
        showToast("已保存角色：\(updated.name)")
    }

    func updateSelectedPersonaReasoningEffort(_ effort: String) {
        selectedPersona.reasoningEffort = effort
        if let idx = personas.firstIndex(where: { $0.id == selectedPersona.id }) {
            personas[idx].reasoningEffort = effort
            store.savePersonas(personas)
        }
        showToast("思考强度已切换：\(effort)")
    }

    func deletePersona(_ persona: Persona) async {
        guard personas.count > 1 else {
            showToast("至少保留一个角色")
            return
        }

        // Cascade delete all sessions & archived MP3s for this persona.
        let relatedSessions = sessions.filter { $0.personaId == persona.id }
        for sess in relatedSessions {
            store.deleteSessionData(sessionId: sess.id)
        }
        sessions.removeAll { $0.personaId == persona.id }
        store.saveSessions(sessions)

        store.deleteAvatarImage(filename: persona.avatarImagePath)
        personas.removeAll { $0.id == persona.id }
        store.savePersonas(personas)
        refreshStorageSummary()

        if selectedPersona.id == persona.id, let fallback = personas.first {
            await selectPersona(fallback)
        }
        showToast("已删除角色：\(persona.name)")
    }

    // MARK: - Global TTS Models CRUD (Cascades to Personas & Backend Requests)

    @discardableResult
    func addTTSModel(id: String, note: String = "") -> Bool {
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else {
            showToast("请输入 TTS 模型 ID")
            return false
        }
        guard !ttsModels.contains(where: { $0.id.caseInsensitiveCompare(cleanId) == .orderedSame }) else {
            showToast("模型 \(cleanId) 已存在")
            return false
        }
        ttsModels.append(FishTTSModelConfig(id: cleanId, note: cleanNote))
        store.saveTTSModels(ttsModels)
        showToast("已新增 TTS 模型：\(cleanId)")
        return true
    }

    @discardableResult
    func updateTTSModel(originalId: String, newId: String, note: String = "") -> Bool {
        let cleanId = newId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else {
            showToast("TTS 模型 ID 不能为空")
            return false
        }
        guard let idx = ttsModels.firstIndex(where: { $0.id == originalId }) else { return false }
        let hasConflict = ttsModels.enumerated().contains { offset, item in
            offset != idx && item.id.caseInsensitiveCompare(cleanId) == .orderedSame
        }
        guard !hasConflict else {
            showToast("模型 \(cleanId) 已存在")
            return false
        }

        ttsModels[idx] = FishTTSModelConfig(id: cleanId, note: cleanNote)
        store.saveTTSModels(ttsModels)

        var updatedCount = 0
        if originalId != cleanId {
            for i in personas.indices where personas[i].ttsModel == originalId {
                personas[i].ttsModel = cleanId
                updatedCount += 1
            }
            if updatedCount > 0 {
                store.savePersonas(personas)
                if selectedPersona.ttsModel == originalId {
                    selectedPersona.ttsModel = cleanId
                }
            }
        }

        if updatedCount > 0 {
            showToast("已更新模型并联动 \(updatedCount) 个角色")
        } else {
            showToast("已更新 TTS 模型：\(cleanId)")
        }
        return true
    }

    func deleteTTSModel(_ model: FishTTSModelConfig) {
        guard ttsModels.count > 1 else {
            showToast("至少保留一个 TTS 模型")
            return
        }
        ttsModels.removeAll { $0.id == model.id }
        store.saveTTSModels(ttsModels)

        let fallbackModel = defaultTTSModelId
        var updatedCount = 0
        for i in personas.indices where personas[i].ttsModel == model.id {
            personas[i].ttsModel = fallbackModel
            updatedCount += 1
        }
        if updatedCount > 0 {
            store.savePersonas(personas)
            if selectedPersona.ttsModel == model.id {
                selectedPersona.ttsModel = fallbackModel
            }
            showToast("已删除模型，\(updatedCount) 个角色已切换至 \(fallbackModel)")
        } else {
            showToast("已删除 TTS 模型：\(model.id)")
        }
    }

    func resetTTSModelsToDefaults() {
        ttsModels = FishTTSModelConfig.defaults
        store.saveTTSModels(ttsModels)
        showToast("已恢复默认 TTS 模型列表")
    }

    // MARK: - Global Voice Presets CRUD (Cascades to Personas & Backend Requests)

    @discardableResult
    func addVoicePreset(name: String, voiceId: String, subtitle: String = "") -> Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = voiceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSub = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanId.isEmpty else {
            showToast("请填写音色名称和音色 ID")
            return false
        }
        guard !voicePresets.contains(where: { $0.id == cleanId }) else {
            showToast("该音色 ID 已存在")
            return false
        }
        voicePresets.append(FishVoicePreset(id: cleanId, name: cleanName, subtitle: cleanSub))
        store.saveVoicePresets(voicePresets)
        showToast("已新增音色：\(cleanName)")
        return true
    }

    @discardableResult
    func updateVoicePreset(originalId: String, name: String, newVoiceId: String, subtitle: String = "") -> Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = newVoiceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSub = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanId.isEmpty else {
            showToast("音色名称和音色 ID 不能为空")
            return false
        }
        guard let idx = voicePresets.firstIndex(where: { $0.id == originalId }) else { return false }
        let hasConflict = voicePresets.enumerated().contains { offset, item in
            offset != idx && item.id == cleanId
        }
        guard !hasConflict else {
            showToast("该音色 ID 已存在")
            return false
        }

        voicePresets[idx] = FishVoicePreset(id: cleanId, name: cleanName, subtitle: cleanSub)
        store.saveVoicePresets(voicePresets)

        var updatedCount = 0
        if originalId != cleanId {
            for i in personas.indices where personas[i].voiceId == originalId {
                personas[i].voiceId = cleanId
                updatedCount += 1
            }
            if updatedCount > 0 {
                store.savePersonas(personas)
                if selectedPersona.voiceId == originalId {
                    selectedPersona.voiceId = cleanId
                }
            }
        }

        if updatedCount > 0 {
            showToast("已更新音色并联动 \(updatedCount) 个角色")
        } else {
            showToast("已更新音色：\(cleanName)")
        }
        return true
    }

    func deleteVoicePreset(_ preset: FishVoicePreset) {
        voicePresets.removeAll { $0.id == preset.id }
        store.saveVoicePresets(voicePresets)

        let fallbackVoiceId = voicePresets.first?.id ?? ""
        var updatedCount = 0
        if !fallbackVoiceId.isEmpty {
            for i in personas.indices where personas[i].enableVoice && personas[i].voiceId == preset.id {
                personas[i].voiceId = fallbackVoiceId
                updatedCount += 1
            }
            if updatedCount > 0 {
                store.savePersonas(personas)
                if selectedPersona.enableVoice && selectedPersona.voiceId == preset.id {
                    selectedPersona.voiceId = fallbackVoiceId
                }
            }
        }

        if updatedCount > 0 {
            showToast("已删除音色，\(updatedCount) 个角色已联动切换")
        } else {
            showToast("已删除音色：\(preset.name)")
        }
    }

    func resetVoicePresetsToDefaults() {
        voicePresets = FishVoicePreset.defaults
        store.saveVoicePresets(voicePresets)
        showToast("已恢复默认音色列表")
    }

    // MARK: - Multi-Session Management per Persona

    private func ensureSessionForSelectedPersona() {
        if let existing = sessionsForSelectedPersona.first {
            currentSession = existing
            UserDefaults.standard.set(existing.id, forKey: DefaultsKey.lastSessionId)
            messages = store.loadMessages(sessionId: existing.id)
        } else {
            let created = ChatSession(personaId: selectedPersona.id, title: "新对话")
            sessions.insert(created, at: 0)
            store.saveSessions(sessions)
            currentSession = created
            UserDefaults.standard.set(created.id, forKey: DefaultsKey.lastSessionId)
            messages = []
            store.saveMessages([], sessionId: created.id)
        }
    }

    func createNewSession(for persona: Persona? = nil) async {
        if activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }
        let targetPersona = persona ?? selectedPersona
        if targetPersona.id != selectedPersona.id {
            selectedPersona = targetPersona
            UserDefaults.standard.set(targetPersona.id, forKey: DefaultsKey.lastPersonaId)
            autoPlayVoice = targetPersona.enableVoice && targetPersona.ttsEnabledDefault
            hideTTSTags = targetPersona.hideTTSTags
        }

        let created = ChatSession(personaId: targetPersona.id, title: "新对话")
        sessions.insert(created, at: 0)
        store.saveSessions(sessions)
        currentSession = created
        UserDefaults.standard.set(created.id, forKey: DefaultsKey.lastSessionId)
        messages = []
        store.saveMessages([], sessionId: created.id)
        showToast("已新建对话窗口")
    }

    func selectSession(_ session: ChatSession) async {
        if activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }
        if let owner = personas.first(where: { $0.id == session.personaId }),
           owner.id != selectedPersona.id {
            selectedPersona = owner
            UserDefaults.standard.set(owner.id, forKey: DefaultsKey.lastPersonaId)
            autoPlayVoice = owner.enableVoice && owner.ttsEnabledDefault
            hideTTSTags = owner.hideTTSTags
        }
        currentSession = session
        UserDefaults.standard.set(session.id, forKey: DefaultsKey.lastSessionId)
        messages = store.loadMessages(sessionId: session.id)
    }

    func renameSession(_ session: ChatSession, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[idx].title = trimmed
        store.saveSessions(sessions)
        if currentSession?.id == session.id {
            currentSession = sessions[idx]
        }
    }

    func togglePinSession(_ session: ChatSession) {
        guard let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions[idx].isPinned.toggle()
        store.saveSessions(sessions)
        if currentSession?.id == session.id {
            currentSession = sessions[idx]
        }
    }

    func deleteSession(_ session: ChatSession) async {
        if currentSession?.id == session.id && activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }
        store.deleteSessionData(sessionId: session.id)
        sessions.removeAll { $0.id == session.id }
        store.saveSessions(sessions)
        refreshStorageSummary()

        if currentSession?.id == session.id {
            ensureSessionForSelectedPersona()
        }
        showToast("已删除对话窗口与音频留档")
    }

    // MARK: - Direct Text & Hold-to-Talk Messaging

    func sendTextMessage() async {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftText = ""
        let speak = selectedPersona.enableVoice && autoPlayVoice
        await runDirectTurn(userText: trimmed, speakOutput: speak)
    }

    // MARK: - Single Message Delete & Cascade Regeneration

    /// Deletes a single message from the current session along with its local audio archive.
    func deleteMessage(_ message: ChatMessage) async {
        if activeStreamingTurnId == message.turnId {
            await abortCurrentTurn()
        }
        if replayingMessageId == message.id {
            await audioPlayer.stopReplay()
            replayingMessageId = nil
        }
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        let removed = messages.remove(at: idx)

        if let sessionId = currentSession?.id {
            for clip in removed.audioFiles {
                store.deleteAudioClip(sessionId: sessionId, filename: clip.filename)
            }
            store.saveMessages(messages, sessionId: sessionId)
            refreshStorageSummary()
        }
        showToast("已删除该条对话")
    }

    /// Returns how many messages *after* the target turn will be wiped if this message is regenerated.
    func followingMessageCountForRegeneration(of message: ChatMessage) -> Int {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return 0 }
        let tailStartIndex: Int
        if message.role == .user {
            // If immediately followed by its paired assistant reply, count messages after that reply.
            let nextIdx = idx + 1
            if nextIdx < messages.count && messages[nextIdx].role == .assistant {
                tailStartIndex = nextIdx + 1
            } else {
                tailStartIndex = nextIdx
            }
        } else {
            tailStartIndex = idx + 1
        }
        return max(0, messages.count - tailStartIndex)
    }

    /// Truncates `messages` starting from the target message's user prompt (deleting the target turn
    /// and ALL subsequent messages + their local audio clips) and returns the user prompt to re-run.
    @discardableResult
    func prepareRegeneration(for message: ChatMessage) -> String? {
        guard let targetIdx = messages.firstIndex(where: { $0.id == message.id }) else { return nil }

        let userIdx: Int?
        if message.role == .user {
            userIdx = targetIdx
        } else {
            // Prefer matching turnId user message before targetIdx, else nearest preceding user message.
            if let sameTurnUser = messages[0..<targetIdx].lastIndex(where: { $0.role == .user && $0.turnId == message.turnId }) {
                userIdx = sameTurnUser
            } else {
                userIdx = messages[0..<targetIdx].lastIndex(where: { $0.role == .user })
            }
        }

        guard let startIdx = userIdx else { return nil }
        let promptText = messages[startIdx].contentRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !promptText.isEmpty else { return nil }

        let removedSlice = Array(messages[startIdx...])
        messages.removeSubrange(startIdx...)

        if let sessionId = currentSession?.id {
            for msg in removedSlice {
                for clip in msg.audioFiles {
                    store.deleteAudioClip(sessionId: sessionId, filename: clip.filename)
                }
            }
            store.saveMessages(messages, sessionId: sessionId)
            refreshStorageSummary()
        }
        return promptText
    }

    /// Regenerates from the specified message: removes this turn and ALL subsequent messages,
    /// cleans up archived audio, and re-runs the LLM + TTS pipeline from that prompt.
    func regenerateMessage(_ message: ChatMessage) async {
        if activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }
        if replayingMessageId != nil {
            await audioPlayer.stopReplay()
            replayingMessageId = nil
        }

        guard let promptText = prepareRegeneration(for: message) else {
            showToast("未找到对应的提问消息，无法重新生成")
            return
        }

        let speak = selectedPersona.enableVoice && autoPlayVoice
        await runDirectTurn(userText: promptText, speakOutput: speak)
    }

    func startHoldToTalk() {
        Task {
            let micGranted = await audioSession.requestMicrophonePermission()
            guard micGranted else {
                showToast("请在系统设置中允许麦克风权限")
                return
            }
            _ = await speechRecognizer.requestAuthorization()
            do {
                try audioSession.configureVoiceChat(speakerOutput: isSpeakerEnabled)
                try voiceCapture.startHoldRecording()
                isHoldRecording = true
                isHoldCancelZone = false
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            } catch {
                showToast("无法启动录音：\(error.localizedDescription)")
            }
        }
    }

    func updateHoldCancelZone(_ shouldCancel: Bool) {
        if isHoldCancelZone != shouldCancel {
            isHoldCancelZone = shouldCancel
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        }
    }

    func finishHoldToTalk() {
        guard isHoldRecording else { return }
        let cancelled = isHoldCancelZone
        isHoldRecording = false
        isHoldCancelZone = false

        if cancelled {
            voiceCapture.cancelHoldRecording()
            showToast("已取消发送语音")
            return
        }

        guard let wavData = voiceCapture.finishHoldRecording() else {
            showToast("说话时间太短")
            return
        }

        try? audioSession.configurePlaybackOnly(backgroundEnabled: backgroundAudioEnabled)
        Task {
            await transcribeAndSend(wavData: wavData, speakOutput: selectedPersona.enableVoice && autoPlayVoice)
        }
    }

    private func transcribeAndSend(wavData: Data, speakOutput: Bool) async {
        do {
            let text = try await speechRecognizer.transcribeWAV(wavData)
            await runDirectTurn(userText: text, speakOutput: speakOutput)
        } catch {
            showToast("语音识别失败：\(error.localizedDescription)")
            if isCallActive {
                callState = .listening
            }
        }
    }

    /// Core Zero-Backend V3 Pipeline:
    /// iOS -> Mac mini Splash SSE -> (ONLY if persona.enableVoice && speakOutput) SmartSentenceSplitter -> Fish Audio /v1/tts -> AudioStreamPlayer + Local MP3 Archive.
    func runDirectTurn(userText: String, speakOutput: Bool) async {
        if activeStreamingTurnId != nil {
            await abortCurrentTurn()
        }

        if currentSession == nil {
            ensureSessionForSelectedPersona()
        }
        guard let sessionId = currentSession?.id else { return }

        let persona = selectedPersona
        let effectiveVoiceId = persona.voiceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTTSModel = persona.ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTTSModel = trimmedTTSModel.isEmpty ? defaultTTSModelId : trimmedTTSModel
        // Hard gate: normal chat (`enableVoice == false`) NEVER invokes Fish Audio S3-Pro.
        let shouldSynthesizeVoice = persona.enableVoice && speakOutput && !effectiveVoiceId.isEmpty

        let turnId = UUID().uuidString
        let assistantId = "assistant-\(turnId)"
        activeStreamingTurnId = turnId
        if isCallActive {
            callState = .thinking
        }

        let userMsg = ChatMessage(
            turnId: turnId,
            role: .user,
            contentRaw: userText,
            ttsModelLabel: effectiveTTSModel
        )
        let assistantPlaceholder = ChatMessage(
            id: assistantId,
            turnId: turnId,
            role: .assistant,
            contentRaw: "",
            isStreaming: true,
            ttsModelLabel: effectiveTTSModel
        )
        messages.append(userMsg)
        messages.append(assistantPlaceholder)

        // Locally derive a clean window title from the first user message (no hidden LLM calls).
        if let sIdx = sessions.firstIndex(where: { $0.id == sessionId }) {
            if sessions[sIdx].title == "新对话" {
                let preview = String(userText.prefix(14))
                sessions[sIdx].title = preview
            }
            sessions[sIdx].updatedAt = Date()
            currentSession = sessions[sIdx]
            store.saveSessions(sessions)
        }
        store.saveMessages(messages, sessionId: sessionId)

        // Build OpenAI message history (structured system prompt + recent 24 messages).
        var payloadMessages: [[String: String]] = []
        let mergedSystemPrompt = Self.buildMergedSystemPrompt(
            personaPrompt: persona.systemPrompt,
            ttsPrompt: ttsSystemPrompt,
            includeTTSPrompt: shouldSynthesizeVoice
        )
        if !mergedSystemPrompt.isEmpty {
            payloadMessages.append(["role": "system", "content": mergedSystemPrompt])
        }
        let historySlice = messages
            .filter { $0.id != assistantId && !$0.contentRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(24)
        for msg in historySlice {
            payloadMessages.append([
                "role": msg.role.rawValue,
                "content": msg.contentRaw
            ])
        }

        if shouldSynthesizeVoice {
            await audioPlayer.beginTurn(turnId)
        }

        let baseURL = splashBaseURL
        let trimmedModelId = splashModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialModelId = trimmedModelId.isEmpty ? (availableModels.first?.id ?? "") : trimmedModelId
        let splashKey = AppConfigStore.splashAPIKey
        let fishBase = fishBaseURL
        let fishKey = AppConfigStore.effectiveFishKey
        let lowLatencyPaid = fishLowLatencyForPaid

        currentTurnTask = Task { [weak self] in
            guard let self else { return }

            let clock = ContinuousClock()
            let turnStart = clock.now
            let coordinator = TurnStreamCoordinator()
            // Open bidirectional realtime WebSocket TTS (`wss://api.fish.audio/v1/tts/live`)
            // ONLY when voice output is enabled for this persona & turn.
            let liveSession: FishAudioLiveSession?
            if shouldSynthesizeVoice {
                var opened: FishAudioLiveSession?
                do {
                    let wsSession = try self.fishClient.openLiveSession(
                        referenceId: effectiveVoiceId,
                        model: effectiveTTSModel,
                        apiKey: fishKey,
                        baseURL: fishBase,
                        lowLatencyForPaidModel: lowLatencyPaid
                    )
                    opened = wsSession
                    await MainActor.run {
                        self.activeLiveSession = wsSession
                    }
                    await wsSession.startReceiving { [weak self] pcmChunk in
                        guard let self, !Task.isCancelled else { return }
                        await coordinator.appendPCM(pcmChunk)

                        let added = await self.audioPlayer.enqueuePCM16(
                            turnId: turnId,
                            sampleRate: Double(FishAudioLiveSession.pcmSampleRate),
                            data: pcmChunk
                        )

                        if await coordinator.markFirstAudioIfNeeded() {
                            let dur = turnStart.duration(to: clock.now)
                            let sec = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
                            await MainActor.run {
                                self.lastTtfbSeconds = sec
                            }
                        }

                        if let added, added > 0 {
                            await MainActor.run {
                                if let idx = self.messages.lastIndex(where: { $0.id == assistantId }) {
                                    self.messages[idx].audioDuration = (self.messages[idx].audioDuration ?? 0) + added
                                }
                            }
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.showToast(error.localizedDescription)
                    }
                }
                liveSession = opened
            } else {
                liveSession = nil
            }

            do {
                var resolvedModelId = initialModelId
                if resolvedModelId.isEmpty {
                    let (status, models) = try await self.splashClient.fetchModelsAndHealth(
                        baseURL: baseURL,
                        apiKey: splashKey
                    )
                    guard let firstModel = models.first?.id, !firstModel.isEmpty else {
                        throw SplashLLMError.httpError(404, "未在 Mac Splash 检测到已加载模型")
                    }
                    resolvedModelId = firstModel
                    await MainActor.run {
                        self.healthStatus = status
                        self.availableModels = models
                        if self.splashModelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.splashModelId = firstModel
                        }
                    }
                }

                try await self.splashClient.streamChat(
                    baseURL: baseURL,
                    apiKey: splashKey,
                    model: resolvedModelId,
                    messages: payloadMessages,
                    temperature: persona.temperature,
                    reasoningEffort: persona.reasoningEffort
                ) { [weak self] delta in
                    guard let self else { return }
                    guard !Task.isCancelled else { return }

                    if await coordinator.markFirstTokenIfNeeded() {
                        if !shouldSynthesizeVoice {
                            let dur = turnStart.duration(to: clock.now)
                            let sec = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
                            await MainActor.run {
                                self.lastTtfbSeconds = sec
                            }
                        }
                    }

                    if let reasoning = delta.reasoningDelta, !reasoning.isEmpty {
                        await MainActor.run {
                            if let idx = self.messages.lastIndex(where: { $0.id == assistantId }) {
                                self.messages[idx].reasoningContent = (self.messages[idx].reasoningContent ?? "") + reasoning
                            }
                        }
                    }

                    if let content = delta.contentDelta, !content.isEmpty {
                        await MainActor.run {
                            if let idx = self.messages.lastIndex(where: { $0.id == assistantId }) {
                                self.messages[idx].contentRaw += content
                                self.messages[idx].contentDisplay = TTSTagParser.stripTags(self.messages[idx].contentRaw)
                                if self.isCallActive && !self.messages[idx].contentDisplay.isEmpty {
                                    self.callSubtitle = "“\(self.messages[idx].contentDisplay)”"
                                }
                            }
                        }

                        // Forward tokens directly to Fish Audio WebSocket in real time.
                        if let out = await coordinator.appendContent(content, forwardToLiveTTS: shouldSynthesizeVoice),
                           let wsSession = liveSession {
                            try? await wsSession.sendText(out.textToSend)
                            if out.shouldFlush {
                                try? await wsSession.sendFlush()
                            }
                        }
                    }
                }

                // Flush trailing text & wait for final realtime PCM frames to arrive.
                if let wsSession = liveSession {
                    if !Task.isCancelled {
                        if let remainder = await coordinator.flushLiveRemainder() {
                            try? await wsSession.sendText(remainder)
                        }
                        try? await wsSession.sendFlush()
                        try? await wsSession.sendStopAndWait()
                    } else {
                        await wsSession.cancel()
                    }

                    await self.audioPlayer.markTurnComplete(turnId: turnId)

                    let fullPCM = await coordinator.pcmSnapshot()
                    if !fullPCM.isEmpty {
                        let wavData = WAVEncoder.encodePCM16(
                            fullPCM,
                            sampleRate: UInt32(FishAudioLiveSession.pcmSampleRate),
                            channels: 1
                        )
                        await self.audioPlayer.cacheCompletedTurnClip(turnId: turnId, data: wavData)
                        if let saved = self.store.saveAudioClip(
                            data: wavData,
                            sessionId: sessionId,
                            messageId: assistantId,
                            seq: 0,
                            fileExtension: "wav"
                        ) {
                            let durationSec = Double(fullPCM.count / 2) / Double(FishAudioLiveSession.pcmSampleRate)
                            await MainActor.run {
                                if let idx = self.messages.lastIndex(where: { $0.id == assistantId }) {
                                    let item = AudioFileItem(filename: saved.filename, url: nil, seq: 0, duration: durationSec)
                                    self.messages[idx].audioFiles = [item]
                                    self.messages[idx].audioDuration = durationSec
                                }
                            }
                        }
                    }
                }

                let totalDur = turnStart.duration(to: clock.now)
                let totalSec = max(0.05, Double(totalDur.components.seconds) + Double(totalDur.components.attoseconds) / 1e18)
                let finalCharCount = await coordinator.totalCharCount()

                await MainActor.run {
                    if self.activeStreamingTurnId == turnId {
                        self.activeStreamingTurnId = nil
                    }
                    self.activeLiveSession = nil
                    if finalCharCount > 0 {
                        self.lastTokensPerSec = Double(finalCharCount) / totalSec
                    }
                    if let idx = self.messages.lastIndex(where: { $0.id == assistantId }) {
                        self.messages[idx].isStreaming = false
                    }
                    self.store.saveMessages(self.messages, sessionId: sessionId)
                    self.refreshStorageSummary()
                    if self.isCallActive && !self.audioPlayer.isPlayingNow && (self.callState == .thinking || self.callState == .speaking) {
                        self.callState = .listening
                    }
                }
            } catch is CancellationError {
                if let wsSession = liveSession {
                    await wsSession.cancel()
                }
                await MainActor.run {
                    self.activeLiveSession = nil
                }
            } catch {
                if let wsSession = liveSession {
                    await wsSession.cancel()
                }
                await MainActor.run {
                    self.activeLiveSession = nil
                    self.markTurnFailed(assistantId: assistantId, turnId: turnId, sessionId: sessionId, errorText: error.localizedDescription)
                }
            }
        }
    }

    /// 0ms local interrupt: cancels Splash SSE + Fish Audio WebSocket + stops AVAudioPlayerNode immediately.
    func abortCurrentTurn() async {
        currentTurnTask?.cancel()
        currentTurnTask = nil
        let sessionToCancel = activeLiveSession
        activeLiveSession = nil
        if let sessionToCancel {
            await sessionToCancel.cancel()
        }
        let interruptedTurnId = await audioPlayer.interrupt()
        let targetTurn = activeStreamingTurnId ?? interruptedTurnId
        activeStreamingTurnId = nil

        if let idx = messages.lastIndex(where: { $0.turnId == targetTurn && $0.role == .assistant }) {
            messages[idx].isStreaming = false
            messages[idx].isInterrupted = true
            if let sessionId = currentSession?.id {
                store.saveMessages(messages, sessionId: sessionId)
            }
        }
    }

    // MARK: - Local Audio Pill Replay

    func toggleMessageAudio(_ message: ChatMessage) async {
        if replayingMessageId == message.id {
            await audioPlayer.stopReplay()
            replayingMessageId = nil
            return
        }

        try? audioSession.configurePlaybackOnly(backgroundEnabled: backgroundAudioEnabled)
        replayingMessageId = message.id

        let ext = (message.audioFiles.first?.filename as NSString?)?.pathExtension.lowercased()
        let resolvedExt = (ext?.isEmpty == false) ? ext! : "wav"

        let cached = await audioPlayer.cachedClips(forTurnId: message.turnId)
        if !cached.isEmpty {
            await audioPlayer.playReplayClips(turnKey: message.id, clips: cached, fileExtension: resolvedExt)
            return
        }

        guard let sessionId = currentSession?.id, !message.audioFiles.isEmpty else {
            replayingMessageId = nil
            showToast("暂无可重听的本地音频留档")
            return
        }

        let localClips: [Data] = message.audioFiles
            .sorted { $0.seq < $1.seq }
            .compactMap { store.loadAudioClip(sessionId: sessionId, filename: $0.filename) }

        guard !localClips.isEmpty else {
            replayingMessageId = nil
            showToast("本地音频文件已被清理")
            return
        }

        await audioPlayer.playReplayClips(turnKey: message.id, clips: localClips, fileExtension: resolvedExt)
    }

    // MARK: - Live Call & 0ms Barge-In (Voice Personas Only)

    func startLiveCall() async {
        guard selectedPersona.enableVoice else {
            showToast("当前为普通纯文字角色，请先在角色编辑中开启语音")
            return
        }
        if isCallActive {
            isLiveCallPresented = true
            return
        }

        let micGranted = await audioSession.requestMicrophonePermission()
        guard micGranted else {
            showToast("需要麦克风权限才能发起实时通话")
            return
        }
        _ = await speechRecognizer.requestAuthorization()

        do {
            try audioSession.configureVoiceChat(speakerOutput: isSpeakerEnabled)
            audioSession.setIdleTimerDisabled(true)
            let player = audioPlayer
            try voiceCapture.startLiveCapture(
                vadSilenceMs: vadSilenceMs,
                autoBargeIn: autoBargeInEnabled,
                isAIPlayingProvider: { player.isPlayingNow }
            )
            voiceCapture.setMuted(isMuted)
            isCallActive = true
            isLiveCallPresented = true
            callState = .listening
            callSubtitle = "“你好呀，我准备好了，直接跟我说话吧。”"
        } catch {
            showToast("启动实时通话失败：\(error.localizedDescription)")
        }
    }

    func minimizeLiveCall() {
        isLiveCallPresented = false
    }

    func reopenLiveCall() {
        guard isCallActive else { return }
        isLiveCallPresented = true
    }

    func endLiveCall() async {
        voiceCapture.stopLiveCapture()
        if activeStreamingTurnId != nil || audioPlayer.isPlayingNow {
            await abortCurrentTurn()
        }
        isCallActive = false
        isLiveCallPresented = false
        callState = .listening
        micLevel = 0
        audioSession.setIdleTimerDisabled(false)
        try? audioSession.configurePlaybackOnly(backgroundEnabled: backgroundAudioEnabled)
        showToast("通话已结束，记录已保存至本机")
    }

    func triggerBargeIn() {
        Task {
            await abortCurrentTurn()
            callState = .interrupted
            callSubtitle = "（已 0ms 打断，正在聆听你说话...）"
            showToast("0ms 清空队列 · 已中止 Mac 生成")

            interruptedResetTask?.cancel()
            interruptedResetTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                if self?.callState == .interrupted {
                    self?.callState = .listening
                }
            }
        }
    }

    func toggleMute() {
        isMuted.toggle()
        voiceCapture.setMuted(isMuted)
        showToast(isMuted ? "麦克风已静音" : "麦克风已开启")
    }

    func toggleSpeaker() {
        isSpeakerEnabled.toggle()
        do {
            try audioSession.setSpeakerOutput(isSpeakerEnabled)
            showToast(isSpeakerEnabled ? "已切换至免提扬声器" : "已切换至听筒输出")
        } catch {
            showToast("音频路由切换失败")
        }
    }

    func toggleAutoBargeIn() {
        autoBargeInEnabled.toggle()
        showToast("免提自动打断：\(autoBargeInEnabled ? "已开启" : "已关闭")")
    }

    // MARK: - Local Data Clearing

    func clearCurrentSession() async {
        await abortCurrentTurn()
        guard let session = currentSession else {
            messages = []
            return
        }
        store.deleteSessionData(sessionId: session.id)
        await audioPlayer.clearCache()
        messages = []
        store.saveMessages([], sessionId: session.id)
        refreshStorageSummary()
        showToast("已清空当前窗口聊天与音频")
    }

    func clearAllLocalData() async {
        await abortCurrentTurn()
        await audioPlayer.clearCache()
        store.deleteAllChatsAndAudio()
        sessions = []
        currentSession = nil
        messages = []
        ensureSessionForSelectedPersona()
        refreshStorageSummary()
        showToast("已清空本机全部聊天记录与 MP3 音频")
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Callbacks

    private func configureCallbacks() {
        Task {
            await audioPlayer.setCallbacks(
                onPlaybackStateChanged: { [weak self] playing in
                    Task { @MainActor [weak self] in
                        self?.isAudioPlaying = playing
                        guard let self, self.isCallActive else { return }
                        if playing {
                            self.callState = .speaking
                        } else if self.activeStreamingTurnId == nil && self.callState == .speaking {
                            self.callState = .listening
                        }
                    }
                },
                onReplayStateChanged: { [weak self] replayId in
                    Task { @MainActor [weak self] in
                        self?.replayingMessageId = replayId
                    }
                }
            )
        }

        voiceCapture.onLevelChanged = { [weak self] level in
            Task { @MainActor [weak self] in
                self?.micLevel = level
            }
        }

        voiceCapture.onBargeInDetected = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive else { return }
                self.triggerBargeIn()
            }
        }

        voiceCapture.onUtteranceCaptured = { [weak self] wavData in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive else { return }
                await self.transcribeAndSend(wavData: wavData, speakOutput: true)
            }
        }

        audioSession.onSessionInterrupted = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isCallActive {
                    self.triggerBargeIn()
                }
            }
        }
    }

    private func markTurnFailed(assistantId: String, turnId: String, sessionId: String, errorText: String) {
        if activeStreamingTurnId == turnId {
            activeStreamingTurnId = nil
        }
        if let idx = messages.lastIndex(where: { $0.id == assistantId }) {
            messages[idx].isStreaming = false
            if messages[idx].contentRaw.isEmpty {
                messages[idx].contentRaw = "（请求失败：\(errorText)）"
                messages[idx].contentDisplay = messages[idx].contentRaw
            }
        }
        store.saveMessages(messages, sessionId: sessionId)
        if isCallActive {
            callState = .listening
        }
        showToast(errorText)
    }
}

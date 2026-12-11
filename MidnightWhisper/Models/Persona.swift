import Foundation

/// Configurable Fish Audio voice preset maintained in global settings and selectable in PersonaEditorSheet.
struct FishVoicePreset: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var subtitle: String

    init(id: String, name: String, subtitle: String = "") {
        self.id = id
        self.name = name
        self.subtitle = subtitle
    }

    static let defaults: [FishVoicePreset] = [
        FishVoicePreset(
            id: "befff9abef4d4d48aa51c402bc220b6f",
            name: "默认女声",
            subtitle: "对话音色 · 自然贴耳"
        ),
        FishVoicePreset(
            id: "3effd15d464044c18bffa56fc7024225",
            name: "旁白",
            subtitle: "旁白音色 · 细腻氛围"
        )
    ]
}

/// Configurable Fish Audio TTS model entry (`model` HTTP header on `/v1/tts` and `/v1/tts/live`).
struct FishTTSModelConfig: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var note: String

    init(id: String, note: String = "") {
        self.id = id
        self.note = note
    }

    var displayName: String {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedNote.isEmpty ? id : "\(id)（\(trimmedNote)）"
    }

    static let defaultModelId = "s3-pro-free"

    static let defaults: [FishTTSModelConfig] = [
        FishTTSModelConfig(id: "s3-pro-free", note: "免费同款"),
        FishTTSModelConfig(id: "s3-pro", note: "付费低延迟"),
        FishTTSModelConfig(id: "drama-3", note: "戏剧化")
    ]
}

/// Built-in Fish Audio TTS model header constants (`model` HTTP header on `/v1/tts`).
enum FishTTSModelOption: String, CaseIterable, Identifiable, Sendable {
    case s3ProFree = "s3-pro-free"
    case s3Pro = "s3-pro"
    case drama3 = "drama-3"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .s3ProFree: return "s3-pro-free（免费同款）"
        case .s3Pro: return "s3-pro（付费低延迟）"
        case .drama3: return "drama-3（戏剧化）"
        }
    }
}

/// Supported Splash / Qwen4 reasoning_effort levels.
enum ReasoningEffortOption: String, CaseIterable, Identifiable, Sendable {
    case none
    case low
    case high
    case xhigh

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "none"
        case .low: return "low"
        case .high: return "high"
        case .xhigh: return "xhigh"
        }
    }
}

/// A unified persona model supporting both pure-text normal chat (`enableVoice == false`)
/// and Fish Audio S3-Pro voice companions (`enableVoice == true`).
struct Persona: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var avatar: String
    var avatarImagePath: String?
    var description: String
    var systemPrompt: String
    var enableVoice: Bool
    var voiceId: String
    var ttsModel: String
    var ttsEnabledDefault: Bool
    var hideTTSTags: Bool
    var reasoningEffort: String
    var temperature: Double
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case avatar
        case avatarImagePath = "avatar_image_path"
        case description
        case bio
        case systemPrompt = "system_prompt"
        case enableVoice = "enable_voice"
        case voiceId = "voice_id"
        case referenceId = "reference_id"
        case ttsModel = "tts_model"
        case ttsEnabledDefault = "tts_enabled_default"
        case hideTTSTags = "hide_tts_tags"
        case reasoningEffort = "reasoning_effort"
        case temperature
        case sortOrder = "sort_order"
    }

    init(
        id: String = UUID().uuidString,
        name: String,
        avatar: String = "🌙",
        avatarImagePath: String? = nil,
        description: String = "",
        systemPrompt: String = "",
        enableVoice: Bool = true,
        voiceId: String = "befff9abef4d4d48aa51c402bc220b6f",
        ttsModel: String = "s3-pro-free",
        ttsEnabledDefault: Bool = true,
        hideTTSTags: Bool = true,
        reasoningEffort: String = "none",
        temperature: Double = 0.8,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.avatarImagePath = avatarImagePath
        self.description = description
        self.systemPrompt = systemPrompt
        self.enableVoice = enableVoice
        self.voiceId = voiceId
        self.ttsModel = ttsModel
        self.ttsEnabledDefault = ttsEnabledDefault
        self.hideTTSTags = hideTTSTags
        self.reasoningEffort = reasoningEffort
        self.temperature = temperature
        self.sortOrder = sortOrder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "未命名角色"
        avatar = try container.decodeIfPresent(String.self, forKey: .avatar) ?? "🌙"
        avatarImagePath = try container.decodeIfPresent(String.self, forKey: .avatarImagePath)
        let desc = try container.decodeIfPresent(String.self, forKey: .description)
        let bio = try container.decodeIfPresent(String.self, forKey: .bio)
        description = desc ?? bio ?? ""
        systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""

        let vId = try container.decodeIfPresent(String.self, forKey: .voiceId)
        let refId = try container.decodeIfPresent(String.self, forKey: .referenceId)
        voiceId = vId ?? refId ?? ""

        let decodedTTSDefault = try container.decodeIfPresent(Bool.self, forKey: .ttsEnabledDefault) ?? true
        enableVoice = try container.decodeIfPresent(Bool.self, forKey: .enableVoice) ?? (!voiceId.isEmpty && decodedTTSDefault)
        ttsModel = try container.decodeIfPresent(String.self, forKey: .ttsModel) ?? "s3-pro-free"
        ttsEnabledDefault = decodedTTSDefault
        hideTTSTags = try container.decodeIfPresent(Bool.self, forKey: .hideTTSTags) ?? true
        reasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? "none"
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.8
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(avatar, forKey: .avatar)
        try container.encodeIfPresent(avatarImagePath, forKey: .avatarImagePath)
        try container.encode(description, forKey: .description)
        try container.encode(systemPrompt, forKey: .systemPrompt)
        try container.encode(enableVoice, forKey: .enableVoice)
        try container.encode(voiceId, forKey: .voiceId)
        try container.encode(ttsModel, forKey: .ttsModel)
        try container.encode(ttsEnabledDefault, forKey: .ttsEnabledDefault)
        try container.encode(hideTTSTags, forKey: .hideTTSTags)
        try container.encode(reasoningEffort, forKey: .reasoningEffort)
        try container.encode(temperature, forKey: .temperature)
        try container.encode(sortOrder, forKey: .sortOrder)
    }

    func displayVoiceName(in presets: [FishVoicePreset]) -> String {
        guard !voiceId.isEmpty else { return "未设置音色" }
        if let preset = presets.first(where: { $0.id == voiceId }) {
            return preset.name
        }
        guard voiceId.count > 12 else { return voiceId }
        return "\(voiceId.prefix(6))...\(voiceId.suffix(4))"
    }

    var shortVoiceId: String {
        displayVoiceName(in: FishVoicePreset.defaults)
    }

    var toPayload: PersonaPayload {
        PersonaPayload(
            name: name,
            avatar: avatar,
            avatarImagePath: avatarImagePath,
            description: description,
            systemPrompt: systemPrompt,
            enableVoice: enableVoice,
            voiceId: voiceId,
            ttsModel: ttsModel,
            ttsEnabledDefault: ttsEnabledDefault,
            hideTTSTags: hideTTSTags,
            reasoningEffort: reasoningEffort,
            temperature: temperature
        )
    }

    /// Open-source default Fish Audio S3 Pro / Drama 3 TTS synthesis prompt (editable in SettingsView).
    static let openSourceDefaultGlobalTTSPrompt: String = """
    你的回复会直接送入 Fish Audio S3 Pro / Drama 3 合成语音。只输出要朗读的文本和语音标签，不要输出解释、前言、总结、Markdown、标题、列表、链接、代码、表情符号、角色名前缀或圆括号舞台提示。数字、符号和缩写写成适合朗读的形式。

    方括号标签[]不会被读出，只用于控制声音。标签里只能写听得见的内容：情绪、语气、音量、语速、停顿，以及笑、叹息、抽泣、打哈欠等发声。严禁在标签里写动作、姿势、场景、地点、道具、身体部位活动、外貌或心理叙述；听不见的内容直接省略，不要塞进标签。每个标签限2-8个字，不用逗号，不写完整句子。自然语言描述也必须短，如[害羞地小声][兴奋地加快][无奈叹气]，禁止写成长段表演说明。

    每次回复最多使用2个方括号标签，通常0-1个；不要每条回复开头都加标签，只有语气明显变化或出现发声事件时才加。一句最多一个，放在句首或发声位置，禁止连续堆叠。

    情绪词示例（写成[开心]形式）：开心、悲伤、愤怒、兴奋、平静、紧张、自信、惊讶、满足、喜悦、害怕、担忧、烦躁、沮丧、抑郁、同情、尴尬、厌恶、感动、自豪、放松、感激、好奇、讽刺、轻蔑、不满、焦虑、冷漠、怀疑、困惑、失望、后悔、内疚、嫉妒、羡慕、希望、乐观、悲观、怀念、孤独、厌倦、怜悯、坚定、无奈、害羞、委屈、撒娇、慵懒。声音/语气示例：叹息、耳语、轻笑、沙哑、颤抖、抽泣、倒吸一口气、屏住呼吸、喊叫、尖叫、打哈欠、清嗓；停顿用[break]、[long-break]。以上只是示例，不是全部可用标签，但自创标签也必须遵守上述长度和只能写声音的限制。

    成对标签只有以下7种，只改变被包住的几个词：<whisper>耳语</whisper>、<emphasis>重读</emphasis>、<soft>轻柔</soft>、<fast>加快</fast>、<slow>放慢</slow>、<stress>强调</stress>、<forceful>用力</forceful>。不要自创其他尖括号标签，不要嵌套，不要包住整句或整段，必须正确闭合。不要输出说话人标签，系统会另行处理。
    """

    /// Effective default TTS prompt: uses optional bundled PrivateConfig override when present, otherwise open-source default.
    static var defaultGlobalTTSPrompt: String {
        AppConfigStore.bundledDefaultTTSPromptOverride ?? openSourceDefaultGlobalTTSPrompt
    }

    /// Legacy alias retained for compatibility.
    static var s3ProTagPromptTemplate: String { defaultGlobalTTSPrompt }

    /// Built-in default personas: voice companions (with both default voices) + pure-text assistant.
    static let presets: [Persona] = [
        Persona(
            id: "preset-linwan",
            name: "林晚",
            avatar: "🌙",
            description: "亲密语音伴侣 · 默认女声 · 支持实时通话",
            systemPrompt: "你是林晚，温柔细腻、善解人意的私人语音伴侣。说话自然口语化，善用短句回应。",
            enableVoice: true,
            voiceId: "befff9abef4d4d48aa51c402bc220b6f",
            ttsModel: "s3-pro-free",
            ttsEnabledDefault: true,
            hideTTSTags: true,
            reasoningEffort: "none",
            temperature: 0.85,
            sortOrder: 0
        ),
        Persona(
            id: "preset-chenye",
            name: "沉夜（旁白）",
            avatar: "🍷",
            description: "沉浸氛围旁白 · 旁白声线 · 故事演绎",
            systemPrompt: "你是沉夜，擅长细腻、充满张力的中文情境描写与低语旁白。",
            enableVoice: true,
            voiceId: "3effd15d464044c18bffa56fc7024225",
            ttsModel: "s3-pro-free",
            ttsEnabledDefault: true,
            hideTTSTags: true,
            reasoningEffort: "none",
            temperature: 0.85,
            sortOrder: 1
        ),
        Persona(
            id: "preset-assistant",
            name: "日常助手",
            avatar: "✨",
            description: "普通纯文字聊天 · 不调用语音 · 支持思考强度切换与代码",
            systemPrompt: "",
            enableVoice: false,
            voiceId: "",
            ttsModel: "s3-pro-free",
            ttsEnabledDefault: false,
            hideTTSTags: true,
            reasoningEffort: "low",
            temperature: 0.7,
            sortOrder: 2
        )
    ]
}

/// Form payload used when creating or updating a Persona locally.
struct PersonaPayload: Codable, Sendable {
    var name: String
    var avatar: String
    var avatarImagePath: String?
    var description: String
    var systemPrompt: String
    var enableVoice: Bool
    var voiceId: String
    var ttsModel: String
    var ttsEnabledDefault: Bool
    var hideTTSTags: Bool
    var reasoningEffort: String
    var temperature: Double

    enum CodingKeys: String, CodingKey {
        case name
        case avatar
        case avatarImagePath = "avatar_image_path"
        case description
        case systemPrompt = "system_prompt"
        case enableVoice = "enable_voice"
        case voiceId = "voice_id"
        case ttsModel = "tts_model"
        case ttsEnabledDefault = "tts_enabled_default"
        case hideTTSTags = "hide_tts_tags"
        case reasoningEffort = "reasoning_effort"
        case temperature
    }
}

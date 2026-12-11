import PhotosUI
import SwiftUI

/// Two-level Persona & Multi-Session Sheet:
/// - Top section: All personas (normal chat + voice companions) with real avatars, edit button, and "+ 新建角色"
/// - Bottom section: All independent chat windows under the currently selected persona ("+ 新建对话", pin, rename, delete)
struct PersonaSheet: View {
    @Bindable var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var editingPersona: Persona?
    @State private var isCreatingNew = false
    @State private var renamingSession: ChatSession?
    @State private var renameText: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                WLTheme.phoneBG.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        personasSection
                        sessionsSection
                    }
                    .padding(16)
                }
            }
            .navigationTitle("角色与多窗口对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(WLTheme.textMuted)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isCreatingNew = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                            Text("新建角色")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(WLTheme.accent)
                    }
                }
            }
            .sheet(isPresented: $isCreatingNew) {
                PersonaEditorSheet(
                    persona: nil,
                    ttsModels: viewModel.ttsModels,
                    voicePresets: viewModel.voicePresets,
                    defaultTTSModel: viewModel.defaultTTSModelId
                ) { payload, newImage, _ in
                    await viewModel.createPersona(payload, avatarImage: newImage)
                }
            }
            .sheet(item: $editingPersona) { persona in
                PersonaEditorSheet(
                    persona: persona,
                    ttsModels: viewModel.ttsModels,
                    voicePresets: viewModel.voicePresets,
                    defaultTTSModel: viewModel.defaultTTSModelId
                ) { payload, newImage, removeImage in
                    await viewModel.updatePersona(
                        id: persona.id,
                        payload: payload,
                        newAvatarImage: newImage,
                        removeAvatarImage: removeImage
                    )
                }
            }
            .alert("重命名对话窗口", isPresented: Binding(
                get: { renamingSession != nil },
                set: { if !$0 { renamingSession = nil } }
            )) {
                TextField("窗口名称", text: $renameText)
                Button("取消", role: .cancel) { renamingSession = nil }
                Button("保存") {
                    if let target = renamingSession {
                        viewModel.renameSession(target, newTitle: renameText)
                    }
                    renamingSession = nil
                }
            }
        }
    }

    // MARK: - Section 1: Personas

    private var personasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("角色列表")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(WLTheme.textMuted)
                .padding(.leading, 4)

            LazyVStack(spacing: 10) {
                ForEach(viewModel.personas) { persona in
                    personaCard(persona)
                }
            }
        }
    }

    private func personaCard(_ persona: Persona) -> some View {
        let isSelected = persona.id == viewModel.selectedPersona.id
        let sessionCount = viewModel.sessions(for: persona.id).count

        return HStack(spacing: 12) {
            AvatarBadge(persona: persona, size: 46)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(persona.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(WLTheme.textPrimary)
                    if isSelected {
                        Text("当前")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(WLTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(WLTheme.accent.opacity(0.16), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Text("\(sessionCount) 个窗口")
                        .font(.system(size: 11))
                        .foregroundStyle(WLTheme.textMuted)
                }

                if !persona.description.isEmpty {
                    Text(persona.description)
                        .font(.system(size: 12))
                        .foregroundStyle(WLTheme.textMuted)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if persona.enableVoice {
                        chip("🔊 \(persona.ttsModel)", accent: true)
                        chip(viewModel.voiceDisplayName(for: persona))
                    } else {
                        chip("💬 纯文字 · 不调用语音", accent: false)
                    }
                    chip("effort:\(persona.reasoningEffort)")
                }
                .padding(.top, 2)
            }

            Button {
                editingPersona = persona
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WLTheme.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(WLTheme.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    editingPersona = persona
                } label: {
                    Label("编辑角色配置", systemImage: "pencil")
                }

                Button {
                    Task {
                        await viewModel.createNewSession(for: persona)
                        dismiss()
                    }
                } label: {
                    Label("为该角色新建窗口", systemImage: "plus.bubble")
                }

                Button(role: .destructive) {
                    Task { await viewModel.deletePersona(persona) }
                } label: {
                    Label("删除角色", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(WLTheme.textMuted)
                    .frame(width: 26, height: 32)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isSelected ? WLTheme.accent.opacity(0.10) : WLTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? WLTheme.accent : WLTheme.border, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            Task {
                await viewModel.selectPersona(persona)
            }
        }
    }

    // MARK: - Section 2: Multi-Sessions under Selected Persona

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(viewModel.selectedPersona.name) 的聊天窗口")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                Button {
                    Task {
                        await viewModel.createNewSession(for: viewModel.selectedPersona)
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.bubble.fill")
                        Text("新建对话")
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(WLTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            LazyVStack(spacing: 8) {
                ForEach(viewModel.sessionsForSelectedPersona) { session in
                    sessionRow(session)
                }
            }
        }
    }

    private func sessionRow(_ session: ChatSession) -> some View {
        let isActive = session.id == viewModel.currentSession?.id
        return HStack(spacing: 10) {
            Image(systemName: session.isPinned ? "pin.fill" : "bubble.left.fill")
                .font(.system(size: 13))
                .foregroundStyle(session.isPinned ? WLTheme.pink : (isActive ? WLTheme.accent : WLTheme.textMuted))
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.system(size: 14.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(WLTheme.textPrimary)
                    .lineLimit(1)
                Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 11))
                    .foregroundStyle(WLTheme.textMuted)
            }

            Spacer()

            if isActive {
                Text("当前窗口")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(WLTheme.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(WLTheme.green.opacity(0.14), in: Capsule())
            }

            Menu {
                Button {
                    renameText = session.title
                    renamingSession = session
                } label: {
                    Label("重命名", systemImage: "pencil")
                }

                Button {
                    viewModel.togglePinSession(session)
                } label: {
                    Label(session.isPinned ? "取消置顶" : "置顶窗口", systemImage: session.isPinned ? "pin.slash" : "pin")
                }

                Button(role: .destructive) {
                    Task { await viewModel.deleteSession(session) }
                } label: {
                    Label("删除窗口与音频", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14))
                    .foregroundStyle(WLTheme.textMuted)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 13)
                .fill(isActive ? WLTheme.surface2 : WLTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(isActive ? WLTheme.accent.opacity(0.65) : WLTheme.border, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 13))
        .onTapGesture {
            Task {
                await viewModel.selectSession(session)
                dismiss()
            }
        }
    }

    private func chip(_ text: String, accent: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(accent ? WLTheme.accent : WLTheme.textMuted)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                accent ? WLTheme.accent.opacity(0.14) : WLTheme.surface2,
                in: RoundedRectangle(cornerRadius: 6)
            )
    }
}

/// Complete Persona Create / Edit Form with:
/// - Real custom avatar upload via iOS native `PhotosPicker`
/// - Name, Description, System Prompt + 1-tap S3-Pro tag template button
/// - Unified `enableVoice` toggle (Normal pure-text chat vs Fish Audio S3-Pro voice)
/// - Default 2 Fish Audio voice presets (`默认女声` & `旁白`) + custom `reference_id`
/// - `reasoningEffort` (`none`/`low`/`high`/`xhigh`) & `temperature` slider
struct PersonaEditorSheet: View {
    let persona: Persona?
    let ttsModels: [FishTTSModelConfig]
    let voicePresets: [FishVoicePreset]
    let defaultTTSModel: String
    let onSave: (PersonaPayload, UIImage?, Bool) async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var avatar: String
    @State private var description: String
    @State private var systemPrompt: String
    @State private var enableVoice: Bool
    @State private var voiceId: String
    @State private var ttsModel: String
    @State private var ttsEnabledDefault: Bool
    @State private var hideTTSTags: Bool
    @State private var reasoningEffort: String
    @State private var temperature: Double

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pickedAvatarImage: UIImage?
    @State private var existingAvatarImage: UIImage?
    @State private var removeExistingAvatar = false
    @State private var isSaving = false

    private let quickEmojis = ["🌙", "🍷", "✨", "🦊", "🌹", "🎧", "🫧", "💻"]

    private var availableTTSModels: [FishTTSModelConfig] {
        var list = ttsModels.isEmpty ? FishTTSModelConfig.defaults : ttsModels
        let cleanCurrent = ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCurrent.isEmpty && !list.contains(where: { $0.id == cleanCurrent }) {
            list.append(FishTTSModelConfig(id: cleanCurrent, note: "当前值"))
        }
        return list
    }

    init(
        persona: Persona?,
        ttsModels: [FishTTSModelConfig] = FishTTSModelConfig.defaults,
        voicePresets: [FishVoicePreset] = FishVoicePreset.defaults,
        defaultTTSModel: String = FishTTSModelConfig.defaultModelId,
        onSave: @escaping (PersonaPayload, UIImage?, Bool) async -> Void
    ) {
        self.persona = persona
        self.ttsModels = ttsModels
        self.voicePresets = voicePresets
        self.defaultTTSModel = defaultTTSModel
        self.onSave = onSave
        _name = State(initialValue: persona?.name ?? "")
        _avatar = State(initialValue: persona?.avatar ?? "🌙")
        _description = State(initialValue: persona?.description ?? "")
        _systemPrompt = State(initialValue: persona?.systemPrompt ?? "")
        _enableVoice = State(initialValue: persona?.enableVoice ?? true)
        let initialVoice = persona?.voiceId ?? voicePresets.first?.id ?? FishVoicePreset.defaults[0].id
        _voiceId = State(initialValue: initialVoice)
        let initialModel = (persona?.ttsModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? persona!.ttsModel
            : defaultTTSModel
        _ttsModel = State(initialValue: initialModel)
        _ttsEnabledDefault = State(initialValue: persona?.ttsEnabledDefault ?? true)
        _hideTTSTags = State(initialValue: persona?.hideTTSTags ?? true)
        _reasoningEffort = State(initialValue: persona?.reasoningEffort ?? "none")
        _temperature = State(initialValue: persona?.temperature ?? 0.85)
        _existingAvatarImage = State(initialValue: LocalStore.shared.loadAvatarImage(filename: persona?.avatarImagePath))
    }

    var body: some View {
        NavigationStack {
            Form {
                avatarSection
                basicInfoSection
                systemPromptSection
                voiceSection
                reasoningSection
            }
            .navigationTitle(persona == nil ? "新建角色" : "编辑角色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task {
                            isSaving = true
                            let payload = PersonaPayload(
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                avatar: avatar.isEmpty ? "🌙" : avatar,
                                avatarImagePath: removeExistingAvatar ? nil : persona?.avatarImagePath,
                                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                                systemPrompt: systemPrompt,
                                enableVoice: enableVoice,
                                voiceId: enableVoice ? voiceId.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                                ttsModel: ttsModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? defaultTTSModel
                                    : ttsModel.trimmingCharacters(in: .whitespacesAndNewlines),
                                ttsEnabledDefault: enableVoice ? ttsEnabledDefault : false,
                                hideTTSTags: hideTTSTags,
                                reasoningEffort: reasoningEffort,
                                temperature: temperature
                            )
                            await onSave(payload, pickedAvatarImage, removeExistingAvatar)
                            isSaving = false
                            dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        await MainActor.run {
                            pickedAvatarImage = uiImage
                            removeExistingAvatar = false
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sections

    private var avatarSection: some View {
        Section("角色头像") {
            VStack(spacing: 12) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    ZStack(alignment: .bottomTrailing) {
                        if let preview = pickedAvatarImage ?? (removeExistingAvatar ? nil : existingAvatarImage) {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 88, height: 88)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(WLTheme.accent, lineWidth: 2))
                        } else {
                            ZStack {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [WLTheme.accent, WLTheme.pink],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 88, height: 88)
                                Text(avatar.isEmpty ? "🌙" : avatar)
                                    .font(.system(size: 40))
                            }
                        }

                        Image(systemName: "camera.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(WLTheme.accent, in: Circle())
                            .overlay(Circle().stroke(Color.black, lineWidth: 2))
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 14) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Text("从相册上传头像")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(WLTheme.accent)
                    }

                    if pickedAvatarImage != nil || (!removeExistingAvatar && existingAvatarImage != nil) {
                        Button("移除照片", role: .destructive) {
                            pickedAvatarImage = nil
                            removeExistingAvatar = true
                        }
                        .font(.system(size: 13))
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickEmojis, id: \.self) { emoji in
                            Button {
                                avatar = emoji
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 20))
                                    .frame(width: 36, height: 36)
                                    .background(
                                        avatar == emoji ? WLTheme.accent.opacity(0.25) : WLTheme.surface2,
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private var basicInfoSection: some View {
        Section("基础信息") {
            TextField("角色名称（如：林晚 / 日常助手）", text: $name)
            TextField("简短备注（可选）", text: $description)
        }
    }

    private var systemPromptSection: some View {
        Section {
            TextEditor(text: $systemPrompt)
                .frame(minHeight: 120)
                .font(.system(size: 14))
        } header: {
            Text("角色 System Prompt（角色设定）")
        } footer: {
            Text("此处仅填写角色设定；开启语音合成对话时，系统会自动将「角色设定」与总配置中的「音色合成 Prompt」结构化合并后发给大模型。")
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle(isOn: $enableVoice) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用语音（Fish Audio S3-Pro）")
                    Text(enableVoice ? "已开启：支持流式语音播报与实时通话" : "已关闭：普通纯文字聊天，绝不调用 S3-Pro")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(WLTheme.green)

            if enableVoice {
                Picker("TTS 模型", selection: $ttsModel) {
                    ForEach(availableTTSModels) { option in
                        Text(option.displayName).tag(option.id)
                    }
                }
                .pickerStyle(.menu)

                VStack(alignment: .leading, spacing: 8) {
                    Text("音色列表（可在总配置中维护）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if voicePresets.isEmpty {
                        Text("暂无预设音色，可在总配置中新增或在下方手动填写 ID")
                            .font(.system(size: 12))
                            .foregroundStyle(WLTheme.textMuted)
                    } else {
                        ForEach(voicePresets) { preset in
                            Button {
                                voiceId = preset.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(WLTheme.textPrimary)
                                        Text(preset.subtitle.isEmpty ? "\(preset.id.prefix(12))..." : "\(preset.subtitle) · \(preset.id.prefix(10))...")
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(WLTheme.textMuted)
                                    }
                                    Spacer()
                                    if voiceId == preset.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(WLTheme.green)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("音色 Reference ID（支持手动输入）", text: $voiceId)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Toggle("默认自动播报语音", isOn: $ttsEnabledDefault)
                    .tint(WLTheme.accent)

                Toggle("默认隐藏 [语气标签]", isOn: $hideTTSTags)
                    .tint(WLTheme.accent)
            }
        } header: {
            Text("模式与音色配置")
        } footer: {
            if enableVoice {
                Text("TTS 模型与音色列表均与总配置实时联动，默认使用 s3-pro-free（HTTP model Header 传递）。")
            } else {
                Text("关闭语音后该角色将作为普通聊天使用，顶部隐藏实时通话按钮并显示思考强度快捷切换。")
            }
        }
    }

    private var reasoningSection: some View {
        Section("Mac Splash / Qwen4 推理参数") {
            Picker("思考强度（reasoning_effort）", selection: $reasoningEffort) {
                ForEach(ReasoningEffortOption.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("采样温度（temperature）")
                    Spacer()
                    Text(String(format: "%.2f", temperature))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $temperature, in: 0.1...1.2, step: 0.05)
                    .tint(WLTheme.accent)
            }
        }
    }
}

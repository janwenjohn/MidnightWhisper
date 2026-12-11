import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var fishInput: String = ""
    @State private var splashInput: String = AppConfigStore.splashAPIKey
    @State private var confirmClearSession = false
    @State private var confirmClearAllData = false
    @State private var isAddingTTSModel = false
    @State private var editingTTSModel: FishTTSModelConfig?
    @State private var isAddingVoicePreset = false
    @State private var editingVoicePreset: FishVoicePreset?
    @State private var isChangingPassword = false

    var body: some View {
        NavigationStack {
            ZStack {
                WLTheme.phoneBG.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        sectionHeader("Mac mini Splash 本地大模型直连")
                        splashCard

                        sectionHeader("Fish Audio S3-Pro 云端语音直连")
                        fishAudioCard

                        sectionHeader("TTS 模型配置（角色下拉联动）")
                        ttsModelsCard

                        sectionHeader("音色 ID 维护（名称与 Reference ID）")
                        voicePresetsCard

                        sectionHeader("TTS Prompt 配置（音色合成系统提示词）")
                        ttsPromptCard

                        sectionHeader("原生音频、ASR 与打断")
                        audioSettingsCard

                        sectionHeader("隐私锁与本机存储")
                        privacyAndStorageCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle("直连与语音设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(WLTheme.accent)
                }
            }
            .onAppear {
                viewModel.refreshStorageSummary()
            }
            .alert("清空当前窗口？", isPresented: $confirmClearSession) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    Task { await viewModel.clearCurrentSession() }
                }
            } message: {
                Text("将清空当前聊天窗口的历史记录与本机 MP3 音频留档。")
            }
            .alert("一键清空本机全部记录与音频？", isPresented: $confirmClearAllData) {
                Button("取消", role: .cancel) {}
                Button("确认清空", role: .destructive) {
                    Task { await viewModel.clearAllLocalData() }
                }
            } message: {
                Text("将删除本机所有聊天窗口与音频文件（保留角色配置与头像），且不可恢复。")
            }
            .sheet(isPresented: $isAddingTTSModel) {
                TTSModelEditorSheet(model: nil) { modelId, note in
                    viewModel.addTTSModel(id: modelId, note: note)
                }
            }
            .sheet(item: $editingTTSModel) { model in
                TTSModelEditorSheet(model: model) { newId, note in
                    viewModel.updateTTSModel(originalId: model.id, newId: newId, note: note)
                }
            }
            .sheet(isPresented: $isAddingVoicePreset) {
                VoicePresetEditorSheet(preset: nil) { name, voiceId, subtitle in
                    viewModel.addVoicePreset(name: name, voiceId: voiceId, subtitle: subtitle)
                }
            }
            .sheet(item: $editingVoicePreset) { preset in
                VoicePresetEditorSheet(preset: preset) { name, newVoiceId, subtitle in
                    viewModel.updateVoicePreset(
                        originalId: preset.id,
                        name: name,
                        newVoiceId: newVoiceId,
                        subtitle: subtitle
                    )
                }
            }
            .sheet(isPresented: $isChangingPassword) {
                ChangePasswordSheet(hasExistingPassword: viewModel.hasConfiguredPassword) { current, newPass, confirm in
                    viewModel.updateLoginPassword(current: current, newPassword: newPass, confirm: confirm)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(WLTheme.textMuted)
            .padding(.leading, 4)
    }

    private var splashCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("直连 Mac mini 局域网或 Tailscale IP（如 http://100.x.x.x:8000/v1）")
                .font(.system(size: 12))
                .foregroundStyle(WLTheme.textMuted)

            TextField("http://192.168.1.100:8000/v1", text: $viewModel.splashBaseURL)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(WLTheme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

            HStack {
                Text("模型 ID")
                    .font(.system(size: 13))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                if !viewModel.availableModels.isEmpty {
                    Menu {
                        ForEach(viewModel.availableModels) { model in
                            Button(model.id) { viewModel.splashModelId = model.id }
                        }
                    } label: {
                        Text("从 /v1/models 选择 ▾")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(WLTheme.accent)
                    }
                }
            }

            TextField("留空自动使用首个已加载模型", text: $viewModel.splashModelId)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(WLTheme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

            SecureField("Splash 可选 API Key（无鉴权留空）", text: $splashInput)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(WLTheme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))
                .onChange(of: splashInput) { _, newValue in
                    AppConfigStore.setSplashAPIKey(newValue)
                }

            if let health = viewModel.healthStatus {
                HStack(spacing: 6) {
                    Circle().fill(WLTheme.green).frame(width: 7, height: 7)
                    Text("已直连 · \(health.rttMs)ms · \(health.modelName)")
                        .font(.system(size: 12))
                        .foregroundStyle(WLTheme.green)
                }
            }

            Button {
                Task { await viewModel.testSplashConnection(showToastOnResult: true) }
            } label: {
                HStack {
                    if viewModel.isTestingHealth {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(viewModel.isTestingHealth ? "正在检测连通性..." : "测试 Mac Splash 连通并拉取模型")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(WLTheme.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(viewModel.isTestingHealth)
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var fishAudioCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AppConfigStore.effectiveFishKey.isEmpty ? WLTheme.red : WLTheme.green)
                    .frame(width: 7, height: 7)
                Text(fishStatusLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppConfigStore.effectiveFishKey.isEmpty ? WLTheme.red : WLTheme.green)
            }

            TextField("https://api.fish.audio", text: $viewModel.fishBaseURL)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(WLTheme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

            HStack(spacing: 8) {
                SecureField("自定义 Fish Audio Key 覆盖（可选）", text: $fishInput)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(WLTheme.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

                Button("保存") {
                    AppConfigStore.setCustomFishKey(fishInput)
                    fishInput = ""
                    viewModel.showToast("已保存自定义 Fish Audio Key")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(WLTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                .disabled(fishInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if AppConfigStore.hasCustomFishKey {
                Button("恢复应用包内置 Key") {
                    AppConfigStore.setCustomFishKey("")
                    viewModel.showToast("已恢复应用包内置 Key")
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(WLTheme.accent)
            }

            Divider().overlay(WLTheme.border)

            Toggle(isOn: $viewModel.fishLowLatencyForPaid) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("付费模型启用 latency: low")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textPrimary)
                    Text("仅对付费 s3-pro / drama-3 生效；s3-pro-free 会自动省略该字段")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WLTheme.textMuted)
                }
            }
            .tint(WLTheme.green)
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var fishStatusLabel: String {
        if AppConfigStore.hasCustomFishKey {
            return "当前状态：已启用自定义覆盖 Key"
        }
        if AppConfigStore.hasDefaultBundleValue {
            return "当前状态：已加载应用包内置 Key（开箱即用）"
        }
        return "当前状态：未检测到 Fish Audio Key"
    }

    private var ttsModelsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("默认包含 s3-pro-free、s3-pro、drama-3，可增删改")
                    .font(.system(size: 12))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                Button("恢复默认") {
                    viewModel.resetTTSModelsToDefaults()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(WLTheme.textMuted)
            }

            VStack(spacing: 8) {
                ForEach(viewModel.ttsModels) { model in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(model.id)
                                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(WLTheme.textPrimary)
                                if model.id == viewModel.defaultTTSModelId {
                                    Text("默认")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(WLTheme.green)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(WLTheme.green.opacity(0.14), in: Capsule())
                                }
                            }
                            if !model.note.isEmpty {
                                Text(model.note)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(WLTheme.textMuted)
                            }
                        }

                        Spacer()

                        Button {
                            editingTTSModel = model
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(WLTheme.textPrimary)
                                .frame(width: 30, height: 30)
                                .background(WLTheme.surface2, in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            viewModel.deleteTTSModel(model)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(viewModel.ttsModels.count > 1 ? WLTheme.red : WLTheme.textMuted.opacity(0.4))
                                .frame(width: 30, height: 30)
                                .background(WLTheme.surface2, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.ttsModels.count <= 1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))
                }
            }

            Button {
                isAddingTTSModel = true
            } label: {
                Label("新增 TTS 模型", systemImage: "plus.circle.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(WLTheme.accent, in: RoundedRectangle(cornerRadius: 10))
            }

            Text("修改或删除模型后，将自动联动更新对应角色的 TTS 模型与后台请求 Header。")
                .font(.system(size: 11.5))
                .foregroundStyle(WLTheme.textMuted)
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var voicePresetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("维护音色名称与 Fish Audio Reference ID")
                    .font(.system(size: 12))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                Button("恢复默认") {
                    viewModel.resetVoicePresetsToDefaults()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(WLTheme.textMuted)
            }

            if viewModel.voicePresets.isEmpty {
                Text("暂无已维护音色，点击下方按钮新增。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(WLTheme.textMuted)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.voicePresets) { preset in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(preset.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(WLTheme.textPrimary)
                                    if !preset.subtitle.isEmpty {
                                        Text(preset.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(WLTheme.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                Text(preset.id)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(WLTheme.accent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Button {
                                editingVoicePreset = preset
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(WLTheme.textPrimary)
                                    .frame(width: 30, height: 30)
                                    .background(WLTheme.surface2, in: Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.deleteVoicePreset(preset)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(WLTheme.red)
                                    .frame(width: 30, height: 30)
                                    .background(WLTheme.surface2, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))
                    }
                }
            }

            Button {
                isAddingVoicePreset = true
            } label: {
                Label("新增音色 ID", systemImage: "plus.circle.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(WLTheme.accent, in: RoundedRectangle(cornerRadius: 10))
            }

            Text("修改或删除音色后，关联角色的 reference_id 与后台语音请求将自动联动更新。")
                .font(.system(size: 11.5))
                .foregroundStyle(WLTheme.textMuted)
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var ttsPromptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text("开启语音合成对话时，自动按「角色设定 + 音色合成规范」两段结构化合并为总 system_prompt 发送给 LLM")
                    .font(.system(size: 12))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer(minLength: 8)
                Button("恢复默认") {
                    viewModel.resetTTSSystemPromptToDefault()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(WLTheme.accent)
            }

            TextEditor(text: $viewModel.ttsSystemPrompt)
                .scrollContentBackground(.hidden)
                .font(.system(size: 12.5))
                .foregroundStyle(WLTheme.textPrimary)
                .lineSpacing(3)
                .frame(minHeight: 190)
                .padding(10)
                .background(Color(red: 0.071, green: 0.078, blue: 0.106), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

            HStack {
                Text("仅在语音合成开启时自动拼接；纯文字模式不附加此段")
                    .font(.system(size: 11.5))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                Text("\(viewModel.ttsSystemPrompt.count) 字")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(WLTheme.textMuted)
            }
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var audioSettingsCard: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $viewModel.autoBargeInEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("硬件 AEC 免提自动打断")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textPrimary)
                    Text("AVAudioSession .voiceChat 外放也可开口插话")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WLTheme.textMuted)
                }
            }
            .tint(WLTheme.green)
            .padding(.vertical, 10)

            Divider().overlay(WLTheme.border)

            Toggle(isOn: $viewModel.backgroundAudioEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("锁屏 / 后台继续播放语音")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textPrimary)
                    Text("戴耳机熄屏放口袋照常听回复")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WLTheme.textMuted)
                }
            }
            .tint(WLTheme.green)
            .padding(.vertical, 10)

            Divider().overlay(WLTheme.border)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动断句静音阈值")
                            .font(.system(size: 14))
                            .foregroundStyle(WLTheme.textPrimary)
                        Text("说完停顿后端侧 SFSpeechRecognizer 自动识别发送")
                            .font(.system(size: 11.5))
                            .foregroundStyle(WLTheme.textMuted)
                    }
                    Spacer()
                    Text("\(viewModel.vadSilenceMs) ms")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(WLTheme.textMuted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(WLTheme.surface2, in: RoundedRectangle(cornerRadius: 6))
                }

                Slider(
                    value: Binding(
                        get: { Double(viewModel.vadSilenceMs) },
                        set: { viewModel.vadSilenceMs = Int($0.rounded()) }
                    ),
                    in: 400...1200,
                    step: 50
                )
                .tint(WLTheme.accent)
            }
            .padding(.top, 10)
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }

    private var privacyAndStorageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $viewModel.faceIDLockEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台切回启用 Face ID 解锁")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textPrimary)
                    Text("开启后从后台切回优先刷脸解锁；关闭时每次切回均需输入登录密码")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WLTheme.textMuted)
                }
            }
            .tint(WLTheme.green)

            Button {
                isChangingPassword = true
            } label: {
                HStack {
                    Text("修改登录口令")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(WLTheme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WLTheme.textMuted)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            Divider().overlay(WLTheme.border)

            HStack {
                Text("本机音频与头像占用")
                    .font(.system(size: 13.5))
                    .foregroundStyle(WLTheme.textMuted)
                Spacer()
                Text(viewModel.storageSummaryText)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(WLTheme.textPrimary)
            }

            Button {
                confirmClearSession = true
            } label: {
                Text("清空当前聊天窗口")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WLTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WLTheme.surface2, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(WLTheme.border, lineWidth: 1))
            }

            Button {
                confirmClearAllData = true
            } label: {
                Text("一键清空本机全部记录与音频")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WLTheme.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WLTheme.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(WLTheme.red.opacity(0.32), lineWidth: 1))
            }
        }
        .padding(14)
        .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))
    }
}

// MARK: - TTS Model Add / Edit Sheet

private struct TTSModelEditorSheet: View {
    let model: FishTTSModelConfig?
    let onSave: (String, String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var modelId: String
    @State private var note: String

    init(model: FishTTSModelConfig?, onSave: @escaping (String, String) -> Bool) {
        self.model = model
        self.onSave = onSave
        _modelId = State(initialValue: model?.id ?? "")
        _note = State(initialValue: model?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("模型标识（HTTP model Header）") {
                    TextField("例如：s3-pro-free / s3-pro / drama-3", text: $modelId)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("备注名称（可选）") {
                    TextField("例如：免费同款 / 付费低延迟 / 戏剧化", text: $note)
                }
            }
            .navigationTitle(model == nil ? "新增 TTS 模型" : "编辑 TTS 模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if onSave(modelId, note) {
                            dismiss()
                        }
                    }
                    .disabled(modelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Voice Preset Add / Edit Sheet

private struct VoicePresetEditorSheet: View {
    let preset: FishVoicePreset?
    let onSave: (String, String, String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var voiceId: String
    @State private var subtitle: String

    init(preset: FishVoicePreset?, onSave: @escaping (String, String, String) -> Bool) {
        self.preset = preset
        self.onSave = onSave
        _name = State(initialValue: preset?.name ?? "")
        _voiceId = State(initialValue: preset?.id ?? "")
        _subtitle = State(initialValue: preset?.subtitle ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("音色名称") {
                    TextField("例如：默认女声 / 旁白", text: $name)
                }

                Section("音色 ID（Fish Audio Reference ID）") {
                    TextField("粘贴 32 位 Reference ID", text: $voiceId)
                        .font(.system(size: 13.5, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("音色描述（可选）") {
                    TextField("例如：对话音色 · 自然贴耳", text: $subtitle)
                }
            }
            .navigationTitle(preset == nil ? "新增音色 ID" : "编辑音色 ID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if onSave(name, voiceId, subtitle) {
                            dismiss()
                        }
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || voiceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}

// MARK: - Change Login Password Sheet

private struct ChangePasswordSheet: View {
    let hasExistingPassword: Bool
    let onSubmit: (String, String, String) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var currentPassword: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if hasExistingPassword {
                    Section("当前口令") {
                        SecureField("输入当前登录口令", text: $currentPassword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section("新口令（至少 \(ChatViewModel.minimumPasswordLength) 位）") {
                    SecureField("输入新口令", text: $newPassword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("再次确认新口令", text: $confirmPassword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(WLTheme.red)
                    }
                }
            }
            .navigationTitle("修改登录口令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if let err = onSubmit(currentPassword, newPassword, confirmPassword) {
                            errorMessage = err
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(newPassword.isEmpty || confirmPassword.isEmpty || (hasExistingPassword && currentPassword.isEmpty))
                }
            }
        }
    }
}

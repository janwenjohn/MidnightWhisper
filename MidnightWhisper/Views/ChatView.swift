import SwiftUI

struct ChatView: View {
    @Bindable var viewModel: ChatViewModel
    @FocusState private var isTextFocused: Bool
    @State private var holdDragOffsetY: CGFloat = 0
    @State private var pendingRegenerateMessage: ChatMessage?

    var body: some View {
        ZStack(alignment: .top) {
            WLTheme.phoneBG.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                if viewModel.isCallActive && !viewModel.isLiveCallPresented {
                    minimizedCallBanner
                }
                if viewModel.selectedPersona.enableVoice {
                    modeStrip
                }
                messageList
                composerBar
            }

            if viewModel.isHoldRecording {
                holdRecordingHUD
            }

            ToastOverlay(message: viewModel.toastMessage)
                .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        }
        .sheet(isPresented: $viewModel.isPersonaSheetPresented) {
            PersonaSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isSettingsPresented) {
            SettingsView(viewModel: viewModel)
        }
        .fullScreenCover(isPresented: $viewModel.isLiveCallPresented) {
            LiveCallView(viewModel: viewModel)
        }
        .alert(
            "重新生成此对话？",
            isPresented: Binding(
                get: { pendingRegenerateMessage != nil },
                set: { if !$0 { pendingRegenerateMessage = nil } }
            )
        ) {
            Button("取消", role: .cancel) {
                pendingRegenerateMessage = nil
            }
            Button("删除后续并重新生成", role: .destructive) {
                if let target = pendingRegenerateMessage {
                    pendingRegenerateMessage = nil
                    Task { await viewModel.regenerateMessage(target) }
                }
            }
        } message: {
            if let target = pendingRegenerateMessage {
                let count = viewModel.followingMessageCountForRegeneration(of: target)
                Text("将删除该对话及之后的 \(count) 条记录，并从此处重新生成回复。")
            }
        }
    }

    // MARK: - Adaptive Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                viewModel.isPersonaSheetPresented = true
            } label: {
                HStack(spacing: 10) {
                    AvatarBadge(persona: viewModel.selectedPersona, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(viewModel.selectedPersona.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(WLTheme.textPrimary)
                                .lineLimit(1)
                            if let title = viewModel.currentSession?.title, !title.isEmpty {
                                Text("· \(title)")
                                    .font(.system(size: 13))
                                    .foregroundStyle(WLTheme.textMuted)
                                    .lineLimit(1)
                            }
                            Text("▾")
                                .font(.system(size: 13))
                                .foregroundStyle(WLTheme.textMuted)
                        }
                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 6, height: 6)
                            Text(statusSubtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(statusTextColor)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)

            HStack(spacing: 8) {
                if !viewModel.selectedPersona.enableVoice {
                    Menu {
                        ForEach(ReasoningEffortOption.allCases) { option in
                            Button {
                                viewModel.updateSelectedPersonaReasoningEffort(option.rawValue)
                            } label: {
                                if viewModel.selectedPersona.reasoningEffort == option.rawValue {
                                    Label("思考: \(option.label)", systemImage: "checkmark")
                                } else {
                                    Text("思考: \(option.label)")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "brain")
                                .font(.system(size: 11))
                            Text(viewModel.selectedPersona.reasoningEffort)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(WLTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(WLTheme.surface, in: Capsule())
                        .overlay(Capsule().stroke(WLTheme.accent.opacity(0.45), lineWidth: 1))
                    }
                }

                Button {
                    viewModel.isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(WLTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(WLTheme.surface, in: Circle())
                        .overlay(Circle().stroke(WLTheme.border, lineWidth: 1))
                }

                if viewModel.selectedPersona.enableVoice {
                    Button {
                        Task { await viewModel.startLiveCall() }
                    } label: {
                        Image(systemName: "phone.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(red: 0.024, green: 0.106, blue: 0.071))
                            .frame(width: 36, height: 36)
                            .background(
                                LinearGradient(
                                    colors: [WLTheme.green, WLTheme.greenDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Circle()
                            )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(WLTheme.phoneBG.opacity(0.92))
        .overlay(alignment: .bottom) {
            Rectangle().fill(WLTheme.border).frame(height: 1)
        }
    }

    private var statusDotColor: Color {
        viewModel.healthStatus?.isHealthy == true ? WLTheme.green : WLTheme.textMuted
    }

    private var statusTextColor: Color {
        viewModel.healthStatus?.isHealthy == true ? WLTheme.green : WLTheme.textMuted
    }

    private var statusSubtitle: String {
        if let health = viewModel.healthStatus {
            return health.summaryLabel
        }
        return "Mac Splash 直连 · 待检测"
    }

    // MARK: - Minimized Live Call Banner

    private var minimizedCallBanner: some View {
        Button {
            viewModel.reopenLiveCall()
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(WLTheme.green)
                    .frame(width: 8, height: 8)
                Text("正在与 \(viewModel.selectedPersona.name) 实时通话 · 点击回到通话")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(WLTheme.textPrimary)
                Spacer()
                Image(systemName: "chevron.up.circle.fill")
                    .foregroundStyle(WLTheme.green)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(WLTheme.green.opacity(0.14))
            .overlay(alignment: .bottom) {
                Rectangle().fill(WLTheme.green.opacity(0.25)).frame(height: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Voice Mode Strip (Only Shown when `selectedPersona.enableVoice == true`)

    private var modeStrip: some View {
        HStack {
            HStack(spacing: 2) {
                modeSegmentButton(title: "纯文字", active: !viewModel.autoPlayVoice) {
                    viewModel.autoPlayVoice = false
                    viewModel.showToast("当前窗口已切换：静音纯文字")
                }
                modeSegmentButton(title: "自动播语音", active: viewModel.autoPlayVoice) {
                    viewModel.autoPlayVoice = true
                    viewModel.showToast("已开启：自动 S3-Pro 流式播报")
                }
            }
            .padding(2)
            .background(Color(red: 0.078, green: 0.090, blue: 0.122), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(WLTheme.border, lineWidth: 1))

            Spacer()

            Button {
                viewModel.hideTTSTags.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.hideTTSTags ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                    Text(viewModel.hideTTSTags ? "隐藏语气标签" : "显示语气标签")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(WLTheme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(WLTheme.surface.opacity(0.55))
        .overlay(alignment: .bottom) {
            Rectangle().fill(WLTheme.border).frame(height: 1)
        }
    }

    private func modeSegmentButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? WLTheme.textPrimary : WLTheme.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? WLTheme.surface2 : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Message List

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if viewModel.messages.isEmpty {
                        emptyPlaceholder
                    } else {
                        ForEach(viewModel.messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: viewModel.messages.count) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: viewModel.messages.last?.contentRaw) { _, _ in
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        guard let lastId = viewModel.messages.last?.id else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(lastId, anchor: .bottom)
        }
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            AvatarBadge(persona: viewModel.selectedPersona, size: 64)
            Text("开始与 \(viewModel.selectedPersona.name) 对话")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(WLTheme.textPrimary)
            if !viewModel.selectedPersona.description.isEmpty {
                Text(viewModel.selectedPersona.description)
                    .font(.system(size: 12.5))
                    .foregroundStyle(WLTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            Text(viewModel.selectedPersona.enableVoice
                 ? "🔊 语音模式：直连 Mac Splash + Fish Audio \(viewModel.selectedPersona.ttsModel)"
                 : "💬 普通纯文字模式：直连 Mac Splash，不调用语音接口")
                .font(.system(size: 11.5))
                .foregroundStyle(WLTheme.accent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 64)
    }

    private func messageRow(_ message: ChatMessage) -> some View {
        let isUser = message.role == .user
        return HStack(alignment: .top, spacing: 8) {
            if isUser {
                Spacer(minLength: 44)
            } else {
                AvatarBadge(persona: viewModel.selectedPersona, size: 30)
                    .padding(.top, 2)
            }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                if !isUser, let reasoning = message.reasoningContent, !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ReasoningDisclosureView(reasoning: reasoning)
                }

                bubbleView(message, isUser: isUser)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = viewModel.hideTTSTags ? message.contentDisplay : message.contentRaw
                            viewModel.showToast("已复制消息内容")
                        } label: {
                            Label("复制内容", systemImage: "doc.on.doc")
                        }

                        if !message.isStreaming {
                            Button {
                                handleRegenerateTap(message)
                            } label: {
                                Label("重新生成", systemImage: "arrow.clockwise")
                            }

                            Button(role: .destructive) {
                                Task { await viewModel.deleteMessage(message) }
                            } label: {
                                Label("删除该条消息", systemImage: "trash")
                            }
                        }
                    }

                HStack(spacing: 6) {
                    if !isUser && message.hasAudio {
                        audioPill(for: message)
                    }
                    if !message.isStreaming {
                        messageSubscriptActions(for: message)
                    }
                }
            }

            if !isUser {
                Spacer(minLength: 32)
            }
        }
    }

    @ViewBuilder
    private func bubbleView(_ message: ChatMessage, isUser: Bool) -> some View {
        Group {
            if message.isStreaming && message.contentRaw.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(WLTheme.accent)
                    Text("Mac Splash 正在生成...")
                        .font(.system(size: 13.5))
                        .foregroundStyle(WLTheme.textMuted)
                }
            } else if !isUser && !viewModel.selectedPersona.enableVoice {
                // Normal chat: render Markdown cleanly
                Text(markdownAttributed(message.contentRaw))
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(WLTheme.textPrimary)
                    .textSelection(.enabled)
            } else {
                let displayAttributed = TTSTagParser.attributedText(
                    from: message.contentRaw,
                    showTags: !viewModel.hideTTSTags && !isUser && viewModel.selectedPersona.enableVoice
                )
                Text(displayAttributed)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(isUser ? .white : WLTheme.textPrimary)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            if isUser {
                UnevenRoundedRectangle(
                    topLeadingRadius: 18,
                    bottomLeadingRadius: 18,
                    bottomTrailingRadius: 6,
                    topTrailingRadius: 18
                )
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.361, green: 0.486, blue: 0.980), WLTheme.accentDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            } else {
                UnevenRoundedRectangle(
                    topLeadingRadius: 18,
                    bottomLeadingRadius: 6,
                    bottomTrailingRadius: 18,
                    topTrailingRadius: 18
                )
                .fill(WLTheme.surface)
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 18,
                        bottomLeadingRadius: 6,
                        bottomTrailingRadius: 18,
                        topTrailingRadius: 18
                    )
                    .stroke(WLTheme.border, lineWidth: 1)
                )
            }
        }
    }

    private func markdownAttributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    private func audioPill(for message: ChatMessage) -> some View {
        let isCurrentlyPlaying = viewModel.replayingMessageId == message.id
            || (message.isStreaming && viewModel.isAudioPlaying)

        return Button {
            Task {
                await viewModel.toggleMessageAudio(message)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isCurrentlyPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10))
                AnimatedWaveBars(isPlaying: isCurrentlyPlaying)
                Text("\(message.formattedDuration) · \(message.ttsModelLabel)")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isCurrentlyPlaying ? Color(red: 0.78, green: 0.835, blue: 1.0) : WLTheme.textMuted)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(isCurrentlyPlaying ? WLTheme.accent.opacity(0.16) : WLTheme.surface2)
            )
            .overlay(
                Capsule()
                    .stroke(isCurrentlyPlaying ? WLTheme.accent : WLTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func messageSubscriptActions(for message: ChatMessage) -> some View {
        HStack(spacing: 4) {
            Button {
                handleRegenerateTap(message)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WLTheme.textMuted)
                    .frame(width: 24, height: 22)
                    .background(WLTheme.surface2.opacity(0.75), in: Capsule())
                    .overlay(Capsule().stroke(WLTheme.border, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新生成")

            Button {
                let haptic = UIImpactFeedbackGenerator(style: .light)
                haptic.impactOccurred()
                Task { await viewModel.deleteMessage(message) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(WLTheme.textMuted)
                    .frame(width: 24, height: 22)
                    .background(WLTheme.surface2.opacity(0.75), in: Capsule())
                    .overlay(Capsule().stroke(WLTheme.border, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除消息")
        }
    }

    private func handleRegenerateTap(_ message: ChatMessage) {
        let haptic = UIImpactFeedbackGenerator(style: .light)
        haptic.impactOccurred()
        if viewModel.followingMessageCountForRegeneration(of: message) > 0 {
            pendingRegenerateMessage = message
        } else {
            Task { await viewModel.regenerateMessage(message) }
        }
    }

    // MARK: - Composer

    private var composerBar: some View {
        HStack(spacing: 8) {
            Button {
                isTextFocused = false
                viewModel.isVoiceInputMode.toggle()
            } label: {
                Image(systemName: viewModel.isVoiceInputMode ? "keyboard" : "mic.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WLTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(WLTheme.surface, in: Circle())
                    .overlay(Circle().stroke(WLTheme.border, lineWidth: 1))
            }

            if viewModel.isVoiceInputMode {
                holdToTalkBar
            } else {
                TextField(
                    composerPlaceholder,
                    text: $viewModel.draftText,
                    axis: .vertical
                )
                .lineLimit(1...4)
                .focused($isTextFocused)
                .font(.system(size: 14.5))
                .foregroundStyle(WLTheme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(WLTheme.surface, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(WLTheme.border, lineWidth: 1))
                .submitLabel(.send)
                .onSubmit {
                    Task { await viewModel.sendTextMessage() }
                }

                if viewModel.activeStreamingTurnId != nil {
                    Button {
                        Task { await viewModel.abortCurrentTurn() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(WLTheme.red, in: Circle())
                    }
                } else {
                    Button {
                        Task { await viewModel.sendTextMessage() }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(
                                viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? WLTheme.accent.opacity(0.45)
                                    : WLTheme.accent,
                                in: Circle()
                            )
                    }
                    .disabled(viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(WLTheme.phoneBG.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle().fill(WLTheme.border).frame(height: 1)
        }
    }

    private var composerPlaceholder: String {
        if !viewModel.selectedPersona.enableVoice {
            return "发消息（普通纯文字 · 直连 Mac Splash）..."
        }
        return viewModel.autoPlayVoice ? "发消息（自动流式语音）..." : "发消息（当前静音模式）..."
    }

    private var holdToTalkBar: some View {
        Text(viewModel.isHoldRecording
             ? (viewModel.isHoldCancelZone ? "松开手指 · 取消发送" : "正在聆听... 松开发送")
             : "按住 说话（端侧识别）")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(viewModel.isHoldRecording ? .white : WLTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(
                        viewModel.isHoldRecording
                            ? (viewModel.isHoldCancelZone ? WLTheme.red : WLTheme.accent)
                            : WLTheme.surface2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        holdDragOffsetY = value.translation.height
                        if !viewModel.isHoldRecording {
                            viewModel.startHoldToTalk()
                        }
                        viewModel.updateHoldCancelZone(value.translation.height < -60)
                    }
                    .onEnded { _ in
                        holdDragOffsetY = 0
                        viewModel.finishHoldToTalk()
                    }
            )
    }

    private var holdRecordingHUD: some View {
        VStack(spacing: 10) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: viewModel.isHoldCancelZone ? "arrow.uturn.backward.circle.fill" : "waveform")
                    .font(.system(size: 32))
                    .foregroundStyle(viewModel.isHoldCancelZone ? WLTheme.red : WLTheme.accent)
                Text(viewModel.isHoldCancelZone ? "松开手取消发送" : "正在录音 · 上滑取消")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                ProgressView(value: Double(viewModel.micLevel))
                    .tint(viewModel.isHoldCancelZone ? WLTheme.red : WLTheme.green)
                    .frame(width: 120)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(WLTheme.border, lineWidth: 1))
            Spacer()
        }
        .allowsHitTesting(false)
    }
}

private struct ReasoningDisclosureView: View {
    let reasoning: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 11))
                    Text("思考过程")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10))
                }
                .foregroundStyle(WLTheme.textMuted)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(reasoning)
                    .font(.system(size: 12.5))
                    .foregroundStyle(WLTheme.textMuted)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(WLTheme.surface2.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WLTheme.border, lineWidth: 1))
    }
}

import SwiftUI

struct LiveCallView: View {
    @Bindable var viewModel: ChatViewModel

    var body: some View {
        ZStack(alignment: .top) {
            RadialGradient(
                colors: [
                    Color(red: 0.137, green: 0.169, blue: 0.290),
                    Color(red: 0.071, green: 0.082, blue: 0.129),
                    Color(red: 0.039, green: 0.047, blue: 0.071)
                ],
                center: .init(x: 0.5, y: 0.35),
                startRadius: 20,
                endRadius: 520
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.top, 8)

                Spacer(minLength: 16)

                personaMeta

                Spacer(minLength: 18)

                VoiceOrbView(
                    persona: viewModel.selectedPersona,
                    callState: viewModel.callState,
                    micLevel: viewModel.micLevel,
                    onTap: {
                        viewModel.triggerBargeIn()
                    }
                )

                Spacer(minLength: 20)

                subtitleAndMetrics

                Spacer(minLength: 24)

                controlBar
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 22)

            ToastOverlay(message: viewModel.toastMessage)
                .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        }
        .sheet(isPresented: $viewModel.isSettingsPresented) {
            SettingsView(viewModel: viewModel)
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                viewModel.minimizeLiveCall()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(WLTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.08), in: Circle())
                    .overlay(Circle().stroke(WLTheme.border, lineWidth: 1))
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(WLTheme.green)
                    .frame(width: 6, height: 6)
                Text("硬件 AEC 防回声已开启")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(WLTheme.green)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(WLTheme.green.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(WLTheme.green.opacity(0.3), lineWidth: 1))

            Spacer()

            Button {
                viewModel.isSettingsPresented = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WLTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.08), in: Circle())
                    .overlay(Circle().stroke(WLTheme.border, lineWidth: 1))
            }
        }
    }

    private var personaMeta: some View {
        VStack(spacing: 6) {
            Text("\(viewModel.selectedPersona.name) · 实时语音")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(WLTheme.textPrimary)
            Text("Fish Audio \(viewModel.selectedPersona.ttsModel) · \(viewModel.voiceDisplayName(for: viewModel.selectedPersona))")
                .font(.system(size: 12.5))
                .foregroundStyle(WLTheme.textMuted)
        }
    }

    private var subtitleAndMetrics: some View {
        VStack(spacing: 10) {
            Text(viewModel.callSubtitle)
                .font(.system(size: 14.5))
                .lineSpacing(4)
                .foregroundStyle(WLTheme.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 76)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(WLTheme.border, lineWidth: 1))

            HStack(spacing: 14) {
                Text("首音延迟: \(formattedTtfb)")
                Text("Qwen4: \(viewModel.selectedPersona.reasoningEffort)")
                Text("直连模式")
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(WLTheme.textMuted)
        }
    }

    private var formattedTtfb: String {
        guard let ttfb = viewModel.lastTtfbSeconds else { return "--" }
        return String(format: "%.2fs", ttfb)
    }

    private var controlBar: some View {
        HStack(spacing: 0) {
            callControlButton(
                icon: "ear.and.waveform",
                label: "自动打断",
                isActive: viewModel.autoBargeInEnabled
            ) {
                viewModel.toggleAutoBargeIn()
            }

            Spacer()

            callControlButton(
                icon: viewModel.isSpeakerEnabled ? "speaker.wave.2.fill" : "phone.fill",
                label: viewModel.isSpeakerEnabled ? "扬声器" : "听筒",
                isActive: viewModel.isSpeakerEnabled
            ) {
                viewModel.toggleSpeaker()
            }

            Spacer()

            callControlButton(
                icon: viewModel.isMuted ? "mic.slash.fill" : "mic.fill",
                label: viewModel.isMuted ? "已静音" : "静音",
                isActive: viewModel.isMuted
            ) {
                viewModel.toggleMute()
            }

            Spacer()

            VStack(spacing: 6) {
                Button {
                    Task { await viewModel.endLiveCall() }
                } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .background(WLTheme.red, in: Circle())
                }
                Text("挂断")
                    .font(.system(size: 11.5))
                    .foregroundStyle(WLTheme.textMuted)
            }
        }
    }

    private func callControlButton(
        icon: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 6) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(
                        isActive ? WLTheme.accent : Color.white.opacity(0.08),
                        in: Circle()
                    )
                    .overlay(
                        Circle().stroke(isActive ? WLTheme.accent : WLTheme.border, lineWidth: 1)
                    )
            }
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(WLTheme.textMuted)
        }
    }
}

struct VoiceOrbView: View {
    let persona: Persona
    let callState: CallState
    let micLevel: Float
    let onTap: () -> Void

    @State private var pulseExpanded = false
    @State private var rotationAngle: Double = 0

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 210, height: 210)
                    .scaleEffect(pulseExpanded ? 1.24 : 0.85)
                    .opacity(pulseExpanded ? 0.0 : 0.85)

                Circle()
                    .stroke(ringColor.opacity(0.28), lineWidth: 1.5)
                    .frame(width: 210, height: 210)
                    .scaleEffect(pulseExpanded ? 1.12 : 0.78)
                    .opacity(pulseExpanded ? 0.15 : 0.7)

                if callState == .thinking {
                    Circle()
                        .trim(from: 0.0, to: 0.35)
                        .stroke(
                            AngularGradient(
                                colors: [WLTheme.accent, WLTheme.pink, .clear],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        )
                        .frame(width: 162, height: 162)
                        .rotationEffect(.degrees(rotationAngle))
                }

                Circle()
                    .fill(coreGradient)
                    .frame(width: 148, height: 148)
                    .scaleEffect(coreScale)
                    .shadow(color: glowColor.opacity(0.55), radius: 28)

                AvatarBadge(persona: persona, size: 126)
                    .scaleEffect(coreScale)
                    .overlay(
                        Circle()
                            .stroke(ringColor.opacity(0.85), lineWidth: 3)
                            .scaleEffect(coreScale)
                    )
            }
            .frame(width: 220, height: 220)
            .contentShape(Circle())
            .onTapGesture {
                onTap()
            }

            VStack(spacing: 4) {
                Text(callState.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(callState.hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
                pulseExpanded = true
            }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                rotationAngle = 360
            }
        }
        .animation(.easeOut(duration: 0.12), value: micLevel)
        .animation(.easeInOut(duration: 0.2), value: callState)
    }

    private var coreScale: CGFloat {
        switch callState {
        case .listening:
            return 1.0 + CGFloat(micLevel) * 0.14
        case .speaking:
            return 1.05
        case .thinking:
            return 0.98
        case .interrupted:
            return 1.08
        }
    }

    private var ringColor: Color {
        switch callState {
        case .listening: return WLTheme.accent
        case .thinking: return Color(red: 0.56, green: 0.45, blue: 1.0)
        case .speaking: return WLTheme.pink
        case .interrupted: return WLTheme.green
        }
    }

    private var glowColor: Color {
        switch callState {
        case .listening: return WLTheme.accent
        case .thinking: return Color(red: 0.54, green: 0.42, blue: 1.0)
        case .speaking: return WLTheme.pink
        case .interrupted: return WLTheme.green
        }
    }

    private var coreGradient: RadialGradient {
        let colors: [Color]
        switch callState {
        case .listening:
            colors = [
                Color(red: 0.612, green: 0.710, blue: 1.0),
                Color(red: 0.361, green: 0.486, blue: 0.980),
                Color(red: 0.231, green: 0.275, blue: 0.659)
            ]
        case .thinking:
            colors = [
                Color(red: 0.71, green: 0.64, blue: 1.0),
                Color(red: 0.45, green: 0.36, blue: 0.95),
                Color(red: 0.25, green: 0.20, blue: 0.58)
            ]
        case .speaking:
            colors = [
                Color(red: 1.0, green: 0.620, blue: 0.761),
                WLTheme.pink,
                Color(red: 0.635, green: 0.231, blue: 0.447)
            ]
        case .interrupted:
            colors = [
                Color(red: 0.494, green: 0.949, blue: 0.753),
                WLTheme.green,
                Color(red: 0.086, green: 0.541, blue: 0.353)
            ]
        }
        return RadialGradient(
            colors: colors,
            center: .init(x: 0.35, y: 0.3),
            startRadius: 6,
            endRadius: 90
        )
    }
}

import SwiftUI
import UIKit

@main
struct MidnightWhisperApp: App {
    @State private var viewModel = ChatViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                ChatView(viewModel: viewModel)
                    .preferredColorScheme(.dark)
                    .task {
                        await viewModel.bootstrap()
                    }

                if viewModel.isAppLocked {
                    LoginLockView(viewModel: viewModel)
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                        .zIndex(100)
                }
            }
            .animation(.easeInOut(duration: 0.32), value: viewModel.isAppLocked)
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    viewModel.lockForBackgroundReturn()
                } else if newPhase == .active, viewModel.isAppLocked, viewModel.lockMode == .biometric {
                    Task { await viewModel.authenticateIfNeeded() }
                }
            }
        }
    }
}

// MARK: - Midnight Neon-Velvet Login & Lock View

private struct LoginLockView: View {
    @Bindable var viewModel: ChatViewModel

    @State private var passwordInput: String = ""
    @State private var confirmPasswordInput: String = ""
    @State private var isPasswordVisible: Bool = false
    @State private var shakeTrigger: CGFloat = 0
    @State private var auroraPhase: Bool = false
    @State private var pulseRing: Bool = false
    @FocusState private var isPasswordFocused: Bool
    @FocusState private var isConfirmFocused: Bool

    private let neonRose = Color(red: 1.0, green: 0.25, blue: 0.56)
    private let neonViolet = Color(red: 0.62, green: 0.34, blue: 1.0)
    private let neonIndigo = Color(red: 0.36, green: 0.50, blue: 1.0)

    var body: some View {
        ZStack {
            atmosphericBackdrop

            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    Spacer(minLength: 48)

                    heroEmblem

                    glassAuthCard
                        .modifier(LoginShakeEffect(animatableData: shakeTrigger))

                    footerCaption

                    Spacer(minLength: 32)
                }
                .padding(.horizontal, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 5.5).repeatForever(autoreverses: true)) {
                auroraPhase = true
            }
            withAnimation(.easeOut(duration: 2.6).repeatForever(autoreverses: false)) {
                pulseRing = true
            }
            if viewModel.lockMode == .password || viewModel.lockMode == .setup {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    isPasswordFocused = true
                }
            }
        }
        .onChange(of: viewModel.lockMode) { _, newMode in
            passwordInput = ""
            confirmPasswordInput = ""
            if newMode == .password || newMode == .setup {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    isPasswordFocused = true
                }
            } else {
                isPasswordFocused = false
                isConfirmFocused = false
            }
        }
    }

    // MARK: - Atmospheric Midnight Aurora Backdrop

    private var atmosphericBackdrop: some View {
        ZStack {
            Color(red: 0.031, green: 0.035, blue: 0.059)
                .ignoresSafeArea()

            Circle()
                .fill(
                    RadialGradient(
                        colors: [neonRose.opacity(0.42), neonRose.opacity(0.0)],
                        center: .center,
                        startRadius: 10,
                        endRadius: 210
                    )
                )
                .frame(width: 400, height: 400)
                .offset(x: auroraPhase ? 95 : -90, y: auroraPhase ? -210 : -150)
                .blur(radius: 36)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [neonViolet.opacity(0.38), neonViolet.opacity(0.0)],
                        center: .center,
                        startRadius: 10,
                        endRadius: 220
                    )
                )
                .frame(width: 420, height: 420)
                .offset(x: auroraPhase ? -110 : 100, y: auroraPhase ? 180 : 110)
                .blur(radius: 44)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [neonIndigo.opacity(0.28), neonIndigo.opacity(0.0)],
                        center: .center,
                        startRadius: 10,
                        endRadius: 180
                    )
                )
                .frame(width: 340, height: 340)
                .offset(x: auroraPhase ? 60 : -40, y: auroraPhase ? 290 : 220)
                .blur(radius: 32)
        }
        .ignoresSafeArea()
    }

    // MARK: - Glowing Hero Emblem

    private var heroEmblem: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [neonRose.opacity(0.55), neonViolet.opacity(0.35), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
                    .frame(width: 132, height: 132)
                    .scaleEffect(pulseRing ? 1.38 : 0.86)
                    .opacity(pulseRing ? 0.0 : 0.85)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                neonRose.opacity(0.38),
                                neonViolet.opacity(0.22),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 12,
                            endRadius: 68
                        )
                    )
                    .frame(width: 126, height: 126)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.11, blue: 0.22),
                                Color(red: 0.08, green: 0.08, blue: 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 92, height: 92)
                    .overlay(
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [neonRose.opacity(0.85), neonViolet.opacity(0.85), neonIndigo.opacity(0.75)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.6
                            )
                    )
                    .shadow(color: neonRose.opacity(0.45), radius: 22, y: 6)

                Image(systemName: viewModel.lockMode == .biometric ? "faceid" : "moon.stars.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, Color(red: 1.0, green: 0.78, blue: 0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: neonRose.opacity(0.6), radius: 10)
            }

            VStack(spacing: 6) {
                Text("夜半私语")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .tracking(6.0)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, Color(red: 0.98, green: 0.74, blue: 0.86), Color(red: 0.76, green: 0.82, blue: 1.0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                Text("MIDNIGHT WHISPER")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .tracking(3.5)
                    .foregroundStyle(Color(red: 0.96, green: 0.78, blue: 0.90).opacity(0.82))

                Text(statusBadgeText)
                    .font(.system(size: 11.5, weight: .medium))
                    .tracking(1.2)
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.06), in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(
                                LinearGradient(
                                    colors: [neonRose.opacity(0.45), neonIndigo.opacity(0.35)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                lineWidth: 0.8
                            )
                    )
            }
        }
    }

    private var statusBadgeText: String {
        switch viewModel.lockMode {
        case .setup:
            return "PRIVATE SANCTUARY · 首次进入请设置私密口令"
        case .biometric:
            return "BIOMETRIC SHIELD · 刷脸回到私密空间"
        case .password:
            return !viewModel.hasCompletedInitialLogin
                ? "PRIVATE SANCTUARY · 首次进入需口令验证"
                : "SESSION LOCKED · 请输入私密口令"
        }
    }

    // MARK: - Frosted Neon Glass Auth Card

    private var glassAuthCard: some View {
        VStack(spacing: 18) {
            switch viewModel.lockMode {
            case .setup:
                setupPasswordContent
            case .biometric:
                biometricContent
            case .password:
                passwordContent
            }

            if let errorMsg = viewModel.lockErrorMessage, !errorMsg.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                    Text(errorMsg)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.56))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(Color(red: 1.0, green: 0.22, blue: 0.38).opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(red: 1.0, green: 0.28, blue: 0.46).opacity(0.35), lineWidth: 1)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(.ultraThinMaterial)
                .opacity(0.55)
        )
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color(red: 0.085, green: 0.090, blue: 0.145).opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(
                    LinearGradient(
                        colors: [
                            neonRose.opacity(0.55),
                            Color.white.opacity(0.12),
                            neonIndigo.opacity(0.50)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        )
        .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
    }

    private var setupPasswordContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("设置私密口令")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text("首次打开请自设登录口令（至少 \(ChatViewModel.minimumPasswordLength) 位），后续可在设置页修改")
                    .font(.system(size: 12))
                    .foregroundStyle(WLTheme.textMuted)
            }

            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [neonRose, neonViolet],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Group {
                    if isPasswordVisible {
                        TextField("设置登录口令...", text: $passwordInput)
                    } else {
                        SecureField("设置登录口令...", text: $passwordInput)
                    }
                }
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($isPasswordFocused)
                .onSubmit { isConfirmFocused = true }
                .onChange(of: passwordInput) { _, _ in
                    if viewModel.lockErrorMessage != nil { viewModel.lockErrorMessage = nil }
                }

                Button {
                    isPasswordVisible.toggle()
                } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(
                        isPasswordFocused
                            ? LinearGradient(colors: [neonRose, neonViolet], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .leading, endPoint: .trailing),
                        lineWidth: isPasswordFocused ? 1.4 : 1
                    )
            )

            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [neonViolet, neonIndigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Group {
                    if isPasswordVisible {
                        TextField("再次确认口令...", text: $confirmPasswordInput)
                    } else {
                        SecureField("再次确认口令...", text: $confirmPasswordInput)
                    }
                }
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isConfirmFocused)
                .onSubmit { submitSetupPassword() }
                .onChange(of: confirmPasswordInput) { _, _ in
                    if viewModel.lockErrorMessage != nil { viewModel.lockErrorMessage = nil }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(
                        isConfirmFocused
                            ? LinearGradient(colors: [neonViolet, neonIndigo], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .leading, endPoint: .trailing),
                        lineWidth: isConfirmFocused ? 1.4 : 1
                    )
            )

            Button {
                submitSetupPassword()
            } label: {
                HStack(spacing: 8) {
                    Text("保 存 口 令 并 进 入")
                        .font(.system(size: 15.5, weight: .bold))
                        .tracking(2.0)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(
                        colors: [neonRose, neonViolet, neonIndigo],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .shadow(color: neonRose.opacity((passwordInput.isEmpty || confirmPasswordInput.isEmpty) ? 0.15 : 0.48), radius: 16, y: 6)
                .opacity((passwordInput.isEmpty || confirmPasswordInput.isEmpty) ? 0.65 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(passwordInput.isEmpty || confirmPasswordInput.isEmpty)
        }
    }

    private var passwordContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("私密口令")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text("输入专属暗号，唤醒你的耳边低语")
                    .font(.system(size: 12))
                    .foregroundStyle(WLTheme.textMuted)
            }

            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [neonRose, neonViolet],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Group {
                    if isPasswordVisible {
                        TextField("输入登录密码...", text: $passwordInput)
                    } else {
                        SecureField("输入登录密码...", text: $passwordInput)
                    }
                }
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isPasswordFocused)
                .onSubmit {
                    submitPassword()
                }
                .onChange(of: passwordInput) { _, _ in
                    if viewModel.lockErrorMessage != nil {
                        viewModel.lockErrorMessage = nil
                    }
                }

                if !passwordInput.isEmpty {
                    Button {
                        passwordInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(WLTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    isPasswordVisible.toggle()
                } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(WLTheme.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(Color.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(
                        isPasswordFocused
                            ? LinearGradient(colors: [neonRose, neonViolet], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .leading, endPoint: .trailing),
                        lineWidth: isPasswordFocused ? 1.4 : 1
                    )
            )

            Button {
                submitPassword()
            } label: {
                HStack(spacing: 8) {
                    Text("解 锁 进 入")
                        .font(.system(size: 15.5, weight: .bold))
                        .tracking(2.0)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(
                        colors: [neonRose, neonViolet, neonIndigo],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .shadow(color: neonRose.opacity(passwordInput.isEmpty ? 0.15 : 0.48), radius: 16, y: 6)
                .opacity(passwordInput.isEmpty ? 0.65 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(passwordInput.isEmpty)

            if viewModel.hasCompletedInitialLogin && viewModel.faceIDLockEnabled {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        viewModel.switchLockToBiometricIfAllowed()
                    }
                    Task { await viewModel.authenticateIfNeeded() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "faceid")
                        Text("切换回 Face ID 刷脸解锁")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(red: 0.84, green: 0.86, blue: 1.0))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var biometricContent: some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text("欢迎回来")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text(viewModel.isAuthenticatingBiometric ? "正在进行 Face ID 脸部识别..." : "轻触下方光环以验证身份")
                    .font(.system(size: 12.5))
                    .foregroundStyle(WLTheme.textMuted)
            }

            Button {
                Task { await viewModel.authenticateIfNeeded() }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [neonRose.opacity(0.24), neonViolet.opacity(0.24)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 84, height: 84)
                        .overlay(
                            Circle()
                                .stroke(
                                    LinearGradient(
                                        colors: [neonRose, neonViolet, neonIndigo],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 2
                                )
                        )
                        .shadow(color: neonViolet.opacity(0.5), radius: 18)

                    if viewModel.isAuthenticatingBiometric {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.2)
                    } else {
                        Image(systemName: "faceid")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isAuthenticatingBiometric)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    viewModel.switchLockToPasswordFallback()
                }
            } label: {
                Text("改用密码解锁")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(WLTheme.textMuted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.06), in: Capsule())
                    .overlay(Capsule().stroke(WLTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }

    private var footerCaption: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 11))
                .foregroundStyle(neonRose.opacity(0.8))
            Text("端侧加密留档 · 切后台自动隐匿")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.45))
        }
    }

    private func submitSetupPassword() {
        let success = viewModel.setupInitialPassword(passwordInput, confirm: confirmPasswordInput)
        if success {
            let haptic = UINotificationFeedbackGenerator()
            haptic.notificationOccurred(.success)
            isPasswordFocused = false
            isConfirmFocused = false
            passwordInput = ""
            confirmPasswordInput = ""
        } else {
            let haptic = UINotificationFeedbackGenerator()
            haptic.notificationOccurred(.error)
            withAnimation(.default) {
                shakeTrigger += 1
            }
        }
    }

    private func submitPassword() {
        let success = viewModel.unlockWithPassword(passwordInput)
        if success {
            let haptic = UINotificationFeedbackGenerator()
            haptic.notificationOccurred(.success)
            isPasswordFocused = false
            passwordInput = ""
        } else {
            let haptic = UINotificationFeedbackGenerator()
            haptic.notificationOccurred(.error)
            withAnimation(.default) {
                shakeTrigger += 1
            }
        }
    }
}

private struct LoginShakeEffect: GeometryEffect {
    var amount: CGFloat = 10
    var shakesPerUnit: CGFloat = 3
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(
                translationX: amount * sin(animatableData * .pi * shakesPerUnit),
                y: 0
            )
        )
    }
}

import SwiftUI

enum WLTheme {
    static let phoneBG = Color(red: 0.067, green: 0.075, blue: 0.094)       // #111318
    static let surface = Color(red: 0.106, green: 0.118, blue: 0.149)       // #1B1E26
    static let surface2 = Color(red: 0.141, green: 0.161, blue: 0.212)      // #242936
    static let border = Color.white.opacity(0.08)
    static let textPrimary = Color(red: 0.953, green: 0.961, blue: 0.973)   // #F3F5F8
    static let textMuted = Color(red: 0.557, green: 0.588, blue: 0.659)     // #8E96A8
    static let accent = Color(red: 0.424, green: 0.549, blue: 1.0)          // #6C8CFF
    static let accentDeep = Color(red: 0.298, green: 0.431, blue: 0.961)    // #4C6EF5
    static let pink = Color(red: 1.0, green: 0.420, blue: 0.616)            // #FF6B9D
    static let green = Color(red: 0.239, green: 0.863, blue: 0.592)         // #3DDC97
    static let greenDeep = Color(red: 0.125, green: 0.722, blue: 0.478)     // #20B87A
    static let red = Color(red: 1.0, green: 0.353, blue: 0.396)             // #FF5A65

    static func avatarGradient(for persona: Persona) -> LinearGradient {
        if !persona.enableVoice {
            return LinearGradient(
                colors: [greenDeep, Color(red: 0.094, green: 0.392, blue: 0.671)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        let lower = persona.ttsModel.lowercased()
        if lower.contains("drama") || persona.voiceId == "3effd15d464044c18bffa56fc7024225" {
            return LinearGradient(
                colors: [pink, Color(red: 0.788, green: 0.165, blue: 0.165)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color(red: 0.365, green: 0.482, blue: 1.0), Color(red: 0.690, green: 0.424, blue: 1.0)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Renders the persona's uploaded custom photo if present, otherwise a styled gradient Emoji badge.
struct AvatarBadge: View {
    let persona: Persona
    var size: CGFloat = 38

    var body: some View {
        Group {
            if let image = LocalStore.shared.loadAvatarImage(filename: persona.avatarImagePath) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )
            } else {
                ZStack {
                    Circle()
                        .fill(WLTheme.avatarGradient(for: persona))
                    Text(persona.avatar.isEmpty ? "🌙" : persona.avatar)
                        .font(.system(size: size * 0.48))
                }
                .frame(width: size, height: size)
            }
        }
    }
}

struct AnimatedWaveBars: View {
    let isPlaying: Bool
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2.5) {
            bar(height: isPlaying ? (phase ? 12 : 5) : 6, delay: 0.0)
            bar(height: isPlaying ? (phase ? 5 : 13) : 10, delay: 0.15)
            bar(height: isPlaying ? (phase ? 11 : 4) : 7, delay: 0.3)
        }
        .frame(height: 14)
        .onAppear {
            if isPlaying {
                withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                    phase = true
                }
            }
        }
        .onChange(of: isPlaying) { _, newValue in
            if newValue {
                phase = false
                withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                    phase = true
                }
            } else {
                phase = false
            }
        }
    }

    private func bar(height: CGFloat, delay: Double) -> some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(Color.currentColor(isPlaying: isPlaying))
            .frame(width: 2.5, height: height)
            .animation(
                isPlaying
                    ? .easeInOut(duration: 0.48).repeatForever(autoreverses: true).delay(delay)
                    : .default,
                value: phase
            )
    }
}

private extension Color {
    static func currentColor(isPlaying: Bool) -> Color {
        isPlaying ? Color(red: 0.78, green: 0.835, blue: 1.0) : WLTheme.textMuted
    }
}

struct ToastOverlay: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(WLTheme.accent.opacity(0.7), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

import SwiftUI

struct AssistantPresenceView: View {
    let surface: ChatViewModel.AssistantPresentationSnapshot
    let suggestionPrompts: [String]
    let useSuggestion: (String) -> Void
    let primaryAction: () async -> Void

    @State private var breathing = false
    @State private var emphasisPulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AssistantFaceView(
                surface: surface,
                accent: accent,
                breathing: breathing,
                isAnimated: isAnimated
            )

            VStack(alignment: .leading, spacing: 8) {
                Label(surface.statusLabel, systemImage: surface.statusSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.12))
                    .clipShape(Capsule())

                Text(surface.headline)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.primary)

                Text(surface.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !surface.contextChips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(surface.contextChips) { chip in
                            Label(chip.title, systemImage: chip.systemImage)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(accent.opacity(0.08))
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            Button {
                Task {
                    await primaryAction()
                }
            } label: {
                Label(surface.primaryAction.title, systemImage: surface.primaryAction.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .background(surface.primaryAction.isEnabled ? accent : accent.opacity(0.3))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(primaryActionEmphasis)
            .shadow(color: accent.opacity(primaryActionPulseEnabled ? 0.28 : 0.14), radius: primaryActionPulseEnabled ? 18 : 8, y: primaryActionPulseEnabled ? 8 : 4)
            .disabled(!surface.primaryAction.isEnabled)
            .accessibilityIdentifier("assistant.presence.primaryAction")

            if let stage = conversationStageCard {
                ConversationStageCard(stage: stage, accent: accent)
            } else if !suggestionPrompts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Try asking")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(suggestionPrompts, id: \.self) { suggestion in
                            Button {
                                useSuggestion(suggestion)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.semibold))
                                    Text(suggestion)
                                        .font(.caption)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(accent.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("assistant.presence.suggestion.\(suggestion)")
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Label("Voice-first", systemImage: "waveform")
                Label("Shell-first", systemImage: "sparkles.rectangle.stack")
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))

                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                accent.opacity(0.12),
                                accent.opacity(0.04),
                                Color.clear,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(accent.opacity(0.20), lineWidth: 1)
        )
        .shadow(color: accent.opacity(0.18), radius: 30, y: 14)
        .onAppear {
            breathing = isAnimated
            emphasisPulse = primaryActionPulseEnabled
        }
        .onChange(of: surface.animationProfile) { _, _ in
            breathing = isAnimated
            emphasisPulse = primaryActionPulseEnabled
        }
        .onChange(of: surface.presenceState) { _, _ in
            emphasisPulse = primaryActionPulseEnabled
        }
        .accessibilityIdentifier("assistant.presence.card")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(surface.headline). \(surface.subtitle)")
    }

    private var accent: Color {
        switch surface.accentRole {
        case .calm:
            return .teal
        case .attentive:
            return .blue
        case .focused:
            return .orange
        case .vocal:
            return .green
        case .warning:
            return .red
        }
    }

    private var primaryActionPulseEnabled: Bool {
        switch surface.presenceState {
        case .idle:
            return false
        case .listening, .thinking, .speaking:
            return surface.primaryAction.isEnabled
        case .degraded:
            return false
        }
    }

    private var primaryActionEmphasis: CGFloat {
        guard primaryActionPulseEnabled else { return 1 }
        return emphasisPulse ? 1.02 : 0.985
    }

    private var conversationStageCard: ConversationStage? {
        switch surface.presenceState {
        case .idle:
            return nil
        case .listening:
            return .init(title: "Live listening", message: "Keep talking naturally — Hermes is capturing the turn and watching for when you are finished.", systemImage: "waveform.badge.mic")
        case .thinking:
            return .init(title: "Processing your turn", message: "Hermes is shaping your request and preparing the next spoken response.", systemImage: "brain")
        case .speaking:
            return .init(title: "Replying out loud", message: "Hermes is speaking now. Interrupt any time if you want to jump back in.", systemImage: "speaker.wave.2.fill")
        case .degraded:
            return .init(title: "Voice needs recovery", message: "The voice loop hit a problem. Use the recovery action to get Hermes listening again.", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private var isAnimated: Bool {
        switch surface.animationProfile {
        case .resting, .alert, .focused, .rhythmic:
            return true
        case .subdued:
            return false
        }
    }
}

private struct AssistantFaceView: View {
    let surface: ChatViewModel.AssistantPresentationSnapshot
    let accent: Color
    let breathing: Bool
    let isAnimated: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.24),
                            accent.opacity(0.10),
                            Color.orange.opacity(0.12),
                            Color(uiColor: .secondarySystemBackground),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(accent.opacity(0.18), lineWidth: 1)
                )

            VStack(spacing: 14) {
                HStack(spacing: eyeSpacing) {
                    eye(scaleX: eyeScaleX, scaleY: eyeScaleY)
                    eye(scaleX: eyeScaleX, scaleY: eyeScaleY)
                }
                .scaleEffect(faceScale)
                .offset(y: faceOffsetY)
                .animation(animation, value: breathing)

                VoiceStageIndicator(
                    presenceState: surface.presenceState,
                    accent: accent,
                    animated: isAnimated,
                    breathing: breathing
                )

                Label(surface.statusLabel, systemImage: surface.statusSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent.opacity(0.9))
            }
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .accessibilityHidden(true)
    }

    private func eye(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.95),
                        accent.opacity(0.78),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 42, height: 26)
            .scaleEffect(x: scaleX, y: scaleY)
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Color.white.opacity(0.6))
                    .frame(width: 18, height: 4)
                    .padding(.top, 5)
            }
            .shadow(color: accent.opacity(0.20), radius: 12, y: 8)
    }

    private var animation: Animation? {
        isAnimated ? .easeInOut(duration: animationDuration).repeatForever(autoreverses: true) : nil
    }

    private var animationDuration: Double {
        switch surface.animationProfile {
        case .resting:
            return 1.9
        case .alert:
            return 1.0
        case .focused:
            return 1.2
        case .rhythmic:
            return 0.8
        case .subdued:
            return 1.6
        }
    }

    private var faceScale: CGFloat {
        guard breathing else { return 0.98 }
        switch surface.animationProfile {
        case .resting:
            return 1.02
        case .alert:
            return 1.05
        case .focused:
            return 0.99
        case .rhythmic:
            return 1.04
        case .subdued:
            return 1.0
        }
    }

    private var faceOffsetY: CGFloat {
        switch surface.animationProfile {
        case .resting:
            return breathing ? -2 : 2
        case .alert:
            return breathing ? -3 : 1
        case .focused:
            return breathing ? -1 : 1
        case .rhythmic:
            return breathing ? -4 : 2
        case .subdued:
            return 0
        }
    }

    private var eyeScaleX: CGFloat {
        switch surface.animationProfile {
        case .resting:
            return breathing ? 1.02 : 0.98
        case .alert:
            return 1.10
        case .focused:
            return breathing ? 0.86 : 0.82
        case .rhythmic:
            return breathing ? 1.06 : 0.94
        case .subdued:
            return 0.95
        }
    }

    private var eyeScaleY: CGFloat {
        switch surface.animationProfile {
        case .resting:
            return breathing ? 1.02 : 0.98
        case .alert:
            return 1.08
        case .focused:
            return breathing ? 0.8 : 0.84
        case .rhythmic:
            return breathing ? 1.10 : 0.92
        case .subdued:
            return 0.90
        }
    }

    private var eyeSpacing: CGFloat {
        switch surface.animationProfile {
        case .resting:
            return 18
        case .alert:
            return 22
        case .focused:
            return 14
        case .rhythmic:
            return 20
        case .subdued:
            return 16
        }
    }
}


private struct VoiceStageIndicator: View {
    let presenceState: ChatViewModel.AssistantPresenceState
    let accent: Color
    let animated: Bool
    let breathing: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(barHeights.enumerated()), id: \.offset) { index, height in
                Capsule()
                    .fill(barGradient(for: index))
                    .frame(width: 8, height: height)
            }
        }
        .frame(height: 28)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(accent.opacity(0.10))
        .clipShape(Capsule())
        .opacity(animated ? 1 : 0.7)
        .animation(animated ? .easeInOut(duration: animationDuration).repeatForever(autoreverses: true) : nil, value: breathing)
        .accessibilityHidden(true)
    }

    private var animationDuration: Double {
        switch presenceState {
        case .idle: return 1.6
        case .listening: return 0.6
        case .thinking: return 0.9
        case .speaking: return 0.45
        case .degraded: return 1.3
        }
    }

    private var barHeights: [CGFloat] {
        switch presenceState {
        case .idle:
            return breathing ? [10, 15, 19, 15, 10] : [8, 12, 16, 12, 8]
        case .listening:
            return breathing ? [10, 24, 18, 24, 10] : [8, 14, 22, 14, 8]
        case .thinking:
            return breathing ? [8, 13, 20, 13, 8] : [14, 9, 18, 9, 14]
        case .speaking:
            return breathing ? [18, 24, 14, 24, 18] : [10, 18, 24, 18, 10]
        case .degraded:
            return [9, 9, 9, 9, 9]
        }
    }

    private func barGradient(for index: Int) -> LinearGradient {
        let secondary = presenceState == .degraded ? Color.red.opacity(0.55) : Color.white.opacity(index == 2 ? 0.95 : 0.55)
        return LinearGradient(
            colors: [secondary, accent.opacity(index == 2 ? 0.95 : 0.72)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}


private struct ConversationStage {
    let title: String
    let message: String
    let systemImage: String
}

private struct ConversationStageCard: View {
    let stage: ConversationStage
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: stage.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                Text(stage.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(stage.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(accent.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

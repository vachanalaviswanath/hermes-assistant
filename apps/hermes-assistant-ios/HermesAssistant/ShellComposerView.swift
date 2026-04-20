import SwiftUI

struct ShellComposerView: View {
    let state: ChatViewModel.ShellComposerSnapshot
    @Binding var selectedVoiceInteractionMode: VoiceInteractionMode
    @Binding var draft: String
    let draftFieldFocused: FocusState<Bool>.Binding
    let sendAction: () -> Void
    let primaryVoiceAction: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            voiceModeStrip
            chatComposer
        }
    }

    private var voiceModeStrip: some View {
        HStack(spacing: 8) {
            ForEach(VoiceInteractionMode.allCases) { mode in
                Button {
                    selectedVoiceInteractionMode = mode
                } label: {
                    Label(mode.shortTitle, systemImage: mode.systemImage)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(modeBackground(for: mode))
                        .foregroundStyle(modeForeground(for: mode))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canChangeVoiceMode)
                .accessibilityIdentifier("composer.voice-mode.\(mode.rawValue)")
            }
        }
        .opacity(canChangeVoiceMode ? 1 : 0.65)
        .animation(.easeInOut(duration: 0.2), value: selectedVoiceInteractionMode)
    }

    private var chatComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Button(action: primaryVoiceAction) {
                    ZStack {
                        Circle()
                            .fill(voiceButtonTint.opacity(voiceButtonIsActive ? 0.22 : 0.14))
                            .frame(width: 60, height: 60)
                            .overlay {
                                Circle()
                                    .stroke(voiceButtonTint.opacity(voiceButtonIsActive ? 0.32 : 0.12), lineWidth: voiceButtonIsActive ? 6 : 2)
                                    .scaleEffect(voiceButtonIsActive ? 1.08 : 1.0)
                            }
                        Image(systemName: voiceButtonSymbol)
                            .font(.system(size: 28, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(voiceButtonTint)
                .accessibilityLabel(voiceAccessibilityLabel)
                .accessibilityIdentifier("composer.voice")

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Message Hermes", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...6)
                        .submitLabel(.send)
                        .focused(draftFieldFocused)
                        .accessibilityIdentifier("composer.text")
                        .onSubmit {
                            guard state.canSend else { return }
                            draftFieldFocused.wrappedValue = false
                            sendAction()
                        }

                    HStack(spacing: 12) {
                        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Clear") {
                                draft = ""
                            }
                            .font(.caption)
                        }

                        if draftFieldFocused.wrappedValue {
                            Button {
                                draftFieldFocused.wrappedValue = false
                            } label: {
                                Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.10), lineWidth: 1)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                Button {
                    draftFieldFocused.wrappedValue = false
                    sendAction()
                } label: {
                    ZStack {
                        Circle()
                            .fill(state.canSend ? Color.blue : Color.secondary.opacity(0.25))
                            .frame(width: 56, height: 56)
                        if state.isSending {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .disabled(!state.canSend)
                .accessibilityIdentifier("composer.send")
            }

            if !state.helperText.isEmpty {
                HStack(spacing: 8) {
                    Text(state.helperText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var voiceButtonIsActive: Bool {
        switch state.primaryVoiceAction.kind {
        case .startListening:
            return state.voiceState == .listening || state.isVoiceSessionActive
        case .stopListening, .stopSpeaking:
            return true
        case .working:
            return true
        }
    }

    private var voiceButtonSymbol: String {
        switch state.primaryVoiceAction.kind {
        case .startListening:
            return state.primaryVoiceAction.systemImage
        case .stopListening, .stopSpeaking:
            return "stop.circle.fill"
        case .working:
            return "hourglass.circle.fill"
        }
    }

    private var canChangeVoiceMode: Bool {
        !state.isVoiceSessionActive && state.voiceState == .idle && !state.isSending
    }

    private func modeBackground(for mode: VoiceInteractionMode) -> some ShapeStyle {
        if selectedVoiceInteractionMode == mode {
            return AnyShapeStyle(Color.blue.opacity(0.16))
        }
        return AnyShapeStyle(Color.secondary.opacity(0.10))
    }

    private func modeForeground(for mode: VoiceInteractionMode) -> Color {
        selectedVoiceInteractionMode == mode ? .blue : .secondary
    }

    private var voiceButtonTint: Color {
        switch state.primaryVoiceAction.kind {
        case .startListening:
            return .blue
        case .stopListening, .stopSpeaking:
            return .red
        case .working:
            return .orange
        }
    }

    private var voiceAccessibilityLabel: String {
        switch state.primaryVoiceAction.kind {
        case .startListening:
            return "Start voice input"
        case .stopListening:
            return "Stop listening"
        case .stopSpeaking:
            return "Stop voice activity"
        case .working:
            return "Hermes is working"
        }
    }
}

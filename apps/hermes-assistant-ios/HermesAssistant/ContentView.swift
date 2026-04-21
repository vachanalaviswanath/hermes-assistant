import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var settings: RelaySettings
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = ChatViewModel()
    @StateObject private var pinnedSessionStore = PinnedSessionStore()
    @StateObject private var deskAssistantViewModel = DeskAssistantViewModel()
    @State private var showingSettings = false
    @State private var selectedSurface = 0
    @FocusState private var isDraftFieldFocused: Bool

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedSurface) {
                DeskModeView(
                    viewModel: deskAssistantViewModel,
                    pinnedSessionID: pinnedSessionStore.pinnedSessionID,
                    holdToTalkStarted: {
                        let trimmedBridgeURL = settings.assistantBridgeBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let sessionID = pinnedSessionStore.pinnedSessionID,
                              !trimmedBridgeURL.isEmpty,
                              let baseURL = URL(string: trimmedBridgeURL) else {
                            deskAssistantViewModel.showMissingConfiguration()
                            return
                        }
                        Task {
                            await deskAssistantViewModel.startVoiceTurn(baseURL: baseURL, sessionID: sessionID)
                        }
                    },
                    holdToTalkEnded: {
                        Task {
                            await deskAssistantViewModel.finishVoiceTurn()
                        }
                    }
                )
                .tag(0)

                ShellHomeView(
                    viewModel: viewModel,
                    draftFieldFocused: $isDraftFieldFocused,
                    openSettings: {
                        showingSettings = true
                    },
                    openOperatorHub: {
                        selectedSurface = 2
                    }
                )
                .tag(1)

                OperatorHubView(
                    viewModel: viewModel,
                    onDone: {
                        selectedSurface = 0
                    }
                )
                    .environmentObject(settings)
                    .environmentObject(pinnedSessionStore)
                    .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .navigationTitle("Hermes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        selectedSurface = 2
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .accessibilityLabel("Open operator hub")
                    .accessibilityIdentifier("toolbar.sessions")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            viewModel.startNewConversation(settings: settings)
                        } label: {
                            Label("New conversation", systemImage: "square.and.pencil")
                        }

                        Button {
                            Task { await viewModel.testRelay(settings: settings) }
                        } label: {
                            Label("Test connection", systemImage: "bolt.horizontal.circle")
                        }

                        Button {
                            Task { await viewModel.runChatSmokeTest(settings: settings) }
                        } label: {
                            Label("Run smoke test", systemImage: "stethoscope")
                        }

                        Button {
                            Task { await viewModel.speakLastAssistantReply() }
                        } label: {
                            Label("Speak latest reply", systemImage: "speaker.wave.2.fill")
                        }

                        Button {
                            Task { await viewModel.stopVoicePlayback() }
                        } label: {
                            Label("Stop speaking", systemImage: "speaker.slash.fill")
                        }
                    } label: {
                        if viewModel.isTestingRelay || viewModel.isRunningSmokeTest {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                    .accessibilityLabel("Assistant actions")
                    .accessibilityIdentifier("toolbar.actions")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isDraftFieldFocused = false
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Open settings")
                    .accessibilityIdentifier("toolbar.settings")
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()

                    Button("Done") {
                        isDraftFieldFocused = false
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(viewModel: viewModel, deskAssistantViewModel: deskAssistantViewModel)
                    .environmentObject(settings)
            }
            .task {
                viewModel.syncVoiceInteractionMode(from: settings)
                viewModel.activateConversation(settings.conversationName)
                viewModel.seedWelcomeIfNeeded()
                deskAssistantViewModel.reconcileConfigurationState(
                    pinnedSessionID: pinnedSessionStore.pinnedSessionID,
                    bridgeBaseURLText: settings.assistantBridgeBaseURL
                )
            }
            .onChange(of: settings.conversationName) { _, newValue in
                viewModel.activateConversation(newValue)
            }
            .onChange(of: settings.assistantBridgeBaseURL) { _, newValue in
                deskAssistantViewModel.reconcileConfigurationState(
                    pinnedSessionID: pinnedSessionStore.pinnedSessionID,
                    bridgeBaseURLText: newValue
                )
            }
            .onChange(of: pinnedSessionStore.pinnedSessionID) { _, newValue in
                deskAssistantViewModel.reconcileConfigurationState(
                    pinnedSessionID: newValue,
                    bridgeBaseURLText: settings.assistantBridgeBaseURL
                )
            }
            .onChange(of: settings.voiceInteractionMode) { _, _ in
                viewModel.syncVoiceInteractionMode(from: settings)
            }
            .onChange(of: settings.speechPrimaryPath) { _, _ in
                viewModel.syncVoiceInteractionMode(from: settings)
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { await viewModel.resumePendingReplyPolling(settings: settings) }
            }
            .onChange(of: showingSettings) { _, isShowing in
                if isShowing {
                    isDraftFieldFocused = false
                }
            }
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var viewModel: ChatViewModel
    @ObservedObject var deskAssistantViewModel: DeskAssistantViewModel
    @EnvironmentObject private var settings: RelaySettings
    @Environment(\.dismiss) private var dismiss
    @State private var showingVoiceDebugLog = false
    @State private var showingVoiceHistory = false
    @State private var showingDeskDebugLog = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Hermes Mac") {
                    TextField("Mac Base URL", text: $settings.relayBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Bearer Token (Optional)", text: $settings.relayBearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Conversation", text: $settings.conversationName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Text("This iPhone app keeps its own local chat history and conversation name while talking to the Hermes mobile gateway as a companion shell.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Desk mode, operator reads, and pinned-session voice all use this Mac URL in V1.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Quick Setup") {
                    ForEach(HermesEnvironment.recommendedRelayURLs) { endpoint in
                        Button {
                            settings.applyEndpoint(endpoint)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(endpoint.label)
                                Text(endpoint.url)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if settings.relayURLLooksLocalhost {
                        Text("127.0.0.1 only works on the simulator or if Hermes runs on the phone itself. For the real iPhone, use the Wi‑Fi or Tailscale URL above.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                }

                Section("Behavior") {
                    Picker("Response Mode", selection: $settings.responseMode) {
                        Text("Auto").tag("auto")
                        Text("Short").tag("short")
                        Text("Hybrid").tag("hybrid")
                        Text("Full").tag("full")
                        Text("Async").tag("async")
                    }

                    Picker("Speech Primary Path", selection: $settings.speechPrimaryPath) {
                        ForEach(SpeechPrimaryPath.allCases) { path in
                            Text(path.title).tag(path.rawValue)
                        }
                    }

                    Picker("Voice Interaction", selection: $settings.voiceInteractionMode) {
                        ForEach(VoiceInteractionMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }

                    Picker("Voice Input Backend", selection: $settings.voiceInputBackend) {
                        ForEach(VoiceInputBackend.allCases) { backend in
                            Text(backend.title).tag(backend.rawValue)
                        }
                    }

                    Toggle("Speak Hermes replies automatically", isOn: $settings.autoSpeakReplies)
                    Toggle("Auto-send after dictation", isOn: $settings.autoSendVoiceAfterDictation)
                        .disabled(settings.selectedVoiceInteractionMode == .command)

                    if settings.selectedSpeechPrimaryPath == .unifiedGateway {
                        Text(settings.selectedSpeechPrimaryPath.settingsDescription)
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Text("Gateway base URL: \(settings.unifiedSpeechGatewaySettings.baseURL)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        Toggle("Hold-to-talk fallback inside gateway session", isOn: $settings.speechGatewayHoldToTalkEnabled)
                        Toggle("Send debug VAD hints", isOn: $settings.speechGatewayDebugVAD)
                    }

                    if settings.selectedVoiceInputBackend == .whisper {
                        Text("Whisper records audio locally and then runs an on-device transcription pass. First use may download a model and feel slower than native iOS speech recognition.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text(settings.selectedVoiceInputBackend.settingsDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Text(settings.selectedVoiceInteractionMode.settingsDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if settings.selectedVoiceInteractionMode == .command {
                        Text("Command Draft always keeps the transcript in the composer, so auto-send is turned off for that mode even if the toggle is enabled elsewhere.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Diagnostics") {
                    Button(viewModel.isTestingRelay ? "Testing…" : "Test Hermes Connection") {
                        Task { await viewModel.testRelay(settings: settings) }
                    }
                    .disabled(viewModel.isTestingRelay)

                    Button(viewModel.isRunningSmokeTest ? "Running Chat Smoke Test…" : "Run End-to-End Chat Smoke Test") {
                        Task { await viewModel.runChatSmokeTest(settings: settings) }
                    }
                    .disabled(viewModel.isRunningSmokeTest)

                    Button("Clear Local Chat History", role: .destructive) {
                        viewModel.clearHistory()
                    }
                }

                Section("Voice History") {
                    Button("Open Voice Capture History") {
                        showingVoiceHistory = true
                    }

                    if let latest = viewModel.voiceHistoryEntries.last {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(latest.outcome.title, systemImage: latest.outcome.systemImage)
                                .font(.caption.weight(.semibold))
                            Text(latest.transcript)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    } else {
                        Text("No captured voice turns yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Voice Debug") {
                    Button("Open Voice Event Log") {
                        showingVoiceDebugLog = true
                    }

                    if let latest = viewModel.voiceDebugEvents.last {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(latest.phase)
                                .font(.caption.weight(.semibold))
                            Text(latest.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    } else {
                        Text("No voice events captured yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Desk Voice Debug") {
                    Button("Open Desk Voice Event Log") {
                        showingDeskDebugLog = true
                    }

                    if let latest = deskAssistantViewModel.debugEvents.last {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(latest.phase)
                                .font(.caption.weight(.semibold))
                            Text(latest.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    } else {
                        Text("No desk-mode events captured yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingVoiceDebugLog) {
                VoiceDebugLogView(events: viewModel.voiceDebugEvents)
            }
            .sheet(isPresented: $showingDeskDebugLog) {
                DeskVoiceDebugLogView(events: deskAssistantViewModel.debugEvents)
            }
            .sheet(isPresented: $showingVoiceHistory) {
                VoiceHistoryView(viewModel: viewModel)
            }
        }
    }
}

private struct VoiceDebugLogView: View {
    let events: [ChatViewModel.VoiceDebugEvent]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if events.isEmpty {
                    Text("No voice debug events yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(events.reversed())) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(event.phase)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(event.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(event.detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Voice Event Log")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}


private struct VoiceHistoryView: View {
    @ObservedObject var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if viewModel.voiceHistoryEntries.isEmpty {
                    Text("No voice captures yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(viewModel.voiceHistoryEntries.reversed())) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(entry.outcome.title, systemImage: entry.outcome.systemImage)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(entry.interactionMode.shortTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(entry.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text(entry.transcript)
                                .font(.footnote)

                            HStack(spacing: 10) {
                                Button {
                                    viewModel.loadVoiceHistoryEntryIntoDraft(entry)
                                } label: {
                                    Label("Load to Composer", systemImage: "square.and.pencil")
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    Task { await viewModel.speakVoiceHistoryEntry(entry) }
                                } label: {
                                    Label("Replay Text", systemImage: "speaker.wave.2.fill")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Voice Capture History")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !viewModel.voiceHistoryEntries.isEmpty {
                        Button("Clear") {
                            viewModel.clearVoiceHistory()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct DeskVoiceDebugLogView: View {
    let events: [DeskAssistantViewModel.DebugEvent]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if events.isEmpty {
                    Text("No desk-mode voice debug events yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(events.reversed())) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(event.phase)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(event.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(event.detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Desk Voice Log")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

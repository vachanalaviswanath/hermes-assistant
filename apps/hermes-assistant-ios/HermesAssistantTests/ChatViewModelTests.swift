import XCTest
@testable import HermesAssistant

@MainActor
final class ChatViewModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        clearRelayDefaults()
    }

    override func tearDown() {
        clearRelayDefaults()
        super.tearDown()
    }

    func testConversationSummariesListSavedSessionsSortedByRecentActivity() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.activateConversation("ios-app-hermes-a")
        viewModel.messages = [ChatMessage(role: .user, text: "older chat", createdAt: Date(timeIntervalSince1970: 100))]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes-b")
        viewModel.messages = [ChatMessage(role: .assistant, text: "newer chat", createdAt: Date(timeIntervalSince1970: 200))]
        viewModel.persistCurrentConversationForTests()

        let summaries = viewModel.conversationSummaries
        XCTAssertEqual(summaries.map(\.name), ["ios-app-hermes-b", "ios-app-hermes-a"])
        XCTAssertEqual(summaries.first?.previewText, "newer chat")
        XCTAssertEqual(summaries.last?.previewText, "older chat")
    }

    func testDeleteConversationRemovesStoredSessionAndActivatesFallback() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.conversationName = "ios-app-hermes-a"

        viewModel.activateConversation("ios-app-hermes-a")
        viewModel.messages = [ChatMessage(role: .user, text: "first chat")]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes-b")
        viewModel.messages = [ChatMessage(role: .assistant, text: "second chat")]
        viewModel.persistCurrentConversationForTests()

        viewModel.deleteConversation(named: "ios-app-hermes-b", settings: settings)

        XCTAssertEqual(viewModel.conversationSummaries.map(\.name), ["ios-app-hermes-a"])
        XCTAssertEqual(settings.conversationName, "ios-app-hermes-a")
        XCTAssertEqual(viewModel.messages.map(\.text), ["first chat"])
    }

    func testRefreshRemoteDashboardLoadsSummaryAndSessions() async {
        let relay = FakeRelayClient(
            replys: [],
            dashboardSummary: HermesDashboardSummary(
                totalSessions: 12,
                activeSessions: 2,
                recentSessions24h: 5,
                totalMessages: 87,
                totalToolCalls: 11,
                estimatedCostUSD: 1.25,
                topSources: [
                    .init(source: "telegram", count: 7),
                    .init(source: "cli", count: 5),
                ]
            ),
            recentSessions: [
                HermesRemoteSessionSummary(
                    id: "sess-1",
                    title: "Morning sync",
                    source: "telegram",
                    startedAt: Date(timeIntervalSince1970: 100),
                    endedAt: Date(timeIntervalSince1970: 120),
                    messageCount: 8,
                    toolCallCount: 2,
                    estimatedCostUSD: 0.42,
                    previewText: "latest update"
                )
            ],
            memoryPayload: HermesMemoryPayload(
                memoryEntries: [HermesMemoryEntry(id: "memory-0", text: "remember relay")],
                userEntries: [HermesMemoryEntry(id: "user-0", text: "user likes autonomy")],
                memoryCount: 1,
                userCount: 1
            ),
            jobsPayload: HermesJobsPayload(
                jobs: [HermesJobSummary(id: "job-1", name: "Morning digest", enabled: true, state: "scheduled", scheduleDisplay: "every 2h", nextRunAt: "soon", lastRunAt: nil, lastStatus: nil)],
                jobCount: 1,
                activeJobCount: 1
            )
        )
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.refreshRemoteDashboard(settings: settings)

        XCTAssertEqual(viewModel.remoteDashboardSummary?.totalSessions, 12)
        XCTAssertEqual(viewModel.remoteSessions.map(\.id), ["sess-1"])
        XCTAssertEqual(viewModel.remoteMemoryPayload?.memoryCount, 1)
        XCTAssertEqual(viewModel.remoteJobsPayload?.jobCount, 1)
        XCTAssertNil(viewModel.remoteDashboardErrorText)
        XCTAssertEqual(relay.dashboardFetchCount, 1)
        XCTAssertEqual(relay.recentSessionsFetchCount, 1)
    }

    func testRefreshRemoteDashboardPassesSearchQuery() async {
        let relay = FakeRelayClient(replys: [], recentSessions: [])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        viewModel.remoteSessionSearchText = "alpha"

        await viewModel.refreshRemoteDashboard(settings: settings)

        XCTAssertEqual(relay.lastRecentSessionsQuery, "alpha")
    }

    func testFavoriteRemoteSessionPersistsAndToggles() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let sessionID = "sess-favorite"

        viewModel.favoriteRemoteSessionIDs = []
        viewModel.toggleFavoriteRemoteSession(id: sessionID)
        XCTAssertTrue(viewModel.isFavoriteRemoteSession(id: sessionID))

        viewModel.toggleFavoriteRemoteSession(id: sessionID)
        XCTAssertFalse(viewModel.isFavoriteRemoteSession(id: sessionID))
    }

    func testLoadRemoteSessionDetailLoadsTranscript() async throws {
        let relay = FakeRelayClient(
            replys: [],
            sessionDetail: HermesRemoteSessionDetail(
                session: HermesRemoteSessionSummary(
                    id: "sess-remote",
                    title: "Remote debug",
                    source: "cli",
                    startedAt: Date(timeIntervalSince1970: 100),
                    endedAt: nil,
                    messageCount: 2,
                    toolCallCount: 1,
                    estimatedCostUSD: 0.18,
                    previewText: "debugging now"
                ),
                messages: [
                    HermesRemoteMessage(id: 1, role: "user", content: "hello", timestamp: Date(timeIntervalSince1970: 100), toolName: nil),
                    HermesRemoteMessage(id: 2, role: "assistant", content: "hi there", timestamp: Date(timeIntervalSince1970: 101), toolName: nil),
                ]
            )
        )
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        let detail = try await viewModel.loadRemoteSessionDetail(id: "sess-remote", settings: settings)

        XCTAssertEqual(detail.session.id, "sess-remote")
        XCTAssertEqual(detail.messages.map(\.content), ["hello", "hi there"])
        XCTAssertEqual(viewModel.selectedRemoteSession?.session.id, "sess-remote")
        XCTAssertEqual(relay.sessionDetailFetchCount, 1)
    }

    func testRefreshRemoteDashboardSurfacesErrors() async {
        let relay = FakeRelayClient(replys: [], dashboardError: RelayError.serverError("dashboard failed"))
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.refreshRemoteDashboard(settings: settings)

        XCTAssertEqual(viewModel.remoteDashboardErrorText, "dashboard failed")
        XCTAssertTrue(viewModel.remoteSessions.isEmpty)
        XCTAssertNil(viewModel.remoteDashboardSummary)
    }

    func testRefreshRemoteDashboardPreservesSuccessfulSectionsWhenMemoryFails() async {
        let relay = FakeRelayClient(
            replys: [],
            dashboardSummary: HermesDashboardSummary(
                totalSessions: 12,
                activeSessions: 2,
                recentSessions24h: 5,
                totalMessages: 87,
                totalToolCalls: 11,
                estimatedCostUSD: 1.25,
                topSources: [.init(source: "telegram", count: 7)]
            ),
            recentSessions: [
                HermesRemoteSessionSummary(
                    id: "sess-1",
                    title: "Morning sync",
                    source: "telegram",
                    startedAt: Date(timeIntervalSince1970: 100),
                    endedAt: Date(timeIntervalSince1970: 120),
                    messageCount: 8,
                    toolCallCount: 2,
                    estimatedCostUSD: 0.42,
                    previewText: "latest update"
                )
            ],
            jobsPayload: HermesJobsPayload(
                jobs: [HermesJobSummary(id: "job-1", name: "Morning digest", enabled: true, state: "scheduled", scheduleDisplay: "every 2h", nextRunAt: "soon", lastRunAt: nil, lastStatus: nil)],
                jobCount: 1,
                activeJobCount: 1
            ),
            memoryError: RelayError.serverError("memory failed")
        )
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.refreshRemoteDashboard(settings: settings)

        XCTAssertEqual(viewModel.remoteDashboardSummary?.totalSessions, 12)
        XCTAssertEqual(viewModel.remoteSessions.map(\.id), ["sess-1"])
        XCTAssertEqual(viewModel.remoteJobsPayload?.jobCount, 1)
        XCTAssertNil(viewModel.remoteMemoryPayload)
        XCTAssertEqual(viewModel.remoteDashboardErrorText, "Some dashboard sections failed to load: Memory Snapshot: memory failed")
    }

    func testRefreshRemoteDashboardAggregatesMultipleSectionFailures() async {
        let relay = FakeRelayClient(
            replys: [],
            dashboardSummary: HermesDashboardSummary(
                totalSessions: 3,
                activeSessions: 1,
                recentSessions24h: 2,
                totalMessages: 10,
                totalToolCalls: 1,
                estimatedCostUSD: 0.2,
                topSources: []
            ),
            memoryError: RelayError.serverError("memory failed"),
            jobsError: RelayError.serverError("jobs failed")
        )
        let viewModel = ChatViewModel(client: relay, voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.refreshRemoteDashboard(settings: settings)

        XCTAssertEqual(viewModel.remoteDashboardSummary?.totalSessions, 3)
        XCTAssertTrue(viewModel.remoteSessions.isEmpty)
        XCTAssertNil(viewModel.remoteMemoryPayload)
        XCTAssertNil(viewModel.remoteJobsPayload)
        XCTAssertEqual(viewModel.remoteDashboardErrorText, "Some dashboard sections failed to load: Memory Snapshot: memory failed • Cron Jobs: jobs failed")
    }

    func testRelayClientUsesLongerNativeHermesBudgetForPhoneRequests() {
        XCTAssertEqual(RelayClient.synchronousReplyBudgetSeconds, 180.0)
    }

    func testRelayClientConvertsTimedOutStreamIntoAcceptedPendingReply() {
        let reply = RelayClient.acceptedReplyAfterStreamTimeout(
            partialText: "",
            conversation: "ios-app-hermes"
        )

        XCTAssertEqual(reply.status, "accepted")
        XCTAssertEqual(reply.replyText, RelayClient.pendingReplyPlaceholderText)
        XCTAssertNil(reply.fullText)
        XCTAssertEqual(reply.conversation, "ios-app-hermes")
    }

    func testRelayClientPreservesPartialStreamedTextWhenTimedOut() {
        let reply = RelayClient.acceptedReplyAfterStreamTimeout(
            partialText: "Working through the repo now…",
            conversation: "ios-app-hermes"
        )

        XCTAssertEqual(reply.status, "accepted")
        XCTAssertEqual(reply.replyText, "Working through the repo now…")
        XCTAssertEqual(reply.fullText, "Working through the repo now…")
        XCTAssertEqual(reply.conversation, "ios-app-hermes")
    }

    func testSendAutoSpeaksAssistantReplyWhenEnabled() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "Hello from Hermes", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        viewModel.draft = "Hi"

        await viewModel.send(settings: settings)

        XCTAssertEqual(voice.spokenTexts, ["Hello from Hermes"])
        XCTAssertEqual(viewModel.messages.last?.text, "Hello from Hermes")
    }

    func testSendSkipsSpeechWhenDisabled() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "Silent reply", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        viewModel.draft = "Hi"

        await viewModel.send(settings: settings)

        XCTAssertTrue(voice.spokenTexts.isEmpty)
        XCTAssertEqual(viewModel.messages.last?.text, "Silent reply")
    }

    func testSendAcceptedResponseCreatesPendingAssistantMessage() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "accepted", replyText: "Working on it now. Stay in the app and I will keep this conversation updated.", fullText: nil, conversation: nil, mirroredToTelegram: false, runID: "mobrun_pending")
        ])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            autoSendDelayNanoseconds: 0,
            delay: { _ in },
            pendingPollDelayNanoseconds: 0,
            maxPendingPollAttempts: 1
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        viewModel.draft = "Do a long task"

        await viewModel.send(settings: settings)

        let pendingMessage = viewModel.messages.last
        XCTAssertEqual(pendingMessage?.role, .assistant)
        XCTAssertEqual(pendingMessage?.status, .pending)
        XCTAssertEqual(pendingMessage?.text, "Working on it now. Stay in the app and I will keep this conversation updated.")
        XCTAssertEqual(viewModel.voiceState, .processing)
        XCTAssertTrue(voice.spokenTexts.isEmpty)
    }

    func testAcceptedResponseRefreshesPendingMessageWhenCompleted() async {
        let relay = FakeRelayClient(
            replys: [
                .init(status: "accepted", replyText: "Working on it now. Stay in the app and I will keep this conversation updated.", fullText: nil, conversation: "ios-app-hermes", mirroredToTelegram: false, runID: "mobrun_refresh")
            ],
            statusReplies: [
                .init(status: "pending", replyText: "Still working", fullText: nil, conversation: "ios-app-hermes", mirroredToTelegram: false, runID: "mobrun_refresh"),
                .init(status: "completed", replyText: "Final completed reply", fullText: nil, conversation: "ios-app-hermes", mirroredToTelegram: false, runID: "mobrun_refresh"),
            ]
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            autoSendDelayNanoseconds: 0,
            delay: { _ in },
            pendingPollDelayNanoseconds: 0,
            maxPendingPollAttempts: 3
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.conversationName = "ios-app-hermes"
        viewModel.draft = "Do a long task"

        await viewModel.send(settings: settings)
        await Task.yield()
        await Task.yield()

        let lastMessage = viewModel.messages.last
        XCTAssertEqual(lastMessage?.role, .assistant)
        XCTAssertEqual(lastMessage?.status, .sent)
        XCTAssertEqual(lastMessage?.text, "Final completed reply")
        XCTAssertEqual(relay.runStatusFetchCount, 2)
        XCTAssertEqual(relay.lastRunStatusID, "mobrun_refresh")
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testRefreshPendingRepliesCompletesPendingMessage() async {
        let relay = FakeRelayClient(
            replys: [],
            statusReplies: [
                .init(status: "completed", replyText: "Refreshed final reply", fullText: nil, conversation: "ios-app-hermes", mirroredToTelegram: false)
            ]
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.conversationName = "ios-app-hermes"
        viewModel.activateConversation(settings.conversationName)
        viewModel.messages = [ChatMessage(role: .assistant, text: "Waiting…", status: .pending)]

        await viewModel.refreshPendingReplies(settings: settings)

        XCTAssertEqual(viewModel.messages.last?.status, .sent)
        XCTAssertEqual(viewModel.messages.last?.text, "Refreshed final reply")
        XCTAssertEqual(relay.statusFetchCount, 1)
    }

    func testResumePendingReplyPollingRefreshesPendingMessage() async {
        let relay = FakeRelayClient(
            replys: [],
            statusReplies: [
                .init(status: "completed", replyText: "Foreground refresh reply", fullText: nil, conversation: "ios-app-hermes", mirroredToTelegram: false)
            ]
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            autoSendDelayNanoseconds: 0,
            delay: { _ in },
            pendingPollDelayNanoseconds: 0,
            maxPendingPollAttempts: 1
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.conversationName = "ios-app-hermes"
        viewModel.activateConversation(settings.conversationName)
        viewModel.messages = [ChatMessage(role: .assistant, text: "Waiting…", status: .pending)]

        await viewModel.resumePendingReplyPolling(settings: settings)

        XCTAssertEqual(viewModel.messages.last?.status, .sent)
        XCTAssertEqual(viewModel.messages.last?.text, "Foreground refresh reply")
        XCTAssertEqual(relay.statusFetchCount, 1)
    }

    func testPendingPollDelayUsesBackoffSchedule() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        XCTAssertEqual(viewModel.pendingPollDelayForAttempt(0), 3_000_000_000)
        XCTAssertEqual(viewModel.pendingPollDelayForAttempt(19), 3_000_000_000)
        XCTAssertEqual(viewModel.pendingPollDelayForAttempt(20), 10_000_000_000)
        XCTAssertEqual(viewModel.pendingPollDelayForAttempt(43), 10_000_000_000)
        XCTAssertEqual(viewModel.pendingPollDelayForAttempt(44), 30_000_000_000)
    }

    func testSendFailureMarksUserMessageAsFailed() async {
        let relay = FakeRelayClient(replys: [], sendError: RelayError.serverError("boom"))
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        viewModel.draft = "Will fail"

        await viewModel.send(settings: settings)

        let failedMessage = viewModel.messages.first(where: { $0.role == .user })
        XCTAssertEqual(failedMessage?.text, "Will fail")
        XCTAssertEqual(failedMessage?.status, .failed)
        XCTAssertEqual(failedMessage?.errorDetail, "boom")
    }

    func testRetryFailedMessageResendsSameTextAndAppendsAssistantReply() async throws {
        let relay = FakeRelayClient(
            replys: [
                .init(status: "completed", replyText: "Recovered", fullText: nil, conversation: nil, mirroredToTelegram: nil)
            ],
            sendError: RelayError.serverError("boom"),
            failFirstSendOnly: true
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        viewModel.draft = "Retry me"

        await viewModel.send(settings: settings)
        let failedId = try XCTUnwrap(viewModel.messages.first(where: { $0.role == .user })?.id)
        XCTAssertEqual(viewModel.messages.first(where: { $0.role == .user })?.status, .failed)

        await viewModel.retryMessage(id: failedId, settings: settings)

        XCTAssertEqual(relay.sentTexts, ["Retry me", "Retry me"])
        XCTAssertEqual(viewModel.messages.first(where: { $0.role == .user })?.status, .sent)
        XCTAssertEqual(viewModel.messages.last?.text, "Recovered")
    }

    func testRegenerateLastAssistantResponseResendsLatestUserPrompt() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "First answer", fullText: nil, conversation: nil, mirroredToTelegram: nil),
            .init(status: "completed", replyText: "Regenerated answer", fullText: nil, conversation: nil, mirroredToTelegram: nil),
        ])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        viewModel.draft = "Explain"

        await viewModel.send(settings: settings)
        await viewModel.regenerateLastAssistantResponse(settings: settings)

        XCTAssertEqual(relay.sentTexts, ["Explain", "Explain"])
        XCTAssertEqual(viewModel.messages.last?.text, "Regenerated answer")
    }

    func testDateSeparatorNeededWhenDayChanges() {
        let calendar = Calendar(identifier: .gregorian)
        let first = ChatMessage(role: .user, text: "one", createdAt: calendar.date(from: DateComponents(year: 2026, month: 4, day: 18, hour: 10))!)
        let second = ChatMessage(role: .assistant, text: "two", createdAt: calendar.date(from: DateComponents(year: 2026, month: 4, day: 19, hour: 9))!)

        XCTAssertTrue(ChatMessage.needsDateSeparator(current: second, previous: first, calendar: calendar))
        XCTAssertFalse(ChatMessage.needsDateSeparator(current: second, previous: second, calendar: calendar))
    }

    func testFinalVoiceTranscriptAutoSendsWhenEnabled() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Auto-sent reply", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [
            VoiceCaptureUpdate(transcript: "Need", isFinal: false),
            VoiceCaptureUpdate(transcript: "Need status update", isFinal: true),
        ])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSendVoiceAfterDictation = true
        settings.autoSpeakReplies = false

        await viewModel.toggleListening(settings: settings)

        XCTAssertFalse(viewModel.isListening)
        XCTAssertEqual(viewModel.messages.last?.text, "Auto-sent reply")
        XCTAssertEqual(relay.sentTexts, ["Need status update"])
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testFinalVoiceTranscriptStaysDraftWhenAutoSendDisabled() async {
        let relay = FakeRelayClient(replys: [])
        let voice = FakeVoiceAssistant(updates: [
            VoiceCaptureUpdate(transcript: "Draft only", isFinal: true),
        ])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSendVoiceAfterDictation = false

        await viewModel.toggleListening(settings: settings)

        XCTAssertEqual(viewModel.draft, "Draft only")
        XCTAssertTrue(relay.sentTexts.isEmpty)
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testActivateConversationLoadsConversationScopedHistory() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.activateConversation("ios-app-hermes")
        viewModel.messages = [ChatMessage(role: .user, text: "first chat")]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes-2")
        viewModel.messages = [ChatMessage(role: .user, text: "second chat")]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes")
        XCTAssertEqual(viewModel.messages.map(\.text), ["first chat"])

        viewModel.activateConversation("ios-app-hermes-2")
        XCTAssertEqual(viewModel.messages.map(\.text), ["second chat"])
    }

    func testStartNewConversationRotatesConversationNameAndSeedsFreshHistory() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.conversationName = "ios-app-hermes"

        viewModel.activateConversation(settings.conversationName)
        viewModel.messages = [ChatMessage(role: .user, text: "old chat")]
        viewModel.persistCurrentConversationForTests()

        viewModel.startNewConversation(settings: settings)

        XCTAssertNotEqual(settings.conversationName, "ios-app-hermes")
        XCTAssertEqual(viewModel.messages.first?.role, .assistant)
        XCTAssertTrue(viewModel.messages.first?.text.contains("Hermes voice shell is ready") ?? false)
    }

    func testAssistantPresenceStateReflectsVoiceListening() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.voiceState = .listening

        XCTAssertEqual(viewModel.assistantPresenceState, .listening)
    }

    func testAssistantPresenceStateReflectsSpeaking() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.voiceState = .speaking

        XCTAssertEqual(viewModel.assistantPresenceState, .speaking)
    }

    func testAssistantPresenceStateReflectsDegradedRemoteStatus() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.remoteDashboardErrorText = "relay unavailable"

        XCTAssertEqual(viewModel.assistantPresenceState, .degraded)
    }

    func testAssistantPresentationSuppliesSemanticStatusAndPrimaryAction() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.errorText = "local assistant failure"

        XCTAssertEqual(viewModel.assistantPresentation.presenceState, .degraded)
        XCTAssertEqual(viewModel.assistantPresentation.statusLabel, "Attention needed")
        XCTAssertEqual(viewModel.assistantPresentation.statusSymbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(viewModel.assistantPresentation.headline, "Hermes needs attention")
        XCTAssertEqual(viewModel.assistantPresentation.subtitle, "local assistant failure")
        XCTAssertEqual(viewModel.assistantPresentation.accentRole, .warning)
        XCTAssertEqual(viewModel.assistantPresentation.animationProfile, .subdued)
        XCTAssertEqual(viewModel.assistantStatusLabel, "Attention needed")
        XCTAssertEqual(viewModel.assistantStatusSymbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Start voice session")
        XCTAssertEqual(viewModel.assistantPrimaryActionSymbol, "waveform.circle.fill")
    }

    func testAssistantContextChipsPreferRemoteSummaryAndPendingReplies() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.remoteDashboardSummary = HermesDashboardSummary(
            totalSessions: 12,
            activeSessions: 2,
            recentSessions24h: 5,
            totalMessages: 87,
            totalToolCalls: 11,
            estimatedCostUSD: 1.25,
            topSources: [.init(source: "telegram", count: 7)]
        )
        viewModel.remoteJobsPayload = HermesJobsPayload(
            jobs: [HermesJobSummary(id: "job-1", name: "Morning digest", enabled: true, state: "scheduled", scheduleDisplay: "every 2h", nextRunAt: "soon", lastRunAt: nil, lastStatus: nil)],
            jobCount: 1,
            activeJobCount: 1
        )
        viewModel.messages = [ChatMessage(role: .assistant, text: "Working…", status: .pending)]

        XCTAssertEqual(viewModel.assistantContextChips.map(\.title), ["12 remote sessions", "1 active job", "Background reply pending"])
    }

    func testAssistantContextChipsConsiderAnyPendingAndUsePhoneSessionsAsLowestPriorityFallback() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.activateConversation("ios-app-hermes-a")
        viewModel.messages = [
            ChatMessage(role: .user, text: "first", createdAt: Date(timeIntervalSince1970: 1)),
            ChatMessage(role: .assistant, text: "pending", createdAt: Date(timeIntervalSince1970: 2), status: .pending),
            ChatMessage(role: .assistant, text: "follow-up", createdAt: Date(timeIntervalSince1970: 3))
        ]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes-b")
        viewModel.messages = [ChatMessage(role: .assistant, text: "latest", createdAt: Date(timeIntervalSince1970: 1))]
        viewModel.persistCurrentConversationForTests()

        XCTAssertEqual(viewModel.assistantContextChips.map(\.title), ["Background reply pending", "2 phone sessions"])
    }

    func testAssistantContextChipsLimitThreeItemsAtMost() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.remoteDashboardSummary = HermesDashboardSummary(
            totalSessions: 3,
            activeSessions: 1,
            recentSessions24h: 3,
            totalMessages: 10,
            totalToolCalls: 0,
            estimatedCostUSD: 0,
            topSources: []
        )
        viewModel.remoteJobsPayload = HermesJobsPayload(
            jobs: [
                HermesJobSummary(id: "job-1", name: "Job", enabled: true, state: "enabled", scheduleDisplay: "daily", nextRunAt: "", lastRunAt: nil, lastStatus: nil),
                HermesJobSummary(id: "job-2", name: "Second", enabled: true, state: "enabled", scheduleDisplay: "daily", nextRunAt: "", lastRunAt: nil, lastStatus: nil)
            ],
            jobCount: 2,
            activeJobCount: 2
        )
        viewModel.activateConversation("ios-app-pending")
        viewModel.messages = [
            ChatMessage(role: .assistant, text: "Working…", status: .pending),
            ChatMessage(role: .user, text: "after", status: .sent)
        ]
        viewModel.persistCurrentConversationForTests()
        for index in 0..<5 {
            viewModel.activateConversation("ios-app-\(index)")
            viewModel.messages = [ChatMessage(role: .user, text: "session \(index)")]
            viewModel.persistCurrentConversationForTests()
        }

        XCTAssertEqual(viewModel.assistantContextChips.count, 3)
        XCTAssertEqual(viewModel.assistantContextChips.map(\.title), ["3 remote sessions", "2 active jobs", "Background reply pending"])
    }

    func testAssistantContextChipsFallBackToPhoneSessionCount() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.activateConversation("ios-app-hermes-a")
        viewModel.messages = [ChatMessage(role: .user, text: "first")]
        viewModel.persistCurrentConversationForTests()

        viewModel.activateConversation("ios-app-hermes-b")
        viewModel.messages = [ChatMessage(role: .assistant, text: "second")]
        viewModel.persistCurrentConversationForTests()

        XCTAssertEqual(viewModel.assistantContextChips.map(\.title), ["2 phone sessions"])
    }

    func testTranscriptMessagesHideSeedWelcomeWhenConversationIsOtherwiseEmpty() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        viewModel.activateConversation("ios-app-hermes")

        XCTAssertTrue(viewModel.transcriptMessages.isEmpty)
        XCTAssertEqual(viewModel.assistantSuggestedPrompts, [
            "Focus me for today",
            "Summarize recent work",
            "Plan the next app tranche",
            "Search recent iOS sessions",
        ])
    }

    func testAssistantPrimaryActionReflectsListeningState() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.voiceState = .listening

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Stop listening")
        XCTAssertEqual(viewModel.assistantPrimaryActionSymbol, "stop.circle.fill")
    }

    func testAssistantPrimaryActionDefaultsToTalkToHermes() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Start voice session")
        XCTAssertEqual(viewModel.assistantPrimaryActionSymbol, "waveform.circle.fill")
    }

    func testAssistantPrimaryActionShowsQuickDictateWhenModeIsDictate() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.voiceInteractionMode = VoiceInteractionMode.dictate.rawValue

        viewModel.syncVoiceInteractionMode(from: settings)

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Quick dictate")
        XCTAssertEqual(viewModel.assistantPrimaryActionSymbol, "mic.circle.fill")
    }

    func testAssistantPrimaryActionShowsCommandDraftWhenModeIsCommand() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.voiceInteractionMode = VoiceInteractionMode.command.rawValue

        viewModel.syncVoiceInteractionMode(from: settings)

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Command draft")
        XCTAssertEqual(viewModel.assistantPrimaryActionSymbol, "square.and.pencil")
    }

    func testSyncVoiceInteractionModeTracksUnifiedGatewayPrimaryRoute() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue

        viewModel.syncVoiceInteractionMode(from: settings)

        XCTAssertEqual(viewModel.voiceSessionRoute, .unifiedGateway)
        XCTAssertEqual(viewModel.shellComposerSnapshot.voiceSessionRoute, .unifiedGateway)
    }

    func testShellSnapshotMarksSetupNeededWhenGatewayURLMissing() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBaseURL = ""

        let snapshot = viewModel.shellSnapshot(settings: settings)

        XCTAssertTrue(snapshot.needsSetup)
        XCTAssertEqual(snapshot.suggestionPrompts, [
            "Focus me for today",
            "Summarize recent work",
            "Plan the next app tranche",
            "Search recent iOS sessions",
        ])
    }

    func testShellSnapshotKeepsVoiceStatusVisibleWhileSessionAwaitsNextTurn() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.toggleListening(settings: settings)

        let snapshot = viewModel.shellSnapshot(settings: settings)

        XCTAssertEqual(snapshot.voiceStatus?.voiceState, .idle)
        XCTAssertEqual(snapshot.voiceStatus?.voiceSessionState, .awaitingNextTurn)
    }

    func testShellSnapshotProvidesResumeActionWhenVoiceSessionPaused() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.toggleListening(settings: settings)

        let snapshot = viewModel.shellSnapshot(settings: settings)

        XCTAssertEqual(snapshot.voiceStatus?.primaryAction?.title, "Resume voice session")
        XCTAssertEqual(snapshot.voiceStatus?.showsStopSessionAction, true)
    }

    func testCompactConversationPreviewShowsLatestVisibleMessages() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.activateConversation("ios-app-hermes")
        viewModel.messages = [
            ChatMessage(role: .assistant, text: "Hermes voice shell is ready."),
            ChatMessage(role: .user, text: "first"),
            ChatMessage(role: .assistant, text: "second"),
            ChatMessage(role: .user, text: "third"),
        ]

        let preview = try? XCTUnwrap(viewModel.compactConversationPreview)

        XCTAssertEqual(preview?.messages.map(\.text), ["first", "second", "third"])
        XCTAssertEqual(preview?.title, "Recent conversation")
        XCTAssertEqual(preview?.primaryActionTitle, "Open full conversation")
    }

    func testShellComposerSnapshotIncludesConversationChipAndPendingState() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.activateConversation("ios-app-hermes")
        viewModel.messages = [ChatMessage(role: .assistant, text: "Working…", status: .pending)]

        let composer = viewModel.shellComposerSnapshot

        XCTAssertEqual(composer.accessoryChips.first?.title, "ios-app-hermes")
        XCTAssertEqual(composer.accessoryChips.last?.title, "Working in background")
        XCTAssertEqual(composer.primaryVoiceAction.kind, .startListening)
    }

    func testStartVoiceSessionKeepsListeningAcrossTurns() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Voice session reply", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(
            updates: [VoiceCaptureUpdate(transcript: "continue voice session", isFinal: true)],
            autoPlaybackResult: .finished
        )
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.localDevice.rawValue

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertTrue(viewModel.isVoiceSessionActive)
        XCTAssertTrue([ChatViewModel.VoiceSessionState.listening, .awaitingNextTurn].contains(viewModel.voiceSessionState))
        XCTAssertEqual(voice.startListeningCallCount, 2)
        XCTAssertEqual(relay.sentTexts, ["continue voice session"])
    }

    func testVoiceSessionCanPauseBetweenTurns() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.toggleListening(settings: settings)

        XCTAssertTrue(viewModel.isVoiceSessionActive)
        XCTAssertEqual(viewModel.voiceSessionState, .awaitingNextTurn)
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testAssistantPrimaryActionShowsResumeCopyWhenVoiceSessionPaused() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.toggleListening(settings: settings)

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Resume voice session")
    }

    func testStopVoiceSessionEndsForegroundConversationMode() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.stopVoiceSession()

        XCTAssertFalse(viewModel.isVoiceSessionActive)
        XCTAssertEqual(viewModel.voiceSessionState, .inactive)
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testAssistantPrimaryActionShowsVoiceSessionCopyWhenActive() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Stop voice session")
    }

    func testQuickDictateModeDoesNotActivateConversationSession() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "dictated", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "dictate once", isFinal: true)])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.voiceInteractionMode = VoiceInteractionMode.dictate.rawValue
        settings.autoSpeakReplies = false

        viewModel.syncVoiceInteractionMode(from: settings)
        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertFalse(viewModel.isVoiceSessionActive)
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Quick dictate")
    }

    func testCommandDraftModeKeepsTranscriptInComposerWithoutSending() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "unused", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "draft a follow-up", isFinal: true)])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.voiceInteractionMode = VoiceInteractionMode.command.rawValue
        settings.autoSendVoiceAfterDictation = true
        settings.autoSpeakReplies = false

        viewModel.syncVoiceInteractionMode(from: settings)
        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertFalse(viewModel.isVoiceSessionActive)
        XCTAssertEqual(viewModel.draft, "draft a follow-up")
        XCTAssertTrue(relay.sentTexts.isEmpty)
        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(viewModel.statusText, "Command draft captured. Edit it or send it when ready.")
    }

    func testVoiceHistoryCapturesCommandDraftEntries() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "unused", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "draft a follow-up", isFinal: true)])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.voiceInteractionMode = VoiceInteractionMode.command.rawValue
        settings.autoSendVoiceAfterDictation = true
        settings.autoSpeakReplies = false

        viewModel.syncVoiceInteractionMode(from: settings)
        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertEqual(viewModel.voiceHistoryEntries.count, 1)
        XCTAssertEqual(viewModel.voiceHistoryEntries.last?.transcript, "draft a follow-up")
        XCTAssertEqual(viewModel.voiceHistoryEntries.last?.interactionMode, .command)
        XCTAssertEqual(viewModel.voiceHistoryEntries.last?.outcome, .commandDraft)
    }

    func testLoadVoiceHistoryEntryIntoDraftRestoresCapturedText() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let entry = ChatViewModel.VoiceHistoryEntry(transcript: "follow up with the iOS plan", interactionMode: .command, outcome: .commandDraft)

        viewModel.loadVoiceHistoryEntryIntoDraft(entry)

        XCTAssertEqual(viewModel.draft, "follow up with the iOS plan")
        XCTAssertEqual(viewModel.statusText, "Loaded voice capture into the composer.")
    }

    func testShellComposerSnapshotIncludesSelectedVoiceInteractionMode() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.voiceInteractionMode = VoiceInteractionMode.command.rawValue

        viewModel.syncVoiceInteractionMode(from: settings)

        XCTAssertEqual(viewModel.shellComposerSnapshot.voiceInteractionMode, .command)
        XCTAssertEqual(viewModel.shellComposerSnapshot.accessoryChips[2].title, "Command Draft")
    }

    func testAssistantPrimaryActionShowsRecoverCopyWhenSessionDegraded() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(startListeningError: VoiceAssistantError.microphoneDenied),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Recover voice session")
    }

    func testShellSnapshotProvidesRecoverActionWhenVoiceSessionDegrades() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(startListeningError: VoiceAssistantError.microphoneDenied),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)

        let snapshot = viewModel.shellSnapshot(settings: settings)

        XCTAssertEqual(snapshot.voiceStatus?.primaryAction?.title, "Recover voice session")
        XCTAssertEqual(snapshot.voiceStatus?.showsStopSessionAction, true)
    }

    func testAssistantPresentationReflectsPausedVoiceSession() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.toggleListening(settings: settings)

        XCTAssertEqual(viewModel.assistantPresentation.presenceState, .idle)
        XCTAssertEqual(viewModel.assistantPresentation.headline, "Hermes is ready")
        XCTAssertEqual(viewModel.assistantPresentation.subtitle, "Voice session still active — ready for your next turn whenever you are.")
    }

    func testAssistantPresentationReflectsDegradedVoiceSession() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(startListeningError: VoiceAssistantError.microphoneDenied),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(viewModel.assistantPresentation.presenceState, .degraded)
        XCTAssertEqual(viewModel.assistantPresentation.headline, "Hermes needs voice recovery")
    }

    func testVoiceDebugEventsCaptureSessionLifecycle() async {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.stopVoiceSession()

        let phases = viewModel.voiceDebugEvents.map(\.phase)
        XCTAssertTrue(phases.contains("session.started"))
        XCTAssertTrue(phases.contains("listening.started"))
        XCTAssertTrue(phases.contains("session.stopped"))
    }

    func testVoiceDebugEventsCaptureFinalTranscript() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "hello world", isFinal: true)]),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSendVoiceAfterDictation = false

        await viewModel.toggleListening(settings: settings)

        XCTAssertTrue(viewModel.voiceDebugEvents.contains(where: { $0.phase == "transcript.final" && $0.detail == "hello world" }))
    }

    func testDeferredVoiceAssistantErrorSurfacesInViewModelState() async {
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(deferredError: VoiceAssistantError.whisperTranscriptionFailed),
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.voiceInputBackend = VoiceInputBackend.whisper.rawValue

        await viewModel.toggleListening(settings: settings)

        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(viewModel.errorText, VoiceAssistantError.whisperTranscriptionFailed.localizedDescription)
        XCTAssertTrue(viewModel.voiceDebugEvents.contains(where: { $0.phase == "listening.failed.deferred" }))
    }

    func testOperatorHubSnapshotReflectsDashboardAndSelectionState() {
        let viewModel = ChatViewModel(client: FakeRelayClient(replys: []), voiceAssistant: FakeVoiceAssistant(), autoSendDelayNanoseconds: 0, delay: { _ in })
        let remoteSession = HermesRemoteSessionSummary(
            id: "sess-1",
            title: "Morning sync",
            source: "telegram",
            startedAt: Date(timeIntervalSince1970: 100),
            endedAt: nil,
            messageCount: 3,
            toolCallCount: 1,
            estimatedCostUSD: 0.25,
            previewText: "latest update"
        )
        viewModel.remoteDashboardSummary = HermesDashboardSummary(
            totalSessions: 12,
            activeSessions: 2,
            recentSessions24h: 5,
            totalMessages: 87,
            totalToolCalls: 11,
            estimatedCostUSD: 1.25,
            topSources: [.init(source: "telegram", count: 7)]
        )
        viewModel.remoteSessions = [remoteSession]
        viewModel.remoteSessionSearchText = "sync"
        viewModel.selectedRemoteSourceFilter = "telegram"
        viewModel.favoriteRemoteSessionIDs = ["sess-1"]
        viewModel.isLoadingRemoteSessionDetail = true

        let snapshot = viewModel.operatorHubSnapshot

        XCTAssertEqual(snapshot.remoteSummary?.totalSessions, 12)
        XCTAssertEqual(snapshot.remoteSessions.map(\.id), ["sess-1"])
        XCTAssertEqual(snapshot.remoteSessionSearchText, "sync")
        XCTAssertEqual(snapshot.selectedRemoteSourceFilter, "telegram")
        XCTAssertEqual(snapshot.favoriteRemoteSessionIDs, ["sess-1"])
        XCTAssertTrue(snapshot.isLoadingRemoteSessionDetail)
    }

    func testExecuteAssistantPrimaryActionStopsSpeechWhenSpeaking() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "Hi there", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        viewModel.draft = "Hello"

        await viewModel.send(settings: settings)
        XCTAssertEqual(viewModel.voiceState, .speaking)

        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(voice.stopSpeakingCallCount, 1)
    }

    func testExecuteAssistantPrimaryActionStartsListeningWhenIdle() async {
        let relay = FakeRelayClient(replys: [])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"

        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertEqual(viewModel.voiceState, .listening)
        XCTAssertEqual(voice.startListeningCallCount, 1)
    }

    func testExecuteAssistantPrimaryActionIsNoopDuringWorking() async {
        let relay = FakeRelayClient(replys: [])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        viewModel.voiceState = .processing
        let settings = RelaySettings()

        await viewModel.executeAssistantPrimaryAction(settings: settings)

        XCTAssertEqual(viewModel.voiceState, .processing)
        XCTAssertEqual(voice.startListeningCallCount, 0)
        XCTAssertEqual(voice.stopSpeakingCallCount, 0)
    }

    func testSpeakStateClearedWhenPlaybackFinishes() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "Finished", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant(autoPlaybackResult: .finished)
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        viewModel.draft = "Hello"

        await viewModel.send(settings: settings)
        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(voice.spokenTexts, ["Finished"])
    }

    func testSpeakStateClearedWhenPlaybackCancels() async {
        let relay = FakeRelayClient(replys: [.init(status: "completed", replyText: "Cancelled", fullText: nil, conversation: nil, mirroredToTelegram: nil)])
        let voice = FakeVoiceAssistant(autoPlaybackResult: .cancelled)
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        viewModel.draft = "Hello"

        await viewModel.send(settings: settings)
        XCTAssertEqual(viewModel.voiceState, .idle)
    }

    func testUnifiedSpeechGatewayClientDecodesSessionLifecycleEvents() throws {
        let startedText = """
        {"type":"session.started","timestamp_ms":123,"voice_session_id":"vs_test","payload":{"conversation_id":"ios-app-hermes","gateway_session_timeout_ms":1800000,"using_local_fallback_capture":false}}
        """
        let statusText = """
        {"type":"gateway.status","timestamp_ms":124,"voice_session_id":"vs_test","payload":{"phase":"listening","message":"Unified Speech Gateway skeleton session active"}}
        """
        let stoppedText = """
        {"type":"session.stopped","timestamp_ms":125,"voice_session_id":"vs_test","payload":{"reason":"user_stop"}}
        """

        let startedEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: startedText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )
        let statusEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: statusText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )
        let stoppedEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: stoppedText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )

        XCTAssertEqual(
            startedEvent,
            .sessionStarted(
                UnifiedSpeechGatewaySession(
                    route: .unifiedGateway,
                    phase: .listening,
                    voiceSessionID: "vs_test",
                    conversationID: "ios-app-hermes",
                    gatewayBaseURL: "http://127.0.0.1:8756",
                    usingLocalFallbackCapture: false
                )
            )
        )
        XCTAssertEqual(
            statusEvent,
            .status(phase: .listening, message: "Unified Speech Gateway skeleton session active")
        )
        XCTAssertEqual(stoppedEvent, .stopped(reason: "user_stop"))
    }

    func testUnifiedSpeechGatewayClientDecodesExtendedGatewayPhases() throws {
        let readyText = """
        {"type":"gateway.status","timestamp_ms":124,"voice_session_id":"vs_test","payload":{"phase":"ready","message":"ready"}}
        """
        let capturingText = """
        {"type":"gateway.status","timestamp_ms":125,"voice_session_id":"vs_test","payload":{"phase":"capturing","message":"capturing"}}
        """
        let debugText = """
        {"type":"gateway.status","timestamp_ms":126,"voice_session_id":"vs_test","payload":{"phase":"debug","message":"debug"}}
        """
        let interruptedText = """
        {"type":"gateway.status","timestamp_ms":127,"voice_session_id":"vs_test","payload":{"phase":"interrupted","message":"interrupted"}}
        """

        XCTAssertEqual(
            try UnifiedSpeechGatewayClient.decodeEvent(from: readyText, route: .unifiedGateway, gatewayBaseURL: "http://127.0.0.1:8756"),
            .status(phase: .ready, message: "ready")
        )
        XCTAssertEqual(
            try UnifiedSpeechGatewayClient.decodeEvent(from: capturingText, route: .unifiedGateway, gatewayBaseURL: "http://127.0.0.1:8756"),
            .status(phase: .capturing, message: "capturing")
        )
        XCTAssertEqual(
            try UnifiedSpeechGatewayClient.decodeEvent(from: debugText, route: .unifiedGateway, gatewayBaseURL: "http://127.0.0.1:8756"),
            .status(phase: .debug, message: "debug")
        )
        XCTAssertEqual(
            try UnifiedSpeechGatewayClient.decodeEvent(from: interruptedText, route: .unifiedGateway, gatewayBaseURL: "http://127.0.0.1:8756"),
            .status(phase: .interrupted, message: "interrupted")
        )
    }

    func testUnifiedSpeechGatewayClientDecodesTurnReadyAndErrors() throws {
        let turnReadyText = """
        {"type":"turn.ready","timestamp_ms":223,"voice_session_id":"vs_test","turn_id":"turn_123","payload":{"turn_id":"turn_123","final_text":"hello from gateway","vad_timing":{"speech_started_ms":1,"speech_ended_ms":2,"commit_ms":3}}}
        """
        let errorText = """
        {"type":"error","timestamp_ms":224,"voice_session_id":"vs_test","payload":{"code":"unsupported_message_type","message":"Unsupported websocket message type: noop","recoverable":true}}
        """

        let turnReadyEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: turnReadyText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )
        let errorEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: errorText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )

        XCTAssertEqual(
            turnReadyEvent,
            .turnReady(
                turnID: "turn_123",
                finalText: "hello from gateway",
                vadTiming: VoiceVADTiming(speechStartedMS: 1, speechEndedMS: 2, commitMS: 3)
            )
        )
        XCTAssertEqual(
            errorEvent,
            .error(
                code: "unsupported_message_type",
                message: "Unsupported websocket message type: noop",
                recoverable: true
            )
        )
    }

    func testRecoverableTransportDisconnectMarksUnifiedGatewaySessionDegraded() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_disconnect",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"
        settings.autoSendVoiceAfterDictation = false

        await viewModel.startVoiceSession(settings: settings)
        gatewayClient.emit(.error(code: "transport_disconnected", message: "socket closed", recoverable: true))
        await Task.yield()

        XCTAssertEqual(viewModel.voiceSessionState, .degraded)
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Recover voice session")
    }

    func testTransportDisconnectClearsPendingAutoSendAndCapture() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_drop_state",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 1_000_000_000,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"
        settings.autoSendVoiceAfterDictation = false

        await viewModel.startVoiceSession(settings: settings)
        gatewayClient.emit(
            .turnReady(
                turnID: "turn_disconnect",
                finalText: "gateway text",
                vadTiming: VoiceVADTiming(speechStartedMS: 1, speechEndedMS: 2, commitMS: 3)
            )
        )
        gatewayClient.emit(.error(code: "transport_disconnected", message: "socket closed", recoverable: true))
        await Task.yield()

        XCTAssertEqual(viewModel.voiceSessionState, .degraded)
        XCTAssertNil(viewModel.autoSendStatusText)
    }

    func testUnifiedSpeechGatewayClientDecodesFallbackCaptureFlag() throws {
        let startedText = """
        {"type":"session.started","timestamp_ms":123,"voice_session_id":"vs_test","payload":{"conversation_id":"ios-app-hermes","using_local_fallback_capture":false}}
        """

        let startedEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: startedText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )

        XCTAssertEqual(
            startedEvent,
            .sessionStarted(
                UnifiedSpeechGatewaySession(
                    route: .unifiedGateway,
                    phase: .listening,
                    voiceSessionID: "vs_test",
                    conversationID: "ios-app-hermes",
                    gatewayBaseURL: "http://127.0.0.1:8756",
                    usingLocalFallbackCapture: false
                )
            )
        )
    }

    func testUnifiedSpeechGatewayClientDecodesTTSPayloads() throws {
        let startText = """
        {"type":"tts.start","timestamp_ms":301,"voice_session_id":"vs_test","turn_id":"turn_123","payload":{"turn_id":"turn_123","voice_profile":"default","codec":"pcm16","sample_rate_hz":24000,"channels":1,"frame_ms":20,"container":"wav","mime_type":"audio/wav","placeholder":true}}
        """
        let chunkText = """
        {"type":"tts.chunk","timestamp_ms":302,"voice_session_id":"vs_test","turn_id":"turn_123","payload":{"turn_id":"turn_123","seq":1,"audio_b64":"UklGRg==","container":"wav","mime_type":"audio/wav","duration_ms":120,"placeholder":true}}
        """
        let endText = """
        {"type":"tts.end","timestamp_ms":303,"voice_session_id":"vs_test","turn_id":"turn_123","payload":{"turn_id":"turn_123","duration_ms":120,"placeholder":true}}
        """

        let startEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: startText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )
        let chunkEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: chunkText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )
        let endEvent = try XCTUnwrap(
            UnifiedSpeechGatewayClient.decodeEvent(
                from: endText,
                route: .unifiedGateway,
                gatewayBaseURL: "http://127.0.0.1:8756"
            )
        )

        XCTAssertEqual(
            startEvent,
            .ttsStarted(
                UnifiedSpeechGatewayTTSStart(
                    turnID: "turn_123",
                    voiceProfile: "default",
                    audioFormat: UnifiedSpeechGatewayAudioFormat(
                        codec: "pcm16",
                        sampleRateHz: 24_000,
                        channels: 1,
                        frameMS: 20
                    ),
                    container: "wav",
                    mimeType: "audio/wav",
                    placeholder: true
                )
            )
        )
        XCTAssertEqual(
            chunkEvent,
            .ttsChunk(
                UnifiedSpeechGatewayTTSChunk(
                    turnID: "turn_123",
                    sequence: 1,
                    audioData: Data(base64Encoded: "UklGRg==") ?? Data(),
                    container: "wav",
                    mimeType: "audio/wav",
                    durationMS: 120,
                    placeholder: true
                )
            )
        )
        XCTAssertEqual(
            endEvent,
            .ttsEnded(
                UnifiedSpeechGatewayTTSEnd(
                    turnID: "turn_123",
                    durationMS: 120,
                    placeholder: true
                )
            )
        )
    }

    func testUnifiedGatewayVoiceSessionUsesWebsocketSessionAndLocalFallbackSpeechHandoff() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway session", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "gateway-backed turn", isFinal: true)])
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_test",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            startEvents: [
                .status(phase: .listening, message: "Unified gateway connected")
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        await Task.yield()

        XCTAssertEqual(gatewayClient.startCallCount, 1)
        XCTAssertEqual(relay.sentTexts, ["gateway-backed turn"])
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.voiceSessionID, "vs_gateway_test")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.transcriptSource, .localNative)
        XCTAssertTrue(viewModel.voiceDebugEvents.contains(where: { $0.phase == "gateway.status" && $0.detail.contains("Unified gateway connected") }))
    }

    func testUnifiedGatewaySessionStartRequestCarriesConversationModesAndAudioShape() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_request",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.conversationName = "  ios-app-hermes  "
        settings.relayBaseURL = "http://127.0.0.1:8756"
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = ""
        settings.speechGatewayHoldToTalkEnabled = false
        settings.speechGatewayDebugVAD = true

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(gatewayClient.lastStartRequest?.conversationID, "ios-app-hermes")
        XCTAssertEqual(gatewayClient.lastStartRequest?.route, .unifiedGateway)
        XCTAssertEqual(gatewayClient.lastStartRequest?.holdToTalkEnabled, false)
        XCTAssertEqual(gatewayClient.lastStartRequest?.debugVAD, true)
        XCTAssertEqual(gatewayClient.lastStartRequest?.audioFormat.codec, "pcm16")
        XCTAssertEqual(gatewayClient.lastStartRequest?.audioFormat.sampleRateHz, 16_000)
        XCTAssertEqual(gatewayClient.lastStartRequest?.audioFormat.channels, 1)
        XCTAssertEqual(gatewayClient.lastStartSettings?.baseURL, "http://127.0.0.1:8756")
    }

    func testUnifiedGatewayVoiceSessionWaitsBrieflyForGatewayTurnBeforeSendingFallbackTranscript() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with refined gateway turn", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "local fallback turn", isFinal: true)])
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_refined",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            sendAudioChunkEvents: [
                .turnReady(
                    turnID: "turn_gateway_refined",
                    finalText: "gateway refined turn",
                    vadTiming: VoiceVADTiming(speechStartedMS: 10, speechEndedMS: 20, commitMS: 30)
                )
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in await Task.yield() },
            gatewayTurnReadyGraceTimeoutNanoseconds: 1
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(relay.sentTexts, ["gateway refined turn"])
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.turnID, "turn_gateway_refined")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.transcriptSource, .gatewayRefined)
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.vadTiming?.commitMS, 30)
    }

    func testStopVoiceSessionStopsUnifiedGatewayTransport() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_stop",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            )
        )
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in await Task.yield() },
            voiceSessionInactivityTimeoutNanoseconds: 0
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        await viewModel.stopVoiceSession()

        XCTAssertEqual(gatewayClient.stopReasons, ["user_stop"])
    }

    func testUnifiedGatewaySessionWithoutLocalFallbackCaptureStillStreamsGatewayAudioChunks() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway-native session", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(
            updates: [VoiceCaptureUpdate(transcript: "gateway native turn", isFinal: true)],
            audioChunks: [
                VoiceAudioChunkUpdate(audioBase64: "Y2h1bmsx", sequence: 1, sampleRateHz: 16_000, isSilent: false)
            ]
        )
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_native",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(gatewayClient.sentAudioChunks.count, 2)
        XCTAssertEqual(gatewayClient.sentAudioChunks.first?.sequence, 1)
        XCTAssertEqual(gatewayClient.sentAudioChunks.last?.isSilent, true)
        XCTAssertTrue(relay.sentTexts.isEmpty)
    }

    func testUnifiedGatewayTurnReadyAutoSendsGatewayTranscriptWhenLocalFallbackCaptureIsDisabled() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with refined gateway turn", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(
            updates: [VoiceCaptureUpdate(transcript: "ignored local turn", isFinal: true)],
            audioChunks: [
                VoiceAudioChunkUpdate(audioBase64: "Y2h1bmsx", sequence: 1, sampleRateHz: 16_000, isSilent: false)
            ]
        )
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_refined",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        gatewayClient.emit(
            .turnReady(
                turnID: "turn_gateway_refined",
                finalText: "gateway refined turn",
                vadTiming: VoiceVADTiming(speechStartedMS: 1, speechEndedMS: 2, commitMS: 3)
            )
        )
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(relay.sentTexts, ["gateway refined turn"])
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.turnID, "turn_gateway_refined")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.transcriptSource, .gatewayRefined)
    }

    func testGatewayRefinedTurnReadyWinsOverLaterLocalFallbackTranscript() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with refined gateway turn", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "late local fallback turn", isFinal: true)])
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_refined_priority",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            sendAudioChunkEvents: [
                .turnReady(
                    turnID: "turn_gateway_refined_priority",
                    finalText: "gateway refined turn",
                    vadTiming: VoiceVADTiming(speechStartedMS: 10, speechEndedMS: 20, commitMS: 30)
                )
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in await Task.yield() },
            gatewayTurnReadyGraceTimeoutNanoseconds: 1
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(relay.sentTexts, ["gateway refined turn"])
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.transcriptSource, .gatewayRefined)
    }

    func testActivateConversationStopsLiveUnifiedGatewaySession() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_switch",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        viewModel.activateConversation("ios-app-hermes-next")
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(gatewayClient.stopReasons, ["conversation_switch"])
        XCTAssertGreaterThanOrEqual(voice.stopListeningCallCount, 1)
    }

    func testClearHistoryStopsLiveUnifiedGatewaySession() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_clear",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: false
            )
        )
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        viewModel.clearHistory()
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(gatewayClient.stopReasons, ["clear_history"])
        XCTAssertGreaterThanOrEqual(voice.stopListeningCallCount, 1)
    }

    func testUnifiedGatewayUnexpectedStopMarksVoiceSessionDegraded() async {
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_drop",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            )
        )
        let viewModel = ChatViewModel(
            client: FakeRelayClient(replys: []),
            voiceAssistant: FakeVoiceAssistant(),
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in },
            voiceSessionInactivityTimeoutNanoseconds: 0
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        gatewayClient.emit(.stopped(reason: "transport_lost"))
        for _ in 0..<3 {
            await Task.yield()
        }

        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(viewModel.voiceSessionState, .degraded)
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Recover voice session")
        XCTAssertEqual(viewModel.statusText, "Unified Gateway session stopped. Recover to reconnect or keep typing.")
    }

    func testUnifiedGatewayVoiceSessionSendsAudioChunkTrafficAndTTSRequest() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(
            updates: [VoiceCaptureUpdate(transcript: "gateway audio path", isFinal: true)],
            audioChunks: [
                VoiceAudioChunkUpdate(audioBase64: "Y2h1bmsx", sequence: 1, sampleRateHz: 16_000, isSilent: false),
                VoiceAudioChunkUpdate(audioBase64: "Y2h1bmsy", sequence: 2, sampleRateHz: 16_000, isSilent: false),
            ]
        )
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            )
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertGreaterThanOrEqual(gatewayClient.sentAudioChunks.count, 1)
        XCTAssertTrue(gatewayClient.sentAudioChunks.contains(where: { $0.isSilent }))
        XCTAssertEqual(gatewayClient.ttsRequests.count, 1)
        XCTAssertEqual(gatewayClient.ttsRequests.first?.text, "Handled with gateway speech path")
    }

    func testUnifiedGatewayPlaybackPrefersGatewayAudioWhenTTSEventsArrive() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "gateway audio path", isFinal: true)])
        let playback = FakeUnifiedSpeechGatewayAudioPlaybackController(autoFinishResult: .finished)
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            ttsRequestEvents: [
                .ttsStarted(
                    UnifiedSpeechGatewayTTSStart(
                        turnID: nil,
                        voiceProfile: "default",
                        audioFormat: .init(codec: "pcm16", sampleRateHz: 24_000, channels: 1, frameMS: 20),
                        container: "wav",
                        mimeType: "audio/wav",
                        placeholder: true
                    )
                ),
                .ttsChunk(
                    UnifiedSpeechGatewayTTSChunk(
                        turnID: nil,
                        sequence: 1,
                        audioData: Data(base64Encoded: "UklGRg==") ?? Data(),
                        container: "wav",
                        mimeType: "audio/wav",
                        durationMS: 120,
                        placeholder: true
                    )
                ),
                .ttsEnded(
                    UnifiedSpeechGatewayTTSEnd(
                        turnID: nil,
                        durationMS: 120,
                        placeholder: true
                    )
                ),
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            gatewayAudioPlayback: playback,
            autoSendDelayNanoseconds: 0,
            delay: { _ in await Task.yield() },
            voiceSessionInactivityTimeoutNanoseconds: 0
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertTrue(voice.spokenTexts.isEmpty)
        XCTAssertEqual(playback.started.count, 1)
        XCTAssertEqual(playback.chunks.map(\.sequence), [1])
        XCTAssertEqual(playback.ended.count, 1)
        XCTAssertEqual(gatewayClient.ttsRequests.count, 1)
    }

    func testUnifiedGatewayPlaybackCancellationAfterChunkSkipsLocalFallbackAndResumesSession() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "gateway cancel path", isFinal: true)])
        let playback = FakeUnifiedSpeechGatewayAudioPlaybackController(autoFinishResult: .cancelled)
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            ttsRequestEvents: [
                .ttsStarted(
                    UnifiedSpeechGatewayTTSStart(
                        turnID: nil,
                        voiceProfile: "default",
                        audioFormat: .init(codec: "pcm16", sampleRateHz: 24_000, channels: 1, frameMS: 20),
                        container: "wav",
                        mimeType: "audio/wav",
                        placeholder: true
                    )
                ),
                .ttsChunk(
                    UnifiedSpeechGatewayTTSChunk(
                        turnID: nil,
                        sequence: 1,
                        audioData: Data(base64Encoded: "UklGRg==") ?? Data(),
                        container: "wav",
                        mimeType: "audio/wav",
                        durationMS: 120,
                        placeholder: true
                    )
                ),
                .ttsEnded(
                    UnifiedSpeechGatewayTTSEnd(
                        turnID: nil,
                        durationMS: 120,
                        placeholder: true
                    )
                ),
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            gatewayAudioPlayback: playback,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertTrue(voice.spokenTexts.isEmpty)
        XCTAssertEqual(playback.started.count, 1)
        XCTAssertEqual(playback.chunks.map(\.sequence), [1])
        XCTAssertEqual(playback.ended.count, 1)
        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(viewModel.voiceSessionState, .awaitingNextTurn)
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Resume voice session")
    }

    func testUnifiedGatewayPlaybackCancellationBeforeChunkFallsBackToLocalSpeech() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(
            updates: [VoiceCaptureUpdate(transcript: "gateway cancel path", isFinal: true)],
            autoPlaybackResult: .finished
        )
        let playback = FakeUnifiedSpeechGatewayAudioPlaybackController(autoFinishResult: .cancelled)
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            ttsRequestEvents: [
                .ttsStarted(
                    UnifiedSpeechGatewayTTSStart(
                        turnID: nil,
                        voiceProfile: "default",
                        audioFormat: .init(codec: "pcm16", sampleRateHz: 24_000, channels: 1, frameMS: 20),
                        container: "wav",
                        mimeType: "audio/wav",
                        placeholder: true
                    )
                ),
                .ttsEnded(
                    UnifiedSpeechGatewayTTSEnd(
                        turnID: nil,
                        durationMS: 120,
                        placeholder: true
                    )
                ),
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            gatewayAudioPlayback: playback,
            autoSendDelayNanoseconds: 0,
            delay: { _ in await Task.yield() }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(playback.started.count, 1)
        XCTAssertTrue(playback.chunks.isEmpty)
        XCTAssertEqual(voice.spokenTexts, ["Handled with gateway speech path"])
        XCTAssertEqual(viewModel.voiceSessionState, .awaitingNextTurn)
    }

    func testUnifiedGatewayPlaybackFallsBackToLocalSpeechWhenNoTTSEventsArrive() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "gateway fallback path", isFinal: true)], autoPlaybackResult: .finished)
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            )
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            autoSendDelayNanoseconds: 0,
            delay: { _ in },
            gatewayPlaybackStartTimeoutNanoseconds: 0
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(voice.spokenTexts, ["Handled with gateway speech path"])
        XCTAssertEqual(gatewayClient.ttsRequests.count, 1)
    }

    func testStopVoicePlaybackLeavesUnifiedGatewaySessionReadyToResume() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled with gateway speech path", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "gateway stop path", isFinal: true)])
        let playback = FakeUnifiedSpeechGatewayAudioPlaybackController()
        let gatewayClient = FakeUnifiedSpeechGatewayClient(
            startSessionResult: UnifiedSpeechGatewaySession(
                route: .unifiedGateway,
                phase: .listening,
                voiceSessionID: "vs_gateway_audio",
                conversationID: "ios-app-hermes",
                gatewayBaseURL: "http://127.0.0.1:8756",
                usingLocalFallbackCapture: true
            ),
            ttsRequestEvents: [
                .ttsStarted(
                    UnifiedSpeechGatewayTTSStart(
                        turnID: nil,
                        voiceProfile: "default",
                        audioFormat: .init(codec: "pcm16", sampleRateHz: 24_000, channels: 1, frameMS: 20),
                        container: "wav",
                        mimeType: "audio/wav",
                        placeholder: true
                    )
                ),
            ]
        )
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            unifiedSpeechGatewayClient: gatewayClient,
            gatewayAudioPlayback: playback,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = true
        settings.speechPrimaryPath = SpeechPrimaryPath.unifiedGateway.rawValue
        settings.speechGatewayBaseURL = "http://127.0.0.1:8756"

        await viewModel.startVoiceSession(settings: settings)
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(viewModel.voiceState, .speaking)

        await viewModel.stopVoicePlayback()

        XCTAssertEqual(viewModel.voiceState, .idle)
        XCTAssertEqual(viewModel.voiceSessionState, .awaitingNextTurn)
        XCTAssertEqual(viewModel.assistantPrimaryActionTitle, "Resume voice session")
        XCTAssertEqual(gatewayClient.interruptCallCount, 1)
        XCTAssertGreaterThanOrEqual(playback.stopCallCount, 1)
    }

    func testStopVoicePlaybackCancelsPendingHermesRunWhenRunIDIsKnown() async {
        let relay = FakeRelayClient(replys: [
            .init(
                status: "accepted",
                replyText: "Working on it now. Stay in the app and I will keep this conversation updated.",
                fullText: nil,
                conversation: "ios-app-hermes",
                mirroredToTelegram: false,
                runID: "mobrun_cancel_me"
            )
        ])
        let voice = FakeVoiceAssistant()
        let viewModel = ChatViewModel(
            client: relay,
            voiceAssistant: voice,
            autoSendDelayNanoseconds: 0,
            delay: { _ in }
        )
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.localDevice.rawValue
        viewModel.draft = "long running"

        await viewModel.send(settings: settings)
        await viewModel.stopVoicePlayback()

        XCTAssertEqual(relay.cancelledRunIDs, ["mobrun_cancel_me"])
    }

    func testConversationVoiceCaptureUsesSessionFirstAutoSendAndPreservesDraftForTextFallback() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "Handled in session mode", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "session-first voice turn", isFinal: true)])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.autoSpeakReplies = false
        settings.speechPrimaryPath = SpeechPrimaryPath.localDevice.rawValue

        await viewModel.startVoiceSession(settings: settings)

        XCTAssertEqual(relay.sentTexts, ["session-first voice turn"])
        XCTAssertEqual(viewModel.draft, "")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.speechMode, "voice_conversation")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.transcriptSource, .localNative)
        XCTAssertNotNil(relay.sentRequests.last?.speechHandoff?.turnID)
    }

    func testCommandDraftManualSendCarriesSpeechHandoffWhenDraftIsUnedited() async {
        let relay = FakeRelayClient(replys: [
            .init(status: "completed", replyText: "command reply", fullText: nil, conversation: nil, mirroredToTelegram: nil)
        ])
        let voice = FakeVoiceAssistant(updates: [VoiceCaptureUpdate(transcript: "draft a fix plan", isFinal: true)])
        let viewModel = ChatViewModel(client: relay, voiceAssistant: voice, autoSendDelayNanoseconds: 0, delay: { _ in })
        let settings = RelaySettings()
        settings.relayBearerToken = "token"
        settings.voiceInteractionMode = VoiceInteractionMode.command.rawValue
        settings.autoSendVoiceAfterDictation = true
        settings.autoSpeakReplies = false

        viewModel.syncVoiceInteractionMode(from: settings)
        await viewModel.executeAssistantPrimaryAction(settings: settings)
        await viewModel.send(settings: settings)

        XCTAssertEqual(relay.sentTexts, ["draft a fix plan"])
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.speechMode, "voice_command")
        XCTAssertEqual(relay.sentRequests.last?.speechHandoff?.fastTranscript, "draft a fix plan")
    }

    func testRelaySettingsMigratesDirectHermesPortToMobileGatewayPort() {
        UserDefaults.standard.set("http://100.84.18.99:8642/v1/responses", forKey: "relayBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.relayBaseURL, "http://100.84.18.99:8756")
    }

    func testRelaySettingsDefaultsEmptyBaseURLToRecommendedHermesEndpoint() {
        UserDefaults.standard.set("", forKey: "relayBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.relayBaseURL, HermesEnvironment.defaultRelayBaseURL)
    }

    func testRelaySettingsUnifiedGatewaySettingsSupportNoAuthRelayMode() {
        UserDefaults.standard.set("http://100.84.18.99:8756", forKey: "relayBaseURL")
        UserDefaults.standard.set("", forKey: RelaySettings.speechGatewayBaseURLKey)
        UserDefaults.standard.set("   ", forKey: RelaySettings.speechGatewayBearerTokenKey)

        let settings = RelaySettings()
        let gatewaySettings = settings.unifiedSpeechGatewaySettings

        XCTAssertEqual(gatewaySettings.baseURL, "http://100.84.18.99:8756")
        XCTAssertEqual(gatewaySettings.bearerToken, "")
    }

    func testRelaySettingsNormalizesEndpointWithoutScheme() {
        UserDefaults.standard.set("100.84.18.99:8642/dashboard/summary", forKey: "relayBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.relayBaseURL, "http://100.84.18.99:8756")
    }

    func testRelaySettingsMigratesStaleWifiEndpointToBonjourHost() {
        UserDefaults.standard.set("http://10.0.0.15:8756", forKey: "relayBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.relayBaseURL, "http://MacBook-Pro.local:8756")
    }

    func testRelaySettingsHandlesLoopbackAppropriatelyForCurrentRuntime() {
        UserDefaults.standard.set("http://127.0.0.1:8642/v1/responses", forKey: "relayBaseURL")

        let settings = RelaySettings()

#if targetEnvironment(simulator)
        XCTAssertEqual(settings.relayBaseURL, "http://127.0.0.1:8756")
#else
        XCTAssertEqual(settings.relayBaseURL, HermesEnvironment.defaultRelayBaseURL)
#endif
    }

    func testRelaySettingsDefaultsAssistantBridgeToRelayBaseURLWhenUnset() {
        UserDefaults.standard.set("http://100.84.18.99:8756", forKey: "relayBaseURL")
        UserDefaults.standard.removeObject(forKey: "assistantBridgeBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.assistantBridgeBaseURL, "http://100.84.18.99:8756")
    }

    func testRelaySettingsMigratesLoopbackAssistantBridgeToCanonicalRelayHost() {
        UserDefaults.standard.set("http://100.84.18.99:8756", forKey: "relayBaseURL")
        UserDefaults.standard.set("http://127.0.0.1:8766", forKey: "assistantBridgeBaseURL")

        let settings = RelaySettings()

        XCTAssertEqual(settings.assistantBridgeBaseURL, "http://100.84.18.99:8756")
    }

    func testApplyEndpointUpdatesAssistantBridgeBaseURLToCanonicalRelayEndpoint() {
        let settings = RelaySettings()
        let endpoint = RelayEndpoint(
            label: "This Mac via Wi-Fi",
            url: "http://10.0.0.15:8756",
            kind: .localNetwork
        )

        settings.applyEndpoint(endpoint)

        XCTAssertEqual(settings.relayBaseURL, endpoint.url)
        XCTAssertEqual(settings.assistantBridgeBaseURL, "http://10.0.0.15:8756")
    }

    private func clearRelayDefaults() {
        let defaults = UserDefaults.standard
        RelaySettings.clearStoredSecretsForTests()
        let keys = defaults.dictionaryRepresentation().keys
        for key in keys where key.hasPrefix("HermesAssistant.chatMessages") {
            defaults.removeObject(forKey: key)
        }

        [
            "relayBaseURL",
            "assistantBridgeBaseURL",
            "relayBearerToken",
            "conversationName",
            "responseMode",
            "mirrorToTelegram",
            "autoSpeakReplies",
            "autoSendVoiceAfterDictation",
            RelaySettings.voiceInputBackendKey,
            RelaySettings.voiceInteractionModeKey,
            RelaySettings.speechPrimaryPathKey,
            RelaySettings.speechPrimaryPathUnifiedGatewayMigrationKey,
            RelaySettings.speechGatewayBaseURLKey,
            RelaySettings.speechGatewayBearerTokenKey,
            RelaySettings.speechGatewayHoldToTalkEnabledKey,
            RelaySettings.speechGatewayDebugVADKey,
        ].forEach { key in
            defaults.removeObject(forKey: key)
        }
    }

    func testRelaySettingsMigratesLegacyTokensIntoKeychainBackedStorage() {
        UserDefaults.standard.set("legacy-relay-token", forKey: "relayBearerToken")
        UserDefaults.standard.set("legacy-speech-token", forKey: RelaySettings.speechGatewayBearerTokenKey)

        let settings = RelaySettings()

        XCTAssertEqual(settings.relayBearerToken, "legacy-relay-token")
        XCTAssertEqual(settings.speechGatewayBearerToken, "legacy-speech-token")
        XCTAssertNil(UserDefaults.standard.string(forKey: "relayBearerToken"))
        XCTAssertNil(UserDefaults.standard.string(forKey: RelaySettings.speechGatewayBearerTokenKey))
    }
}

private final class FakeRelayClient: RelayServing {
    private let replyQueue: [RelayReply]
    private let statusReplyQueue: [RelayReply]
    private let dashboardSummaryResponse: HermesDashboardSummary?
    private let recentSessionsResponse: HermesRemoteSessionsResponse
    private let sessionDetailResponse: HermesRemoteSessionDetail?
    private let memoryPayloadResponse: HermesMemoryPayload
    private let jobsPayloadResponse: HermesJobsPayload
    private let sendError: Error?
    private let dashboardError: Error?
    private let memoryError: Error?
    private let jobsError: Error?
    private let failFirstSendOnly: Bool
    private var sendCount = 0
    private(set) var statusFetchCount = 0
    private(set) var runStatusFetchCount = 0
    private(set) var lastRunStatusID: String?
    private(set) var cancelledRunIDs: [String] = []
    private(set) var dashboardFetchCount = 0
    private(set) var recentSessionsFetchCount = 0
    private(set) var sessionDetailFetchCount = 0
    private(set) var lastRecentSessionsQuery: String?
    private(set) var sentTexts: [String] = []
    private(set) var sentRequests: [RelayRunRequest] = []

    init(
        replys: [RelayReply],
        statusReplies: [RelayReply] = [],
        dashboardSummary: HermesDashboardSummary? = nil,
        recentSessions: [HermesRemoteSessionSummary] = [],
        sessionDetail: HermesRemoteSessionDetail? = nil,
        memoryPayload: HermesMemoryPayload = HermesMemoryPayload(memoryEntries: [], userEntries: [], memoryCount: 0, userCount: 0),
        jobsPayload: HermesJobsPayload = HermesJobsPayload(jobs: [], jobCount: 0, activeJobCount: 0),
        sendError: Error? = nil,
        dashboardError: Error? = nil,
        memoryError: Error? = nil,
        jobsError: Error? = nil,
        failFirstSendOnly: Bool = false
    ) {
        self.replyQueue = replys
        self.statusReplyQueue = statusReplies
        self.dashboardSummaryResponse = dashboardSummary
        self.recentSessionsResponse = HermesRemoteSessionsResponse(count: recentSessions.count, sessions: recentSessions)
        self.sessionDetailResponse = sessionDetail
        self.memoryPayloadResponse = memoryPayload
        self.jobsPayloadResponse = jobsPayload
        self.sendError = sendError
        self.dashboardError = dashboardError
        self.memoryError = memoryError
        self.jobsError = jobsError
        self.failFirstSendOnly = failFirstSendOnly
    }

    func send(request: RelayRunRequest, settings: RelaySettings) async throws -> RelayReply {
        sentRequests.append(request)
        sentTexts.append(request.input)
        sendCount += 1
        if let sendError, (!failFirstSendOnly || sendCount == 1) {
            throw sendError
        }
        let index = min(sendCount - 1 - (sendError != nil && failFirstSendOnly ? 1 : 0), replyQueue.count - 1)
        return replyQueue[index]
    }

    func healthCheck(settings: RelaySettings) async throws -> RelayHealth {
        RelayHealth(status: "ok", service: "fake-mobile-gateway")
    }

    func conversationStatus(settings: RelaySettings) async throws -> RelayReply {
        statusFetchCount += 1
        let index = min(statusFetchCount - 1, max(statusReplyQueue.count - 1, 0))
        guard !statusReplyQueue.isEmpty else {
            let conversationName = await MainActor.run { settings.conversationName }
            return RelayReply(status: "pending", replyText: nil, fullText: nil, conversation: conversationName, mirroredToTelegram: false)
        }
        return statusReplyQueue[index]
    }

    func runStatus(settings: RelaySettings, runID: String) async throws -> RelayReply {
        runStatusFetchCount += 1
        lastRunStatusID = runID
        let index = min(runStatusFetchCount - 1, max(statusReplyQueue.count - 1, 0))
        guard !statusReplyQueue.isEmpty else {
            let conversationName = await MainActor.run { settings.conversationName }
            return RelayReply(status: "pending", replyText: nil, fullText: nil, conversation: conversationName, mirroredToTelegram: false, runID: runID)
        }
        return statusReplyQueue[index]
    }

    func cancelRun(settings: RelaySettings, runID: String) async throws -> RelayReply {
        cancelledRunIDs.append(runID)
        return RelayReply(
            status: "cancelled",
            replyText: "Hermes run cancelled by client.",
            fullText: nil,
            conversation: await MainActor.run { settings.conversationName },
            mirroredToTelegram: false,
            runID: runID
        )
    }

    func dashboardSummary(settings: RelaySettings) async throws -> HermesDashboardSummary {
        dashboardFetchCount += 1
        if let dashboardError {
            throw dashboardError
        }
        return dashboardSummaryResponse ?? HermesDashboardSummary(
            totalSessions: 0,
            activeSessions: 0,
            recentSessions24h: 0,
            totalMessages: 0,
            totalToolCalls: 0,
            estimatedCostUSD: 0,
            topSources: []
        )
    }

    func recentSessions(settings: RelaySettings, limit: Int, source: String?, query: String?) async throws -> HermesRemoteSessionsResponse {
        recentSessionsFetchCount += 1
        lastRecentSessionsQuery = query
        if let dashboardError {
            throw dashboardError
        }
        return recentSessionsResponse
    }

    func sessionDetail(settings: RelaySettings, sessionID: String) async throws -> HermesRemoteSessionDetail {
        sessionDetailFetchCount += 1
        if let dashboardError {
            throw dashboardError
        }
        if let sessionDetailResponse {
            return sessionDetailResponse
        }
        throw RelayError.serverError("missing session detail")
    }

    func memoryPayload(settings: RelaySettings) async throws -> HermesMemoryPayload {
        if let memoryError {
            throw memoryError
        }
        if let dashboardError {
            throw dashboardError
        }
        return memoryPayloadResponse
    }

    func jobsPayload(settings: RelaySettings) async throws -> HermesJobsPayload {
        if let jobsError {
            throw jobsError
        }
        if let dashboardError {
            throw dashboardError
        }
        return jobsPayloadResponse
    }
}

private final class FakeUnifiedSpeechGatewayClient: UnifiedSpeechGatewayServing {
    struct SentAudioChunk: Equatable {
        let audioBase64: String
        let sequence: Int
        let sampleRateHz: Int
        let isSilent: Bool
    }

    struct TTSRequest: Equatable {
        let text: String
        let turnID: String?
        let voiceProfile: String
    }

    let startSessionResult: Result<UnifiedSpeechGatewaySession, Error>
    let startEvents: [UnifiedSpeechGatewayEvent]
    let sendAudioChunkEvents: [UnifiedSpeechGatewayEvent]
    let ttsRequestEvents: [UnifiedSpeechGatewayEvent]
    private(set) var startCallCount = 0
    private(set) var stopReasons: [String] = []
    private(set) var interruptCallCount = 0
    private(set) var sentAudioChunks: [SentAudioChunk] = []
    private(set) var ttsRequests: [TTSRequest] = []
    private(set) var lastStartRequest: UnifiedSpeechGatewaySessionRequest?
    private(set) var lastStartSettings: UnifiedSpeechGatewaySettings?
    private var onEvent: (@Sendable (UnifiedSpeechGatewayEvent) -> Void)?

    init(
        startSessionResult: UnifiedSpeechGatewaySession,
        startEvents: [UnifiedSpeechGatewayEvent] = [],
        sendAudioChunkEvents: [UnifiedSpeechGatewayEvent] = [],
        ttsRequestEvents: [UnifiedSpeechGatewayEvent] = []
    ) {
        self.startSessionResult = .success(startSessionResult)
        self.startEvents = startEvents
        self.sendAudioChunkEvents = sendAudioChunkEvents
        self.ttsRequestEvents = ttsRequestEvents
    }

    init(
        startSessionError: Error,
        startEvents: [UnifiedSpeechGatewayEvent] = [],
        sendAudioChunkEvents: [UnifiedSpeechGatewayEvent] = [],
        ttsRequestEvents: [UnifiedSpeechGatewayEvent] = []
    ) {
        self.startSessionResult = .failure(startSessionError)
        self.startEvents = startEvents
        self.sendAudioChunkEvents = sendAudioChunkEvents
        self.ttsRequestEvents = ttsRequestEvents
    }

    func startSession(
        _ request: UnifiedSpeechGatewaySessionRequest,
        settings: UnifiedSpeechGatewaySettings,
        onEvent: @escaping @Sendable (UnifiedSpeechGatewayEvent) -> Void
    ) async throws -> UnifiedSpeechGatewaySession {
        startCallCount += 1
        lastStartRequest = request
        lastStartSettings = settings
        self.onEvent = onEvent
        for event in startEvents {
            onEvent(event)
        }
        return try startSessionResult.get()
    }

    func stopSession(reason: String) async {
        stopReasons.append(reason)
    }

    func interrupt() async {
        interruptCallCount += 1
    }

    func sendAudioChunk(audioBase64: String, sequence: Int, sampleRateHz: Int, isSilent: Bool) async throws {
        sentAudioChunks.append(
            SentAudioChunk(
                audioBase64: audioBase64,
                sequence: sequence,
                sampleRateHz: sampleRateHz,
                isSilent: isSilent
            )
        )
        for event in sendAudioChunkEvents {
            onEvent?(event)
        }
    }

    func requestTTS(text: String, turnID: String?, voiceProfile: String) async throws {
        ttsRequests.append(TTSRequest(text: text, turnID: turnID, voiceProfile: voiceProfile))
        for event in ttsRequestEvents {
            onEvent?(event)
        }
    }

    func emit(_ event: UnifiedSpeechGatewayEvent) {
        onEvent?(event)
    }
}

@MainActor
private final class FakeUnifiedSpeechGatewayAudioPlaybackController: UnifiedSpeechGatewayAudioPlaybackHandling {
    let autoFinishResult: VoicePlaybackResult?
    private(set) var started: [UnifiedSpeechGatewayTTSStart] = []
    private(set) var chunks: [UnifiedSpeechGatewayTTSChunk] = []
    private(set) var ended: [UnifiedSpeechGatewayTTSEnd] = []
    private(set) var stopCallCount = 0
    private var playbackObserver: VoicePlaybackObserver?

    init(autoFinishResult: VoicePlaybackResult? = nil) {
        self.autoFinishResult = autoFinishResult
    }

    func beginPlayback(_ start: UnifiedSpeechGatewayTTSStart, observer: @escaping VoicePlaybackObserver) {
        started.append(start)
        playbackObserver = observer
    }

    func consumeChunk(_ chunk: UnifiedSpeechGatewayTTSChunk) {
        chunks.append(chunk)
    }

    func finishPlayback(_ end: UnifiedSpeechGatewayTTSEnd) {
        ended.append(end)
        if let autoFinishResult {
            playbackObserver?(autoFinishResult)
            playbackObserver = nil
        }
    }

    func stopPlayback() {
        stopCallCount += 1
        playbackObserver?(.cancelled)
        playbackObserver = nil
    }
}

@MainActor
private final class FakeVoiceAssistant: VoiceAssistantHandling {
    private let updates: [VoiceCaptureUpdate]
    private let audioChunks: [VoiceAudioChunkUpdate]
    private let autoPlaybackResult: VoicePlaybackResult?
    private let startListeningError: Error?
    private let deferredError: Error?
    private(set) var spokenTexts: [String] = []
    private(set) var startListeningCallCount = 0
    private(set) var stopListeningCallCount = 0
    private(set) var stopSpeakingCallCount = 0
    private(set) var pendingPlaybackCallbacks: [VoicePlaybackObserver] = []

    init(
        updates: [VoiceCaptureUpdate] = [],
        audioChunks: [VoiceAudioChunkUpdate] = [],
        autoPlaybackResult: VoicePlaybackResult? = nil,
        startListeningError: Error? = nil,
        deferredError: Error? = nil
    ) {
        self.updates = updates
        self.audioChunks = audioChunks
        self.autoPlaybackResult = autoPlaybackResult
        self.startListeningError = startListeningError
        self.deferredError = deferredError
    }

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        startListeningCallCount += 1
        if let startListeningError {
            throw startListeningError
        }
        if startListeningCallCount == 1 {
            for chunk in audioChunks {
                audioChunkHandler?(chunk)
            }
            for update in updates {
                eventHandler(update)
            }
            if let deferredError {
                errorHandler?(deferredError)
            }
        }
    }

    func stopListening() async {
        stopListeningCallCount += 1
    }

    func speak(_ text: String) async {
        spokenTexts.append(text)
    }

    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        spokenTexts.append(text)
        if let result = autoPlaybackResult {
            playbackObserver(result)
        } else {
            pendingPlaybackCallbacks.append(playbackObserver)
        }
    }

    func stopSpeaking() async {
        stopSpeakingCallCount += 1
        for callback in pendingPlaybackCallbacks {
            callback(.cancelled)
        }
        pendingPlaybackCallbacks.removeAll()
    }
}

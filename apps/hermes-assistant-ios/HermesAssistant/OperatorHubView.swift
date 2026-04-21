import SwiftUI

struct OperatorHubView: View {
    @ObservedObject var viewModel: ChatViewModel
    @EnvironmentObject private var settings: RelaySettings
    @EnvironmentObject private var pinnedSessionStore: PinnedSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var localSessionSearchText: String = ""
    @State private var showingMemoryBrowser = false
    @State private var showingJobsBrowser = false
    @State private var isRefreshingBridgeSessions = false
    @State private var bindingBridgeSessionID: String?
    @State private var bridgeSessionsErrorText: String?

    private var snapshot: ChatViewModel.OperatorHubSnapshot {
        viewModel.operatorHubSnapshot
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Hermes operator hub")
                            .font(.headline)
                        Text("Browse phone-side sessions, inspect remote Hermes history, and jump back into previous work without making the shell feel like a dashboard.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            dashboardStat(title: "Local", value: "\(snapshot.localSessions.count)")
                            dashboardStat(title: "Pending", value: "\(snapshot.localSessions.filter(\.hasPendingReply).count)")
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("Find sessions") {
                    TextField("Search remote Hermes sessions", text: $viewModel.remoteSessionSearchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            Task { await viewModel.refreshRemoteDashboard(settings: settings) }
                        }

                    TextField("Filter phone sessions", text: $localSessionSearchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Desk Session") {
                    if let bridgeBaseURL {
                        Text("Bridge: \(bridgeBaseURL.absoluteString)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Set a valid assistant bridge URL before loading desk sessions.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    if let bridgeSessionsErrorText {
                        Text(bridgeSessionsErrorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    HStack {
                        Button {
                            Task { await refreshBridgeSessions() }
                        } label: {
                            if isRefreshingBridgeSessions {
                                Label("Refreshing…", systemImage: "arrow.clockwise")
                            } else {
                                Label("Refresh Sessions", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(isRefreshingBridgeSessions || bridgeBaseURL == nil)

                        if let pinnedSessionID = pinnedSessionStore.pinnedSessionID {
                            Text("Pinned: \(pinnedSessionID)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if pinnedSessionStore.availableSessions.isEmpty {
                        Text("No bridge sessions discovered yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pinnedSessionStore.availableSessions) { session in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.title)
                                        .font(.headline)
                                    HStack(spacing: 8) {
                                        Text(session.source)
                                        Text(session.status)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button {
                                    Task { await bindBridgeSession(sessionID: session.id) }
                                } label: {
                                    if bindingBridgeSessionID == session.id {
                                        Text("Pinning…")
                                    } else {
                                        Text(pinnedSessionStore.pinnedSessionID == session.id ? "Pinned" : "Pin")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(
                                    bridgeBaseURL == nil ||
                                    bindingBridgeSessionID != nil ||
                                    pinnedSessionStore.pinnedSessionID == session.id
                                )
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Remote Hermes") {
                    if let remoteError = snapshot.remoteErrorText {
                        Text(remoteError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if let lastUpdatedAt = snapshot.lastUpdatedAt {
                        Label {
                            Text("Last updated \(lastUpdatedAt, style: .relative)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if snapshot.isLoadingRemoteDashboard {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Refreshing Hermes dashboard…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let summary = snapshot.remoteSummary {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                dashboardStat(title: "Remote Sessions", value: "\(summary.totalSessions)")
                                dashboardStat(title: "Active", value: "\(summary.activeSessions)")
                                dashboardStat(title: "24h", value: "\(summary.recentSessions24h)")
                                dashboardStat(title: "Messages", value: "\(summary.totalMessages)")
                                dashboardStat(title: "Cost", value: summary.estimatedCostUSD.formatted(.currency(code: "USD")))
                            }
                            .padding(.vertical, 4)
                        }

                        if !summary.topSources.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    sourceFilterChip(title: "All", source: nil)
                                    ForEach(summary.topSources) { source in
                                        sourceFilterChip(title: "\(source.source) · \(source.count)", source: source.source)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    } else if !snapshot.isLoadingRemoteDashboard {
                        Text("The shell stays assistant-first. This operator hub is where remote sessions, memory, and jobs live when you want to inspect Hermes more deeply.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button {
                            Task { await viewModel.refreshRemoteDashboard(settings: settings) }
                        } label: {
                            Label("Refresh Remote Dashboard", systemImage: "arrow.clockwise")
                        }

                        if !snapshot.remoteSessionSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Clear Search") {
                                viewModel.remoteSessionSearchText = ""
                                Task { await viewModel.refreshRemoteDashboard(settings: settings) }
                            }
                        }
                    }
                }

                if let jobsPayload = snapshot.remoteJobsPayload {
                    Section("Cron Jobs") {
                        HStack(spacing: 12) {
                            dashboardStat(title: "Jobs", value: "\(jobsPayload.jobCount)")
                            dashboardStat(title: "Active", value: "\(jobsPayload.activeJobCount)")
                        }
                        ForEach(jobsPayload.jobs.prefix(5)) { job in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(job.name)
                                        .font(.headline)
                                    Spacer()
                                    Text(job.state.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(job.enabled ? .green : .secondary)
                                }
                                Text(job.scheduleDisplay.isEmpty ? "No schedule info" : job.scheduleDisplay)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if let nextRunAt = job.nextRunAt {
                                    Text("Next: \(nextRunAt)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        if !jobsPayload.jobs.isEmpty {
                            Button("Browse All Jobs") {
                                showingJobsBrowser = true
                            }
                        }
                    }
                }

                if let memoryPayload = snapshot.remoteMemoryPayload {
                    Section("Memory Snapshot") {
                        HStack(spacing: 12) {
                            dashboardStat(title: "Memory", value: "\(memoryPayload.memoryCount)")
                            dashboardStat(title: "User", value: "\(memoryPayload.userCount)")
                        }
                        if let entry = memoryPayload.memoryEntries.first {
                            memoryPreviewCard(title: "Memory", text: entry.text)
                        }
                        if let entry = memoryPayload.userEntries.first {
                            memoryPreviewCard(title: "User Profile", text: entry.text)
                        }
                        if memoryPayload.memoryCount > 0 || memoryPayload.userCount > 0 {
                            Button("Browse Memory") {
                                showingMemoryBrowser = true
                            }
                        }
                    }
                }

                if !favoriteRemoteSessions.isEmpty {
                    Section("Favorite Hermes Sessions") {
                        ForEach(favoriteRemoteSessions) { summary in
                            remoteSessionRow(summary)
                        }
                    }
                }

                Section("Recent Hermes Sessions") {
                    if nonFavoriteRemoteSessions.isEmpty {
                        Text(snapshot.remoteSessionSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No remote Hermes sessions loaded yet." : "No remote sessions matched your search.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(nonFavoriteRemoteSessions) { summary in
                            remoteSessionRow(summary)
                        }
                    }
                }

                Section("Phone Sessions") {
                    if filteredLocalSessions.isEmpty {
                        Text(localSessionSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No saved sessions yet. Start chatting and Hermes will build out your app-side dashboard history." : "No phone sessions matched your filter.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredLocalSessions) { summary in
                            Button {
                                settings.conversationName = summary.name
                                viewModel.activateConversation(summary.name)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(summary.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        if summary.hasPendingReply {
                                            Label("Pending", systemImage: "hourglass.badge.plus")
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                        }
                                        Spacer()
                                        Text(summary.lastUpdated, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(summary.previewText)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Text("\(summary.messageCount) messages")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    viewModel.deleteConversation(named: summary.name, settings: settings)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Operator Hub")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.startNewConversation(settings: settings)
                        dismiss()
                    } label: {
                        Label("New", systemImage: "square.and.pencil")
                    }
                }
            }
            .refreshable {
                await viewModel.refreshRemoteDashboard(settings: settings)
                await refreshBridgeSessions()
            }
            .task {
                await viewModel.refreshRemoteDashboard(settings: settings)
                await refreshBridgeSessions()
            }
            .sheet(item: $viewModel.selectedRemoteSession, onDismiss: {
                viewModel.clearSelectedRemoteSession()
            }) { detail in
                RemoteSessionDetailView(detail: detail)
            }
            .sheet(isPresented: $showingMemoryBrowser) {
                if let memoryPayload = snapshot.remoteMemoryPayload {
                    MemoryBrowserView(payload: memoryPayload)
                }
            }
            .sheet(isPresented: $showingJobsBrowser) {
                if let jobsPayload = snapshot.remoteJobsPayload {
                    JobsBrowserView(payload: jobsPayload)
                }
            }
        }
    }

    private var filteredLocalSessions: [ChatViewModel.ConversationSummary] {
        let query = localSessionSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return snapshot.localSessions }
        return snapshot.localSessions.filter {
            $0.name.lowercased().contains(query) || $0.previewText.lowercased().contains(query)
        }
    }

    private var favoriteRemoteSessions: [HermesRemoteSessionSummary] {
        viewModel.favoriteRemoteSessions(from: snapshot.remoteSessions)
    }

    private var nonFavoriteRemoteSessions: [HermesRemoteSessionSummary] {
        viewModel.nonFavoriteRemoteSessions(from: snapshot.remoteSessions)
    }

    private var bridgeBaseURL: URL? {
        let trimmed = settings.assistantBridgeBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed)
    }

    private func refreshBridgeSessions() async {
        guard let bridgeBaseURL else { return }
        isRefreshingBridgeSessions = true
        defer { isRefreshingBridgeSessions = false }

        do {
            try await pinnedSessionStore.refreshSessions(baseURL: bridgeBaseURL)
            bridgeSessionsErrorText = nil
        } catch {
            bridgeSessionsErrorText = error.localizedDescription
        }
    }

    private func bindBridgeSession(sessionID: String) async {
        guard let bridgeBaseURL else { return }
        bindingBridgeSessionID = sessionID
        defer { bindingBridgeSessionID = nil }

        do {
            try await pinnedSessionStore.bind(sessionID: sessionID, baseURL: bridgeBaseURL)
            bridgeSessionsErrorText = nil
        } catch {
            bridgeSessionsErrorText = error.localizedDescription
        }
    }

    private func remoteSessionRow(_ summary: HermesRemoteSessionSummary) -> some View {
        Button {
            Task {
                _ = try? await viewModel.loadRemoteSessionDetail(id: summary.id, settings: settings)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(summary.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if viewModel.isFavoriteRemoteSession(id: summary.id) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                    Spacer()
                    Text(summary.startedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Label(summary.source, systemImage: "dot.radiowaves.left.and.right")
                    Text("\(summary.messageCount) msgs")
                    Text("\(summary.toolCallCount) tools")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(summary.previewText.isEmpty ? "No preview available" : summary.previewText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .padding(.vertical, 4)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                viewModel.toggleFavoriteRemoteSession(id: summary.id)
            } label: {
                Label(viewModel.isFavoriteRemoteSession(id: summary.id) ? "Unfavorite" : "Favorite", systemImage: viewModel.isFavoriteRemoteSession(id: summary.id) ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
    }

    private func dashboardStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.headline)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func memoryPreviewCard(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .lineLimit(4)
        }
        .padding(.vertical, 4)
    }

    private func sourceFilterChip(title: String, source: String?) -> some View {
        Button {
            viewModel.selectedRemoteSourceFilter = source
            Task { await viewModel.refreshRemoteDashboard(settings: settings) }
        } label: {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(viewModel.selectedRemoteSourceFilter == source ? Color.blue.opacity(0.16) : Color.secondary.opacity(0.08))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct MemoryBrowserView: View {
    let payload: HermesMemoryPayload
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Find") {
                    TextField("Search memory", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Memory") {
                    ForEach(filteredMemoryEntries) { entry in
                        Text(entry.text)
                            .textSelection(.enabled)
                    }
                }

                Section("User Profile") {
                    ForEach(filteredUserEntries) { entry in
                        Text(entry.text)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Memory")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var filteredMemoryEntries: [HermesMemoryEntry] {
        filterEntries(payload.memoryEntries)
    }

    private var filteredUserEntries: [HermesMemoryEntry] {
        filterEntries(payload.userEntries)
    }

    private func filterEntries(_ entries: [HermesMemoryEntry]) -> [HermesMemoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.text.lowercased().contains(query) }
    }
}

private struct JobsBrowserView: View {
    let payload: HermesJobsPayload
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Find") {
                    TextField("Search jobs", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Jobs") {
                    ForEach(filteredJobs) { job in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(job.name)
                                    .font(.headline)
                                Spacer()
                                Text(job.state.capitalized)
                                    .font(.caption)
                                    .foregroundStyle(job.enabled ? .green : .secondary)
                            }
                            Text(job.scheduleDisplay)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let nextRunAt = job.nextRunAt {
                                Text("Next: \(nextRunAt)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let lastStatus = job.lastStatus {
                                Text("Last status: \(lastStatus)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Cron Jobs")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var filteredJobs: [HermesJobSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return payload.jobs }
        return payload.jobs.filter {
            $0.name.lowercased().contains(query) || $0.scheduleDisplay.lowercased().contains(query) || $0.state.lowercased().contains(query)
        }
    }
}

private struct RemoteSessionDetailView: View {
    let detail: HermesRemoteSessionDetail
    @Environment(\.dismiss) private var dismiss
    @State private var transcriptSearchText: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(detail.session.title)
                            .font(.headline)
                        HStack(spacing: 12) {
                            Label(detail.session.source, systemImage: "dot.radiowaves.left.and.right")
                            Text("\(detail.session.messageCount) messages")
                            Text("\(detail.session.toolCallCount) tools")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Find in transcript") {
                    TextField("Search this session", text: $transcriptSearchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !transcriptSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("\(filteredMessages.count) matching messages")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Transcript") {
                    ForEach(filteredMessages) { message in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(message.role.capitalized)
                                    .font(.caption.weight(.semibold))
                                if let timestamp = message.timestamp {
                                    Text(timestamp, style: .time)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let toolName = message.toolName, !toolName.isEmpty {
                                    Text(toolName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(message.content.isEmpty ? "(empty message)" : message.content)
                                .font(.body)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Remote Session")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var filteredMessages: [HermesRemoteMessage] {
        let query = transcriptSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return detail.messages }
        return detail.messages.filter {
            $0.content.lowercased().contains(query) || $0.role.lowercased().contains(query) || ($0.toolName?.lowercased().contains(query) ?? false)
        }
    }
}

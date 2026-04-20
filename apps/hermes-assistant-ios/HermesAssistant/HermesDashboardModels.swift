import Foundation

struct HermesDashboardSummary: Decodable, Equatable {
    struct SourceCount: Decodable, Equatable, Identifiable {
        let source: String
        let count: Int

        var id: String { source }
    }

    let totalSessions: Int
    let activeSessions: Int
    let recentSessions24h: Int
    let totalMessages: Int
    let totalToolCalls: Int
    let estimatedCostUSD: Double
    let topSources: [SourceCount]

    enum CodingKeys: String, CodingKey {
        case totalSessions = "total_sessions"
        case activeSessions = "active_sessions"
        case recentSessions24h = "recent_sessions_24h"
        case totalMessages = "total_messages"
        case totalToolCalls = "total_tool_calls"
        case estimatedCostUSD = "estimated_cost_usd"
        case topSources = "top_sources"
    }
}

struct HermesRemoteSessionSummary: Decodable, Equatable, Identifiable {
    let id: String
    let title: String
    let source: String
    let startedAt: Date
    let endedAt: Date?
    let messageCount: Int
    let toolCallCount: Int
    let estimatedCostUSD: Double?
    let previewText: String

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case source
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case messageCount = "message_count"
        case toolCallCount = "tool_call_count"
        case estimatedCostUSD = "estimated_cost_usd"
        case previewText = "preview_text"
    }
}

struct HermesRemoteMessage: Decodable, Equatable, Identifiable {
    let id: Int
    let role: String
    let content: String
    let timestamp: Date?
    let toolName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case content
        case timestamp
        case toolName = "tool_name"
    }
}

struct HermesRemoteSessionDetail: Decodable, Equatable, Identifiable {
    let session: HermesRemoteSessionSummary
    let messages: [HermesRemoteMessage]

    var id: String { session.id }
}

struct HermesRemoteSessionsResponse: Decodable, Equatable {
    let count: Int
    let sessions: [HermesRemoteSessionSummary]
}

struct HermesMemoryEntry: Decodable, Equatable, Identifiable {
    let id: String
    let text: String
}

struct HermesMemoryPayload: Decodable, Equatable {
    let memoryEntries: [HermesMemoryEntry]
    let userEntries: [HermesMemoryEntry]
    let memoryCount: Int
    let userCount: Int

    enum CodingKeys: String, CodingKey {
        case memoryEntries = "memory_entries"
        case userEntries = "user_entries"
        case memoryCount = "memory_count"
        case userCount = "user_count"
    }
}

struct HermesJobSummary: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let enabled: Bool
    let state: String
    let scheduleDisplay: String
    let nextRunAt: String?
    let lastRunAt: String?
    let lastStatus: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case state
        case scheduleDisplay = "schedule_display"
        case nextRunAt = "next_run_at"
        case lastRunAt = "last_run_at"
        case lastStatus = "last_status"
    }
}

struct HermesJobsPayload: Decodable, Equatable {
    let jobs: [HermesJobSummary]
    let jobCount: Int
    let activeJobCount: Int

    enum CodingKeys: String, CodingKey {
        case jobs
        case jobCount = "job_count"
        case activeJobCount = "active_job_count"
    }
}

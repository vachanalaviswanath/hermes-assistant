import Foundation

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
        case system
    }

    enum Status: String, Codable {
        case sent
        case sending
        case pending
        case failed
    }

    let id: UUID
    let role: Role
    var text: String
    let createdAt: Date
    var status: Status
    var errorDetail: String?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        createdAt: Date = Date(),
        status: Status = .sent,
        errorDetail: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.status = status
        self.errorDetail = errorDetail
    }

    static func needsDateSeparator(current: ChatMessage, previous: ChatMessage?, calendar: Calendar = .current) -> Bool {
        guard let previous else { return true }
        return !calendar.isDate(current.createdAt, inSameDayAs: previous.createdAt)
    }
}

import Foundation

public struct Session: Codable, Equatable {
  public let access: String
  public let refresh: String
  public init(access: String, refresh: String) {
    self.access = access
    self.refresh = refresh
  }
}
public struct User: Decodable, Equatable {
  public let id: String
  public let name: String
  public let email: String
}
public struct AuthEnvelope: Decodable {
  public let user: User
  public let accessToken: String
  public let refreshToken: String
}
public struct Project: Decodable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let description: String?
  public let color: String
  public let members: [ProjectMember]?
}
public struct ProjectMember: Decodable, Hashable {
  public let userId: String
  public let role: String
  public let name: String
}
extension Project {
  public func canEdit(userID: String?) -> Bool {
    guard let userID else { return false }
    return members?.contains { $0.userId == userID && ($0.role == "admin" || $0.role == "member") }
      ?? false
  }
}
public struct Status: Decodable, Identifiable {
  public let id: String
  public let name: String
  public let color: String
  public let position: Double
  public let isDone: Bool
  enum CodingKeys: String, CodingKey { case id, name, color, position, isDone }
  public init(id: String, name: String, color: String, position: Double, isDone: Bool) {
    self.id = id
    self.name = name
    self.color = color
    self.position = position
    self.isDone = isDone
  }
}
public struct TaskPerson: Decodable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let avatarUrl: String?
}
public struct TaskAttachment: Decodable, Identifiable, Hashable {
  public let id: String
  public let filename: String
  public let contentType: String
  public let sizeBytes: Int
  public let isImage: Bool
  public let url: String
  public let previewUrl: String?
  public let createdAt: String
}
public struct TaskStatusDetails: Decodable {
  public let id: String
  public let name: String
  public let isDone: Bool
}
public struct InboxEntry: Decodable, Identifiable {
  public let id: String
  public let title: String
  public let body: String?
  public let projectId: String?
  public let projectName: String?
  public let taskId: String?
  public let createdAt: String
  public var isRead: Bool
}
public struct InboxPage: Decodable {
  public let items: [InboxEntry]
  public let total: Int
  public let unread: Int
}

public enum TaktDate {
  public static func parse(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: raw) { return date }
    formatter.formatOptions.insert(.withFractionalSeconds)
    return formatter.date(from: raw)
  }

  public static func encode(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
  }
}

public struct TaskRecord: Decodable, Identifiable {
  public let projectId: String?
  public let dueDate: String?
  public let id: String
  public let title: String
  public let description: String?
  public let statusId: String
  public let priority: String
  public let position: Double
  public let updatedAt: String
  public let resultText: String?
  public let status: TaskStatusDetails?
  public let assignees: [TaskPerson]?
  public let attachments: [TaskAttachment]?
  public let resultAttachments: [TaskAttachment]?
  enum CodingKeys: String, CodingKey {
    case id, title, description, priority, position, statusId, updatedAt, resultText, status,
      assignees, attachments, resultAttachments, projectId, dueDate
  }
  public init(
    id: String, title: String, description: String?, statusId: String, priority: String,
    position: Double, updatedAt: String, resultText: String?, status: TaskStatusDetails? = nil,
    assignees: [TaskPerson]? = nil, attachments: [TaskAttachment]? = nil,
    resultAttachments: [TaskAttachment]? = nil, projectId: String? = nil, dueDate: String? = nil
  ) {
    self.projectId = projectId
    self.dueDate = dueDate
    self.id = id
    self.title = title
    self.description = description
    self.statusId = statusId
    self.priority = priority
    self.position = position
    self.updatedAt = updatedAt
    self.resultText = resultText
    self.status = status
    self.assignees = assignees
    self.attachments = attachments
    self.resultAttachments = resultAttachments
  }
}
public struct Page<T: Decodable>: Decodable {
  public let items: [T]
  public let total: Int
  public let page: Int
  public let pageSize: Int
  enum CodingKeys: String, CodingKey { case items, total, page, pageSize }
  public init(items: [T], total: Int, page: Int, pageSize: Int) {
    self.items = items
    self.total = total
    self.page = page
    self.pageSize = pageSize
  }
}
public struct ItemsEnvelope<T: Decodable>: Decodable { public let items: [T] }
public struct ProjectEnvelope: Decodable {
  public let project: Project
  public let statuses: [Status]?
}

public struct Checkin: Decodable, Identifiable {
  public let id: String
  public let status: String
  public let project: CheckinProject?
  public let items: [CheckinItem]
}
public struct CheckinProject: Decodable {
  public let id: String
  public let name: String
}
public struct CheckinItem: Decodable, Identifiable {
  public var id: String { taskId }
  public let taskId: String
  public let title: String
  public let priority: String
  public let dueDate: String?
  public let status: CheckinStatus?
  public let answer: String?
  public let reason: String?
}
public struct CheckinStatus: Decodable {
  public let id: String
  public let name: String
  public let isDone: Bool
}
public struct CheckinCurrent: Decodable {
  public let checkins: [Checkin]
  public let pending: Int
  public let startableProjectIds: [String]
}
public struct CheckinEnvelope: Decodable { public let checkin: Checkin }

public struct DigestEnvelope: Decodable { public let digest: Digest }
public struct Digest: Decodable {
  public let project: DigestProject
  public let period: DigestPeriodInfo
  public let summary: DigestSummary
  public let done: [DigestTask]
  public let stuck: [DigestTask]
  public let overdue: [DigestTask]
  public let dueSoon: [DigestTask]
  public let bottleneck: DigestBottleneck?
  public let rhythm: DigestRhythm
  public let viewer: DigestViewer
}
public struct DigestProject: Decodable {
  public let id: String
  public let name: String
}
public struct DigestPeriodInfo: Decodable {
  public let kind: String
  public let start: String
  public let end: String
}
public struct DigestSummary: Decodable {
  public let done: Int
  public let stuck: Int
  public let overdue: Int
  public let dueSoon: Int
  public let participation: Int?
}
public struct DigestTask: Decodable, Identifiable {
  public var id: String { taskId }
  public let taskId: String
  public let title: String
  public let priority: String
  public let status: String?
  public let assignees: [String]
  public let dueDate: String?
  public let reason: String?
}
public struct DigestBottleneck: Decodable {
  public let name: String
  public let avgHours: Double
}
public struct DigestRhythm: Decodable {
  public let enabled: Bool
  public let total: Int
  public let answered: Int
}
public struct DigestViewer: Decodable {
  public let isAdmin: Bool
  public let subscribed: Bool
}

extension JSONDecoder {
  public static var takt: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
  }
}

extension TaskRecord {
  public func editFields(title: String, description: String, statusID: String?) -> [String: String]
  {
    var fields = ["expected_updated_at": updatedAt]
    if title != self.title { fields["title"] = title }
    if description != (self.description ?? "") { fields["description"] = description }
    if let statusID, statusID != self.statusId { fields["status_id"] = statusID }
    return fields
  }
}

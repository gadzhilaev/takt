import Foundation

public struct TaskPerson: Codable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let avatarUrl: String?
}
public struct TaskAttachment: Codable, Identifiable, Hashable {
  public let id: String
  public let filename: String
  public let contentType: String
  public let sizeBytes: Int
  public let isImage: Bool
  public let url: String
  public let previewUrl: String?
  public let createdAt: String
}
public struct TaskStatusDetails: Codable {
  public let id: String
  public let name: String
  public let isDone: Bool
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

public struct TaskRecord: Codable, Identifiable {
  public let blockedAt: String?
  public let blockedReason: String?
  public let statusEnteredAt: String?
  public let authorId: String?
  public let author: TaskPerson?
  public let projectId: String?
  public let dueDate: String?
  public let createdAt: String?
  public let closedAt: String?
  public let id: String
  public let title: String
  public let description: String?
  public internal(set) var statusId: String
  public let priority: String
  public internal(set) var position: Double
  public let updatedAt: String
  public let resultText: String?
  public let status: TaskStatusDetails?
  public let assignees: [TaskPerson]?
  public let attachments: [TaskAttachment]?
  public let resultAttachments: [TaskAttachment]?
  enum CodingKeys: String, CodingKey {
    case blockedAt, blockedReason, statusEnteredAt, id, authorId, author, title, description,
      priority, position, statusId, updatedAt,
      resultText, status,
      assignees, attachments, resultAttachments, projectId, dueDate, createdAt, closedAt
  }
  public init(
    id: String, title: String, description: String?, statusId: String, priority: String,
    position: Double, updatedAt: String, resultText: String?, status: TaskStatusDetails? = nil,
    assignees: [TaskPerson]? = nil, attachments: [TaskAttachment]? = nil,
    resultAttachments: [TaskAttachment]? = nil, projectId: String? = nil, dueDate: String? = nil
  ) {
    blockedAt = nil
    blockedReason = nil
    statusEnteredAt = nil
    authorId = nil
    author = nil
    self.projectId = projectId
    self.dueDate = dueDate
    self.createdAt = nil
    self.closedAt = nil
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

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
public struct TaskRecord: Decodable, Identifiable {
  public let id: String
  public let title: String
  public let description: String?
  public let statusId: String
  public let priority: String
  public let position: Double
  public let updatedAt: String
  public let resultText: String?
  enum CodingKeys: String, CodingKey {
    case id, title, description, priority, position, statusId, updatedAt, resultText
  }
  public init(
    id: String, title: String, description: String?, statusId: String, priority: String,
    position: Double, updatedAt: String, resultText: String?
  ) {
    self.id = id
    self.title = title
    self.description = description
    self.statusId = statusId
    self.priority = priority
    self.position = position
    self.updatedAt = updatedAt
    self.resultText = resultText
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

import Foundation

public struct Project: Decodable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let description: String?
  public let color: String
  public let members: [ProjectMember]?
  public let isArchived: Bool?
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

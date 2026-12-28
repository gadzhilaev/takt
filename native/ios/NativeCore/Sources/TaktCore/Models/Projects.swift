import Foundation

public struct Project: Codable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let description: String?
  public let color: String
  public let members: [ProjectMember]?
  public let isArchived: Bool?
  public internal(set) var isDefault: Bool? = nil
}
public struct ProjectMember: Codable, Hashable {
  public let userId: String
  public let role: String
  public let name: String
  public internal(set) var avatarUrl: String? = nil
}
extension Project {
  /// An older snapshot must not re-enable editing after a confirmed role change.
  public func respectingAccess(in directory: Project, userID: String) -> Project {
    guard id == directory.id, canEdit(userID: userID), !directory.canEdit(userID: userID)
    else { return self }
    return directory
  }

  public func canEdit(userID: String?) -> Bool {
    guard let userID else { return false }
    return members?.contains { $0.userId == userID && ($0.role == "admin" || $0.role == "member") }
      ?? false
  }
}
public struct Status: Codable, Identifiable {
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

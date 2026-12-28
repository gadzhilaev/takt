import Foundation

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

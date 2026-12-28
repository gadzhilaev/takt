import Foundation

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

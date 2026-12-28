import Foundation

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

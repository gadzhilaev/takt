import Foundation

public enum MemberRole: String, CaseIterable {
  case admin, member, viewer
  public var title: String {
    switch self {
    case .admin: "Администратор"
    case .member: "Участник"
    case .viewer: "Наблюдатель"
    }
  }
}

public struct MemberActions: Equatable {
  public let mayRemove: Bool
  public let mayChangeRole: Bool

  public init(_ person: ProjectMember, in project: Project, by actor: String?) {
    guard let actor, actor != person.userId, let team = project.members,
      team.contains(person), let role = team.first(where: { $0.userId == actor })?.role,
      MemberRole(rawValue: person.role) != nil
    else {
      mayRemove = false
      mayChangeRole = false
      return
    }
    mayChangeRole = role == "admin"
    mayRemove = role == "admin" || (role == "member" && person.role != "admin")
  }
}

public struct TeamLeaveRequest: Identifiable, Decodable {
  public let id: String
  public let projectId: String
  public let userId: String
  public let userName: String
  public let status: String
}

extension ProjectMember {
  public var initial: String {
    guard let letter = name.trimmingCharacters(in: .whitespacesAndNewlines).first else {
      return "?"
    }
    return String(letter).uppercased()
  }

  /// Avatar endpoints are public, but a response may never choose a new origin.
  public func imageURL(relativeTo base: URL) -> URL? {
    guard UUID(uuidString: userId) != nil, avatarUrl == "/api/v1/files/avatars/" + userId else {
      return nil
    }
    return base.appendingPathComponent("api/v1/files/avatars/" + userId)
  }
}

import Foundation

public struct ProjectAccess: Equatable {
  public let administrator: Bool
  public let canLeave: Bool
  public let canDelete: Bool

  public init(_ project: Project, userID: String?) {
    let ownRole = project.members?.first { $0.userId == userID }?.role
    administrator = ownRole == "admin"
    canLeave = ownRole == "member" || ownRole == "viewer"
    // Older snapshots do not distinguish the protected default workspace.
    canDelete = administrator && project.isDefault == false
  }

  public static func validatedName(_ value: String) -> String? {
    let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return (1...200).contains(title.unicodeScalars.count) ? title : nil
  }
}

extension ProjectMember {
  public var roleTitle: String {
    switch role {
    case "admin": "Администратор"
    case "member": "Участник"
    case "viewer": "Наблюдатель"
    default: "Роль не определена"
    }
  }
}

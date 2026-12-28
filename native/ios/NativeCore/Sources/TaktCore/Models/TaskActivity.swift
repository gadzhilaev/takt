import Foundation

public struct TaskActivity: Decodable, Identifiable {
  public let id: String
  public let action: String
  public let user: TaskPerson

  public var belongsInHistory: Bool {
    ["moved", "status_changed", "checkin"].contains(action.lowercased()) || field == "status_id"
  }

  public let createdAt: String
  public let summary: String
  public let field: String?
  public let oldLabel: String?
  public let newLabel: String?

  public var title: String {
    let line = summary.trimmingCharacters(in: .whitespacesAndNewlines)
    if !line.isEmpty { return line }
    if field == "status_id", let oldLabel, let newLabel {
      return "Перенос: \(oldLabel) → \(newLabel)"
    }
    return "Изменение задачи"
  }
}

extension TaskRecord {
  public func canDelete(userID: String, in project: Project) -> Bool {
    !userID.isEmpty && projectId == project.id && authorId == userID
      && project.canEdit(userID: userID)
  }
}

public enum TaskActionError {
  public static func message(_ error: Error) -> String {
    if let error = error as? APIError { return error.localizedDescription }
    if let network = error as? URLError, network.code == .timedOut {
      return "Сервер долго не отвечает. Повторите попытку."
    }
    if error is URLError { return "Проверьте подключение к интернету и повторите попытку." }
    return "Не удалось получить ответ сервера. Повторите попытку."
  }
  public static func missing(_ error: Error) -> Bool {
    if case APIError.http(404, _, _) = error { return true }
    return false
  }
}

import Foundation

private struct ProjectResult: Decodable { let ok: Bool }

extension TaktAPI {
  public func renameProject(_ project: Project, as userID: String, to name: String) async throws
    -> Project
  {
    guard ProjectAccess(project, userID: userID).administrator else {
      throw APIError.server("Переименовать проект может только администратор.")
    }
    guard let title = ProjectAccess.validatedName(name) else {
      throw APIError.server("Введите название от 1 до 200 символов.")
    }
    if title == project.name { return project }
    var req = request("/api/v1/projects/\(project.id)", method: "PATCH")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["name": title])
    let response = try await authorizedRequest(req, as: ProjectEnvelope.self)
    guard response.project.id == project.id, response.project.name == title else {
      throw APIError.server("Не удалось подтвердить новое название проекта.")
    }
    return response.project
  }

  public func leaveProject(_ project: Project, as userID: String) async throws {
    guard ProjectAccess(project, userID: userID).canLeave else {
      throw APIError.server("Недостаточно прав для выхода из проекта.")
    }
    let req = request("/api/v1/projects/\(project.id)/leave", method: "POST")
    let response = try await authorizedRequest(req, as: ProjectResult.self)
    guard response.ok else { throw APIError.server("Не удалось выйти из проекта.") }
  }

  public func deleteProject(_ project: Project, as userID: String) async throws {
    guard ProjectAccess(project, userID: userID).canDelete else {
      throw APIError.server("Этот проект нельзя удалить.")
    }
    let req = request("/api/v1/projects/\(project.id)", method: "DELETE")
    let response = try await authorizedRequest(req, as: ProjectResult.self)
    guard response.ok else { throw APIError.server("Не удалось удалить проект.") }
  }
}

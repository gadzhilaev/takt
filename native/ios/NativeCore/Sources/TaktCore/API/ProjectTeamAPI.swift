import Foundation

private struct LeaveEnvelope: Decodable { let request: TeamLeaveRequest }
private struct ActionResult: Decodable { let ok: Bool }

extension TaktAPI {
  public func changeRole(
    _ role: MemberRole, for member: ProjectMember, in project: Project, as owner: String
  ) async throws -> Project {
    guard MemberActions(member, in: project, by: owner).mayChangeRole else {
      throw APIError.server("Нет прав на изменение роли.")
    }
    if member.role == role.rawValue { return project }
    var req = request("/api/v1/projects/\(project.id)/members/\(member.userId)", method: "PATCH")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "role": role.rawValue, "expected_role": member.role,
    ])
    let result = try await authorizedRequest(req, as: ProjectEnvelope.self).project
    guard result.id == project.id,
      result.members?.first(where: { $0.userId == member.userId })?.role == role.rawValue
    else {
      throw APIError.server("Изменение роли не подтверждено. Обновите список.")
    }
    return result
  }

  public func removeMember(_ member: ProjectMember, from project: Project, as owner: String)
    async throws -> Project
  {
    guard MemberActions(member, in: project, by: owner).mayRemove else {
      throw APIError.server("Нет прав на удаление участника.")
    }
    let req = request("/api/v1/projects/\(project.id)/members/\(member.userId)", method: "DELETE")
    let result = try await authorizedRequest(req, as: ProjectEnvelope.self).project
    guard result.id == project.id,
      result.members?.contains(where: { $0.userId == member.userId }) == false
    else {
      throw APIError.server("Удаление участника не подтверждено.")
    }
    return result
  }

  public func leaveRequests(in project: Project, as owner: String) async throws
    -> [TeamLeaveRequest]
  {
    guard ProjectAccess(project, userID: owner).administrator else {
      throw APIError.server("Запросы на выход видит администратор проекта.")
    }
    let result = try await authorized(
      "/api/v1/projects/\(project.id)/leave-requests", as: ItemsEnvelope<TeamLeaveRequest>.self)
    return result.items.filter { $0.projectId == project.id && $0.status == "pending" }
  }
  public func requestLeave(_ project: Project, as owner: String) async throws -> TeamLeaveRequest {
    guard ProjectAccess(project, userID: owner).canLeave else {
      throw APIError.server("Этот проект нельзя покинуть.")
    }
    let req = request("/api/v1/projects/\(project.id)/leave-requests", method: "POST")
    let entry = try await authorizedRequest(req, as: LeaveEnvelope.self).request
    guard entry.projectId == project.id, entry.userId == owner else {
      throw APIError.server("Не удалось подтвердить запрос на выход.")
    }
    return entry
  }
  public func resolveLeave(
    _ entry: TeamLeaveRequest, in project: Project, as owner: String, approve: Bool
  ) async throws {
    guard ProjectAccess(project, userID: owner).administrator, entry.projectId == project.id else {
      throw APIError.server("Нет прав на решение по запросу.")
    }
    let action = approve ? "approve" : "reject"
    let req = request(
      "/api/v1/projects/\(project.id)/leave-requests/\(entry.id)/\(action)", method: "POST")
    let result = try await authorizedRequest(req, as: ActionResult.self)
    guard result.ok else { throw APIError.server("Не удалось обработать запрос.") }
  }

  public func searchParticipants(_ text: String, excluding project: Project) async throws -> [User]
  {
    let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard query.count >= 2 else { return [] }
    var parts = URLComponents()
    parts.queryItems = [
      URLQueryItem(name: "q", value: query),
      URLQueryItem(name: "exclude_project_id", value: project.id),
    ]
    guard let encoded = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") else {
      return []
    }
    return try await authorized("/api/v1/users?" + encoded, as: ItemsEnvelope<User>.self).items
  }
}

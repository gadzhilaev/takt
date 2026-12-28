import Foundation

private struct InvitationResponse: Decodable { let invite: ProjectInvitation }
private struct JoinResponse: Decodable {
  let ok: Bool
  let projectId: String?
}

extension TaktAPI {
  public func invite(to project: Project, as userID: String, email: String? = nil) async throws
    -> ProjectInvitation
  {
    guard ProjectAccess(project, userID: userID).administrator else {
      throw APIError.server("Приглашать участников может только администратор.")
    }
    var body = [String: String]()
    if let email {
      guard let valid = ProjectInvitation.validatedEmail(email) else {
        throw APIError.server("Проверьте адрес электронной почты.")
      }
      body["email"] = valid
    }
    var req = request("/api/v1/projects/\(project.id)/invites", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let item = try await authorizedRequest(req, as: InvitationResponse.self).invite
    guard item.projectId == project.id, item.status == "pending",
      email == nil ? item.email == nil && item.link != nil : item.email != nil
    else { throw APIError.server("Не удалось подтвердить создание приглашения.") }
    return item
  }

  public func invitePreview(_ link: ProjectInviteLink) async throws -> ProjectInvitePreview {
    try await decode(request("/api/v1/invites/token/\(link.token)", method: "GET"))
  }

  public func incomingInvitations() async throws -> [ProjectInvitation] {
    try await authorized("/api/v1/invites/mine", as: ItemsEnvelope<ProjectInvitation>.self).items
  }

  private func join(_ path: String, projectID: String) async throws -> String {
    let result = try await authorizedRequest(request(path, method: "POST"), as: JoinResponse.self)
    guard result.ok, let id = result.projectId, id == projectID else {
      throw APIError.server("Не удалось подтвердить вступление в проект.")
    }
    return id
  }
  public func accept(_ link: ProjectInviteLink, projectID: String) async throws -> String {
    try await join("/api/v1/invites/token/\(link.token)/accept", projectID: projectID)
  }
  public func accept(_ item: ProjectInvitation) async throws -> String {
    try await join("/api/v1/invites/\(item.id)/accept", projectID: item.projectId)
  }
  public func decline(_ item: ProjectInvitation) async throws {
    let req = request("/api/v1/invites/\(item.id)/decline", method: "POST")
    let result = try await authorizedRequest(req, as: JoinResponse.self)
    guard result.ok else { throw APIError.server("Не удалось отклонить приглашение.") }
  }
}

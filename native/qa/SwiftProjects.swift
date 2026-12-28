import Foundation
import TaktCore

func checkProjectChanges(api: TaktAPI, user: String) async throws {
  let project = try await api.createProject(name: "Практика", description: "")
  try verify(ProjectAccess(project, userID: user).canDelete)
  let newName = String(repeating: "🏔", count: 200)
  let updated = try await api.renameProject(project, as: user, to: " \(newName) ")
  let projects = try await api.projects()
  try verify(projects.first { $0.id == updated.id }?.name == newName)
  try await api.deleteProject(updated, as: user)
  let after = try await api.projects()
  try verify(!after.contains { $0.id == project.id })
}

func checkInvitationFlow(api: TaktAPI, owner: String, password: String) async throws {
  let guest = TaktAPI(baseURL: await api.baseURL, vault: MemoryVault())
  let (account, _) = try await guest.login(email: "qa-colleague@example.com", password: password)
  let project = try await api.createProject(name: "Выездная практика", description: "")
  let candidates = try await api.searchParticipants("qa-colleague", excluding: project)
  try verify(candidates.contains { $0.id == account.id })
  let invitation = try await api.invite(to: project, as: owner)
  guard let link = invitation.link else { throw QA.mismatch }
  let preview = try await guest.invitePreview(link)
  try verify(preview.projectId == project.id && preview.projectName == project.name)
  let before = try await guest.projects()
  try verify(!before.contains { $0.id == project.id })
  let id = try await guest.accept(link, projectID: preview.projectId)
  let joined = try await guest.boardSnapshot(projectID: id)
  try verify(
    joined.project.members?.contains { $0.userId == account.id && $0.role == "member" } == true)
  try await guest.leaveProject(joined.project, as: account.id)
  let after = try await guest.projects()
  try verify(!after.contains { $0.id == project.id })
  let addressed = try await api.invite(to: project, as: owner, email: "qa-colleague@example.com")
  let pending = try await guest.incomingInvitations()
  guard let next = pending.first(where: { $0.id == addressed.id }) else { throw QA.mismatch }
  try await guest.decline(next)
  let declined = try await guest.incomingInvitations()
  try verify(!declined.contains { $0.id == next.id })
  let another = try await api.invite(to: project, as: owner, email: "qa-colleague@example.com")
  let accepted = try await guest.accept(another)
  try verify(accepted == project.id)
  try await checkTeam(api: api, guest: guest, id: id, owner: owner, recipient: account.id)
  try await api.deleteProject(project, as: owner)
  await guest.logout()
}

func checkTeam(api: TaktAPI, guest: TaktAPI, id: String, owner: String, recipient: String)
  async throws
{
  let project = try await api.boardSnapshot(projectID: id).project
  guard let member = project.members?.first(where: { $0.userId == recipient }) else {
    throw QA.mismatch
  }
  let viewed = try await api.changeRole(.viewer, for: member, in: project, as: owner)
  guard let viewer = viewed.members?.first(where: { $0.userId == recipient }) else {
    throw QA.mismatch
  }
  try verify(viewer.role == "viewer")
  do {
    _ = try await api.changeRole(.admin, for: member, in: project, as: owner)
    throw QA.mismatch
  } catch APIError.http(let status, _, _) { try verify(status == 409) }
  let restored = try await api.changeRole(.member, for: viewer, in: viewed, as: owner)
  let request = try await guest.requestLeave(restored, as: recipient)
  let pending = try await api.leaveRequests(in: restored, as: owner)
  try verify(pending.contains { $0.id == request.id })
  try await api.resolveLeave(request, in: restored, as: owner, approve: false)
  let second = try await guest.requestLeave(restored, as: recipient)
  try await api.resolveLeave(second, in: restored, as: owner, approve: true)
  let remaining = try await guest.projects()
  try verify(!remaining.contains { $0.id == id })
  let invitation = try await api.invite(to: restored, as: owner)
  guard let link = invitation.link else { throw QA.mismatch }
  _ = try await guest.accept(link, projectID: id)
  let current = try await api.boardSnapshot(projectID: id).project
  guard let person = current.members?.first(where: { $0.userId == recipient }) else {
    throw QA.mismatch
  }
  let removed = try await api.removeMember(person, from: current, as: owner)
  try verify(removed.members?.count == 1)
}

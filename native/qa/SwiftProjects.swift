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
  try await api.deleteProject(project, as: owner)
  await guest.logout()
}

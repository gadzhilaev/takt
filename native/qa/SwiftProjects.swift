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

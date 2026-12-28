import Foundation
import TaktCore

@MainActor final class InvitationStore: ObservableObject {
  @Published private(set) var busy = false
  @Published private(set) var failure: String?
  @Published private(set) var preview: ProjectInvitePreview?
  @Published private(set) var created: ProjectInvitation?
  @Published private(set) var pending: [ProjectInvitation] = []
  @Published private(set) var joinedID: String?

  func perform(_ operation: () async throws -> Void) async {
    guard !busy else { return }
    busy = true
    failure = nil
    defer { busy = false }
    do { try await operation() } catch is CancellationError { return } catch {
      if !Task.isCancelled { failure = error.localizedDescription }
    }
  }

  func load(_ link: ProjectInviteLink, api: TaktAPI) async {
    await perform { preview = try await api.invitePreview(link) }
  }
  func refresh(_ api: TaktAPI) async {
    await perform { pending = try await api.incomingInvitations() }
  }
  func decline(_ item: ProjectInvitation, api: TaktAPI) async {
    await perform {
      try await api.decline(item)
      pending.removeAll { $0.id == item.id }
    }
  }
  func send(_ project: Project, email: String?, model: AppStore) async {
    guard let owner = model.user?.id, created == nil else { return }
    await perform {
      let result = try await model.api.invite(to: project, as: owner, email: email)
      guard owner == model.user?.id else { return }
      created = result
    }
  }

  func join(model: AppStore, action: () async throws -> String) async {
    guard let owner = model.user?.id else { return }
    await perform {
      // If membership was committed before a failed refresh, only retry the read.
      if joinedID == nil { joinedID = try await action() }
      guard owner == model.user?.id, let joinedID else { return }
      await model.loadProjects()
      guard owner == model.user?.id else { return }
      guard let project = model.projects.first(where: { $0.id == joinedID }) else {
        throw APIError.server("Вы вступили в проект. Обновите список, чтобы открыть доску.")
      }
      model.showJoinedProject(project)
    }
  }
}

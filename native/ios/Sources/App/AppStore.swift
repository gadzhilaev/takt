import SwiftUI
import TaktCore

@MainActor final class AppStore: ObservableObject {
  @Published var user: User? {
    didSet {
      guard oldValue?.id != user?.id else { return }
      listRevision += 1
      projects = []
      loadingProjects = false
      projectsUnavailable = false
      restoreUnavailable = false
    }
  }
  @Published var projects: [Project] = []
  @Published var error: String?
  @Published var loading = false
  @Published var restoring = true
  @Published var oauthProviders: [OAuthProvider] = []
  @Published var passwordEnabled = true
  @Published var methodsUnavailable = false
  @Published var refreshingMethods = false
  @Published var restoreUnavailable = false
  @Published private(set) var projectsUnavailable = false
  let api: TaktAPI
  let drafts: TaskDraftStore

  init(api: TaktAPI = TaktAPI(), drafts: TaskDraftStore = TaskDraftStore()) {
    self.api = api
    self.drafts = drafts
  }

  func refreshLoginMethods() async {
    guard !refreshingMethods else { return }
    refreshingMethods = true
    defer { refreshingMethods = false }
    do {
      let methods = try await api.oauthProviders()
      guard !Task.isCancelled, user == nil else { return }
      passwordEnabled = methods.emailPassword
      oauthProviders = methods.availableProviders
      methodsUnavailable = false
    } catch {
      if !Task.isCancelled && user == nil { methodsUnavailable = true }
    }
  }
  func restore() async {
    guard !loading, user == nil else { return }
    restoring = true
    restoreUnavailable = false
    defer { restoring = false }
    await api.setExpirationHandler { [weak self] in
      self?.user = nil
      self?.error = "Сессия истекла. Войдите снова."
    }
    do {
      if let (u, _) = try await api.restore(), !Task.isCancelled {
        user = u
        await loadProjects()
      }
    } catch APIError.staleSession {
      return
    } catch APIError.http(status: 401, code: _, message: _) {
      error = "Сессия истекла. Войдите снова."
    } catch {
      if !Task.isCancelled && user == nil { restoreUnavailable = true }
    }
  }
  func login(email: String, password: String) async {
    loading = true
    defer { loading = false }
    do {
      user = try await api.login(email: email, password: password).0
      await loadProjects()
    } catch { self.error = error.localizedDescription }
  }
  private var listRevision = 0
  @Published private(set) var loadingProjects = false
  func loadProjects() async {
    guard let owner = user?.id else { return }
    listRevision += 1
    let revision = listRevision
    loadingProjects = true
    defer { if listRevision == revision { loadingProjects = false } }
    do {
      let result = try await api.projects(includeArchived: true)
      guard revision == listRevision, user?.id == owner, !Task.isCancelled else { return }
      projectsUnavailable = false
      projects = result.filter { $0.isArchived != true }
      do {
        try await drafts.reconcile(owner: owner, memberships: result)
      } catch {
        if revision == listRevision, user?.id == owner {
          self.error = "Не удалось удалить черновики недоступных проектов."
        }
      }
    } catch {
      guard revision == listRevision, user?.id == owner, !Task.isCancelled else { return }
      projectsUnavailable = true
    }
  }
  func logout() async {
    await api.logout {
      let owner = self.user?.id
      self.user = nil
      self.error = nil
      if let owner {
        do { try await self.drafts.clear(owner: owner) } catch {
          self.error = "Не удалось удалить локальные черновики с устройства."
        }
      }
    }
  }
  func acceptOAuth(_ result: (User, Session)) async {
    user = result.0
    await loadProjects()
  }
}

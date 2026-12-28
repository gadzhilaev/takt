import SwiftUI
import TaktCore

@MainActor final class AppStore: ObservableObject {
  @Published var user: User? {
    didSet {
      guard oldValue?.id != user?.id else { return }
      listRevision += 1
      projects = []
      projectsDate = nil
      reopen = nil
      offline = false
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
  @Published var reopen: Project?
  @Published var invitation: ProjectInviteLink?
  @Published private(set) var projectNavigation = UUID()
  func handleInvitation(_ url: URL) {
    guard let link = ProjectInviteLink(url: url), link != invitation else { return }
    invitation = link
  }
  func showJoinedProject(_ project: Project) {
    invitation = nil
    projectNavigation = UUID()
    reopen = project
  }
  @Published var projectsDate: Date?
  @Published var offline = false
  let cache = WorkspaceCache()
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
      guard let self else { return }
      self.user = nil
      Task { await self.cache.clear() }
      self.error = "Сессия истекла. Войдите снова."
    }
    do {
      #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if env["TAKT_UI_BOARD"] == "1", env["TAKT_UI_TEST"] == "1",
          let base = URL(string: env["TAKT_API_BASE"] ?? ""), base.host == "127.0.0.1",
          let port = base.port, await api.baseURL == base
        {
          if let raw = env["TAKT_UI_INVITE"], let url = URL(string: raw) { handleInvitation(url) }
          let path = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("qa-board-\(port)")
          let password = try String(contentsOf: path, encoding: .utf8)
          try FileManager.default.removeItem(at: path)
          let (account, _) = try await api.login(email: "qa-native@example.com", password: password)
          await acceptLogin(account)
          return
        }
      #endif
      if let cached = await api.cachedUser(), !Task.isCancelled {
        await acceptLogin(cached, resume: true)
      } else if let (u, _) = try await api.restore(), !Task.isCancelled {
        await acceptLogin(u, resume: true)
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
      let account = try await api.login(email: email, password: password).0
      await acceptLogin(account)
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
      offline = false
      projectsDate = Date()
      if let reopen, !projects.contains(where: { $0.id == reopen.id }) { self.reopen = nil }
      await cache.reconcile(projects, owner: owner)
      guard revision == listRevision, self.user?.id == owner else { return }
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
      offline = error is URLError
    }
  }
  func applyProjectChange(id: String, replacement: Project?, owner: String) async {
    guard user?.id == owner else { return }
    listRevision += 1
    let revision = listRevision
    loadingProjects = false
    if let replacement {
      if let index = projects.firstIndex(where: { $0.id == id }) {
        projects[index] = replacement
      }
    } else {
      projects.removeAll { $0.id == id }
    }
    if reopen?.id == id { reopen = replacement }
    await cache.reconcile(projects, owner: owner)
    if replacement == nil {
      await cache.removeProject(id, owner: owner)
      do {
        try await drafts.clear(owner: owner, project: id)
      } catch {
        if user?.id == owner { self.error = "Не удалось удалить черновики проекта с устройства." }
      }
    }
    guard revision == listRevision, user?.id == owner else { return }
    await loadProjects()
  }
  func logout() async {
    await api.logout {
      let owner = self.user?.id
      self.user = nil
      self.invitation = nil
      self.error = nil
      await self.cache.clear()
      if let owner {
        do { try await self.drafts.clear(owner: owner) } catch {
          self.error = "Не удалось удалить локальные черновики с устройства."
        }
      }
    }
  }
  func acceptOAuth(_ result: (User, Session)) async {
    await acceptLogin(result.0)
  }

  func acceptLogin(_ account: User, resume: Bool = false) async {
    let before = listRevision
    let snapshot = await cache.open(owner: account.id)
    let last = resume ? await cache.lastProject(owner: account.id) : nil
    guard !Task.isCancelled, before == listRevision else { return }
    user = account
    projects = snapshot?.value ?? []
    projectsDate = snapshot?.date
    reopen = invitation == nil ? projects.first { $0.id == last } : nil
    restoring = false
    await loadProjects()
  }
}

import Foundation
import Security
import TaktCore

struct TaskEnvelope: Decodable { let task: TaskRecord }

enum APIError: LocalizedError {
  case invalidURL
  case server(String)
  case staleSession
  var errorDescription: String? {
    switch self {
    case .invalidURL: return "Проверьте адрес сервера"
    case .server(let text): return text
    case .staleSession: return "Сессия изменилась. Повторите действие."
    }
  }
}

actor KeychainSession {
  private let service = "ru.gadzhilaev.takt.native.session"
  func load() -> Session? {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    q[kSecAttrAccount as String] = "tokens"
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return try? JSONDecoder().decode(Session.self, from: data)
  }
  func save(_ session: Session?) throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: "tokens",
    ]
    guard let session else {
      SecItemDelete(query as CFDictionary)
      return
    }
    let data = try JSONEncoder().encode(session)
    let status = SecItemUpdate(
      query as CFDictionary,
      [
        kSecValueData as String: data,
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ] as CFDictionary)
    if status == errSecItemNotFound {
      var add = query
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
        throw APIError.server("Не удалось сохранить сессию")
      }
    } else if status != errSecSuccess {
      throw APIError.server("Не удалось обновить сессию")
    }
  }
}

actor TaktAPI {
  let baseURL: URL
  let vault = KeychainSession()
  private let urlSession: URLSession
  private var inFlightRefresh: (session: Session, task: Task<Session, Error>)?
  private var generation: UInt64 = 0
  init(
    baseURL: URL = URL(
      string: ProcessInfo.processInfo.environment["TAKT_API_BASE"] ?? "https://taktapp.ru")!
  ) {
    self.baseURL = baseURL
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 25
    config.timeoutIntervalForResource = 35
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    self.urlSession = URLSession(configuration: config)
  }
  func login(email: String, password: String) async throws -> (User, Session) {
    generation &+= 1
    let loginGeneration = generation
    var req = request("/api/v1/auth/login", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      "password": password,
    ])
    let envelope: AuthEnvelope = try await decode(req)
    guard generation == loginGeneration else { throw APIError.staleSession }
    let next = Session(access: envelope.accessToken, refresh: envelope.refreshToken)
    try await vault.save(next)
    if generation != loginGeneration, await vault.load() == next { try? await vault.save(nil) }
    guard generation == loginGeneration else { throw APIError.staleSession }
    return (envelope.user, next)
  }
  func restore() async throws -> (User, Session)? {
    let restoreGeneration = generation
    guard let before = await vault.load() else { return nil }
    let user: User = try await authorized("/api/v1/auth/me", as: MeEnvelope.self, session: before)
      .user
    guard generation == restoreGeneration, let current = await vault.load() else {
      throw APIError.staleSession
    }
    return (user, current)
  }
  func logout() async {
    generation &+= 1
    let logoutGeneration = generation
    let session = await vault.load()
    if let session {
      var req = request("/api/v1/auth/logout", method: "POST")
      req.setValue("Bearer \(session.access)", forHTTPHeaderField: "Authorization")
      req.httpBody = try? JSONSerialization.data(withJSONObject: ["refresh_token": session.refresh])
      _ = try? await urlSession.data(for: req)
    }
    if generation == logoutGeneration, await vault.load() == session { try? await vault.save(nil) }
  }
  func projects() async throws -> [Project] {
    try await authorized("/api/v1/projects", as: ItemsEnvelope<Project>.self).items
  }
  func board(projectID: String) async throws -> (Project, [Status]) {
    let e: ProjectEnvelope = try await authorized(
      "/api/v1/projects/\(projectID)", as: ProjectEnvelope.self)
    let statuses: [Status]
    if let embedded = e.statuses, !embedded.isEmpty {
      statuses = embedded
    } else {
      statuses = try await authorized(
        "/api/v1/settings/statuses?project_id=\(projectID)", as: ItemsEnvelope<Status>.self
      ).items
    }
    return (e.project, statuses.sorted { $0.position < $1.position })
  }
  func tasks(projectID: String, statusID: String, page: Int, pageSize: Int = 30) async throws
    -> Page<TaskRecord>
  {
    let path =
      "/api/v1/tasks?project_id=\(projectID)&status_id=\(statusID)&page=\(page)&page_size=\(pageSize)"
    return try await authorized(path, as: Page<TaskRecord>.self)
  }
  func task(id: String) async throws -> TaskRecord {
    try await authorized("/api/v1/tasks/\(id)", as: TaskEnvelope.self).task
  }
  func create(
    requestID: String, projectID: String, statusID: String, title: String, description: String,
    userID: String
  ) async throws -> TaskRecord {
    let body: [String: Any] = [
      "request_id": requestID, "project_id": projectID, "status_id": statusID,
      "title": title, "description": description, "priority": "medium", "assignee_ids": [userID],
      "label_names": [],
    ]
    return try await sendTask("/api/v1/tasks", method: "POST", body: body)
  }
  func edit(task: TaskRecord, title: String, description: String, statusID: String? = nil)
    async throws -> TaskRecord
  {
    // One version-checked write keeps text edits and the selected column together.
    try await sendTask(
      "/api/v1/tasks/\(task.id)", method: "PATCH",
      body: task.editFields(title: title, description: description, statusID: statusID))
  }
  private func sendTask(_ path: String, method: String, body: [String: Any]) async throws
    -> TaskRecord
  {
    var req = request(path, method: method)
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return try await authorizedRequest(req, as: TaskEnvelope.self).task
  }
  private struct MeEnvelope: Decodable { let user: User }
  private func authorized<T: Decodable>(_ path: String, as type: T.Type, session: Session? = nil)
    async throws -> T
  {
    let loaded = await vault.load()
    let initial = session ?? loaded
    guard let initial else { throw APIError.server("Войдите в аккаунт") }
    var req = request(path, method: "GET")
    req.setValue("Bearer \(initial.access)", forHTTPHeaderField: "Authorization")
    return try await authorizedRequest(req, as: type, initial: initial)
  }
  private func authorizedRequest<T: Decodable>(
    _ request: URLRequest, as type: T.Type, initial explicit: Session? = nil
  ) async throws -> T {
    let requestGeneration = generation
    let loaded = await vault.load()
    guard let initial = explicit ?? loaded else { throw APIError.server("Войдите в аккаунт") }
    var req = request
    req.setValue("Bearer \(initial.access)", forHTTPHeaderField: "Authorization")
    let (data, response) = try await urlSession.data(for: req)
    guard generation == requestGeneration else { throw APIError.staleSession }
    guard let http = response as? HTTPURLResponse else {
      throw APIError.server("Нет ответа сервера")
    }
    if http.statusCode == 401 {
      guard await vault.load() == initial else { throw APIError.staleSession }
      let next = try await renewSession(initial, generation: requestGeneration)
      req.setValue("Bearer \(next.access)", forHTTPHeaderField: "Authorization")
      let value: T = try await responseDecode(req, as: type)
      guard generation == requestGeneration, await vault.load() == next else {
        throw APIError.staleSession
      }
      return value
    }
    guard (200..<300).contains(http.statusCode) else { throw serverError(data) }
    guard generation == requestGeneration, await vault.load() == initial else {
      throw APIError.staleSession
    }
    return try JSONDecoder.takt.decode(type, from: data)
  }
  private func renewSession(_ initial: Session, generation expectedGeneration: UInt64) async throws
    -> Session
  {
    if let pending = inFlightRefresh, pending.session == initial {
      return try await pending.task.value
    }
    let task = Task { () throws -> Session in
      var refresh = self.request("/api/v1/auth/refresh", method: "POST")
      refresh.httpBody = try JSONSerialization.data(withJSONObject: [
        "refresh_token": initial.refresh
      ])
      let envelope: AuthEnvelope = try await self.decode(refresh)
      let next = Session(access: envelope.accessToken, refresh: envelope.refreshToken)
      guard self.generation == expectedGeneration, await self.vault.load() == initial else {
        throw APIError.staleSession
      }
      try await self.vault.save(next)
      guard self.generation == expectedGeneration, await self.vault.load() == next else {
        if self.generation != expectedGeneration, await self.vault.load() == next {
          try? await self.vault.save(nil)
        }
        throw APIError.staleSession
      }
      return next
    }
    inFlightRefresh = (initial, task)
    defer { if inFlightRefresh?.session == initial { inFlightRefresh = nil } }
    return try await task.value
  }
  private func decode<T: Decodable>(_ req: URLRequest) async throws -> T {
    try await responseDecode(req, as: T.self)
  }
  private func responseDecode<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
    let (data, response) = try await urlSession.data(for: req)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw serverError(data)
    }
    return try JSONDecoder.takt.decode(type, from: data)
  }
  private func serverError(_ data: Data) -> APIError {
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let detail = object["detail"] as? String
    {
      return .server(detail)
    }
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let detail = object["detail"] as? [String: Any],
      let error = detail["error"] as? [String: Any], let message = error["message"] as? String
    {
      return .server(message)
    }
    return .server("Не удалось выполнить запрос. Попробуйте ещё раз.")
  }
  private func request(_ path: String, method: String) -> URLRequest {
    let pieces = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
    var components = URLComponents(
      url: baseURL.appendingPathComponent(
        String(pieces[0]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))),
      resolvingAgainstBaseURL: false)
    if pieces.count == 2 {
      components?.percentEncodedQuery = String(pieces[1])
    }
    var req = URLRequest(url: components?.url ?? baseURL)
    req.httpMethod = method
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("ios", forHTTPHeaderField: "X-Client-Platform")
    return req
  }
}

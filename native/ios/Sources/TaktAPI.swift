import Foundation
import Security
import TaktCore

struct TaskEnvelope: Decodable { let task: TaskRecord }
private struct CreatedProjectEnvelope: Decodable { let project: Project }
private struct UploadedTaskEnvelope: Decodable { let task: TaskRecord }
private struct CheckinsEnvelope: Decodable {
  let checkins: [Checkin]
  let pending: Int
  let startableProjectIds: [String]
}
private struct SubscriptionResult: Decodable { let subscribed: Bool }

enum APIError: LocalizedError {
  case invalidURL
  case server(String)
  case http(status: Int, code: String?, message: String)
  case staleSession
  var errorDescription: String? {
    switch self {
    case .invalidURL: return "Проверьте адрес сервера"
    case .server(let text): return text
    case .http(_, _, let message): return message
    case .staleSession: return "Сессия изменилась. Повторите действие."
    }
  }
}

protocol SessionVault: Actor {
  func load() -> Session?
  func save(_ session: Session?) throws
}

actor KeychainSession: SessionVault {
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

enum EmailAction: String, Identifiable {
  case register
  case reset = "forgot-password"
  var id: String { rawValue }
}

actor TaktAPI {
  let baseURL: URL
  let vault: any SessionVault
  private let urlSession: URLSession
  private var inFlightRefresh: (session: Session, task: Task<Session, Error>)?
  private var generation: UInt64 = 0
  private var rotation: (previous: Session, current: Session)?
  private var onExpired: (@MainActor @Sendable () -> Void)?

  func setExpirationHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
    onExpired = handler
  }

  private func changeAccount() {
    generation &+= 1
    rotation = nil
    inFlightRefresh?.task.cancel()
    inFlightRefresh = nil
  }

  init(
    baseURL: URL = URL(
      string: ProcessInfo.processInfo.environment["TAKT_API_BASE"] ?? "https://taktapp.ru")!,
    vault: any SessionVault = KeychainSession()
  ) {
    self.baseURL = baseURL
    self.vault = vault
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 25
    config.timeoutIntervalForResource = 35
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    self.urlSession = URLSession(configuration: config)
  }
  func login(email: String, password: String) async throws -> (User, Session) {
    try await authenticate(
      "login",
      fields: [
        "email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        "password": password,
      ])
  }
  func oauthProviders(bundleID: String = Bundle.main.bundleIdentifier ?? "") async throws
    -> OAuthProviders
  {
    var components = URLComponents(
      url: baseURL.appendingPathComponent("api/v1/auth/oauth/providers"),
      resolvingAgainstBaseURL: false)!
    components.queryItems = [
      URLQueryItem(name: "client", value: "ios"),
      URLQueryItem(name: "bundle_id", value: bundleID),
    ]
    guard let url = components.url else { throw APIError.invalidURL }
    var req = URLRequest(url: url)
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    return try await decode(req)
  }
  func startNativeOAuth(provider: OAuthProvider) async throws -> (NativeOAuthStart, UInt64) {
    guard provider != .apple else { throw APIError.server("Apple не использует этот способ входа") }
    let requestGeneration = generation
    let req = request("/api/v1/auth/oauth/\(provider.rawValue)/start?client=native", method: "GET")
    let start: NativeOAuthStart = try await decode(req)
    guard generation == requestGeneration else { throw APIError.staleSession }
    return (try start.browserStep(baseURL: baseURL, provider: provider), requestGeneration)
  }
  func completeNativeOAuth(
    provider: OAuthProvider, start: NativeOAuthStart,
    callbackURL: URL, expectedGeneration: UInt64
  ) async throws -> (User, Session) {
    let callback = try NativeOAuthCallback.parse(callbackURL, expectedState: start.state)
    guard generation == expectedGeneration else { throw APIError.staleSession }
    var fields = [
      "provider": provider.rawValue, "state": callback.state, "app_verifier": start.appVerifier,
      "redirect_uri": start.redirectURI, "code": callback.code,
    ]
    if let deviceID = callback.deviceID { fields["device_id"] = deviceID }
    return try await authenticate("oauth/mobile", fields: fields)
  }
  func completeAppleOAuth(
    idToken: String, nonce: String, displayName: String?, expectedGeneration: UInt64
  ) async throws
    -> (User, Session)
  {
    guard generation == expectedGeneration else { throw APIError.staleSession }
    var fields = [
      "provider": "apple", "id_token": idToken, "nonce": nonce,
      "redirect_uri": baseURL.appendingPathComponent("api/v1/auth/oauth/callback").absoluteString,
    ]
    if let displayName, !displayName.isEmpty { fields["display_name"] = displayName }
    return try await authenticate("oauth/mobile", fields: fields)
  }
  func sessionGeneration() -> UInt64 { generation }
  func requestCode(action: EmailAction, email: String, name: String, password: String) async throws
    -> String
  {
    struct Receipt: Decodable {
      let ok: Bool
      let email: String
    }
    var body = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    if action == .register {
      body["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
      body["password"] = password
      body["password_confirm"] = password
    }
    var req = request("/api/v1/auth/\(action.rawValue)/send-code", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let receipt: Receipt = try await decode(req)
    guard receipt.ok else { throw APIError.server("Не удалось запросить код.") }
    return receipt.email
  }
  func verifyRegistration(email: String, code: String) async throws -> User {
    try await authenticate("register/confirm", fields: ["email": email, "code": code]).0
  }
  func confirmReset(email: String, code: String, password: String) async throws {
    struct Receipt: Decodable { let ok: Bool }
    var req = request("/api/v1/auth/forgot-password/confirm", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "email": email, "code": code, "new_password": password, "new_password_confirm": password,
    ])
    let receipt: Receipt = try await decode(req)
    guard receipt.ok else { throw APIError.server("Не удалось сменить пароль.") }
  }

  private func authenticate(_ path: String, fields: [String: String]) async throws -> (
    User, Session
  ) {
    changeAccount()
    let loginGeneration = generation
    var req = request("/api/v1/auth/\(path)", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: fields)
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
    guard await vault.load() != nil else { return nil }
    guard generation == restoreGeneration else { throw APIError.staleSession }
    let user = try await authorized("/api/v1/auth/me", as: MeEnvelope.self).user
    guard let current = await vault.load(), generation == restoreGeneration else {
      throw APIError.staleSession
    }
    return (user, current)
  }
  func logout(didClear: (@MainActor @Sendable () async -> Void)? = nil) async {
    changeAccount()
    let logoutGeneration = generation
    let session = await vault.load()
    guard generation == logoutGeneration else { return }
    try? await vault.save(nil)
    guard generation == logoutGeneration else { return }
    await didClear?()
    if let session {
      var req = request("/api/v1/auth/logout", method: "POST")
      req.timeoutInterval = 5
      req.setValue("Bearer \(session.access)", forHTTPHeaderField: "Authorization")
      req.httpBody = try? JSONSerialization.data(withJSONObject: ["refresh_token": session.refresh])
      _ = try? await urlSession.data(for: req)
    }
  }
  func notifications(page: Int) async throws -> InboxPage {
    try await authorized("/api/v1/notifications?page=\(page)&page_size=50", as: InboxPage.self)
  }

  func markRead(id: String) async throws {
    struct Receipt: Decodable { let ok: Bool }
    let req = request("/api/v1/notifications/\(id)/read", method: "POST")
    let receipt: Receipt = try await authorizedRequest(req, as: Receipt.self)
    guard receipt.ok else { throw APIError.server("Не удалось отметить уведомление прочитанным") }
  }

  func projects(includeArchived: Bool = false) async throws -> [Project] {
    let path = includeArchived ? "/api/v1/projects?include_archived=true" : "/api/v1/projects"
    return try await authorized(path, as: ItemsEnvelope<Project>.self).items
  }
  func boardSnapshot(projectID: String) async throws -> BoardSnapshot {
    let snapshot: BoardSnapshot
    do {
      snapshot = try await authorized("/api/v1/projects/\(projectID)/board", as: BoardSnapshot.self)
    } catch APIError.http(let status, _, _) where status == 404 || status == 405 {
      // Compatible with the previous server during a blue-green switch.
      let (project, statuses) = try await board(projectID: projectID)
      var pages = [String: Page<TaskRecord>]()
      for column in statuses {
        try Task.checkCancellation()
        pages[column.id] = try await tasks(projectID: projectID, statusID: column.id, page: 1)
      }
      snapshot = BoardSnapshot(project: project, statuses: statuses, pages: pages)
    }
    guard snapshot.isValid(for: projectID) else {
      throw APIError.server("Доска изменилась во время загрузки. Обновите её ещё раз.")
    }
    return snapshot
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
  func assignedTasks(projectID: String, ownerID: String, page: Int) async throws -> Page<TaskRecord>
  {
    let path =
      "/api/v1/tasks?project_id=\(projectID)&assignee_id=\(ownerID)&page=\(page)&page_size=50"
    let result = try await authorized(path, as: Page<TaskRecord>.self)
    guard result.page == page, result.pageSize == 50, result.total >= 0,
      result.items.count == min(50, max(0, result.total - (page - 1) * 50)),
      result.items.allSatisfy({ card in
        card.projectId == projectID && card.assignees?.contains(where: { $0.id == ownerID }) == true
      })
    else { throw APIError.server("Список задач изменился. Обновите его.") }
    return result
  }

  func task(id: String) async throws -> TaskRecord {
    try await authorized("/api/v1/tasks/\(id)", as: TaskEnvelope.self).task
  }
  func currentCheckin(projectID: String) async throws -> (Checkin?, Bool) {
    let value: CheckinsEnvelope = try await authorized(
      "/api/v1/rhythm/checkins/current?project_id=\(projectID)", as: CheckinsEnvelope.self)
    return (value.checkins.first, value.startableProjectIds.contains(projectID))
  }
  func startCheckin(projectID: String) async throws -> Checkin {
    let req = request("/api/v1/rhythm/checkins/start?project_id=\(projectID)", method: "POST")
    let result: CheckinEnvelope = try await authorizedRequest(req, as: CheckinEnvelope.self)
    return result.checkin
  }
  func answerCheckin(id: String, answers: [[String: String]]) async throws -> Checkin {
    var req = request("/api/v1/rhythm/checkins/\(id)/answer", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["answers": answers])
    let result: CheckinEnvelope = try await authorizedRequest(req, as: CheckinEnvelope.self)
    return result.checkin
  }
  func digest(projectID: String, period: String) async throws -> Digest {
    let value: DigestEnvelope = try await authorized(
      "/api/v1/projects/\(projectID)/digest?period=\(period)", as: DigestEnvelope.self)
    return value.digest
  }
  func setDigestSubscribed(projectID: String, subscribed: Bool) async throws -> Bool {
    var req = request("/api/v1/projects/\(projectID)/digest-subscription", method: "PUT")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["subscribed": subscribed])
    let result: SubscriptionResult = try await authorizedRequest(req, as: SubscriptionResult.self)
    return result.subscribed
  }
  func create(
    requestID: String, projectID: String, statusID: String, title: String, description: String,
    userID: String
  ) async throws -> TaskRecord {
    try await createTask(
      requestID: requestID, projectID: projectID, statusID: statusID, title: title,
      description: description, assigneeIDs: [userID], priority: "medium")
  }
  func createTask(
    requestID: String, projectID: String, statusID: String, title: String, description: String,
    assigneeIDs: [String], priority: String, dueDate: Date? = nil
  ) async throws -> TaskRecord {
    var body: [String: Any] = [
      "request_id": requestID, "project_id": projectID, "status_id": statusID,
      "title": title, "description": description, "priority": priority, "assignee_ids": assigneeIDs,
      "label_names": [],
    ]
    if let dueDate { body["due_date"] = TaktDate.encode(dueDate) }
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
  func saveTask(taskID: String, expectedUpdatedAt: String, fields: [String: Any]) async throws
    -> TaskRecord
  {
    var body = fields
    body["expected_updated_at"] = expectedUpdatedAt
    return try await sendTask("/api/v1/tasks/\(taskID)", method: "PATCH", body: body)
  }
  func createProject(name: String, description: String?) async throws -> Project {
    var req = request("/api/v1/projects", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
      "description": description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
      "color": "#315F72", "icon": "folder", "member_ids": [],
    ])
    return try await authorizedRequest(req, as: CreatedProjectEnvelope.self).project
  }
  func uploadAttachment(taskID: String, fileURL: URL, isResult: Bool) async throws -> TaskRecord {
    let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
      throw APIError.server("Выберите файл")
    }
    guard size <= 20 * 1024 * 1024 else {
      throw APIError.server("Файл должен быть не больше 20 МБ")
    }
    let boundary = "Takt-\(UUID().uuidString)"
    let uploadURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "takt-upload-\(UUID().uuidString).body")
    defer { try? FileManager.default.removeItem(at: uploadURL) }
    let output = try FileHandle(forWritingTo: createEmptyFile(at: uploadURL))
    defer { try? output.close() }
    let filename = fileURL.lastPathComponent
      .replacingOccurrences(of: "\r", with: "_")
      .replacingOccurrences(of: "\n", with: "_")
      .replacingOccurrences(of: "\"", with: "_")
      .replacingOccurrences(of: "\\", with: "_")
    let contentType = contentTypeFor(filename)
    let prefix =
      "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(contentType)\r\n\r\n"
    try output.write(contentsOf: Data(prefix.utf8))
    let input = try FileHandle(forReadingFrom: fileURL)
    defer { try? input.close() }
    while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
      try output.write(contentsOf: chunk)
    }
    try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
    var req = request(
      "/api/v1/tasks/\(taskID)/attachments?is_result=\(isResult ? "true" : "false")", method: "POST"
    )
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    let data = try await authorizedUpload(req, from: uploadURL)
    return try JSONDecoder.takt.decode(UploadedTaskEnvelope.self, from: data).task
  }
  func deleteAttachment(taskID: String, attachmentID: String) async throws -> TaskRecord {
    let req = request("/api/v1/tasks/\(taskID)/attachments/\(attachmentID)", method: "DELETE")
    let result: UploadedTaskEnvelope = try await authorizedRequest(
      req, as: UploadedTaskEnvelope.self)
    return result.task
  }
  func downloadAttachment(taskID: String, attachmentID: String) async throws -> URL {
    try await downloadToDisk("/api/v1/tasks/\(taskID)/attachments/\(attachmentID)/download")
  }
  func downloadAttachmentsZip(taskID: String, isResult: Bool) async throws -> URL {
    try await downloadToDisk(
      "/api/v1/tasks/\(taskID)/attachments.zip?is_result=\(isResult ? "true" : "false")")
  }
  private func sendTask(_ path: String, method: String, body: [String: Any]) async throws
    -> TaskRecord
  {
    var req = request(path, method: method)
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return try await authorizedRequest(req, as: TaskEnvelope.self).task
  }
  private struct MeEnvelope: Decodable { let user: User }
  private func authorized<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
    try await authorizedRequest(request(path, method: "GET"), as: type)
  }

  private func authorizedRequest<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws
    -> T
  {
    let (data, response) = try await performAuthorized(request) { req in
      try await self.urlSession.data(for: req)
    }
    guard (200..<300).contains(response.statusCode) else {
      throw serverError(data, status: response.statusCode)
    }
    return try JSONDecoder.takt.decode(type, from: data)
  }

  // A late response can belong to the same login even after a token rotation.
  // Never reuse a new account's credentials to replay a previous account's request.
  private func validatedSession(_ sent: Session, generation expected: UInt64) async throws
    -> Session
  {
    guard let stored = await vault.load(), generation == expected,
      stored == sent || (rotation?.previous == sent && rotation?.current == stored)
    else { throw APIError.staleSession }
    return stored
  }

  private func expireIfCurrent(_ sent: Session, generation expected: UInt64) async throws {
    guard await vault.load() == sent, generation == expected else { throw APIError.staleSession }
    generation &+= 1
    let invalidated = generation
    rotation = nil
    inFlightRefresh = nil
    try await vault.save(nil)
    guard generation == invalidated else { throw APIError.staleSession }
    await onExpired?()
  }

  private func performAuthorized<Payload>(
    _ request: URLRequest, discard: (Payload) -> Void = { _ in },
    send: (URLRequest) async throws -> (Payload, URLResponse)
  ) async throws -> (Payload, HTTPURLResponse) {
    let expected = generation
    guard var session = await vault.load() else { throw APIError.server("Войдите в аккаунт") }
    for attempt in 0...1 {
      try Task.checkCancellation()
      guard expected == generation else { throw APIError.staleSession }
      var req = request
      req.setValue("Bearer \(session.access)", forHTTPHeaderField: "Authorization")
      let (payload, response) = try await send(req)
      var accepted = false
      defer { if !accepted { discard(payload) } }
      let current = try await validatedSession(session, generation: expected)
      guard let http = response as? HTTPURLResponse else {
        throw APIError.server("Нет ответа сервера")
      }
      if http.statusCode == 401 {
        if attempt == 0 {
          if current == session {
            session = try await renewSession(session, generation: expected)
          } else {
            session = current
          }
          continue
        }
        try await expireIfCurrent(session, generation: expected)
      }
      accepted = true
      return (payload, http)
    }
    throw APIError.staleSession
  }

  private func renewSession(_ initial: Session, generation expected: UInt64) async throws -> Session
  {
    guard generation == expected else { throw APIError.staleSession }
    if let pending = inFlightRefresh, pending.session == initial {
      return try await pending.task.value
    }
    let task = Task { () throws -> Session in
      let stored = try await self.validatedSession(initial, generation: expected)
      guard stored == initial else { return stored }
      var refresh = self.request("/api/v1/auth/refresh", method: "POST")
      refresh.httpBody = try JSONSerialization.data(withJSONObject: [
        "refresh_token": initial.refresh
      ])
      let envelope: AuthEnvelope
      do {
        envelope = try await self.decode(refresh)
      } catch let error as APIError {
        if case .http(status: 401, code: _, message: _) = error {
          try await self.expireIfCurrent(initial, generation: expected)
        }
        throw error
      }
      let next = Session(access: envelope.accessToken, refresh: envelope.refreshToken)
      guard await self.vault.load() == initial, self.generation == expected else {
        throw APIError.staleSession
      }
      self.rotation = (initial, next)
      try await self.vault.save(next)
      guard await self.vault.load() == next, self.generation == expected else {
        if self.generation != expected, await self.vault.load() == next {
          try? await self.vault.save(nil)
        }
        throw APIError.staleSession
      }
      return next
    }
    inFlightRefresh = (initial, task)
    defer {
      if generation == expected, inFlightRefresh?.session == initial { inFlightRefresh = nil }
    }
    return try await task.value
  }
  private func decode<T: Decodable>(_ req: URLRequest) async throws -> T {
    try await responseDecode(req, as: T.self)
  }
  private func responseDecode<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
    let (data, response) = try await urlSession.data(for: req)
    guard let http = response as? HTTPURLResponse else {
      throw APIError.server("Нет ответа сервера")
    }
    guard (200..<300).contains(http.statusCode) else {
      throw serverError(data, status: http.statusCode)
    }
    return try JSONDecoder.takt.decode(type, from: data)
  }
  private func serverError(_ data: Data, status: Int = 0) -> APIError {
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let detail = object["detail"] as? String
    {
      return .http(status: status, code: nil, message: detail)
    }
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let detail = object["detail"] as? [String: Any],
      let error = detail["error"] as? [String: Any], let message = error["message"] as? String
    {
      return .http(status: status, code: error["code"] as? String, message: message)
    }
    return .http(
      status: status, code: nil, message: "Не удалось выполнить запрос. Попробуйте ещё раз.")
  }
  private func createEmptyFile(at url: URL) throws -> URL {
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
      throw APIError.server("Не удалось подготовить загрузку файла")
    }
    return url
  }
  private func contentTypeFor(_ filename: String) -> String {
    switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
    case "pdf": "application/pdf"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "heic": "image/heic"
    case "txt": "text/plain"
    case "zip": "application/zip"
    default: "application/octet-stream"
    }
  }
  private func authorizedUpload(_ request: URLRequest, from fileURL: URL) async throws -> Data {
    let (data, response) = try await performAuthorized(request) { req in
      try await self.urlSession.upload(for: req, fromFile: fileURL)
    }
    guard (200..<300).contains(response.statusCode) else {
      throw serverError(data, status: response.statusCode)
    }
    return data
  }
  private func downloadToDisk(_ path: String) async throws -> URL {
    let (temporary, final) = try await performAuthorized(
      request(path, method: "GET"), discard: { try? FileManager.default.removeItem(at: $0) },
      send: { try await self.urlSession.download(for: $0) })
    defer { try? FileManager.default.removeItem(at: temporary) }
    guard (200..<300).contains(final.statusCode) else {
      throw serverError(try Data(contentsOf: temporary), status: final.statusCode)
    }
    let name = suggestedFilename(final) ?? URL(fileURLWithPath: path).lastPathComponent
    let safeName = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(
      of: "\\", with: "_")
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent(
      "\(UUID().uuidString)-\(safeName)")
    try FileManager.default.moveItem(at: temporary, to: destination)
    return destination
  }
  private func suggestedFilename(_ response: HTTPURLResponse) -> String? {
    guard let value = response.value(forHTTPHeaderField: "Content-Disposition") else { return nil }
    if let range = value.range(of: "filename*=UTF-8''", options: .caseInsensitive) {
      return String(value[range.upperBound...]).removingPercentEncoding
    }
    if let range = value.range(of: "filename=", options: .caseInsensitive) {
      return value[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "\"; "))
    }
    return nil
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

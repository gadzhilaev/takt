import Foundation

public actor TaktAPI {
  public let baseURL: URL
  let vault: any SessionVault
  let urlSession: URLSession
  private var inFlightRefresh: (session: Session, task: Task<Session, Error>)?
  private(set) var generation: UInt64 = 0
  private var rotation: (previous: Session, current: Session)?
  private var onExpired: (@MainActor @Sendable () -> Void)?

  public func setExpirationHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
    onExpired = handler
  }

  private func changeAccount() {
    generation &+= 1
    rotation = nil
    inFlightRefresh?.task.cancel()
    inFlightRefresh = nil
  }

  public init(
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
  func authenticate(_ path: String, fields: [String: String]) async throws -> (
    User, Session
  ) {
    changeAccount()
    let loginGeneration = generation
    var req = request("/api/v1/auth/\(path)", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: fields)
    let envelope: AuthEnvelope = try await decode(req)
    guard generation == loginGeneration else { throw APIError.staleSession }
    let next = Session(
      access: envelope.accessToken, refresh: envelope.refreshToken, user: envelope.user)
    try await vault.save(next)
    if generation != loginGeneration, await vault.load() == next { try? await vault.save(nil) }
    guard generation == loginGeneration else { throw APIError.staleSession }
    return (envelope.user, next)
  }
  /// Cache ownership comes from the same Keychain item as the session.
  /// Legacy items without an identity must first complete online restoration.
  public func cachedUser() async -> User? {
    let version = generation
    guard let session = await vault.load(), version == generation else { return nil }
    return session.user
  }
  public func restore() async throws -> (User, Session)? {
    let restoreGeneration = generation
    guard await vault.load() != nil else { return nil }
    guard generation == restoreGeneration else { throw APIError.staleSession }
    let user = try await authorized("/api/v1/auth/me", as: MeEnvelope.self).user
    guard let current = await vault.load(), generation == restoreGeneration else {
      throw APIError.staleSession
    }
    if current.user != user {
      let enriched = Session(access: current.access, refresh: current.refresh, user: user)
      rotation = (current, enriched)
      try await vault.save(enriched)
      guard restoreGeneration == generation else { throw APIError.staleSession }
      return (user, enriched)
    }
    return (user, current)
  }
  public func logout(didClear: (@MainActor @Sendable () async -> Void)? = nil) async {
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
  private struct MeEnvelope: Decodable { let user: User }
  func authorized<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
    try await authorizedRequest(request(path, method: "GET"), as: type)
  }

  func authorizedRequest<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws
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

  func performAuthorized<Payload>(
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
      let next = Session(
        access: envelope.accessToken, refresh: envelope.refreshToken, user: envelope.user)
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
  func decode<T: Decodable>(_ req: URLRequest) async throws -> T {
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
  func serverError(_ data: Data, status: Int = 0) -> APIError {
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
  func request(_ path: String, method: String) -> URLRequest {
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

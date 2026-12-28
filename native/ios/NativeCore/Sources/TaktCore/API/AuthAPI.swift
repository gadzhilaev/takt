import Foundation

public enum EmailAction: String, Identifiable {
  case register
  case reset = "forgot-password"
  public var id: String { rawValue }
}

extension TaktAPI {
  public func login(email: String, password: String) async throws -> (User, Session) {
    try await authenticate(
      "login",
      fields: [
        "email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        "password": password,
      ])
  }
  public func oauthProviders(bundleID: String = Bundle.main.bundleIdentifier ?? "") async throws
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
  public func startNativeOAuth(provider: OAuthProvider) async throws -> (NativeOAuthStart, UInt64) {
    guard provider != .apple else { throw APIError.server("Apple не использует этот способ входа") }
    let requestGeneration = generation
    let req = request("/api/v1/auth/oauth/\(provider.rawValue)/start?client=native", method: "GET")
    let start: NativeOAuthStart = try await decode(req)
    guard generation == requestGeneration else { throw APIError.staleSession }
    return (try start.browserStep(baseURL: baseURL, provider: provider), requestGeneration)
  }
  public func completeNativeOAuth(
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
  public func completeAppleOAuth(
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
  public func sessionGeneration() -> UInt64 { generation }
  public func requestCode(action: EmailAction, email: String, name: String, password: String)
    async throws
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
  public func verifyRegistration(email: String, code: String) async throws -> User {
    try await authenticate("register/confirm", fields: ["email": email, "code": code]).0
  }
  public func confirmReset(email: String, code: String, password: String) async throws {
    struct Receipt: Decodable { let ok: Bool }
    var req = request("/api/v1/auth/forgot-password/confirm", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "email": email, "code": code, "new_password": password, "new_password_confirm": password,
    ])
    let receipt: Receipt = try await decode(req)
    guard receipt.ok else { throw APIError.server("Не удалось сменить пароль.") }
  }
}

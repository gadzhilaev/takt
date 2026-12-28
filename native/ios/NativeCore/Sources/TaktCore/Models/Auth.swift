import Foundation

public enum OAuthProvider: String, Decodable, CaseIterable, Identifiable {
  case apple
  case vk
  case yandex
  public var id: String { rawValue }
}

public struct OAuthProviders: Decodable, Equatable {
  public struct Availability: Decodable, Equatable { public let enabled: Bool }
  public struct ProviderMap: Decodable, Equatable {
    public let apple: Availability
    public let vk: Availability
    public let yandex: Availability
    public subscript(_ provider: OAuthProvider) -> Availability {
      switch provider {
      case .apple: apple
      case .vk: vk
      case .yandex: yandex
      }
    }
  }
  public let nativeOAuth: Bool
  public let emailPassword: Bool
  public let providers: ProviderMap
  enum CodingKeys: String, CodingKey {
    case nativeOAuth = "nativeOauth"
    case emailPassword, providers
  }
  public init(from decoder: Decoder) throws {
    let source = try decoder.container(keyedBy: CodingKeys.self)
    nativeOAuth = try source.decodeIfPresent(Bool.self, forKey: .nativeOAuth) ?? false
    emailPassword = try source.decode(Bool.self, forKey: .emailPassword)
    providers = try source.decode(ProviderMap.self, forKey: .providers)
  }
  public var availableProviders: [OAuthProvider] {
    guard nativeOAuth, providers.apple.enabled else { return [] }
    return [.apple] + [OAuthProvider.vk, .yandex].filter { providers[$0].enabled }
  }
}

public struct NativeOAuthStart: Decodable, Equatable {
  public let authorizeURL: URL
  public let state: String
  public let appVerifier: String
  public let redirectURI: String
  public init(authorizeURL: URL, state: String, appVerifier: String, redirectURI: String) {
    self.authorizeURL = authorizeURL
    self.state = state
    self.appVerifier = appVerifier
    self.redirectURI = redirectURI
  }
  public func browserStep(baseURL: URL, provider: OAuthProvider) throws -> NativeOAuthStart {
    guard provider != .apple,
      let source = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false),
      source.scheme == "https",
      source.host == (provider == .vk ? "id.vk.ru" : "oauth.yandex.ru"),
      source.port == nil || source.port == 443,
      source.user == nil, source.password == nil, source.fragment == nil,
      !state.isEmpty, !redirectURI.isEmpty, !appVerifier.isEmpty,
      !authorizeURL.absoluteString.contains(appVerifier),
      source.queryItems?.filter({ $0.name == "state" }).map({ $0.value }) == [state],
      source.queryItems?.filter({ $0.name == "redirect_uri" }).map({ $0.value }) == [redirectURI],
      var wrapper = URLComponents(
        url: baseURL.appendingPathComponent("api/v1/auth/oauth/launch"),
        resolvingAgainstBaseURL: false)
    else { throw OAuthCallbackError.invalidURL }
    wrapper.queryItems = [URLQueryItem(name: "url", value: authorizeURL.absoluteString)]
    guard let url = wrapper.url else { throw OAuthCallbackError.invalidURL }
    return NativeOAuthStart(
      authorizeURL: url, state: state, appVerifier: appVerifier,
      redirectURI: redirectURI)
  }
  enum CodingKeys: String, CodingKey {
    case authorizeURL = "authorizeUrl"
    case state
    case appVerifier
    case redirectURI = "redirectUri"
  }
}

public struct NativeOAuthCallback: Equatable {
  public let state: String
  public let code: String
  public let deviceID: String?
  public static func parse(_ url: URL, expectedState: String) throws -> NativeOAuthCallback {
    guard url.scheme == "taktnative", url.host == "oauth", url.path == "/callback",
      url.port == nil, url.user == nil, url.password == nil, url.fragment == nil
    else {
      throw OAuthCallbackError.invalidURL
    }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func value(_ name: String) -> String? {
      let matches = items.filter { $0.name == name }
      return matches.count == 1 ? matches[0].value : nil
    }
    for name in ["state", "code", "device_id", "error", "oauth_error"] {
      guard items.filter({ $0.name == name }).count <= 1 else {
        throw OAuthCallbackError.invalidURL
      }
    }
    guard let state = value("state"), !state.isEmpty, state == expectedState else {
      throw OAuthCallbackError.stateMismatch
    }
    if items.contains(where: { $0.name == "error" || $0.name == "oauth_error" }) {
      throw OAuthCallbackError.provider(
        value("error") == "access_denied" ? "Вход отменён" : "Не удалось выполнить вход")
    }
    guard let code = value("code"), !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw OAuthCallbackError.missingCode }
    return NativeOAuthCallback(state: state, code: code, deviceID: value("device_id"))
  }
}

public enum OAuthCallbackError: Error, LocalizedError {
  case invalidURL
  case stateMismatch
  case missingCode
  case provider(String)
  public var errorDescription: String? {
    switch self {
    case .invalidURL: "Некорректный адрес возврата"
    case .stateMismatch: "Не удалось подтвердить вход. Повторите попытку."
    case .missingCode: "Провайдер не вернул код входа"
    case .provider(let message): message
    }
  }
}

public struct Session: Codable, Equatable {
  public let access: String
  public let refresh: String
  public let user: User?
  public init(access: String, refresh: String, user: User? = nil) {
    self.user = user
    self.access = access
    self.refresh = refresh
  }
}
public struct User: Codable, Equatable {
  public let id: String
  public let name: String
  public let email: String
}
public struct AuthEnvelope: Decodable {
  public let user: User
  public let accessToken: String
  public let refreshToken: String
}

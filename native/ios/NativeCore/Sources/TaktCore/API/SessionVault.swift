import Foundation
import Security

public protocol SessionVault: Actor {
  func load() -> Session?
  func save(_ session: Session?) throws
}

public actor KeychainSession: SessionVault {
  private let service: String

  public init() {
    let name = "ru.gadzhilaev.takt.native.session"
    #if DEBUG && targetEnvironment(simulator)
      let environment = ProcessInfo.processInfo.environment
      if let base = environment["TAKT_API_BASE"], URL(string: base)?.host == "127.0.0.1",
        let port = URL(string: base)?.port, environment["TAKT_UI_TEST"] == "1"
      {
        service = name + ".ui.\(port)"
        return
      }
    #endif
    service = name
  }
  public func load() -> Session? {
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
  public func save(_ session: Session?) throws {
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

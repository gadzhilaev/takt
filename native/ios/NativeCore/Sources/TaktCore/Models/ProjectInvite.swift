import Foundation

/// A link alone never changes membership. Only accepting the preview can do that.
public struct ProjectInviteLink: Identifiable, Hashable {
  public let token: String
  public var id: String { token }
  public var url: URL {
    URL(string: "https://taktapp.ru/invite/\(token)")!
  }

  public init?(token: String) {
    guard (16...128).contains(token.utf8.count),
      token.utf8.allSatisfy({ byte in
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
          || byte == 45 || byte == 95
      })
    else { return nil }
    self.token = token
  }

  public init?(url: URL) {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "taktapp.ru",
      parts.user == nil, parts.password == nil, parts.port == nil,
      parts.query == nil, parts.fragment == nil, parts.percentEncodedPath.hasPrefix("/invite/")
    else { return nil }
    self.init(token: String(parts.percentEncodedPath.dropFirst("/invite/".count)))
  }
}

public struct ProjectInvitation: Identifiable, Decodable, Equatable {
  public let id: String
  public let projectId: String
  public let projectName: String?
  public let email: String?
  public let invitedByName: String?
  public let status: String
  private let token: String?
  public var link: ProjectInviteLink? { token.flatMap(ProjectInviteLink.init(token:)) }

  public static func validatedEmail(_ value: String) -> String? {
    let email = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let pieces = email.split(separator: "@", omittingEmptySubsequences: false)
    guard email.utf8.count <= 254, pieces.count == 2, !pieces[0].isEmpty,
      pieces[0].utf8.count <= 64, !pieces[0].hasPrefix("."), !pieces[0].hasSuffix("."),
      !email.contains(".."), !email.contains(where: { $0.isWhitespace || $0.isNewline }),
      !email.contains(where: { "<>,;".contains($0) })
    else { return nil }
    let labels = pieces[1].split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count > 1,
      labels.allSatisfy({ label in
        !label.isEmpty && label.utf8.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
          && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
      })
    else { return nil }
    return email
  }
}

public struct ProjectInvitePreview: Decodable {
  public let projectId: String
  public let projectName: String?
  public let invitedByName: String?
  public let status: String
  public let requiresEmailMatch: Bool
}

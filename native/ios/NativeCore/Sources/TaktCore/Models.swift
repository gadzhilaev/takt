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
  public init(access: String, refresh: String) {
    self.access = access
    self.refresh = refresh
  }
}
public struct User: Decodable, Equatable {
  public let id: String
  public let name: String
  public let email: String
}
public struct AuthEnvelope: Decodable {
  public let user: User
  public let accessToken: String
  public let refreshToken: String
}
public struct Project: Decodable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let description: String?
  public let color: String
  public let members: [ProjectMember]?
  public let isArchived: Bool?
}
public struct ProjectMember: Decodable, Hashable {
  public let userId: String
  public let role: String
  public let name: String
}
extension Project {
  public func canEdit(userID: String?) -> Bool {
    guard let userID else { return false }
    return members?.contains { $0.userId == userID && ($0.role == "admin" || $0.role == "member") }
      ?? false
  }
}
public struct Status: Decodable, Identifiable {
  public let id: String
  public let name: String
  public let color: String
  public let position: Double
  public let isDone: Bool
  enum CodingKeys: String, CodingKey { case id, name, color, position, isDone }
  public init(id: String, name: String, color: String, position: Double, isDone: Bool) {
    self.id = id
    self.name = name
    self.color = color
    self.position = position
    self.isDone = isDone
  }
}
public struct TaskPerson: Decodable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let avatarUrl: String?
}
public struct TaskAttachment: Decodable, Identifiable, Hashable {
  public let id: String
  public let filename: String
  public let contentType: String
  public let sizeBytes: Int
  public let isImage: Bool
  public let url: String
  public let previewUrl: String?
  public let createdAt: String
}
public struct TaskStatusDetails: Decodable {
  public let id: String
  public let name: String
  public let isDone: Bool
}
public struct InboxEntry: Decodable, Identifiable {
  public let id: String
  public let title: String
  public let body: String?
  public let projectId: String?
  public let projectName: String?
  public let taskId: String?
  public let createdAt: String
  public var isRead: Bool
}
public struct InboxPage: Decodable {
  public let items: [InboxEntry]
  public let total: Int
  public let unread: Int
}

public enum TaktDate {
  public static func parse(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: raw) { return date }
    formatter.formatOptions.insert(.withFractionalSeconds)
    return formatter.date(from: raw)
  }

  public static func encode(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
  }
}

public struct TaskRecord: Decodable, Identifiable {
  public let projectId: String?
  public let dueDate: String?
  public let createdAt: String?
  public let closedAt: String?
  public let id: String
  public let title: String
  public let description: String?
  public let statusId: String
  public let priority: String
  public let position: Double
  public let updatedAt: String
  public let resultText: String?
  public let status: TaskStatusDetails?
  public let assignees: [TaskPerson]?
  public let attachments: [TaskAttachment]?
  public let resultAttachments: [TaskAttachment]?
  enum CodingKeys: String, CodingKey {
    case id, title, description, priority, position, statusId, updatedAt, resultText, status,
      assignees, attachments, resultAttachments, projectId, dueDate, createdAt, closedAt
  }
  public init(
    id: String, title: String, description: String?, statusId: String, priority: String,
    position: Double, updatedAt: String, resultText: String?, status: TaskStatusDetails? = nil,
    assignees: [TaskPerson]? = nil, attachments: [TaskAttachment]? = nil,
    resultAttachments: [TaskAttachment]? = nil, projectId: String? = nil, dueDate: String? = nil
  ) {
    self.projectId = projectId
    self.dueDate = dueDate
    self.createdAt = nil
    self.closedAt = nil
    self.id = id
    self.title = title
    self.description = description
    self.statusId = statusId
    self.priority = priority
    self.position = position
    self.updatedAt = updatedAt
    self.resultText = resultText
    self.status = status
    self.assignees = assignees
    self.attachments = attachments
    self.resultAttachments = resultAttachments
  }
}
public struct Page<T: Decodable>: Decodable {
  public let items: [T]
  public let total: Int
  public let page: Int
  public let pageSize: Int
  enum CodingKeys: String, CodingKey { case items, total, page, pageSize }
  public init(items: [T], total: Int, page: Int, pageSize: Int) {
    self.items = items
    self.total = total
    self.page = page
    self.pageSize = pageSize
  }
}
public struct BoardSnapshot: Decodable {
  public let project: Project
  public let statuses: [Status]
  public let pages: [String: Page<TaskRecord>]

  public init(project: Project, statuses: [Status], pages: [String: Page<TaskRecord>]) {
    self.project = project
    self.statuses = statuses
    self.pages = pages
  }

  public func isValid(for projectID: String) -> Bool {
    let ids = Set(statuses.map(\.id))
    guard project.id == projectID, ids.count == statuses.count, ids == Set(pages.keys) else {
      return false
    }
    var seen = Set<String>()
    for (statusID, page) in pages {
      guard page.page == 1, (1...200).contains(page.pageSize), page.total >= 0,
        page.items.count == min(page.total, page.pageSize),
        page.items.allSatisfy({
          $0.projectId == projectID && $0.statusId == statusID && seen.insert($0.id).inserted
        })
      else { return false }
    }
    return true
  }
}

extension Page where T == TaskRecord {
  // A local move can leave a partly filled page. Refresh that page from its first row.
  public func merging(into current: [TaskRecord], projectID: String, statusID: String)
    -> [TaskRecord]?
  {
    guard (1...200).contains(pageSize), page == current.count / pageSize + 1,
      total >= 0, items.allSatisfy({ $0.projectId == projectID && $0.statusId == statusID })
    else { return nil }
    let offset = (page - 1) * pageSize
    guard items.count == min(pageSize, max(0, total - offset)) else { return nil }
    let result = Array(current.prefix(min(offset, total))) + items
    guard Set(result.map(\.id)).count == result.count else { return nil }
    return result
  }
}

public struct ItemsEnvelope<T: Decodable>: Decodable { public let items: [T] }
public struct ProjectEnvelope: Decodable {
  public let project: Project
  public let statuses: [Status]?
}

public struct Checkin: Decodable, Identifiable {
  public let id: String
  public let status: String
  public let project: CheckinProject?
  public let items: [CheckinItem]
}
public struct CheckinProject: Decodable {
  public let id: String
  public let name: String
}
public struct CheckinItem: Decodable, Identifiable {
  public var id: String { taskId }
  public let taskId: String
  public let title: String
  public let priority: String
  public let dueDate: String?
  public let status: CheckinStatus?
  public let answer: String?
  public let reason: String?
}
public struct CheckinStatus: Decodable {
  public let id: String
  public let name: String
  public let isDone: Bool
}
public struct CheckinCurrent: Decodable {
  public let checkins: [Checkin]
  public let pending: Int
  public let startableProjectIds: [String]
}
public struct CheckinEnvelope: Decodable { public let checkin: Checkin }

public struct DigestEnvelope: Decodable { public let digest: Digest }
public struct Digest: Decodable {
  public let project: DigestProject
  public let period: DigestPeriodInfo
  public let summary: DigestSummary
  public let done: [DigestTask]
  public let stuck: [DigestTask]
  public let overdue: [DigestTask]
  public let dueSoon: [DigestTask]
  public let bottleneck: DigestBottleneck?
  public let rhythm: DigestRhythm
  public let viewer: DigestViewer
}
public struct DigestProject: Decodable {
  public let id: String
  public let name: String
}
public struct DigestPeriodInfo: Decodable {
  public let kind: String
  public let start: String
  public let end: String
}
public struct DigestSummary: Decodable {
  public let done: Int
  public let stuck: Int
  public let overdue: Int
  public let dueSoon: Int
  public let participation: Int?
}
public struct DigestTask: Decodable, Identifiable {
  public var id: String { taskId }
  public let taskId: String
  public let title: String
  public let priority: String
  public let status: String?
  public let assignees: [String]
  public let dueDate: String?
  public let reason: String?
}
public struct DigestBottleneck: Decodable {
  public let name: String
  public let avgHours: Double
}
public struct DigestRhythm: Decodable {
  public let enabled: Bool
  public let total: Int
  public let answered: Int
}
public struct DigestViewer: Decodable {
  public let isAdmin: Bool
  public let subscribed: Bool
}

extension JSONDecoder {
  public static var takt: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
  }
}

extension TaskRecord {
  public func editFields(title: String, description: String, statusID: String?) -> [String: String]
  {
    var fields = ["expected_updated_at": updatedAt]
    if title != self.title { fields["title"] = title }
    if description != (self.description ?? "") { fields["description"] = description }
    if let statusID, statusID != self.statusId { fields["status_id"] = statusID }
    return fields
  }
}

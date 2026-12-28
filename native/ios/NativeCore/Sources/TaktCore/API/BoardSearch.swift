import Foundation

public enum BoardSearch {
  public static func matches(_ task: TaskRecord, query: String) -> Bool {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return true }
    return task.title.localizedCaseInsensitiveContains(needle)
      || (task.description ?? "").localizedCaseInsensitiveContains(needle)
  }

  static func path(projectID: String, query: String, page: Int) throws -> String {
    guard !projectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      (1...(Int.max / 50 + 1)).contains(page)
    else {
      throw APIError.server("Укажите проект и корректную страницу поиска.")
    }
    var components = URLComponents()
    components.queryItems = [
      URLQueryItem(name: "project_id", value: projectID),
      URLQueryItem(name: "search", value: literalLikeQuery(query)),
      URLQueryItem(name: "page", value: String(page)),
      URLQueryItem(name: "page_size", value: "50"),
    ]
    guard let encodedQuery = components.percentEncodedQuery else { throw APIError.invalidURL }
    let safeQuery = encodedQuery.replacingOccurrences(of: "+", with: "%2B")
    return "/api/v1/tasks?\(safeQuery)"
  }

  private static func literalLikeQuery(_ query: String) -> String {
    query.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "%", with: "\\%")
      .replacingOccurrences(of: "_", with: "\\_")
  }
}

extension TaktAPI {
  public func searchBoard(projectID: String, query: String, page: Int) async throws
    -> Page<TaskRecord>
  {
    let result = try await authorized(
      BoardSearch.path(projectID: projectID, query: query, page: page),
      as: Page<TaskRecord>.self)
    let offset = (page - 1) * 50
    let expectedCount = result.total > offset ? min(50, result.total - offset) : 0
    guard result.page == page, result.pageSize == 50, result.total >= 0,
      result.items.count == expectedCount,
      result.items.allSatisfy({ $0.projectId == projectID })
    else { throw APIError.server("Результаты поиска изменились. Обновите их.") }
    return result
  }
}

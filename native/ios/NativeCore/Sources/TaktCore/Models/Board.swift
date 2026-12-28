import Foundation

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
extension Page: Encodable where T: Encodable {}

public struct BoardSnapshot: Codable {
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

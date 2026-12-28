import Foundation

private struct CreatedProjectEnvelope: Decodable { let project: Project }

extension TaktAPI {
  public func projects(includeArchived: Bool = false) async throws -> [Project] {
    let path = includeArchived ? "/api/v1/projects?include_archived=true" : "/api/v1/projects"
    return try await authorized(path, as: ItemsEnvelope<Project>.self).items
  }
  public func boardSnapshot(projectID: String) async throws -> BoardSnapshot {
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

  public func board(projectID: String) async throws -> (Project, [Status]) {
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
  public func tasks(projectID: String, statusID: String, page: Int, pageSize: Int = 30) async throws
    -> Page<TaskRecord>
  {
    let path =
      "/api/v1/tasks?project_id=\(projectID)&status_id=\(statusID)&page=\(page)&page_size=\(pageSize)"
    return try await authorized(path, as: Page<TaskRecord>.self)
  }
  public func assignedTasks(projectID: String, ownerID: String, page: Int) async throws -> Page<
    TaskRecord
  > {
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
  public func createProject(name: String, description: String?) async throws -> Project {
    var req = request("/api/v1/projects", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
      "description": description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
      "color": "#315F72", "icon": "folder", "member_ids": [],
    ])
    return try await authorizedRequest(req, as: CreatedProjectEnvelope.self).project
  }
}

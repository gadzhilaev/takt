import Foundation

struct TaskEnvelope: Decodable { let task: TaskRecord }

extension TaktAPI {
  public func task(id: String) async throws -> TaskRecord {
    try await authorized("/api/v1/tasks/\(id)", as: TaskEnvelope.self).task
  }
  public func create(
    requestID: String, projectID: String, statusID: String, title: String, description: String,
    userID: String
  ) async throws -> TaskRecord {
    try await createTask(
      requestID: requestID, projectID: projectID, statusID: statusID, title: title,
      description: description, assigneeIDs: [userID], priority: "medium")
  }
  public func createTask(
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
  public func edit(task: TaskRecord, title: String, description: String, statusID: String? = nil)
    async throws -> TaskRecord
  {
    // One version-checked write keeps text edits and the selected column together.
    try await sendTask(
      "/api/v1/tasks/\(task.id)", method: "PATCH",
      body: task.editFields(title: title, description: description, statusID: statusID))
  }
  public func saveTask(taskID: String, expectedUpdatedAt: String, fields: [String: Any])
    async throws
    -> TaskRecord
  {
    var body = fields
    body["expected_updated_at"] = expectedUpdatedAt
    return try await sendTask("/api/v1/tasks/\(taskID)", method: "PATCH", body: body)
  }
  public func moveTask(_ move: BoardMove) async throws -> TaskRecord {
    let saved = try await sendTask(
      "/api/v1/tasks/\(move.original.id)/move", method: "POST",
      body: [
        "status_id": move.proposed.statusId, "position": move.proposed.position,
        "expected_updated_at": move.original.updatedAt,
      ])
    guard saved.id == move.original.id, saved.projectId == move.original.projectId,
      saved.statusId == move.proposed.statusId
    else { throw APIError.server("Не удалось подтвердить перенос задачи.") }
    return saved
  }
  private func sendTask(_ path: String, method: String, body: [String: Any]) async throws
    -> TaskRecord
  {
    var req = request(path, method: method)
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return try await authorizedRequest(req, as: TaskEnvelope.self).task
  }
}

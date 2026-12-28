import Foundation

extension TaktAPI {
  private struct ColumnResponse: Decodable { let status: Status }
  private struct DeletedColumn: Decodable {
    let ok: Bool
    let moved: Int
  }

  public func saveColumn(_ form: ColumnSettings, in project: String, previous: Status?) async throws
    -> Status
  {
    guard !project.isEmpty, form.valid else {
      throw APIError.server("Проверьте название и цвет столбца.")
    }
    var body = form.fields(previous: previous)
    if let previous, body.isEmpty { return previous }
    if previous == nil { body["project_id"] = project }
    let path = "/api/v1/settings/statuses" + (previous.map { "/" + $0.id } ?? "")
    var req = request(path, method: previous == nil ? "POST" : "PATCH")
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let status = try await authorizedRequest(req, as: ColumnResponse.self).status
    guard !status.id.isEmpty, previous == nil || status.id == previous?.id,
      body["name"] == nil || status.name == form.title,
      body["color"] == nil || status.color.uppercased() == form.color.uppercased(),
      body["is_done"] == nil || status.isDone == form.done
    else { throw APIError.server("Сервер не подтвердил изменения столбца.") }
    return status
  }

  public func deleteColumn(_ id: String, movingTo target: String?, total: Int, columns: [Status])
    async throws -> Int
  {
    guard ColumnSettings.canRemove(id, movingTo: target, total: total, columns: columns) else {
      throw APIError.server("Проверьте столбец для переноса задач.")
    }
    let query = target.map { "?move_to_status_id=" + $0 } ?? ""
    let req = request("/api/v1/settings/statuses/" + id + query, method: "DELETE")
    let result = try await authorizedRequest(req, as: DeletedColumn.self)
    guard result.ok, result.moved >= 0 else {
      throw APIError.server("Не удалось подтвердить удаление столбца.")
    }
    return result.moved
  }
}

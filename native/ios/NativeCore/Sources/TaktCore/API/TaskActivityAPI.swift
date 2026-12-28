import Foundation

extension TaktAPI {
  private struct ActivityList: Decodable { let items: [TaskActivity] }
  private struct DeleteResult: Decodable { let ok: Bool }

  public func taskActivity(_ id: String) async throws -> [TaskActivity] {
    try await authorized("/api/v1/tasks/\(id)/activity", as: ActivityList.self).items
  }

  public func deleteTask(_ id: String) async throws {
    let req = request("/api/v1/tasks/\(id)", method: "DELETE")
    let result = try await authorizedRequest(req, as: DeleteResult.self)
    guard result.ok else { throw APIError.server("Не удалось подтвердить удаление задачи.") }
  }
}

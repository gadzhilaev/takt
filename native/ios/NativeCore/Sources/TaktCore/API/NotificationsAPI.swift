import Foundation

extension TaktAPI {
  public func notifications(page: Int) async throws -> InboxPage {
    try await authorized("/api/v1/notifications?page=\(page)&page_size=50", as: InboxPage.self)
  }

  public func markRead(id: String) async throws {
    struct Receipt: Decodable { let ok: Bool }
    let req = request("/api/v1/notifications/\(id)/read", method: "POST")
    let receipt: Receipt = try await authorizedRequest(req, as: Receipt.self)
    guard receipt.ok else { throw APIError.server("Не удалось отметить уведомление прочитанным") }
  }
}

import Foundation

public enum APIError: LocalizedError {
  case invalidURL
  case server(String)
  case http(status: Int, code: String?, message: String)
  case staleSession
  public var errorDescription: String? {
    switch self {
    case .invalidURL: return "Проверьте адрес сервера"
    case .server(let text): return text
    case .http(_, _, let message): return message
    case .staleSession: return "Сессия изменилась. Повторите действие."
    }
  }
}

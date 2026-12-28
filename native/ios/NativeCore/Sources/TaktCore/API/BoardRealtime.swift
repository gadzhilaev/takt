import Foundation

public enum BoardSignal: Sendable, Equatable {
  case connected, changed, disconnected, reconnected
  case deleted(String)
}

/// The server checks membership before sending, but the same account can have
/// several projects open. Never invalidate the current board for an unknown id.
struct BoardEvent: Decodable {
  struct Payload: Decodable {
    let projectId: String?
    let task: Reference?
    let taskId: String?
  }
  struct Reference: Decodable { let projectId: String? }
  let event: String
  let data: Payload

  static func applies(_ bytes: Data, to projectID: String) -> Bool {
    signal(bytes, to: projectID) != nil
  }

  static func signal(_ bytes: Data, to projectID: String) -> BoardSignal? {
    guard !projectID.isEmpty, let change = try? JSONDecoder.takt.decode(Self.self, from: bytes),
      change.event.hasPrefix("task.") || change.event.hasPrefix("column.")
    else { return nil }
    let ids = [change.data.projectId, change.data.task?.projectId].compactMap { $0 }
    guard !ids.isEmpty && ids.allSatisfy({ $0 == projectID }) else { return nil }
    if change.event == "task.deleted", let id = change.data.taskId, !id.isEmpty {
      return .deleted(id)
    }
    return .changed
  }
}

struct ReconnectDelay {
  private var seconds = 1

  mutating func next() -> UInt64 {
    defer { seconds = min(30, seconds * 2) }
    return UInt64(seconds) * 1_000_000_000
  }

  mutating func reset() { seconds = 1 }
}

extension TaktAPI {
  static func boardRequest(base: URL, access: String) -> URLRequest? {
    guard !access.isEmpty, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false),
      let host = parts.host, parts.user == nil, parts.password == nil
    else { return nil }
    switch parts.scheme {
    case "https": parts.scheme = "wss"
    case "http" where ["localhost", "127.0.0.1", "::1"].contains(host): parts.scheme = "ws"
    default: return nil
    }
    parts.path = "/ws"
    parts.query = nil
    parts.fragment = nil
    guard let url = parts.url else { return nil }
    var request = URLRequest(url: url)
    request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
    return request
  }

  public func boardSignals(projectID: String) -> AsyncStream<BoardSignal> {
    let version = generation
    return AsyncStream(bufferingPolicy: .bufferingNewest(4)) { continuation in
      let worker = Task {
        await self.followBoard(projectID, version: version, continuation: continuation)
        continuation.finish()
      }
      continuation.onTermination = { _ in worker.cancel() }
    }
  }

  private func followBoard(
    _ projectID: String, version: UInt64, continuation: AsyncStream<BoardSignal>.Continuation
  ) async {
    var delay = ReconnectDelay()
    var retrying = false
    while !Task.isCancelled, let credentials = await vault.load(), version == generation,
      let request = Self.boardRequest(base: baseURL, access: credentials.access)
    {
      let socket = urlSession.webSocketTask(with: request)
      socket.maximumMessageSize = 2 * 1024 * 1024
      do {
        try await withTaskCancellationHandler {
          socket.resume()
          defer { socket.cancel(with: .goingAway, reason: nil) }
          try await socket.confirmConnection()
          guard version == generation, !Task.isCancelled else { return }
          delay.reset()
          continuation.yield(retrying ? .reconnected : .connected)
          retrying = false
          while !Task.isCancelled {
            let frame = try await socket.receive()
            guard version == generation, !Task.isCancelled else { return }
            let bytes: Data
            switch frame {
            case .data(let data): bytes = data
            case .string(let value): bytes = Data(value.utf8)
            @unknown default: continue
            }
            if let signal = BoardEvent.signal(bytes, to: projectID) { continuation.yield(signal) }
          }
        } onCancel: {
          socket.cancel(with: .goingAway, reason: nil)
        }
        return
      } catch {
        guard version == generation, !Task.isCancelled else { return }
        if !retrying { continuation.yield(.disconnected) }
        retrying = true
        // The socket endpoint rejects expired access tokens before the upgrade.
        // Re-use the regular HTTP session rotation and its account change checks.
        if let status = (socket.response as? HTTPURLResponse)?.statusCode,
          [401, 403].contains(status)
        {
          _ = try? await restore()
        }
        do { try await Task.sleep(nanoseconds: delay.next()) } catch { return }
      }
    }
  }
}

extension URLSessionWebSocketTask {
  fileprivate func confirmConnection() async throws {
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
      sendPing { error in
        if let error { reply.resume(throwing: error) } else { reply.resume() }
      }
    }
  }
}

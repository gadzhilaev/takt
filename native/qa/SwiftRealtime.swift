import Foundation
import TaktCore

/// Use two sessions on the disposable backend. A server-side disconnect must
/// not require closing the board or an explicit refresh from the reader.
func checkBoardStream(api: TaktAPI, owner: String, password: String) async throws {
  let base = await api.baseURL
  guard base.host == "127.0.0.1" else { throw QA.mismatch }
  let writer = TaktAPI(baseURL: base, vault: MemoryVault())
  _ = try await writer.login(email: "qa-native@example.com", password: password)
  let project = try await writer.createProject(name: "[E2E] Realtime", description: "")
  let snapshot = try await writer.boardSnapshot(projectID: project.id)
  guard let column = snapshot.statuses.first else { throw QA.mismatch }
  try await withThrowingTaskGroup(of: Void.self) { group in
    group.addTask {
      var updates = await api.boardSignals(projectID: project.id).makeAsyncIterator()
      try verify(await updates.next() == .connected)
      for attempt in 0...1 {
        if attempt == 1 {
          var request = URLRequest(
            url: base.appendingPathComponent("qa-session/disconnect-board/\(owner)"))
          request.httpMethod = "POST"
          let (_, response) = try await URLSession.shared.data(for: request)
          try verify((response as? HTTPURLResponse)?.statusCode == 204)
          try verify(await updates.next() == .disconnected)
          try verify(await updates.next() == .reconnected)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let sent = try await writer.createTask(
          requestID: UUID().uuidString, projectID: project.id, statusID: column.id,
          title: "Тест синхронизации \(attempt)", description: "",
          assigneeIDs: [owner], priority: "medium")
        try verify(await updates.next() == .changed)
        let received = try await api.boardSnapshot(projectID: project.id)
        try verify(received.pages[column.id]?.items.contains(where: { $0.id == sent.id }) == true)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("WS writer → signal → snapshot", Int(elapsed * 1000), "ms")
        try verify(elapsed < 2)
        try await writer.deleteTask(sent.id)
        try verify(await updates.next() == .deleted(sent.id))
      }
    }
    group.addTask {
      try await Task.sleep(nanoseconds: 20_000_000_000)
      throw QA.mismatch
    }
    defer { group.cancelAll() }
    _ = try await group.next()
  }
  await writer.logout()
}

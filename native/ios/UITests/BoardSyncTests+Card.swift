import XCTest

extension BoardSyncTests {
  func checkMetadata(_ app: XCUIApplication, project: String, task: String, card: XCUIElement)
    async throws
  {
    let path = "api/v1/tasks/\(task)"
    let snapshot = try await request(path)
    let version = try XCTUnwrap((snapshot["task"] as? [String: Any])?["updated_at"] as? String)
    let deadline = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3960))
    _ = try await request(
      path, ["due_date": deadline, "expected_updated_at": version], method: "PATCH")
    let response = try await request("api/v1/rhythm/checkins/start?project_id=\(project)", [:])
    let checkin = try XCTUnwrap((response["checkin"] as? [String: Any])?["id"] as? String)
    let reason = "Жду подтверждения от коллег"
    _ = try await request(
      "api/v1/rhythm/checkins/\(checkin)/answer",
      [
        "answers": [["task_id": task, "answer": "blocked", "reason": reason]]
      ])
    let blocked = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", reason)).firstMatch
    XCTAssertTrue(blocked.waitForExistence(timeout: 10))
    XCTAssertTrue(blocked.label.contains("Застряла"))
    XCTAssertTrue(blocked.label.contains("просрочено"))
    XCTAssertTrue(card.isHittable)
    attach("card-blocked")
    let updated = try await request(path)
    let remote = try XCTUnwrap(updated["task"] as? [String: Any])
    let future = ISO8601DateFormatter().string(from: Date().addingTimeInterval(7500))
    _ = try await request(
      path,
      [
        "due_date": future, "expected_updated_at": try XCTUnwrap(remote["updated_at"] as? String),
      ], method: "PATCH")
    let normal = app.buttons.matching(NSPredicate(format: "label CONTAINS 'до сдачи'")).firstMatch
    XCTAssertTrue(normal.waitForExistence(timeout: 10))
    XCTAssertFalse(normal.label.contains("просрочено"))
    attach("card-deadline")
  }
}

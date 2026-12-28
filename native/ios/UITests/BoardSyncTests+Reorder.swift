import XCTest

extension BoardSyncTests {
  func checkReorder(
    _ app: XCUIApplication, project: String, column: String, owner: String
  ) async throws {
    func add(_ title: String) async throws -> String {
      let response = try await request(
        "api/v1/tasks",
        [
          "project_id": project, "status_id": column, "assignee_ids": [owner],
          "request_id": UUID().uuidString, "title": title, "description": "",
          "priority": "medium", "label_names": [],
        ])
      return try XCTUnwrap((response["task"] as? [String: Any])?["id"] as? String)
    }
    func order() async throws -> [String] {
      let response = try await request(
        "api/v1/tasks?project_id=\(project)&status_id=\(column)&page=1&page_size=30")
      let items = try XCTUnwrap(response["items"] as? [[String: Any]])
      return items.compactMap { $0["id"] as? String }
    }
    let one = "Проверить программу"
    let two = "Собрать заявки"
    let first = try await add(one)
    let second = try await add(two)
    let lower = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", one)).firstMatch
    let upper = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", two)).firstMatch
    XCTAssertTrue(lower.waitForExistence(timeout: 12))
    XCTAssertTrue(upper.waitForExistence(timeout: 12))
    XCTAssertGreaterThan(lower.frame.midY, upper.frame.midY)
    let before = try await order()
    XCTAssertEqual(before, [second, first])
    attach("reorder-before")
    let from = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
    let to = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16))
    from.press(forDuration: 0.72, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
    var after = try await order()
    for _ in 0..<20 where after == before {
      try await Task.sleep(nanoseconds: 200_000_000)
      after = try await order()
    }
    XCTAssertEqual(after, [first, second])
    XCTAssertLessThan(lower.frame.midY, upper.frame.midY)
    attach("reorder-after")
    let back = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let last = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.84))
    back.press(forDuration: 0.72, thenDragTo: last, withVelocity: .slow, thenHoldForDuration: 0.25)
    var final = try await order()
    for _ in 0..<20 where final != before {
      try await Task.sleep(nanoseconds: 200_000_000)
      final = try await order()
    }
    XCTAssertEqual(final, before)
    XCTAssertGreaterThan(lower.frame.midY, upper.frame.midY)
    attach("reorder-back")
  }
}

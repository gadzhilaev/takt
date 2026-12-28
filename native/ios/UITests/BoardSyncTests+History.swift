import XCTest

extension BoardSyncTests {
  func checkRemoteDeletion(_ app: XCUIApplication, card: XCUIElement, id: String) async throws {
    card.tap()
    let close = app.buttons["Закрыть задачу"]
    XCTAssertTrue(close.waitForExistence(timeout: 10))
    _ = try await request("api/v1/tasks/\(id)", [:], method: "DELETE")
    let notice = app.alerts["Задача удалена"]
    XCTAssertTrue(notice.waitForExistence(timeout: 7))
    attach("task-deleted-elsewhere")
    notice.buttons["Вернуться на доску"].tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 7))
    XCTAssertTrue(card.waitForNonExistence(timeout: 7))
    attach("task-removed-from-board")
  }

  func checkHistory(
    _ app: XCUIApplication, card: XCUIElement, id: String, columns: [[String: Any]], project: String
  ) async throws {
    let path = "api/v1/tasks/\(id)"
    let second = try XCTUnwrap(columns[1]["name"] as? String)
    for index in [1, 0] {
      let envelope = try await request(path)
      let item = try XCTUnwrap(envelope["task"] as? [String: Any])
      let target = try XCTUnwrap(columns[index]["id"] as? String)
      _ = try await request(
        path + "/move",
        [
          "position": 0, "status_id": target,
          "expected_updated_at": try XCTUnwrap(item["updated_at"] as? String),
        ])
    }
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    card.tap()
    let close = app.buttons["Закрыть задачу"]
    XCTAssertTrue(close.waitForExistence(timeout: 10))
    let history = app.buttons["История"]
    func reveal(_ node: XCUIElement) {
      for _ in 0..<4 where !node.isHittable { app.swipeUp() }
      XCTAssertTrue(node.isHittable)
    }
    let author = app.descendants(matching: .any)["task-author"].firstMatch
    reveal(author)
    XCTAssertTrue(author.label.contains("Автор: QA Native"))
    XCTAssertTrue(author.label.contains("сегодня в") || author.label.contains("вчера в"))
    attach("task-author")
    reveal(history)
    history.tap()
    let entry = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", second))
      .firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 6))
    reveal(entry)
    attach("task-history")
    let remove = app.buttons["Удалить задачу"]
    reveal(remove)
    remove.tap()
    let confirm = app.buttons["Удалить"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    attach("task-confirm")
    app.buttons["Отмена"].firstMatch.tap()
    XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
    XCTAssertTrue(close.exists)
    _ = try await request(path)
    remove.tap()
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 8))
    XCTAssertTrue(card.waitForNonExistence(timeout: 7))
    let board = try await request("api/v1/projects/\(project)/board")
    let pages = try XCTUnwrap(board["pages"] as? [String: [String: Any]])
    XCTAssertEqual(pages.values.compactMap { $0["total"] as? Int }.reduce(0, +), 0)
    attach("task-deleted")
  }
}

import XCTest

extension BoardSyncTests {
  func checkColumns(
    _ app: XCUIApplication, project: String, task: String, original: [String: Any],
    card: XCUIElement
  ) async throws {
    let source = try XCTUnwrap(original["id"] as? String)
    let name = try XCTUnwrap(original["name"] as? String)
    let boardPath = "api/v1/projects/\(project)/board"
    let taskPath = "api/v1/tasks/\(task)"
    let field = app.textFields["Название столбца"]
    let save = app.buttons["Сохранить столбец"]
    func add() {
      app.buttons["Действия с доской"].tap()
      let button = app.buttons["Добавить столбец"].firstMatch
      XCTAssertTrue(button.waitForExistence(timeout: 5))
      button.tap()
      XCTAssertTrue(field.waitForExistence(timeout: 6))
    }
    func configure(_ title: String) {
      let button = app.buttons["Настроить столбец «\(title)»"]
      XCTAssertTrue(button.waitForExistence(timeout: 10))
      button.tap()
      XCTAssertTrue(field.waitForExistence(timeout: 5))
    }
    add()
    XCTAssertFalse(save.isEnabled)
    app.buttons["Отменить изменения"].tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    add()
    field.tap()
    field.typeText("QA\n")
    XCTAssertTrue(save.isEnabled)
    attach("column-new")
    save.tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    configure("QA")
    field.tap()
    field.typeText("2\n")
    app.buttons["Красный"].tap()
    app.switches["Завершающий столбец"].firstMatch.tap()
    attach("column-edited")
    save.tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    let state = try await request(boardPath)
    let all = try XCTUnwrap(state["statuses"] as? [[String: Any]])
    let destination = try XCTUnwrap(all.first { $0["name"] as? String == "QA2" })
    let key = try XCTUnwrap(destination["id"] as? String)
    XCTAssertEqual(destination["color"] as? String, "#C45C4A")
    XCTAssertEqual(destination["is_done"] as? Bool, true)
    let data = try await request(taskPath)
    let version = try XCTUnwrap((data["task"] as? [String: Any])?["updated_at"] as? String)
    _ = try await request(
      taskPath + "/move",
      [
        "position": 0, "status_id": key, "expected_updated_at": version,
      ])
    XCTAssertTrue(card.waitForExistence(timeout: 9))
    configure("QA2")
    let target = app.buttons["Куда перенести задачи"]
    let remove = app.buttons["Удалить столбец"]
    for _ in 0..<3 where !target.isHittable { app.swipeUp() }
    XCTAssertFalse(remove.isEnabled)
    target.tap()
    app.buttons[name].firstMatch.tap()
    for _ in 0..<3 where !remove.isHittable { app.swipeUp() }
    remove.tap()
    let confirm = app.alerts.buttons["Удалить"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    attach("column-confirm")
    confirm.tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    XCTAssertTrue(card.waitForExistence(timeout: 7))
    let snapshot = try await request(taskPath)
    let returned = try XCTUnwrap(snapshot["task"] as? [String: Any])
    XCTAssertEqual(returned["status_id"] as? String, source)
    XCTAssertNil(returned["closed_at"] as? String)
    let final = try await request(boardPath)
    XCTAssertEqual((final["statuses"] as? [[String: Any]])?.count, all.count - 1)
    attach("column-deleted")
  }
}

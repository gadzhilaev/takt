import XCTest

extension BoardSyncTests {
  func checkProjects(_ app: XCUIApplication, project: String, title: String) async throws {
    func menu(_ title: String) -> XCUIElement {
      app.buttons["Действия проекта «\(title)»"].firstMatch
    }
    func select(_ title: String, _ option: String) {
      let button = menu(title)
      XCTAssertTrue(button.waitForExistence(timeout: 10))
      button.tap()
      let choice = app.buttons[option].firstMatch
      XCTAssertTrue(choice.waitForExistence(timeout: 5))
      if option == "Выйти из проекта" {
        XCTAssertFalse(app.buttons["Переименовать"].exists)
        XCTAssertFalse(app.buttons["Удалить проект"].exists)
      } else {
        XCTAssertFalse(app.buttons["Выйти из проекта"].exists)
      }
      choice.tap()
    }
    func tap(_ title: String) {
      let control = app.buttons[title].firstMatch
      XCTAssertTrue(control.waitForExistence(timeout: 7))
      control.tap()
    }
    func projects() async throws -> [[String: Any]] {
      let result = try await request("api/v1/projects")
      return try XCTUnwrap(result["items"] as? [[String: Any]])
    }
    select(title, "Участники")
    XCTAssertTrue(app.staticTexts["Администратор"].firstMatch.waitForExistence(timeout: 7))
    attach("project-members")
    tap("Готово")
    select(title, "Переименовать")
    tap("Очистить название")
    XCTAssertFalse(app.buttons["Сохранить"].firstMatch.isEnabled)
    tap("Отмена")
    select(title, "Переименовать")
    tap("Очистить название")
    let field = app.textFields["Название"].firstMatch
    field.tap()
    field.typeText("2027")
    tap("Сохранить")
    XCTAssertTrue(menu("2027").waitForExistence(timeout: 8))
    let changed = try await projects()
    XCTAssertEqual(changed.first { $0["id"] as? String == project }?["name"] as? String, "2027")
    attach("project-renamed")
    select("2027", "Удалить проект")
    XCTAssertTrue(app.buttons["Удалить безвозвратно"].waitForExistence(timeout: 6))
    attach("project-delete")
    tap("Отмена")
    select("2027", "Удалить проект")
    tap("Удалить безвозвратно")
    XCTAssertTrue(menu("2027").waitForNonExistence(timeout: 8))
    let kept = try await projects()
    XCTAssertEqual(kept.compactMap { $0["name"] as? String }, ["Практикум"])
    XCTAssertTrue(menu("Практикум").waitForExistence(timeout: 6))
    attach("project-deleted")
    select("Практикум", "Выйти из проекта")
    tap("Подтвердить выход")
    XCTAssertTrue(app.staticTexts["Начните с проекта"].waitForExistence(timeout: 9))
    let after = try await projects()
    XCTAssertTrue(after.isEmpty)
    attach("project-left")
  }
}

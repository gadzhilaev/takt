import XCTest

extension BoardSyncTests {
  func checkSearch(_ app: XCUIApplication) {
    app.buttons["Действия с доской"].tap()
    let action = app.buttons["Поиск задач"].firstMatch
    XCTAssertTrue(action.waitForExistence(timeout: 8))
    action.tap()
    let input = app.textFields["board-search"]
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    func find(_ text: String) {
      input.tap()
      input.typeText(text + "\n")
    }
    let clear = app.buttons["Сбросить поиск"]
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Задача 999'")).firstMatch
    find("999")
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    attach("search-title")
    clear.tap()
    XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    find("7351")
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    XCTAssertTrue(card.isHittable)
    attach("search-description")
    clear.tap()
    find("1000")
    let finished = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Задача 1000'"))
      .firstMatch
    XCTAssertTrue(finished.waitForExistence(timeout: 10))
    XCTAssertTrue(finished.label.contains("5 ч., 47 мин."))
    XCTAssertFalse(finished.label.contains("до сдачи"))
    XCTAssertFalse(finished.label.contains("просрочено"))
    attach("search-completed")
    clear.tap()
    find("404404")
    XCTAssertTrue(app.staticTexts["Задачи не найдены"].waitForExistence(timeout: 10))
    attach("search-empty")
    clear.tap()
    XCTAssertTrue(
      app.staticTexts["Введите название или часть описания задачи."].waitForExistence(timeout: 5))
    app.buttons["Закрыть поиск"].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 6))
    let longCard = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Проверить программу'"))
      .firstMatch
    XCTAssertTrue(longCard.waitForExistence(timeout: 7))
    let complete = String(String(repeating: "Проверить программу 📌 ", count: 10).prefix(200))
    XCTAssertTrue(longCard.label.contains(complete))
    let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Задача 5'")).firstMatch
    XCTAssertTrue(next.waitForExistence(timeout: 7))
    XCTAssertTrue(next.isHittable)
    XCTAssertLessThanOrEqual(longCard.frame.maxY, next.frame.minY)
    attach("search-closed")
  }
}

import XCTest

@testable import TaktCore

final class BoardSearchTests: XCTestCase {
  func testPathEncodesQueryAndProjectAsUTF8QueryItems() throws {
    let path = try BoardSearch.path(
      projectID: "проект & #?", query: "ёж + 50%_\\ & #? тест", page: 2)
    XCTAssertTrue(path.contains("%2B"))
    let components = try XCTUnwrap(URLComponents(string: "https://example.org\(path)"))
    XCTAssertEqual(components.path, "/api/v1/tasks")
    XCTAssertEqual(
      components.queryItems,
      [
        URLQueryItem(name: "project_id", value: "проект & #?"),
        URLQueryItem(name: "search", value: "ёж + 50\\%\\_\\\\ & #? тест"),
        URLQueryItem(name: "page", value: "2"),
        URLQueryItem(name: "page_size", value: "50"),
      ])
  }

  func testPathRejectsEmptyProjectAndInvalidPage() {
    XCTAssertThrowsError(try BoardSearch.path(projectID: "  ", query: "x", page: 1))
    XCTAssertThrowsError(try BoardSearch.path(projectID: "project", query: "x", page: 0))
  }

  func testMatchesTitleAndDescriptionWithoutCaseSensitivity() {
    let task = TaskRecord(
      id: "task", title: "Починить ДОСКУ", description: "Нужен быстрый поиск", statusId: "s",
      priority: "medium", position: 0, updatedAt: "v", resultText: nil)
    XCTAssertTrue(BoardSearch.matches(task, query: "доску"))
    XCTAssertTrue(BoardSearch.matches(task, query: "БЫСТРЫЙ"))
    XCTAssertTrue(BoardSearch.matches(task, query: "   "))
    XCTAssertFalse(BoardSearch.matches(task, query: "отчёт"))
  }
}

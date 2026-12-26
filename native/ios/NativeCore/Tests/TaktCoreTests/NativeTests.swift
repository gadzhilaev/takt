import XCTest

@testable import TaktCore

final class NativeTests: XCTestCase {
  func testLoginAndRefreshDecodeSnakeCaseTokens() throws {
    let data = Data(
      #"{"user":{"id":"u1","name":"Пользователь","email":"user@example.test"},"access_token":"access-value","refresh_token":"refresh-value","token_type":"bearer"}"#
        .utf8
    )
    let auth = try JSONDecoder.takt.decode(AuthEnvelope.self, from: data)
    XCTAssertEqual(auth.accessToken, "access-value")
    XCTAssertEqual(auth.refreshToken, "refresh-value")
    XCTAssertEqual(auth.user.id, "u1")
  }

  func testProjectListDecodesActualItemsEnvelope() throws {
    let data = Data(
      ##"{"items":[{"id":"p1","name":"Проект","description":null,"color":"#315F72"}]}"##.utf8)
    let projects = try JSONDecoder.takt.decode(ItemsEnvelope<Project>.self, from: data).items
    XCTAssertEqual(projects.map(\.id), ["p1"])
  }

  func testBoardPageDecodesServerPaginationShape() throws {
    let data = Data(
      #"{"items":[{"id":"t1","title":"Проверить","description":null,"status_id":"s1","priority":"medium","position":-1024,"updated_at":"2026-12-24T10:00:00Z","result_text":"Готово"}],"total":61,"page":2,"page_size":30}"#
        .utf8)
    let page = try JSONDecoder.takt.decode(Page<TaskRecord>.self, from: data)
    XCTAssertEqual(page.items.count, 1)
    XCTAssertEqual(page.total, 61)
    XCTAssertEqual(page.pageSize, 30)
    XCTAssertEqual(page.items[0].resultText, "Готово")
  }

  func testNewServerFieldsMayBeMissing() throws {
    let data = Data(
      #"{"id":"t1","title":"Задача","description":null,"status_id":"s1","priority":"medium","position":0,"updated_at":"2026-12-24T10:00:00Z"}"#
        .utf8)
    let task = try JSONDecoder.takt.decode(TaskRecord.self, from: data)
    XCTAssertNil(task.resultText)
  }

  func testStatusUsesSnakeCaseFields() throws {
    let data = Data(
      ##"{"id":"s1","name":"Готово","color":"#315F72","position":2,"is_done":true}"##.utf8)
    let status = try JSONDecoder.takt.decode(Status.self, from: data)
    XCTAssertTrue(status.isDone)
  }

  func testChangingColumnsAndEditingUsesOneVersionedPatch() {
    let task = TaskRecord(
      id: "1", title: "Тема", description: nil, statusId: "todo",
      priority: "medium", position: 0, updatedAt: "version1", resultText: nil)
    XCTAssertEqual(
      task.editFields(title: "Новая тема", description: "Детали", statusID: "done"),
      [
        "title": "Новая тема", "description": "Детали", "status_id": "done",
        "expected_updated_at": "version1",
      ])
    XCTAssertEqual(
      task.editFields(title: "Тема", description: "", statusID: "todo"),
      ["expected_updated_at": "version1"])
  }
}

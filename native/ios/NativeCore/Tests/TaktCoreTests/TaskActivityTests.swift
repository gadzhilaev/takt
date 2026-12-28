import XCTest

@testable import TaktCore

final class TaskActivityTests: XCTestCase {
  private func decode<T: Decodable>(_ text: String) throws -> T {
    try JSONDecoder.takt.decode(T.self, from: Data(text.utf8))
  }

  func testDeleteNeedsAuthorMembershipAndCorrectProject() throws {
    let task: TaskRecord = try decode(
      #"{"id":"t","author_id":"me","project_id":"p","title":"Тест","status_id":"s","priority":"medium","position":0,"updated_at":"v"}"#
    )
    func project(_ id: String, _ role: String) throws -> Project {
      try decode(
        #"{"id":"\#(id)","name":"Работа","color":"blue","members":[{"user_id":"me","role":"\#(role)","name":"Я"},{"user_id":"other","role":"admin","name":"Олег"}]}"#
      )
    }
    XCTAssertTrue(task.canDelete(userID: "me", in: try project("p", "member")))
    XCTAssertFalse(task.canDelete(userID: "me", in: try project("p", "viewer")))
    XCTAssertFalse(task.canDelete(userID: "other", in: try project("p", "admin")))
    XCTAssertFalse(task.canDelete(userID: "me", in: try project("other", "member")))
  }

  func testActivityUsesResolvedNamesAndServerSummary() throws {
    func activity(_ text: String) throws -> TaskActivity {
      try decode(
        #"{"id":"activity","action":"moved","field":"status_id","old_label":"План","new_label":"Готово","summary":"\#(text)","user":{"id":"m","name":"Аня"},"created_at":"2026-07-14T04:30:01.223Z"}"#
      )
    }
    XCTAssertEqual(try activity("  Сменила столбец ").title, "Сменила столбец")
    let event = try activity("")
    XCTAssertEqual(event.title, "Перенос: План → Готово")
    XCTAssertTrue(event.belongsInHistory)
    XCTAssertEqual(event.user.name, "Аня")
    XCTAssertNotNil(TaktDate.parse(event.createdAt))
  }

  func testCheckinsAppearButOrdinaryChangesStayHidden() throws {
    func event(_ action: String) throws -> TaskActivity {
      try decode(
        #"{"id":"a","action":"\#(action)","summary":"ok","user":{"id":"m","name":"Аня"},"created_at":"2026-07-14T04:30:01Z"}"#
      )
    }
    XCTAssertTrue(try event("checkin").belongsInHistory)
    XCTAssertTrue(try event("status_changed").belongsInHistory)
    XCTAssertFalse(try event("created").belongsInHistory)
    XCTAssertFalse(try event("updated").belongsInHistory)
  }

  func testNetworkFailureIsReadableAndNeverLooksLikeDeletion() {
    let error = URLError(.cannotConnectToHost)
    XCTAssertTrue(TaskActionError.message(error).contains("подключение"))
    XCTAssertFalse(TaskActionError.missing(error))
    XCTAssertFalse(TaskActionError.missing(APIError.http(status: 403, code: nil, message: "")))
    XCTAssertTrue(TaskActionError.missing(APIError.http(status: 404, code: nil, message: "")))
  }
}

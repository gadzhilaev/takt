import XCTest

extension BoardSyncTests {
  func checkInvitation(_ app: XCUIApplication, password: String) async throws {
    let recipient = bearer
    let recipientAccount = try await request("api/v1/auth/me")
    let recipientID = try XCTUnwrap((recipientAccount["user"] as? [String: Any])?["id"] as? String)
    let colleague = try await request(
      "api/v1/auth/login",
      [
        "email": "qa-colleague@example.com", "password": password,
      ])
    bearer = try XCTUnwrap(colleague["access_token"] as? String)
    XCTAssertNotEqual((colleague["user"] as? [String: Any])?["id"] as? String, recipientID)
    let project = try await request(
      "api/v1/projects",
      [
        "name": "Творческая мастерская", "icon": "folder", "color": "#315F72", "member_ids": [],
      ])
    let id = try XCTUnwrap((project["project"] as? [String: Any])?["id"] as? String)
    let board = try await request("api/v1/projects/\(id)/board")
    let column = try XCTUnwrap((board["statuses"] as? [[String: Any]])?.first?["name"] as? String)
    let invitation = try await request("api/v1/projects/\(id)/invites", [:])
    let token = try XCTUnwrap((invitation["invite"] as? [String: Any])?["token"] as? String)
    bearer = recipient
    let current = try await request("api/v1/auth/me")
    XCTAssertEqual((current["user"] as? [String: Any])?["id"] as? String, recipientID)
    // Deliver the local fixture to the same URL handler before authentication.
    // OS domain association requires signing and a device, tested separately.
    app.launchEnvironment["TAKT_UI_INVITE"] = "https://taktapp.ru/invite/" + token
    app.launch()
    defer { app.terminate() }
    let accept = app.buttons["Принять приглашение"].firstMatch
    XCTAssertTrue(accept.waitForExistence(timeout: 25))
    XCTAssertTrue(
      app.staticTexts["Творческая мастерская"].firstMatch.waitForExistence(timeout: 5),
      "Invitation preview title")
    let before = try await request("api/v1/projects")
    let projects = try XCTUnwrap(before["items"] as? [[String: Any]])
    XCTAssertFalse(projects.contains { $0["id"] as? String == id }, "Still outside before joining")
    attach("invite-preview")
    accept.tap()
    let button = app.buttons["Добавить задачу в «\(column)»"]
    XCTAssertTrue(button.waitForExistence(timeout: 20), "Expected joined project board")
    let snapshot = try await request("api/v1/projects/\(id)/board")
    XCTAssertEqual((snapshot["project"] as? [String: Any])?["id"] as? String, id)
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Творческая мастерская"))
        .firstMatch.exists)
    attach("invite-board")
  }
}

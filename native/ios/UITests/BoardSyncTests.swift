import Foundation
import XCTest

/// A provisioned simulator account keeps this scenario independent of the
/// keyboard and login UI. The second session uses the normal Takt REST API.
@MainActor
final class BoardSyncTests: XCTestCase {
  private var base = URL(string: "http://127.0.0.1")!
  private var bearer = ""

  private func request(_ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
    var request = URLRequest(url: base.appendingPathComponent(path))
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("ios", forHTTPHeaderField: "X-Client-Platform")
    if !bearer.isEmpty {
      request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
    }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, reply) = try await URLSession.shared.data(for: request)
    let status = try XCTUnwrap((reply as? HTTPURLResponse)?.statusCode)
    XCTAssertTrue((200..<300).contains(status), "Local API \(path) · \(status)")
    if data.isEmpty { return [:] }
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  func testLiveBoardAndOfflineRelaunch() async throws {
    continueAfterFailure = false
    let env = ProcessInfo.processInfo.environment
    let port = try XCTUnwrap(env["TAKT_LOCAL_QA_PORT"].flatMap(UInt16.init))
    base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
    let account = try await request(
      "api/v1/auth/login",
      [
        "email": "qa-native@example.com", "password": try XCTUnwrap(env["TAKT_LOCAL_QA_PASSWORD"]),
      ])
    bearer = try XCTUnwrap(account["access_token"] as? String)
    let owner = try XCTUnwrap((account["user"] as? [String: Any])?["id"] as? String)
    let title = "Весенний семестр"
    let created = try await request(
      "api/v1/projects",
      [
        "name": title, "description": "", "color": "#315F72", "icon": "folder", "member_ids": [],
      ])
    let project = try XCTUnwrap((created["project"] as? [String: Any])?["id"] as? String)
    let board = try await request("api/v1/projects/\(project)/board")
    let columns = try XCTUnwrap(board["statuses"] as? [[String: Any]])
    let column = try XCTUnwrap(columns.first?["id"] as? String)
    let name = try XCTUnwrap(columns.first?["name"] as? String)

    let app = XCUIApplication()
    app.launchEnvironment["TAKT_API_BASE"] = base.absoluteString
    app.launchEnvironment["TAKT_UI_TEST"] = "1"
    app.launchEnvironment["TAKT_UI_BOARD"] = "1"
    app.launch()
    defer { app.terminate() }
    let link = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 20), "Expected seeded project")
    link.tap()
    let addTask = app.buttons["Добавить задачу в «\(name)»"]
    XCTAssertTrue(addTask.waitForExistence(timeout: 15), "Expected first column")
    attach("board-empty")
    let taskTitle = "Подготовить отчёт за семестр"
    let start = ProcessInfo.processInfo.systemUptime
    _ = try await request(
      "api/v1/tasks",
      [
        "project_id": project, "status_id": column, "assignee_ids": [owner],
        "request_id": UUID().uuidString, "title": taskTitle, "description": "", "priority": "high",
        "label_names": [],
      ])
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", taskTitle)).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 2), "Expected live update without a tap")
    XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
    attach("board-updated")
    app.terminate()
    _ = try await request("qa-session/stop-server", [:])
    app.launchEnvironment.removeValue(forKey: "TAKT_UI_BOARD")
    app.launch()
    XCTAssertTrue(card.waitForExistence(timeout: 10), "Expected a cached task on cold start")
    let offline = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Нет сети'"))
      .firstMatch
    XCTAssertTrue(offline.waitForExistence(timeout: 12), "Expected offline state")
    attach("board-offline")
  }

  private func attach(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "takt-\(name)"
    shot.lifetime = .keepAlways
    add(shot)
  }
}

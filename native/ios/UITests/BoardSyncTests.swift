import Foundation
import XCTest

/// A provisioned simulator account keeps this scenario independent of the
/// keyboard and login UI. The second session uses the normal Takt REST API.
@MainActor
final class BoardSyncTests: XCTestCase {
  private var base = URL(string: "http://127.0.0.1")!
  var bearer = ""

  func request(_ path: String, _ body: [String: Any]? = nil, method: String = "POST")
    async throws -> [String: Any]
  {
    let parts = path.split(separator: "?", maxSplits: 1)
    var endpoint = try XCTUnwrap(
      URLComponents(
        url: base.appendingPathComponent(String(parts[0])), resolvingAgainstBaseURL: true))
    if parts.count == 2 { endpoint.percentEncodedQuery = String(parts[1]) }
    var request = URLRequest(url: try XCTUnwrap(endpoint.url))
    // The test runner switches two bearer identities. Cookies would keep the
    // last desktop-style login even after restoring the recipient's bearer.
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("ios", forHTTPHeaderField: "X-Client-Platform")
    if !bearer.isEmpty {
      request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
    }
    if let body {
      request.httpMethod = method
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
    let large = env["TAKT_LOCAL_QA_DATASET"] == "large"
    let reorder = env["TAKT_LOCAL_QA_SCENARIO"] == "reorder"
    let cardDetails = env["TAKT_LOCAL_QA_SCENARIO"] == "card"
    let manageColumns = env["TAKT_LOCAL_QA_SCENARIO"] == "columns"
    let remoteDelete = env["TAKT_LOCAL_QA_SCENARIO"] == "remote-delete"
    let history = env["TAKT_LOCAL_QA_SCENARIO"] == "history"
    let drag = env["TAKT_LOCAL_QA_SCENARIO"] == "drag"
    let web = env["TAKT_LOCAL_QA_SCENARIO"] == "web"
    let title = web ? "[E2E] Playwright" : large ? "00 · Весенний семестр" : "Весенний семестр"
    let project: String
    if large {
      let list = try await request("api/v1/projects")
      let projects = try XCTUnwrap(list["items"] as? [[String: Any]])
      XCTAssertEqual(projects.count, 30)
      project = try XCTUnwrap(projects.first { ($0["name"] as? String) == title }?["id"] as? String)
    } else {
      let created = try await request(
        "api/v1/projects",
        [
          "name": title, "description": "", "color": "#315F72", "icon": "folder", "member_ids": [],
        ])
      project = try XCTUnwrap((created["project"] as? [String: Any])?["id"] as? String)
    }
    let board = try await request("api/v1/projects/\(project)/board")
    if large {
      let pages = try XCTUnwrap(board["pages"] as? [String: [String: Any]])
      XCTAssertEqual(pages.values.compactMap { $0["total"] as? Int }.reduce(0, +), 1000)
    }
    let columns = try XCTUnwrap(board["statuses"] as? [[String: Any]])
    let column = try XCTUnwrap(columns.first?["id"] as? String)
    let name = try XCTUnwrap(columns.first?["name"] as? String)

    let app = XCUIApplication()
    app.launchEnvironment["TAKT_API_BASE"] = base.absoluteString
    app.launchEnvironment["TAKT_UI_TEST"] = "1"
    app.launchEnvironment["TAKT_UI_BOARD"] = "1"
    if env["TAKT_LOCAL_QA_SCENARIO"] == "invite" {
      try await checkInvitation(app, password: XCTUnwrap(env["TAKT_LOCAL_QA_PASSWORD"]))
      return
    }
    app.launch()
    defer { app.terminate() }
    let link = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 20), "Expected seeded project")
    if env["TAKT_LOCAL_QA_SCENARIO"] == "projects" {
      try await checkProjects(app, project: project, title: title)
      return
    }
    let recovery = env["TAKT_LOCAL_QA_SCENARIO"] == "recovery"
    if recovery {
      _ = try await request("qa-session/connectivity/projects/retry", [:])
      app.buttons["Обновить список"].tap()
      let retry = app.buttons["Повторить"]
      XCTAssertTrue(retry.waitForExistence(timeout: 8))
      XCTAssertTrue(link.exists)
      attach("projects-unavailable")
      retry.tap()
      XCTAssertTrue(retry.waitForNonExistence(timeout: 8))
      XCTAssertTrue(link.exists)
      attach("projects-recovered")
    } else if !reorder && !large && !web && !drag && !history && !remoteDelete && !manageColumns
      && !cardDetails
    {
      try checkInbox(app, offline: false)
      app.navigationBars.buttons.firstMatch.tap()
      XCTAssertTrue(link.waitForExistence(timeout: 5))
    }
    link.tap()
    let addTask = app.buttons["Добавить задачу в «\(name)»"]
    XCTAssertTrue(addTask.waitForExistence(timeout: 15), "Expected first column")
    if reorder {
      try await checkReorder(app, project: project, column: column, owner: owner)
      return
    }
    if env["TAKT_LOCAL_QA_SCENARIO"] == "search" {
      checkSearch(app)
      return
    }
    if !recovery && !web && !drag && !history && !remoteDelete && !manageColumns && !cardDetails {
      attach(large ? "board-large" : "board-empty")
    }
    let taskTitle = "Подготовить отчёт за семестр"
    if web { _ = try await request("qa-session/web/prepare/\(project)", [:]) }
    var taskID: String?
    let start = ProcessInfo.processInfo.systemUptime
    if web {
      _ = try await request("qa-session/web/submit", [:])
    } else {
      let created = try await request(
        "api/v1/tasks",
        [
          "project_id": project, "status_id": column, "assignee_ids": [owner],
          "request_id": UUID().uuidString, "title": taskTitle, "description": "",
          "priority": "high",
          "label_names": [],
        ])
      taskID = (created["task"] as? [String: Any])?["id"] as? String
    }
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", taskTitle)).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 2), "Expected live update without a tap")
    XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
    if cardDetails {
      try await checkMetadata(app, project: project, task: XCTUnwrap(taskID), card: card)
      return
    }
    if manageColumns {
      try await checkColumns(
        app, project: project, task: XCTUnwrap(taskID), original: columns[0], card: card)
      return
    }
    if remoteDelete {
      try await checkRemoteDeletion(app, card: card, id: XCTUnwrap(taskID))
      return
    }
    if history {
      try await checkHistory(
        app, card: card, id: XCTUnwrap(taskID), columns: columns, project: project)
      return
    }
    if drag {
      try await checkDrag(app, card: card, id: XCTUnwrap(taskID), to: columns[1])
      return
    }
    if web {
      attach("board-web")
      return
    }
    if recovery {
      try await verifyRecovery(app, column: column, card: card)
      return
    }
    attach("board-updated")
    if !large {
      _ = try await request("qa-session/disconnect-board/\(owner)", [:])
      try await rename(app, column: column, title: "Согласование")
      attach("board-reconnected")
      XCUIDevice.shared.press(.home)
      XCTAssertTrue(
        app.wait(for: .runningBackground, timeout: 8)
          || app.state == .runningBackgroundSuspended)
      try await rename(app, column: column, title: "Согласовано", activate: true)
      attach("board-resumed")
      XCUIDevice.shared.orientation = .landscapeLeft
      defer { XCUIDevice.shared.orientation = .portrait }
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 4))
      XCTAssertGreaterThan(app.frame.width, app.frame.height)
      attach("board-landscape")
    }
    app.buttons["Мои задачи"].tap()
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    attach("assigned-updated")
    app.buttons["Доска"].tap()
    XCTAssertTrue(card.waitForExistence(timeout: 10))
    app.terminate()
    _ = try await request("qa-session/stop-server", [:])
    app.launchEnvironment.removeValue(forKey: "TAKT_UI_BOARD")
    app.launch()
    XCTAssertTrue(card.waitForExistence(timeout: 10), "Expected a cached task on cold start")
    let offline = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Нет сети'"))
      .firstMatch
    XCTAssertTrue(offline.waitForExistence(timeout: 12), "Expected offline state")
    attach("board-offline")
    app.buttons["Мои задачи"].tap()
    XCTAssertTrue(card.waitForExistence(timeout: 6))
    attach("assigned-offline")
    app.buttons["Главная"].tap()
    XCTAssertTrue(link.waitForExistence(timeout: 6))
    XCTAssertTrue(offline.waitForExistence(timeout: 8))
    attach("projects-offline")
    if !large { try checkInbox(app, offline: true) }
  }

  private func checkDrag(_ app: XCUIApplication, card: XCUIElement, id: String, to: [String: Any])
    async throws
  {
    let secondID = try XCTUnwrap(to["id"] as? String)
    let name = try XCTUnwrap(to["name"] as? String)
    let add = app.buttons["Добавить задачу в «\(name)»"]
    func perform(_ dx: CGFloat) {
      let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      let finish = app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.45))
      start.press(
        forDuration: 0.72, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.78)
    }
    attach("move-before")
    perform(0.95)
    attach("move-after")
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    XCTAssertTrue(card.waitForExistence(timeout: 5))
    let state = try await request("api/v1/tasks/\(id)")
    XCTAssertEqual((state["task"] as? [String: Any])?["status_id"] as? String, secondID)
    app.terminate()
    app.launchEnvironment.removeValue(forKey: "TAKT_UI_BOARD")
    app.launch()
    XCTAssertTrue(app.buttons["Доска"].waitForExistence(timeout: 14))
    app.swipeLeft()
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    XCTAssertTrue(card.waitForExistence(timeout: 5))
    attach("move-relaunched")
    _ = try await request("qa-session/stop-server", [:])
    try await Task.sleep(nanoseconds: 550_000_000)
    perform(0.05)
    let error = app.alerts.firstMatch
    XCTAssertTrue(error.waitForExistence(timeout: 8))
    XCTAssertTrue(
      error.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Перенос не подтверждён'"))
        .firstMatch.exists)
    attach("move-error")
    error.buttons.firstMatch.tap()
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    XCTAssertTrue(card.waitForExistence(timeout: 5))
    attach("move-rollback")
  }

  private func verifyRecovery(_ app: XCUIApplication, column: String, card: XCUIElement)
    async throws
  {
    _ = try await request("qa-session/connectivity/board/expired", [:])
    try await rename(app, column: column, title: "После обновления сессии")
    let counters = try await request("qa-session/connectivity")
    XCTAssertEqual(counters["refresh"] as? Int, 1)
    XCTAssertEqual(counters["expired"] as? Int, 1)
    attach("board-renewed")
    _ = try await request("qa-session/connectivity/board/retry", [:])
    _ = try await request(
      "api/v1/settings/statuses/\(column)", ["name": "Повторная проверка"], method: "PATCH")
    let stale = app.staticTexts.matching(
      NSPredicate(format: "label CONTAINS 'Не удалось обновить'")
    ).firstMatch
    XCTAssertTrue(stale.waitForExistence(timeout: 7))
    XCTAssertTrue(card.exists)
    attach("board-unavailable")
    _ = try await request("qa-session/connectivity/board/slow", [:])
    app.buttons["Действия с доской"].tap()
    app.buttons["Обновить доску"].tap()
    XCTAssertTrue(card.exists)
    XCTAssertTrue(stale.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["Добавить задачу в «Повторная проверка»"].exists)
    let retry = try await request("qa-session/connectivity")
    XCTAssertEqual(retry["delayed"] as? Int, 1)
    XCTAssertEqual(retry["unavailable"] as? Int, 2)
    attach("board-recovered")
    _ = try await request("qa-session/connectivity/board/revoked", [:])
    _ = try await request(
      "api/v1/settings/statuses/\(column)", ["name": "Новая сессия"], method: "PATCH")
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(app.alerts.firstMatch.staticTexts["Сессия истекла. Войдите снова."].exists)
    app.alerts.firstMatch.buttons.firstMatch.tap()
    XCTAssertTrue(app.buttons["Войти"].waitForExistence(timeout: 8))
    XCTAssertFalse(card.exists)
    attach("session-expired")
    let final = try await request("qa-session/connectivity")
    XCTAssertEqual(final["refresh"] as? Int, 2)
    XCTAssertEqual(final["expired"] as? Int, 2)
  }

  private func rename(_ app: XCUIApplication, column: String, title: String, activate: Bool = false)
    async throws
  {
    _ = try await request("api/v1/settings/statuses/\(column)", ["name": title], method: "PATCH")
    if activate { app.activate() }
    let add = app.buttons["Добавить задачу в «\(title)»"]
    XCTAssertTrue(add.waitForExistence(timeout: 10))
  }

  private func checkInbox(_ app: XCUIApplication, offline: Bool) throws {
    app.buttons["Уведомления"].tap()
    let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'QA Swift'")).firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 8))
    if offline {
      let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Нет сети'"))
        .firstMatch
      XCTAssertTrue(notice.waitForExistence(timeout: 8))
    }
    attach(offline ? "inbox-offline" : "inbox-online")
  }

  func attach(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "takt-\(name)"
    shot.lifetime = .keepAlways
    add(shot)
  }
}

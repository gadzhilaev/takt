import Foundation
import XCTest

@testable import TaktCore

final class OAuthContractTests: XCTestCase {
  func testProviderPayloadUsesSnakeCaseAndRequiresAppleForThirdParty() throws {
    let data = Data(
      #"{"native_oauth":true,"email_password":true,"providers":{"apple":{"enabled":true},"vk":{"enabled":true},"yandex":{"enabled":false}}}"#
        .utf8)
    let value = try JSONDecoder.takt.decode(OAuthProviders.self, from: data)
    XCTAssertEqual(value.availableProviders, [.apple, .vk])
    let legacy = try JSONDecoder.takt.decode(
      OAuthProviders.self,
      from: Data(
        #"{"native_oauth":false,"email_password":true,"providers":{"apple":{"enabled":true},"vk":{"enabled":true},"yandex":{"enabled":true}}}"#
          .utf8))
    XCTAssertTrue(legacy.availableProviders.isEmpty)
  }

  func testOlderServerKeepsLoginPolicyWithoutNativeBrowserSupport() throws {
    let flags = try JSONDecoder.takt.decode(
      OAuthProviders.self,
      from: Data(
        #"{"email_password":false,"providers":{"apple":{"enabled":true},"vk":{"enabled":true},"yandex":{"enabled":true}}}"#
          .utf8))
    XCTAssertFalse(flags.emailPassword)
    XCTAssertTrue(flags.availableProviders.isEmpty)
  }

  func testBrowserOpensOnlyTheExpectedProviderAndState() throws {
    let base = URL(string: "https://taktapp.ru")!
    let url = URL(
      string: "https://id.vk.ru/authorize?state=qa&redirect_uri=https%3A%2F%2Ftaktapp.ru%2Fcallback"
    )!
    let flow = NativeOAuthStart(
      authorizeURL: url, state: "qa", appVerifier: "device-only",
      redirectURI: "https://taktapp.ru/callback")
    let next = try flow.browserStep(baseURL: base, provider: .vk)
    XCTAssertEqual(next.authorizeURL.host, base.host)
    XCTAssertFalse(next.authorizeURL.absoluteString.contains(flow.appVerifier))
    XCTAssertThrowsError(try flow.browserStep(baseURL: base, provider: .yandex))
    for query in ["code=a&error", "code=a&device_id=1&device_id=2", "code=%20", "code=a&code=b"] {
      XCTAssertThrowsError(
        try NativeOAuthCallback.parse(
          URL(string: "taktnative://oauth/callback?state=qa&" + query)!, expectedState: "qa"))
    }
  }

  func testNativeOAuthStartDecodesAndCallbackChecksState() throws {
    let start = try JSONDecoder.takt.decode(
      NativeOAuthStart.self,
      from: Data(
        #"{"authorize_url":"https://login.example/authorize","state":"abc","app_verifier":"v","redirect_uri":"https://taktapp.ru/callback"}"#
          .utf8))
    XCTAssertEqual(start.state, "abc")
    let callback = try NativeOAuthCallback.parse(
      URL(string: "taktnative://oauth/callback?state=abc&code=123&device_id=d")!,
      expectedState: "abc")
    XCTAssertEqual(callback.code, "123")
    XCTAssertEqual(callback.deviceID, "d")
    XCTAssertThrowsError(
      try NativeOAuthCallback.parse(
        URL(string: "taktnative://oauth/callback?state=wrong&code=123")!, expectedState: "abc"))
    XCTAssertThrowsError(
      try NativeOAuthCallback.parse(
        URL(string: "taktnative://oauth/callback?error=access_denied")!, expectedState: "abc"))
    XCTAssertThrowsError(
      try NativeOAuthCallback.parse(
        URL(string: "taktnative://oauth/callback?state=abc&state=abc&code=123")!,
        expectedState: "abc"))
    XCTAssertThrowsError(
      try NativeOAuthCallback.parse(
        URL(string: "taktnative://oauth/callback?state=abc&code=123#fragment")!,
        expectedState: "abc"))
  }
}

final class NativeTests: XCTestCase {
  func testInboxHandlesUnlinkedAndProjectNotices() throws {
    let json =
      #"{"items":[{"id":"a","title":"Системное","body":null,"created_at":"2026-12-01T10:00:00Z","is_read":false},{"id":"b","title":"Есть задача","created_at":"2026-12-01T10:00:00Z","project_id":"p","task_id":"t","is_read":true}],"unread":1,"total":2}"#
    let notices = try JSONDecoder.takt.decode(InboxPage.self, from: Data(json.utf8))
    XCTAssertEqual(notices.unread, 1)
    XCTAssertNil(notices.items[0].projectId)
    XCTAssertEqual(notices.items[1].taskId, "t")
    XCTAssertTrue(notices.items[1].isRead)
  }

  func testDueDateConvertsOffsetsWithoutChangingTheInstant() throws {
    let date = try XCTUnwrap(TaktDate.parse("2030-10-10T18:15:00.000000+03:00"))
    XCTAssertEqual(TaktDate.encode(date), "2030-10-10T15:15:00Z")
    XCTAssertEqual(TaktDate.parse("2030-10-10T15:15:00+00:00"), date)
    XCTAssertNil(TaktDate.parse(nil))
    XCTAssertNil(TaktDate.parse("invalid"))
  }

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
      ##"{"items":[{"id":"p1","name":"Проект","description":null,"color":"#315F72","members":[{"user_id":"u1","role":"member","name":"Анна"}]}]}"##
        .utf8)
    let projects = try JSONDecoder.takt.decode(ItemsEnvelope<Project>.self, from: data).items
    XCTAssertEqual(projects.map(\.id), ["p1"])
    XCTAssertEqual(projects[0].members?.first?.name, "Анна")
    XCTAssertTrue(projects[0].canEdit(userID: "u1"))
    XCTAssertFalse(projects[0].canEdit(userID: "u2"))
  }

  func testCheckinDecodesAnswerReasonAndProject() throws {
    let data = Data(
      ##"{"checkin":{"id":"c1","status":"pending","project":{"id":"p1","name":"Проект"},"items":[{"task_id":"t1","title":"Задача","priority":"high","due_date":null,"status":{"id":"s1","name":"В работе","is_done":false},"blocked_reason":"Ожидаю ответ","answer":"blocked","reason":"Нет доступа"}]}}"##
        .utf8)
    let checkin = try JSONDecoder.takt.decode(CheckinEnvelope.self, from: data).checkin
    XCTAssertEqual(checkin.project?.id, "p1")
    XCTAssertEqual(checkin.items.first?.answer, "blocked")
    XCTAssertEqual(checkin.items.first?.reason, "Нет доступа")
  }

  func testDigestDecodesSummaryAndTaskLists() throws {
    let data = Data(
      ##"{"digest":{"project":{"id":"p1","name":"Проект"},"period":{"kind":"week","start":"2026-12-18","end":"2026-12-24","timezone":"Europe/Moscow"},"summary":{"done":2,"stuck":1,"overdue":0,"due_soon":1,"participation":80},"done":[],"stuck":[{"task_id":"t1","title":"Застряла","priority":"high","status":"В работе","assignees":["Анна"],"due_date":null,"reason":"Ожидаю"}],"overdue":[],"due_soon":[],"bottleneck":{"name":"В работе","avg_hours":30.5},"rhythm":{"enabled":true,"total":5,"answered":4,"participation":80},"viewer":{"is_admin":false,"subscribed":true}}}"##
        .utf8)
    let digest = try JSONDecoder.takt.decode(DigestEnvelope.self, from: data).digest
    XCTAssertEqual(digest.summary.dueSoon, 1)
    XCTAssertEqual(digest.stuck.first?.reason, "Ожидаю")
    XCTAssertEqual(digest.viewer.subscribed, true)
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

  func testTaskDetailDecodesAssigneesAndBothAttachmentSections() throws {
    let data = Data(
      ##"{"id":"t1","title":"Результат","description":"Описание","status_id":"s1","status":{"id":"s1","name":"Готово","is_done":true},"priority":"high","position":0,"updated_at":"2026-12-24T10:00:00Z","result_text":"Ссылка готова","assignees":[{"id":"u1","name":"Анна","avatar_url":null}],"attachments":[{"id":"a1","filename":"brief.pdf","content_type":"application/pdf","size_bytes":1024,"is_image":false,"url":"/api/v1/files/attachments/a1","preview_url":null,"created_at":"2026-12-24T10:00:00Z"}],"result_attachments":[{"id":"a2","filename":"result.png","content_type":"image/png","size_bytes":2048,"is_image":true,"url":"/api/v1/files/attachments/a2","preview_url":"/api/v1/files/attachments/a2/preview","created_at":"2026-12-24T10:00:00Z"}]}"##
        .utf8)
    let task = try JSONDecoder.takt.decode(TaskRecord.self, from: data)
    XCTAssertEqual(task.assignees?.map(\.id), ["u1"])
    XCTAssertEqual(task.attachments?.first?.filename, "brief.pdf")
    XCTAssertEqual(task.resultAttachments?.first?.filename, "result.png")
    XCTAssertTrue(task.status?.isDone == true)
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

final class BoardReadTests: XCTestCase {
  private func card(_ id: String, project: String = "p") -> TaskRecord {
    TaskRecord(
      id: id, title: id, description: nil, statusId: "s", priority: "medium", position: 0,
      updatedAt: "", resultText: nil, projectId: project)
  }
  func testSnapshotRequiresOneCompletePagePerColumnAndNoForeignOrRepeatedCards() throws {
    let project = try JSONDecoder.takt.decode(
      Project.self, from: Data(#"{"id":"p","name":"QA","color":"315F72"}"#.utf8))
    let status = Status(id: "s", name: "QA", color: "", position: 0, isDone: false)
    func valid(_ items: [TaskRecord], _ total: Int) -> Bool {
      BoardSnapshot(
        project: project, statuses: [status],
        pages: ["s": Page(items: items, total: total, page: 1, pageSize: 2)]
      ).isValid(for: "p")
    }
    XCTAssertTrue(valid([], 0))
    XCTAssertTrue(valid([card("1"), card("2")], 10))
    XCTAssertFalse(valid([card("1"), card("1")], 2))
    XCTAssertFalse(valid([card("1", project: "other")], 1))
    XCTAssertFalse(valid([card("1")], 2))
    XCTAssertFalse(
      BoardSnapshot(project: project, statuses: [status], pages: [:]).isValid(for: "p"))
  }
  func testPaginationAfterLocalMoveAndConcurrentChange() {
    let current = [card("a"), card("b"), card("c")]
    func merge(_ items: [TaskRecord], _ total: Int) -> [String]? {
      Page(items: items, total: total, page: 2, pageSize: 2).merging(
        into: current, projectID: "p", statusID: "s")?.map(\.id)
    }
    XCTAssertEqual(merge([card("c"), card("d")], 5), ["a", "b", "c", "d"])
    XCTAssertEqual(merge([], 2), ["a", "b"])
    XCTAssertNil(merge([card("b"), card("c")], 5))
    XCTAssertNil(merge([card("c", project: "another")], 3))
  }
}

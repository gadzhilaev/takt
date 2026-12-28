import Foundation
import TaktCore

enum QA: Error { case mismatch }
func verify(_ value: Bool) throws { if !value { throw QA.mismatch } }
actor MemoryVault: SessionVault {
  private var pair: Session?
  func load() -> Session? { pair }
  func save(_ value: Session?) throws { pair = value }
}

@main
struct SwiftWorkflow {
  static func main() async {
    var stage = "login"
    do {
      guard let arg = ProcessInfo.processInfo.environment["TAKT_LOCAL_QA_PORT"],
        let port = UInt16(arg)
      else { throw QA.mismatch }
      let sessionStore = MemoryVault()
      let api = TaktAPI(baseURL: URL(string: "http://127.0.0.1:\(port)")!, vault: sessionStore)
      stage = "concurrent session renewal"
      try await checkConcurrentSession(base: api.baseURL.appendingPathComponent("qa-session"))
      stage = "native sign-in"
      let offered = try await api.oauthProviders(bundleID: "ru.gadzhilaev.takt.native.ios")
      // Only a test bundle is configured. The real app ID must remain disabled here.
      try verify(offered.nativeOAuth && offered.availableProviders.isEmpty)
      let enabled = try await api.oauthProviders(bundleID: "qa.takt.ios")
      try verify(enabled.availableProviders == [.apple, .vk, .yandex])
      stage = "apple"
      struct Identity: Decodable {
        let token: String
        let nonce: String
      }
      let fixture = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
        .appendingPathComponent("test-apple")
      let identity = try JSONDecoder().decode(Identity.self, from: Data(contentsOf: fixture))
      do {
        _ = try await api.completeAppleOAuth(
          idToken: identity.token, nonce: "different", displayName: nil,
          expectedGeneration: await api.sessionGeneration())
        throw QA.mismatch
      } catch APIError.http(let status, let code, _) {
        try verify(status == 400 && code == "bad_token")
      }
      try verify(await sessionStore.load() == nil)
      let (apple, _) = try await api.completeAppleOAuth(
        idToken: identity.token, nonce: identity.nonce, displayName: "QA",
        expectedGeneration: await api.sessionGeneration())
      try verify(try await api.restore()?.0.id == apple.id)
      await api.logout()
      stage = "provider login"
      for provider in [OAuthProvider.vk, .yandex] {
        let (flow, generation) = try await api.startNativeOAuth(provider: provider)
        guard let launch = URLComponents(url: flow.authorizeURL, resolvingAgainstBaseURL: false),
          launch.host == "127.0.0.1", launch.path == "/api/v1/auth/oauth/launch",
          !flow.authorizeURL.absoluteString.contains(flow.appVerifier),
          let url = URL(
            string:
              "taktnative://oauth/callback?state=\(flow.state)&code=qa-ios&device_id=qa-mobile")
        else { throw QA.mismatch }
        let (account, _) = try await api.completeNativeOAuth(
          provider: provider, start: flow, callbackURL: url, expectedGeneration: generation)
        let resumed = try await api.restore()
        try verify(resumed?.0.id == account.id)
        await api.logout()
        do {
          _ = try await api.completeNativeOAuth(
            provider: provider, start: flow, callbackURL: url, expectedGeneration: generation)
          throw QA.mismatch
        } catch APIError.staleSession {}
        try verify(await sessionStore.load() == nil)
      }
      let password = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      stage = "signup"
      let email = "signup-swift@example.com"
      let mailbox = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
        .appendingPathComponent("test-inbox")
      let recipient = try await api.requestCode(
        action: .register, email: email, name: "QA", password: UUID().uuidString)
      let joined = try await api.verifyRegistration(
        email: recipient, code: String(contentsOf: mailbox, encoding: .utf8))
      let first = try await api.createProject(name: "[E2E] Первый проект", description: nil)
      let (_, columns) = try await api.board(projectID: first.id)
      guard let column = columns.first(where: { !$0.isDone }) else { throw QA.mismatch }
      let firstTask = try await api.create(
        requestID: UUID().uuidString, projectID: first.id, statusID: column.id,
        title: "Первое задание", description: "", userID: joined.id)
      try verify(firstTask.projectId == first.id)
      await api.logout()
      stage = "reset"
      let nextPassword = UUID().uuidString
      _ = try await api.requestCode(action: .reset, email: email, name: "", password: "")
      try await api.confirmReset(
        email: email, code: String(contentsOf: mailbox, encoding: .utf8), password: nextPassword)
      let loggedIn = try await api.login(email: email, password: nextPassword)
      try verify(loggedIn.0.id == joined.id)
      try verify(try await api.projects().contains { $0.id == first.id })
      await api.logout()
      stage = "login"
      let (user, pair) = try await api.login(email: "qa-native@example.com", password: password)
      stage = "refresh"
      try await sessionStore.save(Session(access: "expired", refresh: pair.refresh))
      let restored = try await api.restore()
      try verify(restored?.0.id == user.id)
      stage = "inbox"
      let inbox = try await api.notifications(page: 1)
      guard let notice = inbox.items.first(where: { $0.title == "QA Swift" }), !notice.isRead else {
        throw QA.mismatch
      }
      try await api.markRead(id: notice.id)
      let updated = try await api.notifications(page: 1)
      try verify(updated.items.contains { $0.id == notice.id && $0.isRead })
      try verify(updated.unread == inbox.unread - 1)
      stage = "projects"
      let project = try await api.createProject(
        name: "[E2E] Swift " + UUID().uuidString, description: "QA")
      try verify(try await api.projects().contains(where: { $0.id == project.id }))
      stage = "board"
      let (board, statuses) = try await api.board(projectID: project.id)
      try verify(board.canEdit(userID: user.id) && !board.canEdit(userID: "other"))
      guard let active = statuses.first(where: { !$0.isDone }),
        let done = statuses.first(where: { $0.isDone })
      else { throw QA.mismatch }
      let key = UUID().uuidString
      stage = "create"
      guard let target = TaktDate.parse("2030-10-10T18:15:00+03:00") else { throw QA.mismatch }
      let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: storage) }
      let scope = TaskDraftStore.Scope(
        owner: user.id, project: project.id, target: .create(active.id))
      let drafts = TaskDraftStore(directory: storage)
      let session = try await drafts.open(scope)
      let blank = TaskFormValues(statusID: active.id, ownerID: user.id)
      var form = blank
      form.title = "QA mobile"
      form.deadline = target
      try await drafts.write(TaskDraft(original: blank, local: form, requestID: key), for: session)
      let initial = try await api.createTask(
        requestID: key, projectID: project.id, statusID: active.id, title: "QA mobile",
        description: "", assigneeIDs: [user.id], priority: "medium", dueDate: target)
      stage = "retry from persisted draft"
      let reopened = TaskDraftStore(directory: storage)
      let reopenedDraft = try await reopened.open(scope)
      guard let saved = reopenedDraft.saved else { throw QA.mismatch }
      let repeated = try await api.createTask(
        requestID: saved.requestID, projectID: project.id, statusID: saved.local.statusID,
        title: saved.local.cleanTitle, description: saved.local.description,
        assigneeIDs: saved.local.assigneeIDs.sorted(), priority: saved.local.priority,
        dueDate: saved.local.deadline)
      try await reopened.close(reopenedDraft, discard: true)
      try verify(try await reopened.open(scope).saved == nil)
      try verify(initial.id == repeated.id)
      try verify(initial.projectId == project.id && TaktDate.parse(initial.dueDate) == target)
      stage = "page"
      let page = try await api.tasks(projectID: project.id, statusID: active.id, page: 1)
      try verify(page.items.contains(where: { $0.id == initial.id }))
      let mine = try await api.assignedTasks(projectID: project.id, ownerID: user.id, page: 1)
      try verify(mine.items.map(\.id) == [initial.id])
      let snapshot = try await api.boardSnapshot(projectID: project.id)
      try verify(snapshot.statuses.map(\.id) == statuses.map(\.id))
      try verify(snapshot.pages[active.id]?.items.map(\.id) == page.items.map(\.id))
      try verify(snapshot.pages[done.id]?.total == 0)
      stage = "edit"
      let edited = try await api.edit(task: initial, title: "QA updated", description: "Test")
      try verify(edited.title == "QA updated")
      stage = "conflict"
      var rejected = false
      do {
        _ = try await api.edit(task: initial, title: "Stale", description: "")
      } catch APIError.http(status: 409, code: _, message: _) { rejected = true }
      try verify(rejected)
      stage = "merge independent local changes after a conflict"
      var localEdit = TaskFormValues(initial)
      localEdit.title = "Stale"
      localEdit.priority = "high"
      let update = TaskDraft(original: TaskFormValues(initial), local: localEdit, requestID: key)
      let latest = try await api.task(id: initial.id)
      let merged = update.merge(with: TaskFormValues(latest))
      try verify(merged.conflicts == [.title])
      let resolved = try await api.saveTask(
        taskID: latest.id, expectedUpdatedAt: latest.updatedAt,
        fields: merged.theirs.changes(from: TaskFormValues(latest)))
      try verify(
        resolved.title == edited.title && resolved.description == "Test"
          && resolved.priority == "high")
      stage = "checkin"
      let today = try await api.startCheckin(projectID: project.id)
      try verify(today.items.contains(where: { $0.taskId == initial.id }))
      stage = "answer"
      let fulfilled = try await api.answerCheckin(
        id: today.id,
        answers: [["task_id": initial.id, "answer": "blocked", "reason": "Жду подтверждения"]])
      try verify(fulfilled.items.first?.answer == "blocked")
      let (currentCheck, _) = try await api.currentCheckin(projectID: project.id)
      try verify(currentCheck?.id == today.id)
      stage = "digest"
      let report = try await api.digest(projectID: project.id, period: "week")
      try verify(report.stuck.contains(where: { $0.taskId == initial.id }))
      stage = "subscription"
      let subscribed = try await api.setDigestSubscribed(projectID: project.id, subscribed: false)
      try verify(!subscribed)
      stage = "move"
      let item = try await api.task(id: initial.id)
      let moved = try await api.edit(
        task: item, title: item.title, description: "Updated with move", statusID: done.id)
      try verify(moved.statusId == done.id)
      let changed = try await api.boardSnapshot(projectID: project.id)
      try verify(changed.pages[active.id]?.total == 0)
      try verify(changed.pages[done.id]?.items.first?.closedAt != nil)
      try verify(changed.pages[done.id]?.items.first?.id == moved.id)
      stage = "read"
      let current = try await api.task(id: initial.id)
      try verify(
        current.title == edited.title && current.statusId == done.id
          && current.description == "Updated with move")
      stage = "result"
      let completed = try await api.saveTask(
        taskID: current.id, expectedUpdatedAt: current.updatedAt,
        fields: ["result_text": "Ready", "due_date": NSNull()])
      try verify(completed.resultText == "Ready" && completed.dueDate == nil)
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: folder) }
      var uploaded: [String] = []
      for result in [false, true] {
        stage = result ? "result file" : "brief file"
        let name = result ? "result.txt" : "brief.txt"
        let source = folder.appendingPathComponent(name)
        let bytes = Data(("native-" + name).utf8)
        try bytes.write(to: source)
        let saved = try await api.uploadAttachment(
          taskID: current.id, fileURL: source, isResult: result)
        guard let file = (result ? saved.resultAttachments : saved.attachments)?.first else {
          throw QA.mismatch
        }
        uploaded.append(file.id)
        let original = try await api.downloadAttachment(taskID: current.id, attachmentID: file.id)
        defer { try? FileManager.default.removeItem(at: original) }
        try verify(try Data(contentsOf: original) == bytes)
      }
      for result in [false, true] {
        stage = result ? "result archive" : "brief archive"
        let archive = try await api.downloadAttachmentsZip(taskID: current.id, isResult: result)
        defer { try? FileManager.default.removeItem(at: archive) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", archive.path]
        let output = Pipe()
        unzip.standardOutput = output
        try unzip.run()
        let extracted = output.fileHandleForReading.readDataToEndOfFile()
        unzip.waitUntilExit()
        try verify(
          unzip.terminationStatus == 0
            && extracted == Data((result ? "native-result.txt" : "native-brief.txt").utf8))
      }
      stage = "delete attachments"
      for id in uploaded {
        _ = try await api.deleteAttachment(taskID: current.id, attachmentID: id)
      }
      let cleaned = try await api.task(id: current.id)
      try verify(cleaned.attachments?.isEmpty == true && cleaned.resultAttachments?.isEmpty == true)
      stage = "drag task and reject stale versions"
      let beforeMove = try await api.boardSnapshot(projectID: project.id)
      guard
        let drag = BoardMove(
          task: cleaned, column: active.id, slot: 0, rows: beforeMove.pages.mapValues(\.items),
          totals: beforeMove.pages.mapValues(\.total))
      else { throw QA.mismatch }
      let reopenedCard = try await api.moveTask(drag)
      try verify(reopenedCard.statusId == active.id && reopenedCard.closedAt == nil)
      try verify(reopenedCard.position == drag.proposed.position)
      do {
        _ = try await api.moveTask(drag)
        throw QA.mismatch
      } catch APIError.http(let status, _, _) {
        try verify(status == 409)
      }
      let persisted = try await api.boardSnapshot(projectID: project.id)
      try verify(persisted.pages[active.id]?.items.first?.id == cleaned.id)
      stage = "task timeline and deletion"
      try verify(cleaned.authorId == user.id && cleaned.author?.id == user.id)
      let events = try await api.taskActivity(cleaned.id)
      try verify(
        events.contains {
          $0.belongsInHistory && $0.user.id == user.id && $0.title.contains(active.name)
            && $0.title.contains(done.name)
        })
      try verify(events.contains { !$0.belongsInHistory && $0.action == "created" })
      try await api.deleteTask(cleaned.id)
      do {
        _ = try await api.task(id: cleaned.id)
        throw QA.mismatch
      } catch APIError.http(let status, _, _) {
        try verify(status == 404)
      }
      do {
        try await api.deleteTask(cleaned.id)
        throw QA.mismatch
      } catch APIError.http(let status, _, _) {
        try verify(status == 404)
      }
      stage = "board websocket and reconnect"
      try await checkBoardStream(api: api, owner: user.id, password: password)
      stage = "column changes recompute completion"
      try await checkColumnChanges(api: api, user: user.id)
      stage = "project administration"
      try await checkProjectChanges(api: api, user: user.id)
      stage = "invitation, join, leave, decline, accept"
      try await checkInvitationFlow(api: api, owner: user.id, password: password)
      stage = "logout"
      await api.logout()
      let after = try await api.restore()
      try verify(after == nil)
      print(
        "PASS refresh-race logout-race transport-error apple-local oauth-vk oauth-yandex stale-callback signup first-task reset login refresh inbox projects board role deadline create retry page edit conflict checkin answer digest subscription move read result files archives cleanup drag history delete columns projects-admin invitations logout"
      )
    } catch {
      if case APIError.http(let status, _, _) = error {
        print("FAIL", stage, "HTTP", status)
      } else if case APIError.staleSession = error {
        print("FAIL", stage, "stale session")
      } else {
        print("FAIL", stage, String(describing: type(of: error)))
      }

      exit(1)
    }
  }
}

private func checkConcurrentSession(base: URL) async throws {
  let vault = MemoryVault()
  let original = Session(access: "old", refresh: "first")
  try await vault.save(original)
  let api = TaktAPI(baseURL: base, vault: vault)
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  try Data("upload-fixture".utf8).write(to: file)
  async let projects = api.projects()
  async let inbox = api.notifications(page: 1)
  async let archive = api.downloadAttachmentsZip(taskID: "t", isResult: false)
  async let attachment = api.uploadAttachment(taskID: "t", fileURL: file, isResult: false)
  let restored = try await api.restore()
  try verify(restored?.0.id == "test")
  let url = try await archive
  defer { try? FileManager.default.removeItem(at: url) }
  try verify(try Data(contentsOf: url) == Data("archive-fixture".utf8))
  try verify(try await attachment.id == "t")
  try verify(try await inbox.total == 0)
  try verify(try await projects.map(\.id) == ["p"])

  let late = TaktAPI(baseURL: base.appendingPathComponent("late"), vault: vault)
  async let beforeLogout = late.projects()
  _ = try await late.notifications(page: 1)
  await late.logout()
  do {
    _ = try await beforeLogout
    throw QA.mismatch
  } catch APIError.staleSession {}
  try verify(await vault.load() == nil)

  try await vault.save(original)
  let offline = TaktAPI(baseURL: base.appendingPathComponent("unavailable"), vault: vault)
  do {
    _ = try await offline.restore()
    throw QA.mismatch
  } catch APIError.http(status: 503, code: _, message: _) {}
  try verify(await vault.load() == original)
  let expired = TaktAPI(baseURL: base.appendingPathComponent("expired"), vault: vault)
  do {
    _ = try await expired.restore()
    throw QA.mismatch
  } catch APIError.http(status: 401, code: _, message: _) {}
  try verify(await vault.load() == nil)
}

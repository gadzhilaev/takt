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
      let api = TaktAPI(baseURL: URL(string: "http://127.0.0.1:\(port)")!, vault: MemoryVault())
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
      try await api.vault.save(Session(access: "expired", refresh: pair.refresh))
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
      let initial = try await api.createTask(
        requestID: key, projectID: project.id, statusID: active.id, title: "QA mobile",
        description: "", assigneeIDs: [user.id], priority: "medium", dueDate: target)
      stage = "retry"
      let repeated = try await api.createTask(
        requestID: key, projectID: project.id, statusID: active.id, title: "QA mobile",
        description: "", assigneeIDs: [user.id], priority: "medium", dueDate: target)
      try verify(initial.id == repeated.id)
      try verify(initial.projectId == project.id && TaktDate.parse(initial.dueDate) == target)
      stage = "page"
      let page = try await api.tasks(projectID: project.id, statusID: active.id, page: 1)
      try verify(page.items.contains(where: { $0.id == initial.id }))
      stage = "edit"
      let edited = try await api.edit(task: initial, title: "QA updated", description: "Test")
      try verify(edited.title == "QA updated")
      stage = "conflict"
      var rejected = false
      do {
        _ = try await api.edit(task: initial, title: "Stale", description: "")
      } catch APIError.http(status: 409, code: _, message: _) { rejected = true }
      try verify(rejected)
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
      stage = "logout"
      await api.logout()
      let after = try await api.restore()
      try verify(after == nil)
      print(
        "PASS signup first-task reset login refresh inbox projects board role deadline create retry page edit conflict checkin answer digest subscription move read result files archives cleanup logout"
      )
    } catch {
      print("FAIL", stage, String(describing: type(of: error)))

      exit(1)
    }
  }
}

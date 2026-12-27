import Foundation
import XCTest

@testable import TaktCore

final class TaskDraftTests: XCTestCase {
  private let base = TaskFormValues(statusID: "s", ownerID: "u")
  private let key = TaskDraftStore.Scope(owner: "u", project: "p", target: .create("s"))
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString)

  override func tearDownWithError() throws {
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  private var edited: TaskDraft {
    var values = base
    values.title = "Подготовить отчёт"
    values.description = "Строка 1\nДанные за март 📊"
    values.priority = "urgent"
    values.deadline = Date(timeIntervalSince1970: 1_900_000_000)
    values.assigneeIDs.insert("b")
    return TaskDraft(original: base, local: values, requestID: "retry-id")
  }

  func testRelaunchKeepsAllFieldsAndRetryIDWithoutMixingAccountsProjectsOrTargets() async throws {
    let store = TaskDraftStore(directory: directory)
    let session = try await store.open(key)
    XCTAssertNil(session.saved)
    try await store.write(edited, for: session)
    let restarted = TaskDraftStore(directory: directory)
    let restored = try await restarted.open(key)
    XCTAssertEqual(restored.saved, edited)
    let others: [TaskDraftStore.Scope] = [
      .init(owner: "U", project: "p", target: .create("s")),
      .init(owner: "u", project: "p2", target: .create("s")),
      .init(owner: "u", project: "p", target: .create("b")),
      .init(owner: "u", project: "p", target: .edit("s")),
    ]
    for other in others {
      let empty = try await restarted.open(other)
      XCTAssertNil(empty.saved)
    }
  }

  func testDiscardSuccessAndLogoutBlockLateWrites() async throws {
    let store = TaskDraftStore(directory: directory)
    let first = try await store.open(key)
    try await store.write(edited, for: first)
    let current = try await store.open(key)
    try await store.close(first, discard: true)
    try await store.close(current, discard: true)
    let next = try await store.open(key)
    XCTAssertNil(next.saved)
    try await store.write(edited, for: next)
    try await store.clear(owner: "u")
    for session in [first, current, next] {
      do {
        try await store.write(edited, for: session)
        XCTFail("Expired editor wrote after logout")
      } catch TaskDraftStore.StoreError.staleSession {}
    }
    let empty = try await store.open(key)
    XCTAssertNil(empty.saved)
    try await store.write(nil, for: empty)
    try await store.clear(owner: "u")
  }

  func testRevokingOneProjectOnlyRemovesItsDrafts() async throws {
    let store = TaskDraftStore(directory: directory)
    let other = TaskDraftStore.Scope(owner: "u", project: "other", target: .edit("id"))
    for scope in [key, other] {
      let session = try await store.open(scope)
      try await store.write(edited, for: session)
    }
    try await store.clear(owner: "u", project: "p")
    let gone = try await store.open(key)
    let untouched = try await store.open(other)
    XCTAssertNil(gone.saved)
    XCTAssertEqual(untouched.saved, edited)
  }

  func testMembershipChangesOnlyRemoveRevokedOrReadOnlyDraftsAcrossRestarts() async throws {
    let store = TaskDraftStore(directory: directory)
    let response = Data(
      #"""
      {"items":[
        {"id":"p","name":"Работа","color":"blue","members":[{"user_id":"u","role":"member","name":"Анна"}]},
        {"id":"a","name":"Архив","color":"blue","is_archived":true,"members":[{"user_id":"u","role":"admin","name":"Анна"}]},
        {"id":"v","name":"Чтение","color":"blue","members":[{"user_id":"u","role":"viewer","name":"Анна"}]},
        {"id":"legacy","name":"Без ролей","color":"blue"}
      ]}
      """#.utf8)
    let projects = try JSONDecoder.takt.decode(ItemsEnvelope<Project>.self, from: response).items
    XCTAssertEqual(projects.filter { $0.isArchived != true }.map(\.id), ["p", "v", "legacy"])
    let viewer = TaskDraftStore.Scope(owner: "u", project: "v", target: .edit("1"))
    let removed = TaskDraftStore.Scope(owner: "u", project: "lost", target: .create("s"))
    let another = TaskDraftStore.Scope(owner: "other", project: "lost", target: .edit("1"))
    let archived = TaskDraftStore.Scope(owner: "u", project: "a", target: .create("s"))
    let legacy = TaskDraftStore.Scope(owner: "u", project: "legacy", target: .edit("1"))
    let protected = [key, another, archived, legacy]
    for scope in protected + [viewer, removed] {
      let session = try await store.open(scope)
      try await store.write(edited, for: session)
    }
    let relaunched = TaskDraftStore(directory: directory)
    let pending = try await relaunched.open(removed)
    try await relaunched.reconcile(owner: "u", memberships: projects)
    do {
      try await relaunched.write(edited, for: pending)
      XCTFail("Recreated a draft after revocation")
    } catch TaskDraftStore.StoreError.staleSession {}
    for scope in protected {
      let saved = try await relaunched.open(scope)
      XCTAssertEqual(saved.saved, edited)
    }
    for scope in [viewer, removed] {
      let empty = try await relaunched.open(scope)
      XCTAssertNil(empty.saved)
    }
  }

  func testEmptyDirectoryAndFirstFullSyncAreSafe() async throws {
    let store = TaskDraftStore(directory: directory)
    try await store.reconcile(owner: "u", memberships: [])
    let session = try await store.open(key)
    try await store.write(edited, for: session)
    try await store.reconcile(owner: "u", memberships: [])
    let gone = try await store.open(key)
    XCTAssertNil(gone.saved)
  }

  func testConcurrentIndependentAndIdenticalChangesNeedNoChoice() {
    var latest = base
    latest.title = edited.local.title
    latest.statusID = "done"
    latest.resultText = "Готово"
    let merge = edited.merge(with: latest)
    XCTAssertTrue(merge.conflicts.isEmpty)
    XCTAssertEqual(merge.mine, merge.theirs)
    XCTAssertEqual(merge.mine.description, edited.local.description)
    XCTAssertEqual(merge.mine.statusID, "done")
    XCTAssertEqual(merge.mine.resultText, "Готово")
    XCTAssertEqual(
      Set(merge.mine.changes(from: latest).keys),
      ["priority", "description", "assignee_ids", "due_date"])
  }

  func testResolvingDisagreementKeepsIndependentLocalAndRemoteEdits() {
    var latest = base
    latest.title = "Новая версия"
    latest.statusID = "review"
    latest.assigneeIDs = ["user2"]
    let merge = edited.merge(with: latest)
    XCTAssertEqual(merge.conflicts, [.title, .assigneeIDs])
    XCTAssertEqual(merge.mine.title, edited.local.title)
    XCTAssertEqual(merge.theirs.title, latest.title)
    XCTAssertEqual(merge.mine.assigneeIDs, ["b", "u"])
    XCTAssertEqual(merge.theirs.assigneeIDs, ["user2"])
    let keepLocalTitle = merge.choosingFirst(keepMine: true)
    XCTAssertEqual(keepLocalTitle.conflicts, [.assigneeIDs])
    let combined = keepLocalTitle.choosingFirst(keepMine: false)
    XCTAssertTrue(combined.conflicts.isEmpty)
    XCTAssertEqual(combined.mine, combined.theirs)
    XCTAssertEqual(combined.mine.title, edited.local.title)
    XCTAssertEqual(combined.mine.assigneeIDs, latest.assigneeIDs)
    for choice in [merge.mine, merge.theirs, combined.mine] {
      XCTAssertEqual(choice.statusID, "review")
      XCTAssertEqual(choice.description, edited.local.description)
    }
  }

  func testReopeningFinishedTaskDoesNotErasePendingResultOrClearedDeadline() {
    var original = edited.local
    original.statusID = "done"
    original.resultText = "Старый итог"
    var local = original
    local.resultText = "Мой итог"
    local.deadline = nil
    local.description = ""
    var latest = original
    latest.statusID = "active"
    let merge = TaskDraft(original: original, local: local, requestID: "1").merge(with: latest)
    XCTAssertEqual(merge.mine.resultText, "Мой итог")
    XCTAssertEqual(merge.mine.statusID, "active")
    let patch = merge.mine.changes(from: latest)
    XCTAssertTrue(patch["due_date"] is NSNull)
    XCTAssertTrue(patch["description"] is NSNull)
    XCTAssertNil(patch["status_id"])
  }
}

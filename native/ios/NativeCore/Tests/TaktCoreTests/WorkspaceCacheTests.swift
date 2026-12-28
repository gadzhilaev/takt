import Foundation
import XCTest

@testable import TaktCore

final class WorkspaceCacheTests: XCTestCase {
  private var file: URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathComponent("test.sqlite")
  }

  private func seed(_ cache: WorkspaceCache) async throws {
    let project = Project(
      id: "p", name: String(repeating: "З", count: 199) + "📌",
      description: "", color: "#239eae", members: [], isArchived: false)
    let column = Status(id: "s", name: "В работе", color: "red", position: 0, isDone: false)
    let task = TaskRecord(
      id: "t", title: "Тест", description: nil, statusId: "s", priority: "low",
      position: 0, updatedAt: "2026-12-29", resultText: nil, projectId: "p")
    let page = Page(items: [task], total: 1, page: 1, pageSize: 30)
    _ = await cache.open(owner: "a")
    await cache.reconcile([project], owner: "a")
    await cache.putBoard(
      BoardSnapshot(project: project, statuses: [column], pages: ["s": page]), owner: "a")
    await cache.putAssigned(page, owner: "a", project: "p")
    let inbox = InboxPage(items: [], total: 0, unread: 0)
    await cache.putInbox(inbox, owner: "a")
  }

  func testColdStartLoadsBoardAssignedAndInboxForCurrentOwnerOnly() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    try await seed(WorkspaceCache(file: path))
    let cold = WorkspaceCache(file: path)
    let other = await cold.open(owner: "b")
    let foreign = await cold.board(owner: "a", project: "p")
    XCTAssertNil(other)
    XCTAssertNil(foreign)
    let list = await cold.open(owner: "a")
    let last = await cold.lastProject(owner: "a")
    let board = await cold.board(owner: "a", project: "p")
    let mine = await cold.assigned(owner: "a", project: "p")
    let inbox = await cold.inbox(owner: "a")
    XCTAssertEqual(list?.value.first?.name.count, 200)
    XCTAssertEqual(last, "p")
    XCTAssertEqual(board?.value.pages["s"]?.items.first?.id, "t")
    XCTAssertEqual(mine?.value.items.first?.id, "t")
    XCTAssertEqual(inbox?.value.total, 0)
    XCTAssertNotNil(board?.date)
  }

  func testDeletingTaskInvalidatesBothSnapshotsButKeepsProjectAndOtherAccounts() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let cache = WorkspaceCache(file: path)
    try await seed(cache)
    await cache.invalidateTasks(owner: "b", project: "p")
    let original = await cache.board(owner: "a", project: "p")
    XCTAssertEqual(original?.value.pages["s"]?.items.first?.id, "t")
    await cache.invalidateTasks(owner: "a", project: "p")
    let cold = WorkspaceCache(file: path)
    let projects = await cold.open(owner: "a")
    let board = await cold.board(owner: "a", project: "p")
    let mine = await cold.assigned(owner: "a", project: "p")
    XCTAssertEqual(projects?.value.first?.id, "p")
    XCTAssertNil(board)
    XCTAssertNil(mine)
  }

  func testMembershipLossRemovesDataAndBlocksLateResponses() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let cache = WorkspaceCache(file: path)
    try await seed(cache)
    let pending = await cache.board(owner: "a", project: "p")
    let saved = try XCTUnwrap(pending?.value)
    await cache.reconcile([], owner: "a")
    await cache.putBoard(saved, owner: "a")
    let restart = WorkspaceCache(file: path)
    let projects = await restart.open(owner: "a")
    XCTAssertEqual(projects?.value.count, 0)
    await restart.reconcile([saved.project], owner: "a")
    let board = await restart.board(owner: "a", project: "p")
    let inbox = await restart.inbox(owner: "a")
    let mine = await restart.assigned(owner: "a", project: "p")
    let last = await restart.lastProject(owner: "a")
    XCTAssertNil(board)
    XCTAssertNil(inbox)
    XCTAssertNil(mine)
    XCTAssertNil(last)
  }

  func testPendingBoardCannotUndoConfirmedDowngradeOnRestart() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let cache = WorkspaceCache(file: path)
    func project(_ role: String) -> Project {
      Project(
        id: "p", name: "Работа", description: "", color: "#315F72",
        members: [ProjectMember(userId: "a", role: role, name: "Тест")], isArchived: false)
    }
    let member = project("member")
    let viewer = project("viewer")
    _ = await cache.open(owner: "a")
    await cache.reconcile([member], owner: "a")
    let stale = BoardSnapshot(project: member, statuses: [], pages: [:])
    await cache.reconcile([viewer], owner: "a")
    await cache.putBoard(stale, owner: "a")
    let restart = WorkspaceCache(file: path)
    _ = await restart.open(owner: "a")
    let restored = await restart.board(owner: "a", project: "p")
    XCTAssertEqual(restored?.value.project, viewer)
    XCTAssertFalse(viewer.respectingAccess(in: member, userID: "a").canEdit(userID: "a"))
    XCTAssertTrue(member.respectingAccess(in: member, userID: "a").canEdit(userID: "a"))
  }

  func testLogoutRemovesDatabaseAndLateWriteCannotRecreateIt() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let cache = WorkspaceCache(file: path)
    try await seed(cache)
    XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
    await cache.clear()
    await cache.reconcile([], owner: "a")
    XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
  }

  func testReadNotificationStaysReadAndDoesNotLowerCountTwice() async throws {
    let path = file
    defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    let cache = WorkspaceCache(file: path)
    _ = await cache.open(owner: "a")
    let entry = InboxEntry(
      id: "n", title: "Тест", body: nil, projectId: nil,
      projectName: nil, taskId: nil, createdAt: "now", isRead: false)
    await cache.putInbox(InboxPage(items: [entry], total: 2, unread: 2), owner: "a")
    await cache.markRead(id: "n", owner: "a")
    await cache.markRead(id: "n", owner: "a")
    let saved = await cache.inbox(owner: "a")
    XCTAssertEqual(saved?.value.unread, 1)
    XCTAssertEqual(saved?.value.items.first?.isRead, true)
  }

  func testOldSessionHasNoImplicitOfflineAccount() throws {
    let old = try JSONDecoder().decode(
      Session.self, from: Data(#"{"access":"a","refresh":"r"}"#.utf8))
    XCTAssertNil(old.user)
  }
}

import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

@MainActor final class BoardStore: ObservableObject {
  @Published var project: Project
  @Published private(set) var deletedID: String?

  func receivedDeletion(_ id: String) {
    deletedID = id
    didRemoveTask(id)
  }
  @Published var statuses: [Status] = []
  @Published private(set) var accessRevoked = false
  @Published var tasks: [String: [TaskRecord]] = [:]
  @Published private var pending: Set<String> = []
  private var pageSizes: [String: Int] = [:]
  @Published private(set) var assigned: [TaskRecord] = []
  @Published private(set) var assignedTotal = 0
  @Published private(set) var fetchingAssigned = false
  private var assignedRequest = 0
  private var revision = 0
  var searchRevision: Int { revision }
  @Published var totals: [String: Int] = [:]
  @Published var loading = false
  @Published var error: String?
  @Published var offline = false
  @Published var syncFailed = false
  @Published var snapshotDate: Date?
  private var cache: WorkspaceCache?
  private var owner: String?
  private var directoryProject: Project
  let api: TaktAPI
  init(project: Project, api: TaktAPI) {
    self.project = project
    directoryProject = project
    self.api = api
  }
  func restoreCache(_ storage: WorkspaceCache, user: String) async {
    guard owner == nil else { return }
    cache = storage
    owner = user
    let id = project.id
    let before = revision
    let saved = await storage.board(owner: user, project: id)
    let mine = await storage.assigned(owner: user, project: id)
    guard !Task.isCancelled, owner == user, before == revision else { return }
    if let saved, statuses.isEmpty {
      apply(saved.value)
      snapshotDate = saved.date
    }
    if let mine, assigned.isEmpty {
      assigned = mine.value.items
      assignedTotal = mine.value.total
    }
  }

  func reconcileAccess(_ item: Project?, owner: String) {
    guard let item, item.id == project.id else {
      accessRevoked = true
      clear()
      return
    }
    directoryProject = item
    project = project.respectingAccess(in: item, userID: owner)
  }

  private func apply(_ result: BoardSnapshot) {
    project = result.project.respectingAccess(in: directoryProject, userID: owner ?? "")
    statuses = result.statuses
    tasks = result.pages.mapValues(\.items)
    pageSizes = result.pages.mapValues(\.pageSize)
    totals = result.pages.mapValues(\.total)
  }

  @Published private(set) var moving = false
  private var refreshing = false
  func load(quiet: Bool = false) async {
    while refreshing || moving || !pending.isEmpty {
      guard quiet else { return }
      do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return }
    }
    guard !Task.isCancelled else { return }
    refreshing = true
    loading = !quiet
    let expected = revision
    defer {
      loading = false
      refreshing = false
    }
    do {
      let result = try await api.boardSnapshot(projectID: project.id)
      guard !Task.isCancelled, expected == revision else { return }
      accessRevoked = false
      apply(result)
      error = nil
      offline = false
      syncFailed = false
      snapshotDate = Date()
      if let owner { await cache?.putBoard(result, owner: owner) }
    } catch {
      guard !Task.isCancelled, expected == revision else { return }
      if case APIError.http(let code, _, _) = error, [403, 404].contains(code) {
        accessRevoked = true
        if let owner { await cache?.removeProject(project.id, owner: owner) }
      } else {
        offline = error is URLError
        syncFailed = true
      }
      handle(error, quiet: quiet)
    }
  }
  private func handle(_ issue: Error, quiet: Bool = false) {
    guard !Task.isCancelled else { return }
    switch issue {
    case APIError.http(let status, _, _) where [401, 403, 404].contains(status): clear()
    case APIError.staleSession: clear()
    default: if quiet { return }
    }
    error = issue.localizedDescription
  }
  private func clear() {
    revision += 1
    statuses = []
    tasks = [:]
    totals = [:]
    pageSizes = [:]
    assignedRequest += 1
    fetchingAssigned = false
    assigned = []
    assignedTotal = 0
  }
  func loadAssigned(owner: String, more: Bool = false, quiet: Bool = false) async {
    guard !more || (!fetchingAssigned && assigned.count < assignedTotal) else { return }
    assignedRequest += 1
    let token = assignedRequest
    let before = more ? assigned : []
    let page = before.count / 50 + 1
    fetchingAssigned = !quiet
    defer { if token == assignedRequest { fetchingAssigned = false } }
    do {
      let result = try await api.assignedTasks(projectID: project.id, ownerID: owner, page: page)
      guard !Task.isCancelled, token == assignedRequest else { return }
      let rows = Array(before.prefix(min((page - 1) * 50, result.total))) + result.items
      guard Set(rows.map(\.id)).count == rows.count else {
        throw APIError.server("Порядок задач изменился. Обновите список.")
      }
      assigned = rows
      assignedTotal = result.total
      error = nil
      if !more { await cache?.putAssigned(result, owner: owner, project: project.id) }
    } catch { if token == assignedRequest { handle(error, quiet: quiet) } }
  }
  func loadingMore(_ status: Status) -> Bool { pending.contains(status.id) }
  func loadNext(_ status: Status) async {
    let key = status.id
    guard !refreshing, !moving, let size = pageSizes[key], let current = tasks[key],
      current.count < (totals[key] ?? 0), pending.insert(key).inserted
    else { return }
    defer { pending.remove(key) }
    let expected = revision
    do {
      let result = try await api.tasks(
        projectID: project.id, statusID: key, page: current.count / size + 1, pageSize: size)
      guard !Task.isCancelled, expected == revision else { return }
      guard result.pageSize == size,
        let merged = result.merging(into: current, projectID: project.id, statusID: key)
      else {
        throw APIError.server("Порядок задач изменился. Обновите доску.")
      }
      tasks[key] = merged
      totals[key] = result.total
    } catch { handle(error) }
  }
  func move(_ task: TaskRecord, column: String, slot: Int, onRollback: () -> Void) async {
    guard let owner, project.canEdit(userID: owner), !moving, !accessRevoked,
      task.projectId == project.id, statuses.contains(where: { $0.id == column })
    else { return }
    guard
      let operation = BoardMove(task: task, column: column, slot: slot, rows: tasks, totals: totals)
    else {
      if let loaded = tasks[column], loaded.count < totals[column, default: 0],
        slot >= loaded.filter({ $0.id != task.id }).count
      {
        error = "Загрузите следующую страницу перед переносом в конец столбца."
      }
      return
    }
    guard operation.apply(to: &tasks, totals: &totals) else { return }
    moving = true
    revision += 1
    do {
      let saved = try await api.moveTask(operation)
      if let index = tasks[column]?.firstIndex(where: {
        $0.id == task.id && $0.updatedAt == task.updatedAt
          && $0.position == operation.proposed.position
      }) {
        tasks[column]?[index] = saved
      }
      moving = false
      if !accessRevoked { await load(quiet: true) }
    } catch {
      moving = false
      if operation.rollback(in: &tasks, totals: &totals) { onRollback() }
      if case APIError.http(let code, _, _) = error, [403, 404, 409].contains(code) {
        await load(quiet: true)
      }
      if !accessRevoked { self.error = "Перенос не подтверждён. " + TaskActionError.message(error) }
    }
  }

  func reloadColumns() async {
    revision += 1
    if let owner { await cache?.invalidateTasks(owner: owner, project: project.id) }
    await load(quiet: true)
    if let owner, !accessRevoked { await loadAssigned(owner: owner, quiet: true) }
  }

  func didRemoveTask(_ id: String) {
    revision += 1
    assignedRequest += 1
    fetchingAssigned = false
    if assigned.contains(where: { $0.id == id }) {
      assigned.removeAll { $0.id == id }
      assignedTotal = max(0, assignedTotal - 1)
    }
    for key in Array(tasks.keys) where tasks[key]?.contains(where: { $0.id == id }) == true {
      tasks[key]?.removeAll { $0.id == id }
      totals[key] = max(0, (totals[key] ?? 0) - 1)
    }
    guard let owner, !accessRevoked else { return }
    Task {
      await cache?.invalidateTasks(owner: owner, project: project.id)
      await load(quiet: true)
      if !accessRevoked { await loadAssigned(owner: owner, quiet: true) }
    }
  }

  func replace(_ task: TaskRecord, previous: TaskRecord? = nil) {
    guard task.projectId == project.id, totals[task.statusId] != nil else { return }
    revision += 1
    let visible = tasks.first { $0.value.contains { $0.id == task.id } }?.key
    let origin = visible ?? previous?.statusId
    if origin == task.statusId {
      // A notification can open a task below the loaded range. Editing its
      // title must not change the count or insert a duplicate into page one.
      if let index = tasks[task.statusId]?.firstIndex(where: { $0.id == task.id }) {
        tasks[task.statusId]?[index] = task
      }
      return
    }
    if let origin {
      tasks[origin]?.removeAll { $0.id == task.id }
      totals[origin] = max(tasks[origin]?.count ?? 0, (totals[origin] ?? 1) - 1)
    }
    tasks[task.statusId, default: []].insert(task, at: 0)
    totals[task.statusId, default: 0] += 1
  }
}

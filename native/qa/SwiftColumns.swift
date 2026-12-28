import Foundation
import TaktCore

func checkColumnChanges(api: TaktAPI, user: String) async throws {
  let project = try await api.createProject(name: "[E2E] Столбцы", description: "")
  let board = try await api.boardSnapshot(projectID: project.id)
  guard let first = board.statuses.first(where: { !$0.isDone }) else { throw QA.mismatch }
  var form = ColumnSettings(columns: board.statuses)
  form.name = "  Согласование  "
  let created = try await api.saveColumn(form, in: project.id, previous: nil)
  try verify(created.name == "Согласование")
  let task = try await api.createTask(
    requestID: UUID().uuidString, projectID: project.id, statusID: created.id,
    title: "Принять заказ", description: "", assigneeIDs: [user], priority: "low")
  form.done = true
  form.name = "Отгружено"
  form.color = "#398A62"
  let done = try await api.saveColumn(form, in: project.id, previous: created)
  let finished = try await api.task(id: task.id)
  try verify(finished.closedAt != nil && done.isDone && done.color == form.color)
  form.name = "Завершено"
  let renamed = try await api.saveColumn(form, in: project.id, previous: done)
  try verify(try await api.task(id: task.id).closedAt == finished.closedAt)
  form.done = false
  let reopened = try await api.saveColumn(form, in: project.id, previous: renamed)
  try verify(try await api.task(id: task.id).closedAt == nil)
  let count = try await api.deleteColumn(
    reopened.id, movingTo: first.id, total: 1, columns: board.statuses + [reopened])
  let moved = try await api.task(id: task.id)
  try verify(count == 1 && moved.statusId == first.id && moved.closedAt == nil)
  let empty = try await api.saveColumn(form, in: project.id, previous: nil)
  try verify(
    try await api.deleteColumn(empty.id, movingTo: nil, total: 0, columns: board.statuses + [empty])
      == 0)
  let final = try await api.boardSnapshot(projectID: project.id)
  try verify(final.statuses.map(\.id) == board.statuses.map(\.id))
}

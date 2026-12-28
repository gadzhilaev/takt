import SwiftUI
import TaktCore

extension TaskEditor {
  var draft: TaskDraft {
    TaskDraft(original: original, local: form, requestID: creationRequestID)
  }

  @MainActor func restore() async {
    guard !ready else { return }
    do {
      let opened = try await drafts.open(scope)
      guard !Task.isCancelled else { return }
      session = opened
      if let saved = opened.saved {
        creationRequestID = saved.requestID
        integrate(saved, with: original)
        notice =
          draftIsDirty ? "Восстановлен черновик на этом устройстве." : "Все изменения уже на доске."
        if !draftIsDirty { try await drafts.write(nil, for: opened) }
      }
    } catch is CancellationError { return } catch { draftError = true }
    ready = true
  }

  func integrate(_ saved: TaskDraft, with current: TaskFormValues) {
    let merged = saved.merge(with: current)
    original = current
    form = merged.mine
    conflict = merged.conflicts.isEmpty ? nil : merged
  }

  func display(_ field: TaskDraft.Field, in value: TaskFormValues) -> String {
    switch field {
    case .title: return value.title
    case .description: return value.description
    case .statusID:
      return statuses.first(where: { $0.id == value.statusID })?.name ?? "Столбец удалён"
    case .deadline:
      return value.deadline?.formatted(date: .abbreviated, time: .shortened) ?? "Без срока"
    case .priority: return priorityTitle(value.priority)
    case .assigneeIDs:
      return value.assigneeIDs.sorted().map { id in
        project.members?.first(where: { $0.userId == id })?.name ?? "Бывший участник"
      }.joined(separator: ", ")
    case .resultText: return value.resultText
    }
  }

  func versionButton(_ label: String, value: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 3) {
        Text(label).font(.footnote.weight(.semibold)).foregroundColor(TaktStyle.teal)
        Text(value.isEmpty ? "Пусто" : value)
          .font(.subheadline).multilineTextAlignment(.leading).foregroundColor(TaktStyle.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  func resolve(_ choice: TaskDraft.Merge) {
    form = choice.mine
    if !choice.conflicts.isEmpty {
      conflict = choice
      return
    }
    conflict = nil
    notice = draftIsDirty ? "Проверьте изменения и нажмите галочку." : "Все изменения уже на доске."
    scheduleWrite(immediate: true)
  }

  func scheduleWrite(immediate: Bool = false) {
    guard !blocked, conflict == nil, session != nil else { return }
    pendingWrite?.cancel()
    pendingWrite = Task { @MainActor in
      if !immediate {
        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
      }
      guard !Task.isCancelled else { return }
      await persist()
    }
  }

  @MainActor func persist() async {
    // Keep the original three-way comparison on disk until the user resolves it.
    guard let session, conflict == nil else { return }
    do {
      try await drafts.write(draftIsDirty ? draft : nil, for: session)
      if !Task.isCancelled { draftError = false }
    } catch {
      if !Task.isCancelled { draftError = true }
    }
  }

  @MainActor func close(keeping: Bool) async {
    guard !blocked else { return }
    busy = true
    defer { busy = false }
    pendingWrite?.cancel()
    if keeping {
      await persist()
      guard !draftError else { return }
    }
    do {
      if let session { try await drafts.close(session, discard: !keeping) }
      session = nil
      dismiss()
    } catch { message = "Не удалось удалить черновик. Повторите попытку." }
  }

  func installFresh(_ updated: TaskRecord) {
    snapshot = updated
    original = TaskFormValues(updated)
    form = original
  }

  @MainActor func save() async {
    guard canSave else { return }
    busy = true
    defer { busy = false }
    pendingWrite?.cancel()
    await persist()
    do {
      let result: TaskRecord
      if let snapshot {
        let changes = form.changes(from: original)
        if changes.isEmpty {
          result = snapshot
        } else {
          result = try await api.saveTask(
            taskID: snapshot.id, expectedUpdatedAt: snapshot.updatedAt, fields: changes)
        }
      } else {
        result = try await api.createTask(
          requestID: creationRequestID, projectID: project.id, statusID: form.statusID,
          title: form.cleanTitle, description: form.description,
          assigneeIDs: form.assigneeIDs.sorted(), priority: form.priority, dueDate: form.deadline)
      }
      if let session {
        do { try await drafts.close(session, discard: true) } catch {
          onSave(result)
          installFresh(result)
          message =
            "Задача сохранена. Не удалось удалить локальный черновик. Закройте форму ещё раз."
          return
        }
      }
      session = nil
      onSave(result)
      dismiss()
    } catch APIError.http(status: 409, code: "task_conflict", message: _) {
      guard let snapshot else { return }
      do {
        let latest = try await api.task(id: snapshot.id)
        self.snapshot = latest
        integrate(draft, with: TaskFormValues(latest))
        message = nil
        notice =
          draftIsDirty
          ? "Правки объединены. Проверьте их и нажмите галочку." : "Все изменения уже на доске."
        await persist()
      } catch {
        if TaskActionError.missing(error) {
          reportMissing()
        } else {
          message = TaskActionError.message(error)
        }
      }
    } catch {
      if snapshot != nil && TaskActionError.missing(error) {
        reportMissing()
      } else {
        message = TaskActionError.message(error)
      }
    }
  }
}

import SwiftUI
import TaktCore

struct TaskActivitySection: View {
  let task: TaskRecord
  let api: TaktAPI
  let onMissing: () -> Void
  @State private var events: [TaskActivity] = []
  @State private var loading = true
  @State private var expanded = false
  @State private var failure: String?
  @State private var retry = 0

  var body: some View {
    Section {
      let created = TaktDate.created(task.createdAt)
      if task.author != nil || created != nil {
        HStack(spacing: 8) {
          if let author = task.author, !author.name.isEmpty {
            Text(String(author.name.prefix(1)).uppercased())
              .font(.caption.weight(.semibold))
              .padding(7).background(Circle().fill(TaktStyle.primary.opacity(0.13)))
              .accessibilityHidden(true)
          }
          VStack(alignment: .leading, spacing: 2) {
            if let author = task.author, !author.name.isEmpty {
              Text("Автор: \(author.name)").fontWeight(.medium)
            }
            if let created { Text(created).foregroundColor(.secondary) }
          }
        }.font(.footnote).accessibilityElement(children: .combine)
          .accessibilityIdentifier("task-author")
      }
      if loading {
        ProgressView("Загрузка истории…")
      } else if let failure {
        Text(failure).foregroundColor(TaktStyle.error)
        Button("Повторить загрузку истории") { retry += 1 }
      } else if !events.isEmpty {
        Button {
          expanded.toggle()
        } label: {
          HStack {
            Text("История").fontWeight(.semibold)
            Spacer()
            Text(String(events.count)).foregroundColor(.secondary)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
          }.foregroundColor(TaktStyle.ink)
        }
        .accessibilityLabel("История")
        .accessibilityValue(expanded ? "Развёрнута" : "Свёрнута")
        if expanded {
          ForEach(events) { item in
            VStack(alignment: .leading, spacing: 5) {
              Text(item.user.name).font(.subheadline.weight(.semibold))
              Text(item.title).fixedSize(horizontal: false, vertical: true)
              if let date = TaktDate.parse(item.createdAt) {
                Text(timestamp(date)).font(.caption).foregroundStyle(.secondary)
              }
            }
            .font(.subheadline).accessibilityElement(children: .combine)
          }
        }
      }
    }
    .task(id: retry) {
      loading = true
      failure = nil
      do {
        let entries = try await api.taskActivity(task.id)
        guard !Task.isCancelled else { return }
        events = entries.filter(\.belongsInHistory)
      } catch {
        guard !Task.isCancelled else { return }
        if TaskActionError.missing(error) {
          onMissing()
        } else {
          failure = TaskActionError.message(error)
        }
      }
      loading = false
    }
  }

  private func timestamp(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "ru_RU")))
  }
}

extension TaskEditor {
  @MainActor func reportMissing() {
    guard !removed, !deleting else { return }
    confirmDelete = false
    discard = false
    missing = true
  }

  @MainActor func deleteTask() async {
    guard !blocked, let current = snapshot, current.canDelete(userID: userID, in: project)
    else { return }
    busy = true
    deleting = true
    defer {
      busy = false
      deleting = false
    }
    do {
      try await api.deleteTask(current.id)
      await finishRemoval()
    } catch {
      if TaskActionError.missing(error) {
        await finishRemoval()
      } else {
        deleteError = TaskActionError.message(error)
      }
    }
  }

  @MainActor func finishRemoval() async {
    guard let task, !removed else { return }
    removed = true
    pendingWrite?.cancel()
    if let session { try? await drafts.close(session, discard: true) }
    session = nil
    if currentBoard.deletedID != task.id { onDelete(task.id) }
    dismiss()
  }
}

import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

func priorityTitle(_ value: String) -> String {
  switch value {
  case "urgent": "Срочно"
  case "high": "Важно"
  case "low": "Низкий"
  default: "Обычный"
  }
}

struct TaskDetailsView: View {
  let task: TaskRecord
  let api: TaktAPI
  let onDeleted: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationView {
      Form {
        Section("Задача") {
          Text(task.title).font(.headline)
          if let description = task.description, !description.isEmpty {
            Text(description).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          }
          if let status = task.status { LabeledText(label: "Столбец", value: status.name) }
          LabeledText(label: "Приоритет", value: priorityTitle(task.priority))
          if let date = TaktDate.parse(task.dueDate) {
            LabeledText(label: "Срок", value: date.formatted(date: .abbreviated, time: .shortened))
          }
          if let assignees = task.assignees, !assignees.isEmpty {
            LabeledText(label: "Исполнители", value: assignees.map(\.name).joined(separator: ", "))
          }
        }
        AttachmentSection(
          title: "Файлы задачи", taskID: task.id, attachments: task.attachments ?? [],
          isResult: false, editable: false, api: api, onUploadStateChanged: { _ in },
          onTaskUpdated: { _ in }
        )
        if task.resultText != nil || !(task.resultAttachments ?? []).isEmpty {
          Section("Результат") {
            if let text = task.resultText, !text.isEmpty {
              Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
              Text("Нет текста результата").foregroundStyle(.secondary)
            }
          }
          AttachmentSection(
            title: "Файлы результата", taskID: task.id,
            attachments: task.resultAttachments ?? [], isResult: true, editable: false, api: api,
            onUploadStateChanged: { _ in }
          ) { _ in }
        }
        TaskActivitySection(task: task, api: api) {
          onDeleted(task.id)
          dismiss()
        }
      }
      .navigationTitle("Задача")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
    }
  }
}

private struct LabeledText: View {
  let label: String
  let value: String
  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label).foregroundStyle(.secondary)
      Spacer(minLength: 12)
      Text(value).multilineTextAlignment(.trailing)
    }
  }
}

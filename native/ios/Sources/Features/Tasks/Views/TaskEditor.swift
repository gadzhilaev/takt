import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

struct TaskEditor: View {
  let task: TaskRecord?
  let userID: String
  let project: Project
  let statuses: [Status]
  let api: TaktAPI
  let drafts: TaskDraftStore
  let onSave: (TaskRecord) -> Void
  let onDelete: (String) -> Void
  @State var confirmDelete = false
  @State var deleteError: String?
  @EnvironmentObject var currentBoard: BoardStore
  @State var removed = false
  @State var deleting = false
  @State var missing = false
  let scope: TaskDraftStore.Scope
  @Environment(\.dismiss) var dismiss
  @Environment(\.scenePhase) var scenePhase
  @State var discard = false
  @State var snapshot: TaskRecord?
  @State var original: TaskFormValues
  @State var form: TaskFormValues
  @State var busy = false
  @State var message: String?
  @State var conflict: TaskDraft.Merge?
  @State var uploadingAttachment = false
  @State var creationRequestID = UUID().uuidString
  @State var session: TaskDraftStore.Session?
  @State var ready = false
  @State var notice: String?
  @State var draftError = false
  @State var pendingWrite: Task<Void, Never>?

  init(
    task: TaskRecord?, status: Status? = nil, userID: String,
    project: Project, statuses: [Status], api: TaktAPI, drafts: TaskDraftStore,
    onDelete: @escaping (String) -> Void = { _ in },
    onSave: @escaping (TaskRecord) -> Void
  ) {
    self.task = task
    self.userID = userID
    self.project = project
    self.statuses = statuses
    self.api = api
    self.drafts = drafts
    self.onSave = onSave
    self.onDelete = onDelete
    let values =
      task.map(TaskFormValues.init) ?? TaskFormValues(statusID: status?.id ?? "", ownerID: userID)
    scope = .init(
      owner: userID, project: project.id,
      target: task.map { .edit($0.id) } ?? .create(values.statusID))
    _snapshot = State(initialValue: task)
    _original = State(initialValue: values)
    _form = State(initialValue: values)
  }

  var selectedStatusIsDone: Bool {
    statuses.first(where: { $0.id == form.statusID })?.isDone ?? false
  }
  var resultNeedsDone: Bool {
    !selectedStatusIsDone && form.resultText != original.resultText
  }
  var missingStatus: Bool { !statuses.contains { $0.id == form.statusID } }
  var titleTooLong: Bool { form.cleanTitle.unicodeScalars.count > 500 }
  var unavailableMembers: Set<String> {
    guard let members = project.members, !members.isEmpty else { return [] }
    return form.assigneeIDs.subtracting(members.map(\.userId))
  }
  var draftIsDirty: Bool { form != original }
  var blocked: Bool { !ready || busy || uploadingAttachment || missing }
  var canSave: Bool {
    !blocked && conflict == nil && !form.cleanTitle.isEmpty && !titleTooLong
      && !form.assigneeIDs.isEmpty
      && unavailableMembers.isEmpty && !missingStatus && !resultNeedsDone
  }

  var body: some View {
    NavigationView {
      Form {
        if let conflict, let field = conflict.conflicts.first {
          Section("Выберите вариант · \(field.rawValue)") {
            versionButton("Мой вариант", value: display(field, in: conflict.mine)) {
              resolve(conflict.choosingFirst(keepMine: true))
            }
            versionButton("На доске", value: display(field, in: conflict.theirs)) {
              resolve(conflict.choosingFirst(keepMine: false))
            }
            Text("Остальные правки сохранятся.").font(.footnote).foregroundColor(TaktStyle.muted)
          }
        } else if let notice {
          Label(notice, systemImage: "doc.text").font(.footnote).foregroundColor(TaktStyle.teal)
        }
        if draftError {
          Text("Черновик не сохранён на устройстве. Проверьте свободное место и повторите попытку.")
            .font(.footnote).foregroundColor(TaktStyle.error)
        }
        if let message { Text(message).foregroundColor(TaktStyle.error) }
        fields.disabled(conflict != nil)
        if let current = snapshot {
          TaskActivitySection(task: current, api: api) { reportMissing() }
          if current.canDelete(userID: userID, in: project) {
            Section {
              Button("Удалить задачу", role: .destructive) { confirmDelete = true }
                .alert("Удалить задачу?", isPresented: $confirmDelete) {
                  Button("Удалить", role: .destructive) { Task { await deleteTask() } }
                  Button("Отмена", role: .cancel) {}
                } message: {
                  Text("Действие нельзя отменить.")
                }
              if let deleteError { Text(deleteError).foregroundColor(TaktStyle.error) }
            }
          }
        }
      }
      .disabled(blocked)
      .interactiveDismissDisabled(blocked || draftIsDirty)
      .confirmationDialog(
        "Что сделать с изменениями?", isPresented: $discard, titleVisibility: .visible
      ) {
        Button("Оставить черновик") { Task { await close(keeping: true) } }
        Button("Удалить черновик", role: .destructive) { Task { await close(keeping: false) } }
        Button("Продолжить редактирование", role: .cancel) {}
      }
      .navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .principal) {
          Text(task == nil ? "Новая задача" : "Задача").font(.headline)
            .foregroundColor(TaktStyle.ink).lineLimit(1).minimumScaleFactor(0.85)
            .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .cancellationAction) {
          Button {
            if draftIsDirty { discard = true } else { Task { await close(keeping: false) } }
          } label: {
            Image(systemName: "xmark")
          }
          .accessibilityLabel("Закрыть задачу").disabled(blocked)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await save() }
          } label: {
            Image(systemName: "checkmark").foregroundColor(
              canSave ? TaktStyle.teal : TaktStyle.muted)
          }
          .accessibilityLabel("Сохранить задачу").disabled(!canSave)
        }
      }
    }
    .task { await restore() }
    .onChange(of: currentBoard.deletedID) { id in
      if let id, id == task?.id { reportMissing() }
    }
    .alert("Задача удалена", isPresented: $missing) {
      if draftIsDirty {
        Button("Скопировать текст и закрыть") {
          UIPasteboard.general.setItems(
            [
              [
                "public.utf8-plain-text": [form.title, form.description, form.resultText]
                  .filter { !$0.isEmpty }.joined(separator: "\n\n")
              ]
            ],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
          Task { await finishRemoval() }
        }
      }
      Button("Вернуться на доску", role: .cancel) { Task { await finishRemoval() } }
    } message: {
      Text(
        draftIsDirty
          ? "Этой задачи больше нет. Вы можете скопировать свои правки перед выходом."
          : "Этой задачи больше нет на доске.")
    }
    .onChange(of: form) { _ in scheduleWrite() }
    .onChange(of: scenePhase) { phase in
      if phase != .active { scheduleWrite(immediate: true) }
    }
    .onDisappear {
      if !busy && !draftIsDirty, let session {
        pendingWrite?.cancel()
        self.session = nil
        ready = false
        Task { try? await drafts.close(session, discard: true) }
      }
    }
  }

  @ViewBuilder var fields: some View {
    Section("Задача") {
      TextField("Название", text: $form.title)
      if titleTooLong {
        Text("Сократите название до 500 символов.").font(.footnote).foregroundColor(TaktStyle.error)
      }
      TextEditor(text: $form.description).accessibilityLabel("Описание").frame(minHeight: 88)
      Picker("Приоритет", selection: $form.priority) {
        Text("Низкий").tag("low")
        Text("Обычный").tag("medium")
        Text("Важно").tag("high")
        Text("Срочно").tag("urgent")
      }
    }
    Section("Срок") {
      if let deadline = form.deadline {
        DatePicker(
          "Сдать до", selection: Binding(get: { deadline }, set: { form.deadline = $0 }),
          displayedComponents: [.date, .hourAndMinute]
        ).labelsHidden()
          .accessibilityLabel("Срок задачи")
        Button("Убрать срок", role: .destructive) { form.deadline = nil }
      } else {
        Button("Назначить срок") {
          form.deadline = Calendar.current.date(byAdding: .day, value: 1, to: Date())
        }
      }
    }
    if !(project.members ?? []).isEmpty {
      Section("Исполнители") {
        if !unavailableMembers.isEmpty {
          Text("Некоторые исполнители больше не в проекте. Проверьте список.")
            .font(.footnote).foregroundColor(TaktStyle.error)
          Button("Убрать недоступных исполнителей") {
            form.assigneeIDs.subtract(unavailableMembers)
          }
        }
        ForEach(project.members ?? [], id: \.userId) { member in
          Toggle(
            member.name,
            isOn: Binding(
              get: { form.assigneeIDs.contains(member.userId) },
              set: { selected in
                if selected {
                  form.assigneeIDs.insert(member.userId)
                } else {
                  form.assigneeIDs.remove(member.userId)
                }
              }
            ))
        }
      }
    }
    if let current = snapshot {
      AttachmentSection(
        title: "Файлы задачи", taskID: current.id, attachments: current.attachments ?? [],
        isResult: false, editable: !draftIsDirty, api: api,
        onUploadStateChanged: { uploadingAttachment = $0 }, onTaskUpdated: installFresh
      )
      if draftIsDirty {
        Text("Сначала сохраните изменения задачи, затем добавьте файлы.")
          .font(.caption).foregroundStyle(.secondary)
      }
      if resultNeedsDone {
        Section("Незавершённый результат") {
          Text("Чтобы сохранить результат, выберите завершающий столбец.")
            .font(.footnote).foregroundColor(TaktStyle.error)
          Text(form.resultText).textSelection(.enabled)
          Button("Вернуть прежний результат", role: .destructive) {
            form.resultText = original.resultText
          }
        }
      }
      if selectedStatusIsDone {
        Section("Результат") {
          TextEditor(text: $form.resultText).frame(minHeight: 100).onChange(of: form.resultText) {
            value in
            if value.count > 10_000 { form.resultText = String(value.prefix(10_000)) }
          }
          .accessibilityLabel("Текст результата")
          Text("\(form.resultText.count)/10000").font(.caption2).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        AttachmentSection(
          title: "Файлы результата", taskID: current.id,
          attachments: current.resultAttachments ?? [], isResult: true,
          editable: current.status?.isDone == true && !draftIsDirty, api: api,
          onUploadStateChanged: { uploadingAttachment = $0 }, onTaskUpdated: installFresh
        )
        if current.status?.isDone != true {
          Text(
            "Сначала сохраните переход в завершённый столбец, затем добавьте файлы результата."
          )
          .font(.caption).foregroundStyle(.secondary)
        }
      } else if current.resultText?.isEmpty == false
        || !(current.resultAttachments ?? []).isEmpty
      {
        Section("Результат") {
          if let result = current.resultText, !result.isEmpty {
            Text(result).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          }
        }
        AttachmentSection(
          title: "Файлы результата", taskID: current.id,
          attachments: current.resultAttachments ?? [], isResult: true, editable: false,
          api: api, onUploadStateChanged: { _ in }, onTaskUpdated: { _ in }
        )
      }
    }
    if task != nil {
      Section("Столбец") {
        if missingStatus {
          Text("Этого столбца больше нет. Выберите другой.").font(.footnote).foregroundColor(
            TaktStyle.error)
        }
        Picker("Статус", selection: $form.statusID) {
          if missingStatus { Text("Выберите столбец").tag(form.statusID) }
          ForEach(statuses) { target in
            Text(target.name).tag(target.id)
          }
        }
      }
    }
  }
}

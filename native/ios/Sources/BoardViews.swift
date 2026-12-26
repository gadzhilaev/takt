import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

@MainActor final class BoardModel: ObservableObject {
  @Published var project: Project
  @Published var statuses: [Status] = []
  @Published var tasks: [String: [TaskRecord]] = [:]
  @Published private var pending: Set<String> = []
  @Published var pages: [String: Int] = [:]
  @Published var totals: [String: Int] = [:]
  @Published var loading = false
  @Published var error: String?
  let api: TaktAPI
  init(project: Project, api: TaktAPI) {
    self.project = project
    self.api = api
  }
  func load(reset: Bool = false) async {
    guard !loading && pending.isEmpty else { return }
    if reset {
      tasks.removeAll()
      pages.removeAll()
      totals.removeAll()
    }
    loading = true
    defer { loading = false }
    do {
      let (p, s) = try await api.board(projectID: project.id)
      project = p
      statuses = s
      for status in s { await loadNext(status) }
    } catch let caught { error = caught.localizedDescription }
  }
  func loadNext(_ status: Status) async {
    guard pending.insert(status.id).inserted else { return }
    defer { pending.remove(status.id) }
    let next = (pages[status.id] ?? 0) + 1
    do {
      let result = try await api.tasks(projectID: project.id, statusID: status.id, page: next)
      let existing = Set(tasks[status.id, default: []].map(\.id))
      tasks[status.id, default: []] += result.items.filter { !existing.contains($0.id) }
      pages[status.id] = result.page
      totals[status.id] = result.total
    } catch let caught { error = caught.localizedDescription }
  }
  func replace(_ task: TaskRecord) {
    var found = false
    for key in Array(tasks.keys) {
      if let index = tasks[key]?.firstIndex(where: { $0.id == task.id }) {
        if key == task.statusId {
          tasks[key]?[index] = task
          found = true
        } else {
          tasks[key]?.remove(at: index)
          totals[key] = max(0, (totals[key] ?? 1) - 1)
        }
      }
    }
    if !found {
      tasks[task.statusId, default: []].insert(task, at: 0)
      totals[task.statusId, default: 0] += 1
    }
  }

}
private enum BoardSheet: Identifiable {
  case create(Status)
  case edit(TaskRecord)
  case details(TaskRecord)
  case digest
  case checkin
  var id: String {
    switch self {
    case .create(let status): "create-\(status.id)"
    case .edit(let task): "edit-\(task.id)"
    case .details(let task): "details-\(task.id)"
    case .digest: "digest"
    case .checkin: "checkin"
    }
  }
}
struct BoardView: View {
  @EnvironmentObject private var app: AppModel
  @StateObject private var board: BoardModel
  @State private var sheet: BoardSheet?
  @State private var pendingTaskID: String?
  init(project: Project, api: TaktAPI, initialTaskID: String? = nil) {
    _pendingTaskID = State(initialValue: initialTaskID)
    _board = StateObject(wrappedValue: BoardModel(project: project, api: api))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if board.loading && board.statuses.isEmpty {
        ProgressView("Загружаем доску…").frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        GeometryReader { space in
          ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
              ForEach(board.statuses) { status in
                ScrollView(.vertical) { column(status).padding(.bottom, 16) }
                  .frame(width: min(320, max(180, space.size.width - 32)))
              }
            }.padding(.horizontal, 16)
          }
        }
      }
    }.background(TaktStyle.canvas).navigationTitle(board.project.name)
      .navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Menu {
            Button("Обновить доску") { Task { await board.load(reset: true) } }
              .disabled(board.loading)
            Button("Сводка проекта") { sheet = .digest }
            if board.project.canEdit(userID: app.user?.id) {
              Button("Чек-ин") { sheet = .checkin }
            }
            if board.project.canEdit(userID: app.user?.id) {
              ForEach(board.statuses) { status in
                Button("Задача: \(status.name)") { sheet = .create(status) }
              }
            }
          } label: {
            Image(systemName: "plus")
          }
        }
      }.refreshable { await board.load(reset: true) }.task {
        await board.load(reset: true)
        if let id = pendingTaskID, board.error == nil {
          pendingTaskID = nil
          await showTask(id)
        }
      }
      .sheet(item: $sheet) { destination in
        switch destination {
        case .edit(let task):
          TaskEditor(
            task: task, project: board.project, statuses: board.statuses, api: board.api
          ) { board.replace($0) }
        case .details(let task):
          TaskDetailsView(task: task, api: board.api)
        case .create(let status):
          TaskEditor(
            task: nil, projectID: board.project.id, status: status, userID: app.user?.id ?? "",
            project: board.project, statuses: board.statuses, api: board.api
          ) { board.replace($0) }
        case .digest:
          DigestView(project: board.project, api: board.api)
        case .checkin:
          CheckinView(project: board.project, api: board.api) { await board.load(reset: true) }
        }
      }.alert(
        "Доска",
        isPresented: Binding(
          get: { board.error != nil }, set: { if !$0 { board.error = nil } }
        )
      ) {
        Button("OK", role: .cancel) { board.error = nil }
      } message: {
        Text(board.error ?? "")
      }
  }
  private func showTask(_ id: String) async {
    do {
      let fullTask = try await board.api.task(id: id)
      guard fullTask.projectId == board.project.id else {
        throw APIError.server("Задача больше не находится в этом проекте.")
      }
      sheet = board.project.canEdit(userID: app.user?.id) ? .edit(fullTask) : .details(fullTask)
    } catch { board.error = error.localizedDescription }
  }

  @ViewBuilder private func column(_ status: Status) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Circle().fill(Color(hex: status.color)).frame(width: 8, height: 8)
        Text(status.name).font(.headline)
        Spacer()
        Text("\(board.totals[status.id] ?? board.tasks[status.id]?.count ?? 0)").foregroundStyle(
          .secondary)
      }.padding(.horizontal, 4)
      ForEach(board.tasks[status.id] ?? []) { task in
        Button {
          Task { await showTask(task.id) }
        } label: {
          VStack(alignment: .leading, spacing: 8) {
            Text(task.title).font(.subheadline.weight(.medium)).foregroundStyle(TaktStyle.ink)
              .frame(maxWidth: .infinity, alignment: .leading)
            if let deadline = TaktDate.parse(task.dueDate) {
              Label(
                deadline.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar"
              )
              .font(.caption).foregroundStyle(.secondary)
            }
            if let result = task.resultText, !result.isEmpty {
              Text(result).font(.caption).foregroundStyle(.secondary).lineLimit(3).frame(
                maxWidth: .infinity, alignment: .leading)
            }
            HStack {
              Text(
                priorityTitle(task.priority)
              ).font(.caption).foregroundStyle(.secondary)
              Spacer()
              Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
          }.padding(13).background(.white, in: RoundedRectangle(cornerRadius: 14)).overlay(
            RoundedRectangle(cornerRadius: 14).stroke(TaktStyle.line, lineWidth: 1))
        }
      }.buttonStyle(.plain)
      if (board.tasks[status.id]?.count ?? 0) < (board.totals[status.id] ?? 0) {
        Button("Ещё задачи") { Task { await board.loadNext(status) } }.font(
          .caption.weight(.medium)
        ).padding(.vertical, 8)
      }
    }.padding(12).frame(maxWidth: .infinity, alignment: .topLeading).background(
      Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
  }
}
private enum CheckinAnswerChoice: String, CaseIterable, Identifiable {
  case done
  case inProgress = "in_progress"
  case blocked
  var id: String { rawValue }
  var title: String {
    switch self {
    case .done: "Сделал"
    case .inProgress: "В работе"
    case .blocked: "Застрял"
    }
  }
  var symbol: String {
    switch self {
    case .done: "checkmark.circle"
    case .inProgress: "circle.lefthalf.filled"
    case .blocked: "exclamationmark.triangle"
    }
  }
}

private struct CheckinView: View {
  let project: Project
  let api: TaktAPI
  let onAnswered: () async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var checkin: Checkin?
  @State private var canStart = false
  @State private var choices: [String: CheckinAnswerChoice] = [:]
  @State private var reasons: [String: String] = [:]
  @State private var loading = true
  @State private var saving = false
  @State private var error: String?
  @State private var inspected: String?

  var body: some View {
    NavigationView {
      Group {
        if loading && checkin == nil {
          ProgressView("Загружаем чек-ин…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let checkin {
          Form {
            Section("Задачи · \(project.name)") {
              ForEach(checkin.items) { item in
                VStack(alignment: .leading, spacing: 9) {
                  Button {
                    Task { await inspect(item.taskId) }
                  } label: {
                    VStack(alignment: .leading, spacing: 4) {
                      Text(item.title).font(.body.weight(.medium)).foregroundStyle(TaktStyle.ink)
                      Text(
                        [item.status?.name, item.dueDate.map { "Срок: \($0.prefix(10))" }]
                          .compactMap { $0 }.joined(separator: " · ")
                      )
                      .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                  }.buttonStyle(.plain).accessibilityHint("Открыть подробности задачи")
                  if let old = item.answer {
                    Text("Сохранено: \(answerTitle(old))").font(.caption).foregroundStyle(
                      .secondary)
                  }
                  ForEach(CheckinAnswerChoice.allCases) { choice in
                    Button {
                      choices[item.taskId] = choice
                    } label: {
                      Label(
                        choice.title,
                        systemImage: choices[item.taskId] == choice
                          ? "checkmark.circle.fill" : choice.symbol
                      )
                      .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered).tint(
                      choices[item.taskId] == choice ? TaktStyle.teal : .gray
                    )
                    .accessibilityAddTraits(choices[item.taskId] == choice ? .isSelected : [])
                  }
                  if choices[item.taskId] == .blocked {
                    TextEditor(
                      text: Binding(
                        get: { reasons[item.taskId] ?? item.reason ?? "" },
                        set: { reasons[item.taskId] = String($0.prefix(280)) }
                      )
                    ).frame(minHeight: 72).accessibilityLabel("Причина блокировки, до 280 символов")
                    Text("\((reasons[item.taskId] ?? item.reason ?? "").count)/280")
                      .font(.caption2).foregroundStyle(.secondary).frame(
                        maxWidth: .infinity, alignment: .trailing)
                  }
                }.padding(.vertical, 4)
              }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if !choices.isEmpty {
              Section { Button("Сохранить ответы") { Task { await save() } }.disabled(saving) }
            }
          }
        } else {
          VStack(spacing: 12) {
            Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(TaktStyle.teal)
            Text(error ?? "Чек-ин не назначен").font(.headline)
            Text(
              canStart
                ? "Можно начать чек-ин сейчас." : "Для этого проекта сейчас нет задач для чек-ина."
            )
            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if canStart {
              Button("Пройти сейчас") { Task { await start() } }.buttonStyle(.borderedProminent)
                .tint(TaktStyle.teal).disabled(saving)
            }
            if error != nil { Button("Повторить") { Task { await load() } } }
          }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle("Чек-ин")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
      .onAppear { Task { await load() } }
      .refreshable { await load() }
    }
    .alert(
      "Задача", isPresented: Binding(get: { inspected != nil }, set: { if !$0 { inspected = nil } })
    ) {
      Button("Закрыть", role: .cancel) { inspected = nil }
    } message: {
      Text(inspected ?? "")
    }
  }
  private func answerTitle(_ value: String) -> String {
    switch value {
    case "done": "Сделал"
    case "in_progress": "В работе"
    case "blocked": "Застрял"
    default: value
    }
  }
  private func load() async {
    loading = true
    error = nil
    defer { loading = false }
    do {
      let result = try await api.currentCheckin(projectID: project.id)
      checkin = result.0
      canStart = result.1
      if let current = result.0 {
        choices = Dictionary(
          uniqueKeysWithValues: current.items.compactMap { item in
            guard let answer = item.answer, let value = CheckinAnswerChoice(rawValue: answer) else {
              return nil
            }
            return (item.taskId, value)
          })
      }
    } catch { self.error = error.localizedDescription }
  }
  private func start() async {
    saving = true
    error = nil
    defer { saving = false }
    do {
      checkin = try await api.startCheckin(projectID: project.id)
      canStart = false
    } catch { self.error = error.localizedDescription }
  }
  private func save() async {
    guard let checkin else { return }
    saving = true
    error = nil
    defer { saving = false }
    do {
      let payload = checkin.items.compactMap { item -> [String: String]? in
        guard let choice = choices[item.taskId] else { return nil }
        let reason = (reasons[item.taskId] ?? item.reason ?? "").trimmingCharacters(
          in: .whitespacesAndNewlines)
        if item.answer == choice.rawValue && (choice != .blocked || (item.reason ?? "") == reason) {
          return nil
        }
        var value = ["task_id": item.taskId, "answer": choice.rawValue]
        if choice == .blocked && !reason.isEmpty { value["reason"] = reason }
        return value
      }
      guard !payload.isEmpty else {
        await load()
        return
      }
      let updated = try await api.answerCheckin(id: checkin.id, answers: payload)
      self.checkin = updated
      choices = Dictionary(
        uniqueKeysWithValues: updated.items.compactMap { item in
          guard let answer = item.answer, let value = CheckinAnswerChoice(rawValue: answer) else {
            return nil
          }
          return (item.taskId, value)
        })
      reasons.removeAll()
      await onAnswered()
    } catch { self.error = error.localizedDescription }
  }
  private func inspect(_ id: String) async {
    do {
      let task = try await api.task(id: id)
      inspected = [task.title, task.description ?? "", task.resultText ?? ""].filter { !$0.isEmpty }
        .joined(separator: "\n\n")
    } catch let caught { self.error = caught.localizedDescription }
  }
}

private struct DigestView: View {
  let project: Project
  let api: TaktAPI
  @Environment(\.dismiss) private var dismiss
  @State private var period = "week"
  @State private var digest: Digest?
  @State private var loading = true
  @State private var saving = false
  @State private var error: String?
  @State private var inspected: String?
  var body: some View {
    NavigationView {
      Group {
        if loading && digest == nil {
          ProgressView("Загружаем сводку…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let digest {
          List {
            Section {
              Picker("Период", selection: $period) {
                Text("День").tag("day")
                Text("Неделя").tag("week")
                Text("Месяц").tag("month")
              }.pickerStyle(.segmented).onChange(of: period) { _ in Task { await load() } }
              Text("\(digest.period.start) — \(digest.period.end)").font(.caption).foregroundStyle(
                .secondary)
            }
            Section("Итоги") {
              metric("Сделано", digest.summary.done)
              metric("Застряло", digest.summary.stuck)
              metric("Скоро срок", digest.summary.dueSoon)
              if let participation = digest.summary.participation {
                metric("Участие в чек-инах", participation, suffix: "%")
              }
            }
            if let bottleneck = digest.bottleneck {
              Section("Узкое место") {
                Text("\(bottleneck.name) · в среднем \(Int(bottleneck.avgHours.rounded())) ч.")
              }
            }
            taskSection("Застряло", tasks: digest.stuck)
            taskSection("Просрочено", tasks: digest.overdue)
            taskSection("Скоро срок", tasks: digest.dueSoon)
            taskSection("Сделано", tasks: digest.done)
            Section("Чек-ины") {
              Text(
                digest.rhythm.enabled
                  ? "Ответили: \(digest.rhythm.answered) из \(digest.rhythm.total)"
                  : "Чек-ины в проекте выключены")
            }
            Section("Уведомления") {
              Toggle(
                "Получать сводку",
                isOn: Binding(
                  get: { digest.viewer.subscribed },
                  set: { value in Task { await subscribe(value) } })
              )
              .disabled(saving).accessibilityHint("Настройка подписки на сводку проекта")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
          }.refreshable { await load() }
        } else {
          VStack(spacing: 12) {
            Image(systemName: "chart.bar").font(.largeTitle).foregroundStyle(TaktStyle.teal)
            Text(error ?? "Сводка недоступна").font(.headline)
            Button("Повторить") { Task { await load() } }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle("Сводка проекта")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
      .onAppear { Task { await load() } }
    }
    .alert(
      "Задача", isPresented: Binding(get: { inspected != nil }, set: { if !$0 { inspected = nil } })
    ) {
      Button("Закрыть", role: .cancel) { inspected = nil }
    } message: {
      Text(inspected ?? "")
    }
  }
  private func metric(_ title: String, _ value: Int, suffix: String = "") -> some View {
    HStack {
      Text(title)
      Spacer()
      Text("\(value)\(suffix)").foregroundStyle(.secondary)
    }
  }
  @ViewBuilder private func taskSection(_ title: String, tasks: [DigestTask]) -> some View {
    if !tasks.isEmpty {
      Section(title) {
        ForEach(tasks) { task in
          Button {
            Task { await inspect(task.taskId) }
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(task.title).foregroundStyle(TaktStyle.ink)
              Text(
                [task.status, task.reason, task.dueDate.map { "Срок: \($0.prefix(10))" }].compactMap
                { $0 }.joined(separator: " · ")
              ).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.buttonStyle(.plain).accessibilityHint("Открыть подробности задачи")
        }
      }
    }
  }
  private func load() async {
    loading = true
    error = nil
    defer { loading = false }
    do { digest = try await api.digest(projectID: project.id, period: period) } catch {
      self.error = error.localizedDescription
    }
  }
  private func subscribe(_ value: Bool) async {
    saving = true
    defer { saving = false }
    do {
      _ = try await api.setDigestSubscribed(projectID: project.id, subscribed: value)
      await load()
    } catch { self.error = error.localizedDescription }
  }
  private func inspect(_ id: String) async {
    do {
      let task = try await api.task(id: id)
      inspected = [task.title, task.description ?? "", task.resultText ?? ""].filter { !$0.isEmpty }
        .joined(separator: "\n\n")
    } catch let caught { self.error = caught.localizedDescription }
  }
}

struct TaskEditor: View {
  let task: TaskRecord?
  var projectID: String = ""
  var status: Status?
  var userID = ""
  var project: Project?
  let statuses: [Status]
  let api: TaktAPI
  let onSave: (TaskRecord) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var discard = false
  @State private var deadline: Date?
  @State private var baseline: TaskRecord?
  @State private var snapshot: TaskRecord?
  @State private var title: String
  @State private var description: String
  @State private var priority: String
  @State private var assigneeIDs: Set<String>
  @State private var resultText: String
  @State private var busy = false
  @State private var message: String?
  @State private var destinationID: String?
  @State private var conflictTask: TaskRecord?
  @State private var conflictFields: [String] = []
  @State private var uploadingAttachment = false
  @State private var creationRequestID = UUID().uuidString
  init(
    task: TaskRecord?, projectID: String = "", status: Status? = nil, userID: String = "",
    project: Project? = nil, statuses: [Status], api: TaktAPI,
    onSave: @escaping (TaskRecord) -> Void
  ) {
    self.task = task
    self.projectID = projectID
    self.status = status
    self.userID = userID
    self.project = project
    self.statuses = statuses
    self.api = api
    self.onSave = onSave
    _destinationID = State(initialValue: task?.statusId)
    _deadline = State(initialValue: TaktDate.parse(task?.dueDate))
    _baseline = State(initialValue: task)
    _snapshot = State(initialValue: task)
    _title = State(initialValue: task?.title ?? "")
    _description = State(initialValue: task?.description ?? "")
    _priority = State(initialValue: task?.priority ?? "medium")
    _assigneeIDs = State(
      initialValue: Set(task?.assignees?.map(\.id) ?? (userID.isEmpty ? [] : [userID])))
    _resultText = State(initialValue: task?.resultText ?? "")
  }
  private var selectedStatusIsDone: Bool {
    statuses.first(where: { $0.id == destinationID })?.isDone ?? false
  }
  private var draftIsDirty: Bool {
    guard let baseline else {
      return !title.isEmpty || !description.isEmpty || deadline != nil || priority != "medium"
        || assigneeIDs != Set([userID])
    }
    return deadline != TaktDate.parse(baseline.dueDate) || title != baseline.title
      || description != (baseline.description ?? "")
      || destinationID != baseline.statusId || priority != baseline.priority
      || assigneeIDs != Set(baseline.assignees?.map(\.id) ?? [])
      || (selectedStatusIsDone && resultText != (baseline.resultText ?? ""))
  }
  var body: some View {
    NavigationView {
      Form {
        Section("Задача") {
          TextField("Название", text: $title)
          TextEditor(text: $description).frame(minHeight: 88)
          Picker("Приоритет", selection: $priority) {
            Text("Низкий").tag("low")
            Text("Обычный").tag("medium")
            Text("Важно").tag("high")
            Text("Срочно").tag("urgent")
          }
        }
        Section("Срок") {
          if let deadline {
            DatePicker(
              "Сдать до", selection: Binding(get: { deadline }, set: { self.deadline = $0 }),
              displayedComponents: [.date, .hourAndMinute]
            ).labelsHidden()
              .accessibilityLabel("Срок задачи")
            Button("Убрать срок", role: .destructive) { self.deadline = nil }
          } else {
            Button("Назначить срок") {
              deadline = Calendar.current.date(byAdding: .day, value: 1, to: Date())
            }
          }
        }
        if let project, !(project.members ?? []).isEmpty {
          Section("Исполнители") {
            ForEach(project.members ?? [], id: \.userId) { member in
              Toggle(
                member.name,
                isOn: Binding(
                  get: { assigneeIDs.contains(member.userId) },
                  set: { selected in
                    if selected {
                      assigneeIDs.insert(member.userId)
                    } else {
                      assigneeIDs.remove(member.userId)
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
            onUploadStateChanged: { uploadingAttachment = $0 }
          ) { installFresh($0) }
          if draftIsDirty {
            Text("Сначала сохраните изменения задачи, затем добавьте файлы.")
              .font(.caption).foregroundStyle(.secondary)
          }
          if selectedStatusIsDone {
            Section("Результат") {
              TextEditor(text: $resultText).frame(minHeight: 100).onChange(of: resultText) {
                value in
                if value.count > 10_000 { resultText = String(value.prefix(10_000)) }
              }
              .accessibilityLabel("Текст результата")
              Text("\(resultText.count)/10000").font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            AttachmentSection(
              title: "Файлы результата", taskID: current.id,
              attachments: current.resultAttachments ?? [], isResult: true,
              editable: current.status?.isDone == true && !draftIsDirty, api: api,
              onUploadStateChanged: { uploadingAttachment = $0 }
            ) { installFresh($0) }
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
              api: api, onUploadStateChanged: { _ in }
            ) { _ in }
          }
        }
        if task != nil {
          Section("Столбец") {
            Picker("Статус", selection: $destinationID) {
              ForEach(statuses) { target in
                Text(target.name).tag(Optional(target.id))
              }
            }
          }
        }
        if let latest = conflictTask {
          Section("Задача изменилась") {
            Text(
              conflictFields.isEmpty
                ? "Другой участник обновил отдельные поля. Ваши изменённые поля будут сохранены поверх свежей версии."
                : "На сервере также изменены: \(conflictFields.joined(separator: ", ")). Выберите, какие значения оставить."
            )
            .font(.subheadline)
            Button("Сохранить мои конфликтующие правки") {
              Task { await resolveConflict(latest, keepMine: true) }
            }
            .disabled(busy)
            Button("Использовать актуальные конфликтующие значения") {
              Task { await resolveConflict(latest, keepMine: false) }
            }
            .disabled(busy)
          }
        }
        if let message { Text(message).foregroundStyle(.red) }
      }.disabled(busy || uploadingAttachment).interactiveDismissDisabled(
        busy || uploadingAttachment || draftIsDirty
      ).confirmationDialog(
        "Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible
      ) {
        Button("Закрыть без сохранения", role: .destructive) { dismiss() }
        Button("Продолжить редактирование", role: .cancel) {}
      }.navigationTitle(
        ""
      ).navigationBarTitleDisplayMode(
        .inline
      ).toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            if draftIsDirty { discard = true } else { dismiss() }
          } label: {
            Image(systemName: "xmark")
          }
          .accessibilityLabel("Закрыть задачу").disabled(busy || uploadingAttachment)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await save() }
          } label: {
            Image(systemName: "checkmark")
          }
          .accessibilityLabel("Сохранить задачу").disabled(
            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || assigneeIDs.isEmpty
              || busy || uploadingAttachment || conflictTask != nil)
        }
      }
    }
  }
  private func installFresh(_ updated: TaskRecord) {
    snapshot = updated
    baseline = updated
    deadline = TaktDate.parse(updated.dueDate)
    title = updated.title
    description = updated.description ?? ""
    destinationID = updated.statusId
    priority = updated.priority
    assigneeIDs = Set(updated.assignees?.map(\.id) ?? [])
    resultText = updated.resultText ?? ""
  }
  private func save() async {
    guard !busy, !uploadingAttachment else { return }
    if let baseline, !selectedStatusIsDone && resultText != (baseline.resultText ?? "") {
      message = "Сначала сохраните результат в завершающем столбце."
      return
    }
    busy = true
    defer { busy = false }
    do {
      if task == nil {
        guard let status else { return }
        let result = try await api.createTask(
          requestID: creationRequestID, projectID: projectID, statusID: status.id,
          title: title.trimmingCharacters(in: .whitespacesAndNewlines), description: description,
          assigneeIDs: assigneeIDs.sorted(), priority: priority, dueDate: deadline)
        onSave(result)
        dismiss()
      } else if let baseline {
        let fields = patchFields(from: baseline)
        guard !fields.isEmpty else {
          dismiss()
          return
        }
        let result = try await api.saveTask(
          taskID: baseline.id, expectedUpdatedAt: baseline.updatedAt, fields: fields)
        snapshot = result
        onSave(result)
        dismiss()
      }
    } catch let caught {
      if case APIError.http(status: 409, code: "task_conflict", _) = caught, let baseline {
        do {
          let latest = try await api.task(id: baseline.id)
          conflictFields = conflictingFields(base: baseline, latest: latest)
          conflictTask = latest
          message = nil
          return
        } catch { message = error.localizedDescription }
      }
      message = caught.localizedDescription
    }
  }
  private func patchFields(from base: TaskRecord) -> [String: Any] {
    var fields: [String: Any] = [:]
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleanTitle != base.title { fields["title"] = cleanTitle }
    if description != (base.description ?? "") {
      fields["description"] = description.isEmpty ? NSNull() : description
    }
    if let destinationID, destinationID != base.statusId { fields["status_id"] = destinationID }
    if deadline != TaktDate.parse(base.dueDate) {
      if let deadline {
        fields["due_date"] = TaktDate.encode(deadline)
      } else {
        fields["due_date"] = NSNull()
      }
    }
    if priority != base.priority { fields["priority"] = priority }
    let originalAssignees = Set(base.assignees?.map(\.id) ?? [])
    if assigneeIDs != originalAssignees { fields["assignee_ids"] = assigneeIDs.sorted() }
    if selectedStatusIsDone && resultText != (base.resultText ?? "") {
      let cleanResult = resultText.trimmingCharacters(in: .whitespacesAndNewlines)
      fields["result_text"] = cleanResult.isEmpty ? NSNull() : cleanResult
    }
    return fields
  }
  private func conflictingFields(base: TaskRecord, latest: TaskRecord) -> [String] {
    let ours = patchFields(from: base)
    var conflicts: [String] = []
    for (key, _) in ours {
      let remoteChanged: Bool
      switch key {
      case "due_date":
        remoteChanged = TaktDate.parse(latest.dueDate) != TaktDate.parse(base.dueDate)
      case "title": remoteChanged = latest.title != base.title
      case "description": remoteChanged = latest.description != base.description
      case "status_id": remoteChanged = latest.statusId != base.statusId
      case "priority": remoteChanged = latest.priority != base.priority
      case "assignee_ids":
        remoteChanged =
          Set(latest.assignees?.map(\.id) ?? []) != Set(base.assignees?.map(\.id) ?? [])
      case "result_text":
        remoteChanged =
          latest.resultText != base.resultText || latest.status?.isDone != base.status?.isDone
      default: remoteChanged = false
      }
      if remoteChanged { conflicts.append(fieldTitle(key)) }
    }
    return conflicts.sorted()
  }
  private func fieldTitle(_ key: String) -> String {
    switch key {
    case "due_date": "срок"
    case "title": "название"
    case "description": "описание"
    case "status_id": "столбец"
    case "priority": "приоритет"
    case "assignee_ids": "исполнители"
    case "result_text": "текст результата"
    default: key
    }
  }
  private func resolveConflict(_ latest: TaskRecord, keepMine: Bool) async {
    guard let oldBase = baseline else { return }
    busy = true
    defer { busy = false }
    let localKeys = Set(patchFields(from: oldBase).keys)
    if keepMine && localKeys.contains("result_text") && latest.status?.isDone != true
      && !localKeys.contains("status_id")
    {
      message =
        "Задача снята с завершения. Сначала выберите завершённый столбец или используйте актуальный результат."
      return
    }
    let conflictKeys = Set(localKeys.filter { conflictFields.contains(fieldTitle($0)) })
    var preserveKeys = keepMine ? localKeys : localKeys.subtracting(conflictKeys)
    if conflictFields.isEmpty && !keepMine { preserveKeys = [] }
    if !preserveKeys.contains("due_date") { deadline = TaktDate.parse(latest.dueDate) }
    if !preserveKeys.contains("title") { title = latest.title }
    if !preserveKeys.contains("description") { description = latest.description ?? "" }
    if !preserveKeys.contains("status_id") { destinationID = latest.statusId }
    if !preserveKeys.contains("priority") { priority = latest.priority }
    if !preserveKeys.contains("assignee_ids") {
      assigneeIDs = Set(latest.assignees?.map(\.id) ?? [])
    }
    if !preserveKeys.contains("result_text") { resultText = latest.resultText ?? "" }
    if !selectedStatusIsDone && preserveKeys.contains("result_text") {
      preserveKeys.remove("result_text")
      resultText = latest.resultText ?? ""
      message = "Задача больше не завершена. Текст результата оставлен из актуальной версии."
    }
    baseline = latest
    conflictTask = nil
    conflictFields = []
    message = nil
    do {
      let fields = patchFields(from: latest)
      if fields.isEmpty {
        snapshot = latest
        onSave(latest)
        dismiss()
      } else {
        let updated = try await api.saveTask(
          taskID: latest.id, expectedUpdatedAt: latest.updatedAt, fields: fields)
        snapshot = updated
        onSave(updated)
        dismiss()
      }
    } catch let caught {
      message = caught.localizedDescription
    }
  }
}

private func priorityTitle(_ value: String) -> String {
  switch value {
  case "urgent": "Срочно"
  case "high": "Важно"
  case "low": "Низкий"
  default: "Обычный"
  }
}

private struct TaskDetailsView: View {
  let task: TaskRecord
  let api: TaktAPI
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
          isResult: false, editable: false, api: api, onUploadStateChanged: { _ in }
        ) { _ in }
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

private struct AttachmentSection: View {
  let title: String
  let taskID: String
  let attachments: [TaskAttachment]
  let isResult: Bool
  let editable: Bool
  let api: TaktAPI
  let onUploadStateChanged: (Bool) -> Void
  let onTaskUpdated: (TaskRecord) -> Void
  @State private var importing = false
  @State private var uploading = false
  @State private var busyDownload: String?
  @State private var shareURL: URL?
  @State private var error: String?
  var body: some View {
    Section(title) {
      ForEach(attachments) { attachment in
        HStack(spacing: 10) {
          Image(systemName: attachment.isImage ? "photo" : "doc")
            .foregroundStyle(TaktStyle.teal).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(attachment.filename).lineLimit(2)
            Text(fileSize(attachment.sizeBytes)).font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 4)
          Button {
            Task { await download(attachment) }
          } label: {
            if busyDownload == attachment.id {
              ProgressView()
            } else {
              Image(systemName: "square.and.arrow.down")
            }
          }.accessibilityLabel("Открыть или сохранить \(attachment.filename)")
            .disabled(busyDownload != nil)
        }
      }
      if !attachments.isEmpty {
        Button {
          Task { await downloadZip() }
        } label: {
          Label(
            busyDownload == "zip" ? "Готовим ZIP…" : "Скачать все ZIP", systemImage: "archivebox")
        }.disabled(busyDownload != nil)
      }
      if editable {
        Button {
          importing = true
        } label: {
          Label(uploading ? "Загружаем…" : "Добавить файл", systemImage: "paperclip")
        }.disabled(uploading || busyDownload != nil)
      }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      if attachments.isEmpty && !editable { Text("Файлов нет").foregroundStyle(.secondary) }
    }
    .fileImporter(
      isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls): if let url = urls.first { Task { await upload(url) } }
      case .failure(let caught): error = caught.localizedDescription
      }
    }
    .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
      if let shareURL { ShareFileController(url: shareURL) }
    }
  }
  private func upload(_ url: URL) async {
    uploading = true
    onUploadStateChanged(true)
    error = nil
    defer {
      uploading = false
      onUploadStateChanged(false)
    }
    let hasAccess = url.startAccessingSecurityScopedResource()
    defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
    do {
      let updated = try await api.uploadAttachment(taskID: taskID, fileURL: url, isResult: isResult)
      onTaskUpdated(updated)
    } catch { self.error = error.localizedDescription }
  }
  private func download(_ attachment: TaskAttachment) async {
    busyDownload = attachment.id
    error = nil
    defer { busyDownload = nil }
    do {
      shareURL = try await api.downloadAttachment(taskID: taskID, attachmentID: attachment.id)
    } catch { self.error = error.localizedDescription }
  }
  private func downloadZip() async {
    busyDownload = "zip"
    error = nil
    defer { busyDownload = nil }
    do { shareURL = try await api.downloadAttachmentsZip(taskID: taskID, isResult: isResult) } catch
    { self.error = error.localizedDescription }
  }
  private func fileSize(_ bytes: Int) -> String {
    let megabytes = Double(bytes) / 1_048_576
    return megabytes < 1 ? "\(max(1, bytes / 1024)) КБ" : String(format: "%.1f МБ", megabytes)
  }
}

private struct ShareFileController: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension Color {
  init(hex: String) {
    let text = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var value: UInt64 = 0
    Scanner(string: text).scanHexInt64(&value)
    self.init(
      .sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
      blue: Double(value & 255) / 255, opacity: 1)
  }
}

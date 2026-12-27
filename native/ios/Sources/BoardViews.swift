import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

@MainActor final class BoardModel: ObservableObject {
  @Published var project: Project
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
  @Published var totals: [String: Int] = [:]
  @Published var loading = false
  @Published var error: String?
  let api: TaktAPI
  init(project: Project, api: TaktAPI) {
    self.project = project
    self.api = api
  }
  func load() async {
    guard !loading && pending.isEmpty else { return }
    loading = true
    let expected = revision
    defer { loading = false }
    do {
      let result = try await api.boardSnapshot(projectID: project.id)
      guard !Task.isCancelled, expected == revision else { return }
      accessRevoked = false
      project = result.project
      statuses = result.statuses
      tasks = result.pages.mapValues(\.items)
      pageSizes = result.pages.mapValues(\.pageSize)
      totals = result.pages.mapValues(\.total)
      error = nil
    } catch {
      if !Task.isCancelled, expected == revision,
        case APIError.http(let code, _, _) = error, [403, 404].contains(code)
      {
        accessRevoked = true
      }
      handle(error)
    }
  }
  private func handle(_ issue: Error) {
    guard !Task.isCancelled else { return }
    switch issue {
    case APIError.http(let status, _, _) where [401, 403, 404].contains(status): clear()
    case APIError.staleSession: clear()
    default: break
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
  func loadAssigned(owner: String, more: Bool = false) async {
    guard !more || (!fetchingAssigned && assigned.count < assignedTotal) else { return }
    assignedRequest += 1
    let token = assignedRequest
    let before = more ? assigned : []
    let page = before.count / 50 + 1
    fetchingAssigned = true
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
    } catch { if token == assignedRequest { handle(error) } }
  }
  func loadingMore(_ status: Status) -> Bool { pending.contains(status.id) }
  func loadNext(_ status: Status) async {
    let key = status.id
    guard !loading, let size = pageSizes[key], let current = tasks[key],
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
  @State private var selectedColumn: String?
  @State private var section: TaktSection = .board
  @Environment(\.dismiss) private var dismiss
  init(project: Project, api: TaktAPI, initialTaskID: String? = nil) {
    _pendingTaskID = State(initialValue: initialTaskID)
    _board = StateObject(wrappedValue: BoardModel(project: project, api: api))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if section == .profile {
        ProfilePanel()
      } else if section == .mine {
        assignedList
      } else if board.loading && board.statuses.isEmpty {
        ProgressView("Загружаем доску…").frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if board.statuses.isEmpty {
        VStack(spacing: 10) {
          Text(board.error ?? "В проекте пока нет столбцов").foregroundColor(TaktStyle.muted)
          Button("Обновить доску") { Task { await board.load() } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
      } else {
        GeometryReader { space in
          if space.size.width < 600 {
            phonePages
          } else {
            ScrollView(.horizontal) {
              LazyHStack(alignment: .top, spacing: 10) {
                ForEach(board.statuses) { status in
                  ScrollView(.vertical) { column(status).padding(.bottom, 16) }
                    .frame(width: min(390, max(260, (space.size.width - 22) / 2)))
                }
              }.padding(.horizontal, 6)
            }.padding(.top, 8)
          }
        }
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      TaktTabs(projectOpen: true, selected: section) { destination in
        switch destination {
        case .home: dismiss()
        case .digest: sheet = .digest
        default: section = destination
        }
      }
    }
    .background(TaktStyle.canvas).navigationTitle(board.project.name)
    .navigationBarTitleDisplayMode(.inline).toolbar {
      ToolbarItem(placement: .principal) {
        HStack(spacing: 6) {
          TaktStyle.image("TaktMark").resizable().scaledToFit().frame(width: 19, height: 21)
          VStack(alignment: .leading, spacing: 1) {
            Text(section == .board ? board.project.name : section.rawValue).font(
              .subheadline.weight(.semibold)
            ).lineLimit(1)
            Text(section == .board ? "Доска проекта" : board.project.name).font(.caption2)
              .foregroundColor(TaktStyle.muted).lineLimit(1)
          }
        }.accessibilityElement(children: .combine)
      }
      ToolbarItem(placement: .navigationBarTrailing) {
        Menu {
          Button(section == .mine ? "Обновить мои задачи" : "Обновить доску") {
            Task { await refresh() }
          }
          .disabled(board.loading || board.fetchingAssigned)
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
          Image(systemName: "ellipsis")
        }.accessibilityLabel("Действия с доской")
      }
    }.refreshable { await refresh() }.task {
      await board.load()
      if let id = pendingTaskID, board.error == nil {
        pendingTaskID = nil
        await showTask(id)
      }
    }
    .onChange(of: board.accessRevoked) { revoked in
      guard revoked, app.user != nil else { return }
      sheet = nil
      // An older server may lack one of the board endpoints. Verify membership
      // before deleting drafts, rather than treating every 404 as a removal.
      Task { await app.loadProjects() }
    }
    .onChange(of: board.project.members) { members in
      guard let owner = app.user?.id,
        members?.first(where: { $0.userId == owner })?.role == "viewer"
      else { return }
      sheet = nil
      Task {
        do { try await app.drafts.clear(owner: owner, project: board.project.id) } catch {
          app.error = "Не удалось удалить черновики недоступного проекта."
        }
      }
    }
    .sheet(item: $sheet) { destination in
      switch destination {
      case .edit(let task):
        TaskEditor(
          task: task, userID: app.user?.id ?? "", project: board.project,
          statuses: board.statuses, api: board.api, drafts: app.drafts
        ) { saved in apply(saved, previous: task) }
      case .details(let task):
        TaskDetailsView(task: task, api: board.api)
      case .create(let status):
        TaskEditor(
          task: nil, status: status, userID: app.user?.id ?? "", project: board.project,
          statuses: board.statuses, api: board.api, drafts: app.drafts
        ) { saved in apply(saved) }
      case .digest:
        DigestView(project: board.project, api: board.api)
      case .checkin:
        CheckinView(project: board.project, api: board.api) {
          await board.load()
          if section == .mine { await refresh() }
        }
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
  private func refresh() async {
    if section == .mine, let owner = app.user?.id {
      await board.loadAssigned(owner: owner)
    } else {
      await board.load()
    }
  }
  private func apply(_ task: TaskRecord, previous: TaskRecord? = nil) {
    board.replace(task, previous: previous)
    if section == .mine, let owner = app.user?.id {
      Task { await board.loadAssigned(owner: owner) }
    }
  }
  private var assignedList: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        if board.fetchingAssigned {
          ProgressView("Загружаем задачи…").frame(maxWidth: .infinity)
        } else if board.assigned.isEmpty {
          Text(board.error ?? "Вам пока не назначили задач в этом проекте.")
            .font(.subheadline).foregroundColor(TaktStyle.muted)
        }
        ForEach(board.assigned) { item in
          Button {
            Task { await showTask(item.id) }
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              if let title = item.status?.name
                ?? board.statuses.first(where: { $0.id == item.statusId })?.name
              {
                Text(title).font(.caption.weight(.medium)).foregroundColor(TaktStyle.muted)
              }
              BoardCard(task: item, done: item.status?.isDone ?? (item.closedAt != nil))
            }
          }.buttonStyle(.plain)
        }
        if board.assigned.count < board.assignedTotal, let owner = app.user?.id {
          Button("Ещё задачи") { Task { await board.loadAssigned(owner: owner, more: true) } }
            .disabled(board.fetchingAssigned).frame(maxWidth: .infinity, minHeight: 44)
        }
      }.padding(12)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .task { if let id = app.user?.id { await board.loadAssigned(owner: id) } }
  }

  private var phonePages: some View {
    let ids = board.statuses.map(\.id)
    let current = selectedColumn.flatMap { ids.firstIndex(of: $0) } ?? 0
    return VStack(spacing: 0) {
      if ids.count > 1 {
        Group {
          if ids.count <= 12 {
            HStack(spacing: 5) {
              ForEach(ids.indices, id: \.self) { i in
                Capsule().fill(current == i ? TaktStyle.teal : TaktStyle.muted.opacity(0.35))
                  .frame(width: current == i ? 16 : 5, height: 5)
              }
            }
          } else {
            Text("\(current+1) из \(ids.count)").font(.caption2).foregroundColor(TaktStyle.muted)
          }
        }.padding(.vertical, 7).accessibilityElement(children: .ignore)
          .accessibilityLabel("Столбец \(current+1) из \(ids.count)")
      }
      TabView(
        selection: Binding(
          get: { ids.indices.contains(current) ? ids[current] : "" }, set: { selectedColumn = $0 })
      ) {
        ForEach(board.statuses) { status in
          ScrollView { column(status).padding(.horizontal, 6).padding(.bottom, 16) }
            .tag(status.id)
        }
      }.tabViewStyle(.page(indexDisplayMode: .never))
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

  private func column(_ status: Status) -> some View {
    TaktBoardColumn(
      status: status, tasks: board.tasks[status.id] ?? [], total: board.totals[status.id] ?? 0,
      editable: board.project.canEdit(userID: app.user?.id),
      busy: board.loadingMore(status) || board.loading,
      create: { sheet = .create(status) }, open: { id in Task { await showTask(id) } },
      more: { Task { await board.loadNext(status) } })
  }
}

// Match the original Flutter Kanban presets, including older column color aliases.
private struct ColumnPalette {
  let accent: Color
  let fill: Color
  let border: Color
  init(_ value: String) {
    switch value.lowercased() {
    case "#607fa4", "#94a3b8", "#7892b2":
      accent = Color(hex: "607FA4")
      fill = TaktStyle.adaptive(0xE4EAF2, 0x2A333D)
      border = TaktStyle.adaptive(0xC5D0DC, 0x445363)
    case "#347fa4", "#315f72", "#4b8caf":
      accent = Color(hex: "347FA4")
      fill = TaktStyle.adaptive(0xE0ECF3, 0x26343C)
      border = TaktStyle.adaptive(0xB5CBD8, 0x3A5564)
    case "#9062b8", "#5c7380", "#9774bd":
      accent = Color(hex: "9062B8")
      fill = TaktStyle.adaptive(0xECE4F4, 0x302836)
      border = TaktStyle.adaptive(0xD2C2E0, 0x4E4258)
    case "#398a62", "#2f6b4f", "#4b9873":
      accent = Color(hex: "398A62")
      fill = TaktStyle.adaptive(0xE2F0E8, 0x28352F)
      border = TaktStyle.adaptive(0xBDD4C6, 0x3D5448)
    default:
      accent = Color(hex: value)
      fill = accent.opacity(0.08)
      border = accent.opacity(0.32)
    }
  }
}

struct TaktBoardColumn: View {
  let status: Status
  let tasks: [TaskRecord]
  let total: Int
  let editable: Bool
  let busy: Bool
  let create: () -> Void
  let open: (String) -> Void
  let more: () -> Void
  var body: some View {
    let colors = ColumnPalette(status.color)
    let shape = RoundedRectangle(cornerRadius: 8)
    LazyVStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text(status.name).font(.subheadline.weight(.semibold))
          .foregroundColor(TaktStyle.ink).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Text(String(total)).font(.caption.bold()).foregroundColor(TaktStyle.muted)
          .fixedSize().padding(.horizontal, 7).padding(.vertical, 3)
          .background(TaktStyle.surface.opacity(0.68), in: Capsule())
        if editable {
          Button(action: create) {
            Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .foregroundColor(TaktStyle.teal).accessibilityLabel("Добавить задачу в «\(status.name)»")
          .disabled(busy)
        }
      }.padding(.leading, 6).padding(.trailing, editable ? 0 : 6).frame(minHeight: 40)
      ForEach(tasks) { task in
        Button {
          open(task.id)
        } label: {
          BoardCard(task: task, done: status.isDone)
        }
        .buttonStyle(.plain)
      }
      if tasks.count < total {
        Button(action: more) {
          Text(busy ? "Загрузка…" : "Ещё задачи").font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }.disabled(busy)
      }
    }.padding(.horizontal, 7).padding(.bottom, tasks.isEmpty ? 0 : 7)
      .background(colors.fill).overlay(shape.strokeBorder(colors.border))
      .overlay(alignment: .top) { colors.accent.frame(height: 3) }.clipShape(shape)
  }
}

private struct BoardCard: View {
  let task: TaskRecord
  let done: Bool
  private var badge: (String, Color, Color) {
    switch task.priority {
    case "urgent":
      ("Срочная", TaktStyle.adaptive(0xB53636, 0xFFAAAA), TaktStyle.adaptive(0xFCE8E8, 0x562D34))
    case "high":
      ("Важная", TaktStyle.adaptive(0x995B08, 0xF9C879), TaktStyle.adaptive(0xFFF0D5, 0x49391F))
    default:
      (
        task.priority == "low" ? "Низкая" : "Обычная", TaktStyle.adaptive(0x326E8B, 0xA6D7EF),
        TaktStyle.adaptive(0xE4F0F5, 0x244253)
      )
    }
  }
  var body: some View {
    let (label, ink, fill) = badge
    let shape = RoundedRectangle(cornerRadius: 8)
    VStack(alignment: .leading, spacing: 7) {
      Text(task.title).font(.subheadline.weight(.semibold)).foregroundColor(TaktStyle.ink)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Text(label).font(.caption2.weight(.semibold)).foregroundColor(ink)
          .padding(.horizontal, 7).padding(.vertical, 3).background(fill, in: Capsule())
        if let started = TaktDate.parse(task.createdAt) {
          let closed = TaktDate.parse(task.closedAt)
          if !done || closed != nil {
            TimelineView(.periodic(from: .now, by: 60)) { context in
              Label(
                duration((closed ?? context.date).timeIntervalSince(started)),
                systemImage: done ? "checkmark.circle" : "clock")
            }
          }
        } else if done {
          Label("Готово", systemImage: "checkmark.circle")
        }
      }.font(.caption).foregroundColor(TaktStyle.muted)
      if let description = task.description, !description.isEmpty {
        Text(description).lineLimit(3).font(.caption).foregroundColor(TaktStyle.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let deadline = TaktDate.parse(task.dueDate), !done {
        Label(deadline.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
          .font(.caption).foregroundColor(TaktStyle.muted)
      }
      if let result = task.resultText, !result.isEmpty {
        Text(result).font(.caption).lineLimit(3).foregroundColor(TaktStyle.muted)
      }
      let count = (task.attachments?.count ?? 0) + (task.resultAttachments?.count ?? 0)
      let people = task.assignees ?? []
      if !people.isEmpty || count > 0 {
        HStack(spacing: 4) {
          ForEach(people.prefix(3)) { person in
            Text(String(person.name.prefix(1)).uppercased()).font(.caption2.bold())
              .foregroundColor(.white).padding(5).frame(minWidth: 23, minHeight: 23)
              .background(TaktStyle.primary, in: Circle()).accessibilityLabel(person.name)
          }
          if people.count > 3 { Text("+\(people.count-3)") }
          Spacer()
          if count > 0 { Label(String(count), systemImage: "paperclip") }
        }.font(.caption).foregroundColor(TaktStyle.muted)
      }
    }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(TaktStyle.surface)
      .overlay(shape.strokeBorder(TaktStyle.line))
      .overlay(alignment: .leading) { ink.frame(width: 3) }.clipShape(shape).contentShape(shape)
  }
  private func duration(_ elapsed: TimeInterval) -> String {
    let minutes = max(0, Int(elapsed / 60))
    if minutes >= 1440 { return "\(minutes/1440) д. \(minutes%1440/60) ч." }
    if minutes >= 60 { return "\(minutes/60) ч. \(minutes%60) мин." }
    return "\(minutes) мин."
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
  let userID: String
  let project: Project
  let statuses: [Status]
  let api: TaktAPI
  let drafts: TaskDraftStore
  let onSave: (TaskRecord) -> Void
  private let scope: TaskDraftStore.Scope
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @State private var discard = false
  @State private var snapshot: TaskRecord?
  @State private var original: TaskFormValues
  @State private var form: TaskFormValues
  @State private var busy = false
  @State private var message: String?
  @State private var conflict: TaskDraft.Merge?
  @State private var uploadingAttachment = false
  @State private var creationRequestID = UUID().uuidString
  @State private var session: TaskDraftStore.Session?
  @State private var ready = false
  @State private var notice: String?
  @State private var draftError = false
  @State private var pendingWrite: Task<Void, Never>?

  init(
    task: TaskRecord?, status: Status? = nil, userID: String,
    project: Project, statuses: [Status], api: TaktAPI, drafts: TaskDraftStore,
    onSave: @escaping (TaskRecord) -> Void
  ) {
    self.task = task
    self.userID = userID
    self.project = project
    self.statuses = statuses
    self.api = api
    self.drafts = drafts
    self.onSave = onSave
    let values =
      task.map(TaskFormValues.init) ?? TaskFormValues(statusID: status?.id ?? "", ownerID: userID)
    scope = .init(
      owner: userID, project: project.id,
      target: task.map { .edit($0.id) } ?? .create(values.statusID))
    _snapshot = State(initialValue: task)
    _original = State(initialValue: values)
    _form = State(initialValue: values)
  }

  private var selectedStatusIsDone: Bool {
    statuses.first(where: { $0.id == form.statusID })?.isDone ?? false
  }
  private var resultNeedsDone: Bool {
    !selectedStatusIsDone && form.resultText != original.resultText
  }
  private var missingStatus: Bool { !statuses.contains { $0.id == form.statusID } }
  private var titleTooLong: Bool { form.cleanTitle.unicodeScalars.count > 500 }
  private var unavailableMembers: Set<String> {
    guard let members = project.members, !members.isEmpty else { return [] }
    return form.assigneeIDs.subtracting(members.map(\.userId))
  }
  private var draftIsDirty: Bool { form != original }
  private var blocked: Bool { !ready || busy || uploadingAttachment }
  private var canSave: Bool {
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

  @ViewBuilder private var fields: some View {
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

  private var draft: TaskDraft {
    TaskDraft(original: original, local: form, requestID: creationRequestID)
  }

  @MainActor private func restore() async {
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

  private func integrate(_ saved: TaskDraft, with current: TaskFormValues) {
    let merged = saved.merge(with: current)
    original = current
    form = merged.mine
    conflict = merged.conflicts.isEmpty ? nil : merged
  }

  private func display(_ field: TaskDraft.Field, in value: TaskFormValues) -> String {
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

  private func versionButton(_ label: String, value: String, action: @escaping () -> Void)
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

  private func resolve(_ choice: TaskDraft.Merge) {
    form = choice.mine
    if !choice.conflicts.isEmpty {
      conflict = choice
      return
    }
    conflict = nil
    notice = draftIsDirty ? "Проверьте изменения и нажмите галочку." : "Все изменения уже на доске."
    scheduleWrite(immediate: true)
  }

  private func scheduleWrite(immediate: Bool = false) {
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

  @MainActor private func persist() async {
    // Keep the original three-way comparison on disk until the user resolves it.
    guard let session, conflict == nil else { return }
    do {
      try await drafts.write(draftIsDirty ? draft : nil, for: session)
      if !Task.isCancelled { draftError = false }
    } catch {
      if !Task.isCancelled { draftError = true }
    }
  }

  @MainActor private func close(keeping: Bool) async {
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

  private func installFresh(_ updated: TaskRecord) {
    snapshot = updated
    original = TaskFormValues(updated)
    form = original
  }

  @MainActor private func save() async {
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
      } catch { message = error.localizedDescription }
    } catch { message = error.localizedDescription }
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

import SwiftUI
import TaktCore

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
  var id: String {
    switch self {
    case .create(let status): "create-\(status.id)"
    case .edit(let task): "edit-\(task.id)"
    }
  }
}
struct BoardView: View {
  @EnvironmentObject private var app: AppModel
  @StateObject private var board: BoardModel
  @State private var sheet: BoardSheet?
  init(project: Project, api: TaktAPI) {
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
            ForEach(board.statuses) { status in
              Button("Задача: \(status.name)") { sheet = .create(status) }
            }
          } label: {
            Image(systemName: "plus")
          }
        }
      }.refreshable { await board.load(reset: true) }.task { await board.load(reset: true) }
      .sheet(item: $sheet) { destination in
        switch destination {
        case .edit(let task):
          TaskEditor(
            task: task, statuses: board.statuses, api: board.api
          ) { board.replace($0) }
        case .create(let status):
          TaskEditor(
            task: nil, projectID: board.project.id, status: status, userID: app.user?.id ?? "",
            statuses: board.statuses, api: board.api
          ) { board.replace($0) }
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
          Task {
            do { sheet = .edit(try await board.api.task(id: task.id)) } catch {
              board.error = error.localizedDescription
            }
          }
        } label: {
          VStack(alignment: .leading, spacing: 8) {
            Text(task.title).font(.subheadline.weight(.medium)).foregroundStyle(TaktStyle.ink)
              .frame(maxWidth: .infinity, alignment: .leading)
            if let result = task.resultText, !result.isEmpty {
              Text(result).font(.caption).foregroundStyle(.secondary).lineLimit(3).frame(
                maxWidth: .infinity, alignment: .leading)
            }
            HStack {
              Text(
                task.priority == "urgent" ? "Срочно" : task.priority == "high" ? "Важно" : "Обычная"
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
struct TaskEditor: View {
  let task: TaskRecord?
  var projectID: String = ""
  var status: Status?
  var userID = ""
  let statuses: [Status]
  let api: TaktAPI
  let onSave: (TaskRecord) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var title: String
  @State private var description: String
  @State private var busy = false
  @State private var message: String?
  @State private var destinationID: String?
  @State private var creationRequestID = UUID().uuidString
  init(
    task: TaskRecord?, projectID: String = "", status: Status? = nil, userID: String = "",
    statuses: [Status], api: TaktAPI,
    onSave: @escaping (TaskRecord) -> Void
  ) {
    self.task = task
    self.projectID = projectID
    self.status = status
    self.userID = userID
    self.statuses = statuses
    self.api = api
    self.onSave = onSave
    _destinationID = State(initialValue: task?.statusId)
    _title = State(initialValue: task?.title ?? "")
    _description = State(initialValue: task?.description ?? "")
  }
  var body: some View {
    NavigationView {
      Form {
        Section("Задача") {
          TextField("Название", text: $title)
          TextEditor(text: $description).frame(minHeight: 88)
        }
        if let result = task?.resultText,
          !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          Section("Результат") {
            Text(result).font(.body).fixedSize(horizontal: false, vertical: true).textSelection(
              .enabled)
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
        if let message { Text(message).foregroundStyle(.red) }
      }.disabled(busy).interactiveDismissDisabled(busy).navigationTitle(
        task == nil ? "Новая задача" : "Задача"
      ).navigationBarTitleDisplayMode(
        .inline
      ).toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Закрыть") { dismiss() }.disabled(busy)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Сохранить") { Task { await save() } }.disabled(
            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
        }
      }
    }
  }
  private func save() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      let result: TaskRecord
      if let task {
        result = try await api.edit(
          task: task, title: title, description: description, statusID: destinationID)
      } else {
        guard let status else { return }
        result = try await api.create(
          requestID: creationRequestID, projectID: projectID, statusID: status.id, title: title,
          description: description, userID: userID)
      }
      onSave(result)
      dismiss()
    } catch { message = error.localizedDescription }
  }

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

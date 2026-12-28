import SwiftUI
import TaktCore

struct InboxView: View {
  @EnvironmentObject private var model: AppStore
  @State private var entries: [InboxEntry] = []
  @State private var page = 0
  @State private var total = 0
  @State private var unread = 0
  @State private var loading = false
  @State private var selection: InboxEntry?
  @State private var showingProject = false
  @State private var failed = false

  var body: some View {
    List {
      if unread > 0 { Text("Непрочитанных · \(unread)").foregroundStyle(.secondary) }
      if entries.isEmpty && !loading && !failed { Text("Пока нет уведомлений") }
      ForEach(entries) { item in
        Button {
          Task { await open(item) }
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(item.isRead ? Color.clear : TaktStyle.teal).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 5) {
              Text(item.title).fontWeight(item.isRead ? .regular : .semibold)
              if let body = item.body, !body.isEmpty { Text(body).font(.subheadline) }
              if let name = item.projectName {
                Text(name).font(.caption).foregroundStyle(.secondary)
              }
              if let date = TaktDate.parse(item.createdAt) {
                Text(date, format: .dateTime.day().month().hour().minute()).font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
          }.padding(.vertical, 4)
        }.buttonStyle(.plain).disabled(loading).accessibilityValue(
          item.isRead ? "Прочитано" : "Новое")
      }
      if loading {
        ProgressView()
      } else if failed {
        Button("Повторить") { Task { await load(reset: true) } }
      } else if page * 50 < total {
        Button("Показать ещё") { Task { await load(reset: false) } }
      }
    }.navigationTitle("Уведомления").navigationBarTitleDisplayMode(.inline)
      .background(
        NavigationLink(isActive: $showingProject) {
          if let item = selection,
            let project = model.projects.first(where: { $0.id == item.projectId })
          {
            BoardView(project: project, api: model.api, initialTaskID: item.taskId)
          }
        } label: {
          EmptyView()
        }.hidden()
      )
      .refreshable { await load(reset: true) }
      .task { if page == 0 { await load(reset: true) } }
  }

  private func load(reset: Bool) async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      let next = reset ? 1 : page + 1
      let response = try await model.api.notifications(page: next)
      let known = Set(entries.map(\.id))
      entries = reset ? response.items : entries + response.items.filter { !known.contains($0.id) }
      unread = response.unread
      total = response.total
      page = next
      failed = false
    } catch {
      failed = true
      model.error = error.localizedDescription
    }
  }

  private func open(_ item: InboxEntry) async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      if !item.isRead {
        try await model.api.markRead(id: item.id)
        if let index = entries.firstIndex(where: { $0.id == item.id }) {
          entries[index].isRead = true
          unread = max(0, unread - 1)
        }
      }
      guard let projectID = item.projectId else { return }
      if !model.projects.contains(where: { $0.id == projectID }) {
        await model.loadProjects()
        if model.projectsUnavailable {
          throw APIError.server(
            "Не удалось проверить доступ. Проверьте соединение и попробуйте ещё раз.")
        }
      }
      guard model.projects.contains(where: { $0.id == projectID }) else {
        throw APIError.server("Этот проект больше недоступен.")
      }
      selection = item
      showingProject = true
    } catch { model.error = error.localizedDescription }
  }
}

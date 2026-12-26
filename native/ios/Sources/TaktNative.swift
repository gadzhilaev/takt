import SwiftUI
import TaktCore

enum TaktStyle {
  static let ink = Color(red: 0.11, green: 0.16, blue: 0.18)
  static let teal = Color(red: 0.19, green: 0.37, blue: 0.45)
  static let canvas = Color(red: 0.96, green: 0.97, blue: 0.96)
  static let line = Color(red: 0.88, green: 0.90, blue: 0.89)
}

@MainActor final class AppModel: ObservableObject {
  @Published var user: User?
  @Published var projects: [Project] = []
  @Published var error: String?
  @Published var loading = false
  @Published var restoring = true
  let api = TaktAPI()
  func restore() async {
    defer { restoring = false }
    do {
      if let (u, _) = try await api.restore() {
        user = u
        try await loadProjects()
      }
    } catch { self.error = error.localizedDescription }
  }
  func login(email: String, password: String) async {
    loading = true
    defer { loading = false }
    do {
      user = try await api.login(email: email, password: password).0
      try await loadProjects()
    } catch { self.error = error.localizedDescription }
  }
  func loadProjects() async throws { projects = try await api.projects() }
  func logout() async {
    await api.logout()
    user = nil
    projects = []
  }
}

@main struct TaktNativeApp: App {
  @StateObject private var model = AppModel()
  var body: some Scene {
    WindowGroup { RootView().environmentObject(model).task { await model.restore() } }
  }
}

struct RootView: View {
  @EnvironmentObject private var model: AppModel
  var body: some View {
    Group {
      if model.restoring {
        ProgressView("Загружаем Takt…").frame(maxWidth: .infinity, maxHeight: .infinity).background(
          TaktStyle.canvas)
      } else if model.user == nil {
        LoginView()
      } else {
        ProjectsView()
      }
    }
    .tint(TaktStyle.teal).preferredColorScheme(.light).alert(
      "Takt",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK", role: .cancel) { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
}
struct LoginView: View {
  @EnvironmentObject private var model: AppModel
  @State private var email = ""
  @State private var password = ""
  @FocusState private var focusedField: LoginField?
  private enum LoginField { case email, password }
  var body: some View {
    GeometryReader { geometry in
      let compact = geometry.size.height < 380
      ScrollView {
        VStack(alignment: .leading, spacing: compact ? 9 : 24) {
          Text("Takt").font(.system(size: compact ? 26 : 38, weight: .bold, design: .rounded))
            .foregroundColor(
              TaktStyle.ink)
          Text("Проекты и задачи в одном ритме").font(compact ? .footnote : .body).foregroundColor(
            .secondary)
          VStack(spacing: compact ? 8 : 12) {
            TextField("Email", text: $email).textInputAutocapitalization(.never).keyboardType(
              .emailAddress
            ).textContentType(.username).submitLabel(.next).focused($focusedField, equals: .email)
              .onSubmit { focusedField = .password }.padding(.horizontal, 14)
              .padding(.vertical, compact ? 8 : 15).background(
                .white, in: RoundedRectangle(cornerRadius: 14))
            SecureField("Пароль", text: $password).textContentType(.password).submitLabel(.go)
              .focused($focusedField, equals: .password).onSubmit { submit() }.padding(
                .horizontal, 14
              )
              .padding(.vertical, compact ? 8 : 15).background(
                .white, in: RoundedRectangle(cornerRadius: 14))
          }
          Button(action: submit) {
            HStack {
              Spacer()
              if model.loading {
                ProgressView().tint(.white)
              } else {
                Text("Войти").fontWeight(.semibold)
              }
              Spacer()
            }.padding(.horizontal, 14).padding(.vertical, compact ? 9 : 15)
              .background(TaktStyle.teal, in: RoundedRectangle(cornerRadius: 14))
              .foregroundColor(.white)
          }.disabled(email.isEmpty || password.isEmpty || model.loading)
        }
        .padding(.horizontal, compact ? 16 : 24)
        .padding(.vertical, compact ? 8 : 24)
        .frame(minHeight: geometry.size.height, alignment: .center)
        .frame(maxWidth: .infinity)
      }
      .background(TaktStyle.canvas.ignoresSafeArea())
      .scrollDismissesKeyboardIfAvailable()
    }
  }
  private func submit() {
    focusedField = nil
    Task { await model.login(email: email, password: password) }
  }
}
struct ProjectsView: View {
  @EnvironmentObject private var model: AppModel
  @State private var creatingProject = false
  @State private var refreshing = false
  var body: some View {
    NavigationView {
      List(model.projects) { project in
        NavigationLink(destination: BoardView(project: project, api: model.api)) {
          VStack(alignment: .leading, spacing: 5) {
            Text(project.name).font(.headline)
            if let text = project.description, !text.isEmpty {
              Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
          }.padding(.vertical, 7)
        }
      }.refreshable {
        refreshing = true
        defer { refreshing = false }
        do { try await model.loadProjects() } catch { model.error = error.localizedDescription }
      }.navigationTitle("Проекты").toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          NavigationLink(destination: InboxView()) {
            Image(systemName: "bell")
          }.accessibilityLabel("Уведомления")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          Menu {
            Button {
              creatingProject = true
            } label: {
              Label("Создать проект", systemImage: "plus")
            }
            Button {
              Task {
                do { try await model.loadProjects() } catch {
                  model.error = error.localizedDescription
                }
              }
            } label: {
              Label("Обновить список", systemImage: "arrow.clockwise")
            }.disabled(refreshing)
            Button {
              Task { await model.logout() }
            } label: {
              Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
            }
          } label: {
            Image(systemName: "ellipsis.circle")
          }.accessibilityLabel("Действия с проектами")
        }
      }
      .sheet(isPresented: $creatingProject) {
        ProjectCreateView(api: model.api) {
          Task {
            do { try await model.loadProjects() } catch { model.error = error.localizedDescription }
          }
        }
      }
    }.background(TaktStyle.canvas)
  }
}

private struct ProjectCreateView: View {
  let api: TaktAPI
  let onCreated: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var description = ""
  @State private var busy = false
  @State private var error: String?
  var body: some View {
    NavigationView {
      Form {
        Section("Проект") {
          Text("Новый проект").font(.title2.weight(.semibold))
          TextField("Название", text: $name).textInputAutocapitalization(.sentences)
          TextEditor(text: $description).frame(minHeight: 90)
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .disabled(busy)
      .navigationTitle("")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .accessibilityLabel("Отменить создание проекта").disabled(busy)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await create() }
          } label: {
            Image(systemName: "checkmark")
          }
          .accessibilityLabel("Создать проект")
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
        }
      }
    }
  }
  private func create() async {
    busy = true
    error = nil
    defer { busy = false }
    do {
      _ = try await api.createProject(name: name, description: description)
      onCreated()
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
}

extension View {
  @ViewBuilder fileprivate func scrollDismissesKeyboardIfAvailable() -> some View {
    if #available(iOS 16.0, *) { self.scrollDismissesKeyboard(.interactively) } else { self }
  }
}

private struct InboxView: View {
  @EnvironmentObject private var model: AppModel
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
      if !model.projects.contains(where: { $0.id == projectID }) { try await model.loadProjects() }
      guard model.projects.contains(where: { $0.id == projectID }) else {
        throw APIError.server("Этот проект больше недоступен.")
      }
      selection = item
      showingProject = true
    } catch { model.error = error.localizedDescription }
  }
}

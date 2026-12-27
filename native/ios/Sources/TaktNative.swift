import SwiftUI
import TaktCore

@MainActor final class AppModel: ObservableObject {
  @Published var user: User?
  @Published var projects: [Project] = []
  @Published var error: String?
  @Published var loading = false
  @Published var restoring = true
  @Published var oauthProviders: [OAuthProvider] = []
  @Published var passwordEnabled = true
  @Published var methodsUnavailable = false
  @Published var refreshingMethods = false
  let api = TaktAPI()
  func refreshLoginMethods() async {
    guard !refreshingMethods else { return }
    refreshingMethods = true
    defer { refreshingMethods = false }
    do {
      let methods = try await api.oauthProviders()
      guard !Task.isCancelled, user == nil else { return }
      passwordEnabled = methods.emailPassword
      oauthProviders = methods.availableProviders
      methodsUnavailable = false
    } catch {
      if !Task.isCancelled && user == nil { methodsUnavailable = true }
    }
  }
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
  private var listRevision = 0
  @Published private(set) var loadingProjects = false
  func loadProjects() async throws {
    guard let owner = user?.id else { return }
    listRevision += 1
    let revision = listRevision
    loadingProjects = true
    defer { if listRevision == revision { loadingProjects = false } }
    do {
      let result = try await api.projects()
      guard revision == listRevision, user?.id == owner, !Task.isCancelled else { return }
      projects = result
    } catch {
      guard revision == listRevision, user?.id == owner, !Task.isCancelled else { return }
      throw error
    }
  }
  func logout() async {
    await api.logout {
      self.listRevision += 1
      self.loadingProjects = false
      self.user = nil
      self.projects = []
      self.error = nil
    }
  }
  func acceptOAuth(_ result: (User, Session)) async {
    user = result.0
    do { try await loadProjects() } catch { self.error = error.localizedDescription }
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
        LoginView().task { await model.refreshLoginMethods() }
      } else {
        ProjectsView()
      }
    }
    .tint(TaktStyle.teal).alert(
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
  @State private var externalBusy = false
  @State private var emailAction: EmailAction?
  @State private var resetCompleted = false
  @State private var validation: String?
  @State private var focusPassword = 0
  @FocusState private var emailFocused: Bool
  private var busy: Bool { model.loading || externalBusy }

  var body: some View {
    AuthPage(title: "Вход", explanation: "Войдите, чтобы открыть доску команды") { compact in
      if model.passwordEnabled {
        if resetCompleted {
          Text("Пароль изменён. Войдите с новым паролем.")
            .font(.footnote).foregroundColor(TaktStyle.teal).padding(.bottom, 10)
        }
        AccountField(icon: "envelope") {
          TextField("Email", text: $email, prompt: Text("Email").foregroundColor(TaktStyle.muted))
            .textInputAutocapitalization(.never).disableAutocorrection(true)
            .keyboardType(.emailAddress).textContentType(.username).submitLabel(.next)
            .focused($emailFocused).onSubmit { focusPassword += 1 }
        }.disabled(busy)
        PasswordEntry(label: "Пароль", text: $password, focusRequest: focusPassword)
          .submitLabel(.go).onSubmit { submit() }.disabled(busy)
          .padding(.top, compact ? 8 : 14)
        Button("Забыли пароль?") { emailAction = .reset }
          .font(.footnote.weight(.semibold)).frame(
            maxWidth: .infinity, minHeight: 44, alignment: .trailing
          )
          .disabled(busy)
        if let validation {
          Text(validation).font(.footnote).foregroundColor(TaktStyle.error)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
        }
        TaktAction(title: "Войти", busy: model.loading, enabled: !externalBusy, action: submit)
        if !model.oauthProviders.isEmpty {
          HStack(spacing: 10) {
            Rectangle().fill(TaktStyle.strongLine).frame(height: 1)
            Text("или").font(.footnote).foregroundColor(TaktStyle.muted).fixedSize()
            Rectangle().fill(TaktStyle.strongLine).frame(height: 1)
          }.padding(.vertical, compact ? 6 : 12)
        }
      }
      NativeOAuthButtons(
        providers: model.oauthProviders, api: model.api, busy: $externalBusy,
        onLogin: { result in await model.acceptOAuth(result) },
        onError: { model.error = $0 }
      ).disabled(model.loading)
      if model.methodsUnavailable || (!model.passwordEnabled && model.oauthProviders.isEmpty) {
        Text(
          model.methodsUnavailable
            ? "Не удалось обновить способы входа."
            : "Нет доступных способов входа. Обратитесь в поддержку Takt."
        )
        .font(.footnote).foregroundColor(TaktStyle.muted).multilineTextAlignment(.center)
        .padding(.top, 12)
        Button("Повторить") { Task { await model.refreshLoginMethods() } }
          .frame(minHeight: 44).disabled(model.refreshingMethods || busy)
      }
    } footer: {
      if model.passwordEnabled {
        Button {
          emailAction = .register
        } label: {
          (Text("Нет аккаунта? ").foregroundColor(TaktStyle.muted)
            + Text("Создать").fontWeight(.semibold).foregroundColor(TaktStyle.teal))
            .font(.subheadline).frame(minHeight: 44)
        }.disabled(busy)
      }
    }
    .onChange(of: email) { _ in validation = nil }
    .onChange(of: password) { _ in validation = nil }
    .sheet(item: $emailAction) { action in
      EmailView(action: action, email: email) { value in
        email = value
        password = ""
        resetCompleted = true
      }
    }
  }

  private func submit() {
    guard model.passwordEnabled, !busy else { return }
    guard email.contains("@") else {
      validation = "Введите корректный email"
      emailFocused = true
      return
    }
    guard !password.isEmpty else {
      validation = "Введите пароль"
      focusPassword += 1
      return
    }
    validation = nil
    emailFocused = false
    Task { await model.login(email: email, password: password) }
  }
}

struct ProjectsView: View {
  @EnvironmentObject private var model: AppModel
  @State private var creatingProject = false
  @State private var selectedProject: Project?
  @State private var profile = false
  var body: some View {
    NavigationView {
      VStack(spacing: 0) {
        if profile {
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              Text("Профиль").font(.title2.bold())
              if let user = model.user {
                Text(user.name).font(.headline)
                Text(user.email).foregroundColor(TaktStyle.muted).textSelection(.enabled)
              }
              Button(role: .destructive) {
                Task { await model.logout() }
              } label: {
                Label("Выйти из аккаунта", systemImage: "rectangle.portrait.and.arrow.right")
                  .frame(minHeight: 44)
              }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
          }
        } else {
          projectList
        }
        Divider()
        HStack(spacing: 0) {
          tab("Главная", image: "house", selected: !profile) { profile = false }
          tab("Профиль", image: "person", selected: profile) { profile = true }
        }.background(TaktStyle.panel.ignoresSafeArea(edges: .bottom))
      }
      .foregroundColor(TaktStyle.ink).background(TaktStyle.canvas.ignoresSafeArea())
      .navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .navigationBarLeading) { BrandLogo(height: 24) }
        ToolbarItem(placement: .navigationBarTrailing) {
          HStack(spacing: 4) {
            if !profile {
              Button {
                Task { await refresh() }
              } label: {
                Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
              }.disabled(model.loadingProjects).accessibilityLabel("Обновить список")
            }
            NavigationLink(destination: InboxView()) {
              Image(systemName: "bell").frame(width: 44, height: 44)
            }.accessibilityLabel("Уведомления")
          }
        }
      }
      .sheet(isPresented: $creatingProject) {
        ProjectCreateView(api: model.api) { Task { await refresh() } }
      }
      .sheet(item: $selectedProject) { project in
        NavigationView {
          List {
            Text(project.name).font(.headline)
            if let text = project.description, !text.isEmpty { Text(text).font(.subheadline) }
            Section("Участники") {
              ForEach(project.members ?? [], id: \.userId) { person in
                VStack(alignment: .leading, spacing: 4) {
                  Text(person.name)
                  Text(roleName(person.role)).font(.caption).foregroundColor(TaktStyle.muted)
                }
              }
            }
          }.navigationTitle("О проекте").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { selectedProject = nil } }
        }.navigationViewStyle(.stack)
      }
    }.navigationViewStyle(.stack)
  }

  private var projectList: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          Text("Мои проекты").font(.footnote.weight(.semibold)).foregroundColor(TaktStyle.muted)
            .accessibilityAddTraits(.isHeader)
          Spacer()
          if model.loadingProjects { ProgressView() }
          Button {
            creatingProject = true
          } label: {
            Image(systemName: "plus").frame(width: 44, height: 44)
          }
          .buttonStyle(.borderless).accessibilityLabel("Создать проект")
        }.padding(.top, 4)
        if model.projects.isEmpty && !model.loadingProjects && !model.loading {
          VStack(alignment: .leading, spacing: 10) {
            Text("Начните с проекта").font(.headline)
            Text("Создайте доску, добавьте первую задачу и назначьте исполнителя.")
              .font(.subheadline).foregroundColor(TaktStyle.muted)
            Button("Создать проект") { creatingProject = true }.buttonStyle(.borderedProminent)
          }.padding(.vertical, 10).padding(.trailing, 12)
        }
        ForEach(model.projects) { project in
          HStack(spacing: 2) {
            NavigationLink(destination: BoardView(project: project, api: model.api)) {
              Text(project.name).font(.body.weight(.medium)).fixedSize(
                horizontal: false, vertical: true
              )
              .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {
              selectedProject = project
            } label: {
              Image(systemName: "ellipsis").rotationEffect(.degrees(90)).frame(
                width: 44, height: 44
              )
              .contentShape(Rectangle())
            }.buttonStyle(.borderless).foregroundColor(TaktStyle.muted)
              .accessibilityLabel("О проекте «\(project.name)»")
          }
          .padding(.vertical, 3)
        }
      }.padding(.leading, 16).padding(.trailing, 4)
    }.background(TaktStyle.canvas).refreshable { await refresh() }
  }
  private func tab(_ title: String, image: String, selected: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      VStack(spacing: 3) {
        Image(systemName: selected ? image + ".fill" : image).font(.body)
        Text(title).font(.caption2.weight(.medium))
      }.padding(.vertical, 7).frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
    }.foregroundColor(selected ? TaktStyle.teal : TaktStyle.muted)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
  private func roleName(_ role: String) -> String {
    switch role {
    case "admin": "Администратор"
    case "member": "Участник"
    default: "Наблюдатель"
    }
  }
  private func refresh() async {
    do { try await model.loadProjects() } catch { model.error = error.localizedDescription }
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
  @ViewBuilder func scrollDismissesKeyboardIfAvailable() -> some View {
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

struct EmailView: View {
  let action: EmailAction
  let didReset: (String) -> Void
  @EnvironmentObject private var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var email: String
  @State private var recipient: String?
  @State private var name = ""
  @State private var password = ""
  @State private var confirmation = ""
  @State private var code = ""
  @State private var busy = false
  @State private var error: String?

  init(action: EmailAction, email: String, didReset: @escaping (String) -> Void) {
    self.action = action
    self.didReset = didReset
    _email = State(initialValue: email)
  }

  private var needsPassword: Bool { (action == .register) != (recipient != nil) }
  private var valid: Bool {
    if needsPassword && (!(8...128).contains(password.count) || password != confirmation) {
      return false
    }
    if recipient != nil { return (4...12).contains(code.count) && code.allSatisfy(\.isNumber) }
    return email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@")
      && (action == .reset
        || (1...200).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count))
  }
  var body: some View {
    AuthPage(
      title: recipient != nil
        ? "Код из письма" : (action == .register ? "Регистрация" : "Новый пароль"),
      explanation: recipient.map { "Введите код, отправленный на " + $0 }
        ?? (action == .register
          ? "Создайте аккаунт — пришлём код на email" : "Пришлём код для смены пароля на ваш email")
    ) { compact in
      VStack(alignment: .leading, spacing: compact ? 10 : 14) {
        if recipient != nil {
          AccountField(icon: "number") {
            TextField("Код из письма", text: $code).textContentType(.oneTimeCode)
              .keyboardType(.numberPad)
          }
        } else {
          if action == .register {
            AccountField(icon: "person") {
              TextField("Имя", text: $name).textContentType(.name)
            }
          }
          AccountField(icon: "envelope") {
            TextField("Email", text: $email).textInputAutocapitalization(.never)
              .disableAutocorrection(true).textContentType(.emailAddress).keyboardType(
                .emailAddress)
          }
        }
        if needsPassword {
          PasswordEntry(
            label: action == .register ? "Пароль" : "Новый пароль",
            text: $password, newPassword: true)
          Text("От 8 до 128 символов").font(.footnote).foregroundColor(TaktStyle.muted)
          PasswordEntry(label: "Повтор пароля", text: $confirmation, newPassword: true)
          if !confirmation.isEmpty && password != confirmation {
            Text("Пароли не совпадают").font(.footnote).foregroundColor(TaktStyle.error)
          }
        }
        if let error { Text(error).font(.footnote).foregroundColor(TaktStyle.error) }
        TaktAction(
          title: recipient == nil
            ? "Получить код" : (action == .register ? "Подтвердить регистрацию" : "Сменить пароль"),
          busy: busy, enabled: valid
        ) { Task { await submit() } }
        if recipient != nil {
          Button("Изменить данные или запросить новый код") {
            recipient = nil
            code = ""
            error = nil
            password = ""
            confirmation = ""
          }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
        }
      }.disabled(busy)
    } footer: {
      Button("Вернуться ко входу") { dismiss() }
        .font(.subheadline.weight(.semibold)).frame(minHeight: 44).disabled(busy)
    }.interactiveDismissDisabled(busy)
  }
  private func submit() async {
    guard valid && !busy else { return }
    busy = true
    error = nil
    defer { busy = false }
    do {
      guard let recipient else {
        self.recipient = try await model.api.requestCode(
          action: action, email: email, name: name, password: password)
        password = ""
        confirmation = ""
        return
      }
      switch action {
      case .register:
        let user = try await model.api.verifyRegistration(email: recipient, code: code)
        dismiss()
        model.user = user
        do { try await model.loadProjects() } catch { model.error = error.localizedDescription }
      case .reset:
        try await model.api.confirmReset(email: recipient, code: code, password: password)
        didReset(recipient)
        dismiss()
      }
    } catch { self.error = error.localizedDescription }
  }
}

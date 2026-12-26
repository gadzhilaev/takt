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
  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      Spacer()
      Text("Takt").font(.system(size: 38, weight: .bold, design: .rounded)).foregroundColor(
        TaktStyle.ink)
      Text("Проекты и задачи в одном ритме").foregroundColor(.secondary)
      VStack(spacing: 12) {
        TextField("Email", text: $email).textInputAutocapitalization(.never).keyboardType(
          .emailAddress
        ).textContentType(.username).padding().background(
          .white, in: RoundedRectangle(cornerRadius: 14))
        SecureField("Пароль", text: $password).textContentType(.password).padding().background(
          .white, in: RoundedRectangle(cornerRadius: 14))
      }
      Button {
        Task { await model.login(email: email, password: password) }
      } label: {
        HStack {
          Spacer()
          if model.loading {
            ProgressView().tint(.white)
          } else {
            Text("Войти").fontWeight(.semibold)
          }
          Spacer()
        }.padding().background(TaktStyle.teal, in: RoundedRectangle(cornerRadius: 14))
          .foregroundColor(.white)
      }.disabled(email.isEmpty || password.isEmpty || model.loading)
      Spacer()
      Spacer()
    }.padding(24).background(TaktStyle.canvas.ignoresSafeArea())
  }
}
struct ProjectsView: View {
  @EnvironmentObject private var model: AppModel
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
      }.navigationTitle("Проекты").toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button("Выйти") { Task { await model.logout() } }
        }
      }
    }.background(TaktStyle.canvas)
  }
}

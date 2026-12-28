import SwiftUI
import TaktCore

struct ProjectAction: Identifiable {
  enum Kind: String {
    case members = "Участники"
    case rename = "Переименовать"
    case leave = "Выйти из проекта"
    case delete = "Удалить проект"
  }
  let project: Project
  let kind: Kind
  var id: String { project.id + kind.rawValue }
}

struct ProjectMenu: View {
  let project: Project
  let user: String?
  let open: (ProjectAction) -> Void

  var body: some View {
    let access = ProjectAccess(project, userID: user)
    Menu {
      action(.members, icon: "person.2")
      if access.administrator { action(.rename, icon: "pencil") }
      if access.canLeave {
        action(.leave, icon: "rectangle.portrait.and.arrow.right", destructive: true)
      }
      if access.canDelete { action(.delete, icon: "trash", destructive: true) }
    } label: {
      Image(systemName: "ellipsis").rotationEffect(.degrees(90)).frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }.foregroundColor(TaktStyle.muted)
      .accessibilityLabel("Действия проекта «\(project.name)»")
  }
  private func action(_ kind: ProjectAction.Kind, icon: String, destructive: Bool = false)
    -> some View
  {
    Button(role: destructive ? .destructive : nil) {
      open(ProjectAction(project: project, kind: kind))
    } label: {
      Label(kind.rawValue, systemImage: icon)
    }
  }
}

struct ProjectActionPanel: View {
  let action: ProjectAction
  @EnvironmentObject private var model: AppStore
  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var busy = false
  @State private var error: String?

  init(action: ProjectAction) {
    self.action = action
    _name = State(initialValue: action.project.name)
  }

  var body: some View {
    NavigationView {
      List {
        if let project = model.projects.first(where: { $0.id == action.project.id }) {
          switch action.kind {
          case .members:
            Text(project.name).font(.headline)
            if let text = project.description, !text.isEmpty { Text(text).font(.subheadline) }
            if ProjectAccess(project, userID: model.user?.id).administrator {
              NavigationLink(destination: InvitationForm(project: project)) {
                Label("Пригласить участника", systemImage: "person.badge.plus")
              }
            }
            Section("Участники · \(project.members?.count ?? 0)") {
              ForEach(project.members ?? [], id: \.userId) { person in
                HStack(spacing: 12) {
                  Text(String(person.name.prefix(1)).uppercased())
                    .font(.subheadline.bold()).frame(width: 34, height: 34)
                    .foregroundColor(.white).background(Circle().fill(Color.accentColor))
                    .accessibilityHidden(true)
                  VStack(alignment: .leading, spacing: 4) {
                    Text(person.name)
                    Text(person.roleTitle).font(.caption).foregroundColor(TaktStyle.muted)
                  }
                }
              }
            }
          case .rename:
            Section("Название проекта") {
              HStack {
                TextField("Название", text: $name)
                  .submitLabel(.done).onSubmit { perform(project) }
                if !name.isEmpty {
                  Button {
                    name = ""
                  } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                  }
                  .buttonStyle(.borderless).accessibilityLabel("Очистить название")
                }
              }
              if ProjectAccess.validatedName(name) == nil {
                Text("Введите от 1 до 200 символов.").font(.footnote).foregroundColor(.secondary)
              }
            }
            Button("Сохранить") { perform(project) }.disabled(!canSave)
          case .delete, .leave:
            Section {
              Text(project.name).font(.headline)
              Text(
                action.kind == .delete
                  ? "Все задачи и вложения будут удалены для всей команды. Вернуть их не получится."
                  : "Вы потеряете доступ к доске. Чтобы вернуться, понадобится новое приглашение.")
              Button(
                action.kind == .delete ? "Удалить безвозвратно" : "Подтвердить выход",
                role: .destructive
              ) {
                perform(project)
              }
            }
          }
        } else {
          Text("Проект больше недоступен.")
        }
        if busy { ProgressView("Сохраняем…") }
        if let error { Text(error).foregroundColor(.red) }
      }.disabled(busy)
        .navigationTitle(action.kind.rawValue).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(action.kind == .members ? "Готово" : "Отмена") { dismiss() }.disabled(busy)
          }
        }
    }.navigationViewStyle(.stack).interactiveDismissDisabled(busy)
  }

  private var canSave: Bool {
    guard let title = ProjectAccess.validatedName(name) else { return false }
    return title != action.project.name
  }
  private func perform(_ project: Project) {
    guard !busy, let owner = model.user?.id, action.kind != .members,
      action.kind != .rename || canSave
    else { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        let replacement: Project?
        switch action.kind {
        case .rename:
          replacement = try await model.api.renameProject(project, as: owner, to: name)
        case .delete:
          try await model.api.deleteProject(project, as: owner)
          replacement = nil
        case .leave:
          try await model.api.leaveProject(project, as: owner)
          replacement = nil
        case .members: return
        }
        guard model.user?.id == owner else { return }
        dismiss()
        await model.applyProjectChange(id: project.id, replacement: replacement, owner: owner)
      } catch {
        self.error = error.localizedDescription
        await model.loadProjects()
      }
    }
  }
}

import SwiftUI
import TaktCore

struct ProjectsView: View {
  @EnvironmentObject private var model: AppStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var creatingProject = false
  @State private var selectedProject: Project?
  @State private var profile = false
  var body: some View {
    NavigationView {
      VStack(spacing: 0) {
        if profile { ProfilePanel() } else { projectList }
        TaktTabs(projectOpen: false, selected: profile ? .profile : .home) {
          profile = $0 == .profile
        }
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
      .background(
        NavigationLink(
          isActive: Binding(get: { model.reopen != nil }, set: { if !$0 { model.reopen = nil } })
        ) {
          if let item = model.reopen { BoardView(project: item, api: model.api) }
        } label: {
          EmptyView()
        }.hidden()
      )
      .onChange(of: scenePhase) { phase in
        if phase == .active && !model.loadingProjects { Task { await refresh() } }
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
          Button {
            creatingProject = true
          } label: {
            Image(systemName: "plus").frame(width: 44, height: 44)
          }
          .buttonStyle(.borderless).accessibilityLabel("Создать проект")
        }.padding(.top, 4)
        if model.projectsUnavailable {
          VStack(alignment: .leading, spacing: 6) {
            SnapshotNotice(offline: model.offline, date: model.projectsDate)
            Text(
              model.projects.isEmpty
                ? "Проверьте соединение и попробуйте ещё раз."
                : "Показан последний загруженный список."
            )
            .font(.footnote).foregroundColor(TaktStyle.muted)
            Button("Повторить") { Task { await refresh() } }
              .buttonStyle(.bordered).disabled(model.loadingProjects)
          }.padding(.vertical, 10).padding(.trailing, 12)
        } else if model.projects.isEmpty && !model.loadingProjects && !model.loading {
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
  private func roleName(_ role: String) -> String {
    switch role {
    case "admin": "Администратор"
    case "member": "Участник"
    default: "Наблюдатель"
    }
  }
  private func refresh() async {
    await model.loadProjects()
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

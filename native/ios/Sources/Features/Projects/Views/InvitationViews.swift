import SwiftUI
import TaktCore
import UIKit

private struct ShareInvitation: UIViewControllerRepresentable {
  let link: ProjectInviteLink
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [link.url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct InvitationForm: View {
  let project: Project
  @EnvironmentObject private var model: AppStore
  @StateObject private var store = InvitationStore()
  @State private var email = ""
  @State private var copied = false
  @State private var sharing: ProjectInviteLink?
  var body: some View {
    Form {
      Section("Проект") { Text(project.name) }
      if let result = store.created {
        if result.email != nil {
          Text("Приглашение появится в приложении после входа с указанной почтой.")
        } else if let link = result.link {
          Section("Ссылка готова") {
            Text("Каждый, у кого есть ссылка, сможет вступить в проект.")
              .font(.subheadline)
            Button {
              UIPasteboard.general.setItems(
                [["public.utf8-plain-text": link.url.absoluteString]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
              copied = true
            } label: {
              Label(copied ? "Ссылка скопирована" : "Скопировать ссылку", systemImage: "doc.on.doc")
            }
            Button {
              sharing = link
            } label: {
              Label("Поделиться", systemImage: "square.and.arrow.up")
            }
          }
        }
      } else {
        Section("По почте") {
          TextField("Электронная почта", text: $email).keyboardType(.emailAddress)
            .autocapitalization(.none).disableAutocorrection(true)
          Button("Пригласить по почте") {
            Task { await store.send(project, email: email, model: model) }
          }.disabled(ProjectInvitation.validatedEmail(email) == nil)
        }
        Section("По ссылке") {
          Button("Создать ссылку") { Task { await store.send(project, email: nil, model: model) } }
        }
      }
      if store.busy { ProgressView("Создаём приглашение…") }
      if let failure = store.failure { Text(failure).foregroundColor(TaktStyle.error) }
    }
    .disabled(store.busy)
    .navigationTitle("Приглашение").navigationBarTitleDisplayMode(.inline)
    .interactiveDismissDisabled(store.busy)
    .sheet(item: $sharing) { ShareInvitation(link: $0) }
  }
}

struct InvitationPreviewView: View {
  let link: ProjectInviteLink
  @EnvironmentObject private var model: AppStore
  @StateObject private var store = InvitationStore()
  var body: some View {
    NavigationView {
      List {
        if let preview = store.preview {
          Section("Проект") {
            Text(preview.projectName ?? "Проект").font(.headline)
            if let by = preview.invitedByName { Text("Приглашает \(by)") }
            if preview.requiresEmailMatch {
              Text("Войти можно только с почтой, указанной в приглашении.").font(.subheadline)
            }
            Button(store.joinedID == nil ? "Принять приглашение" : "Обновить список") {
              Task {
                await store.join(model: model) {
                  try await model.api.accept(link, projectID: preview.projectId)
                }
              }
            }
          }
        }
        if store.busy { ProgressView("Загрузка…") }
        if let failure = store.failure {
          Text(failure).foregroundColor(TaktStyle.error)
          if store.preview == nil {
            Button("Повторить") { Task { await store.load(link, api: model.api) } }
          }
        }
      }.disabled(store.busy)
        .navigationTitle("Приглашение").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Закрыть") { model.invitation = nil }.disabled(store.busy)
          }
        }
    }
    .navigationViewStyle(.stack).interactiveDismissDisabled(store.busy)
    .task { await store.load(link, api: model.api) }
  }
}

struct IncomingInvitationsView: View {
  @EnvironmentObject private var model: AppStore
  @StateObject private var store = InvitationStore()
  var body: some View {
    List {
      if store.busy { ProgressView("Загружаем…") }
      if let failure = store.failure {
        Text(failure).foregroundColor(TaktStyle.error)
        Button("Повторить") { Task { await store.refresh(model.api) } }
      } else if store.pending.isEmpty && !store.busy {
        Text("Нет новых приглашений")
      }
      ForEach(store.pending) { item in
        Section {
          Text(item.projectName ?? "Проект").font(.headline)
          if let by = item.invitedByName { Text("Приглашает \(by)") }
          Button(store.joinedID == item.projectId ? "Обновить список" : "Принять приглашение") {
            Task { await store.join(model: model) { try await model.api.accept(item) } }
          }.disabled(store.joinedID != nil && store.joinedID != item.projectId)
          Button("Отклонить", role: .destructive) {
            Task { await store.decline(item, api: model.api) }
          }.disabled(store.joinedID != nil)
        }
      }
    }
    .disabled(store.busy)
    .navigationTitle("Приглашения").navigationBarTitleDisplayMode(.inline)
    .refreshable { await store.refresh(model.api) }
    .task { await store.refresh(model.api) }
  }
}

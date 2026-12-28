import SwiftUI
import TaktCore

@main struct TaktNativeApp: App {
  @StateObject private var model = AppStore()
  var body: some Scene {
    WindowGroup { RootView().environmentObject(model).task { await model.restore() } }
  }
}

struct RootView: View {
  @EnvironmentObject private var model: AppStore
  var body: some View {
    Group {
      if model.restoring {
        ProgressView("Загружаем Takt…").frame(maxWidth: .infinity, maxHeight: .infinity).background(
          TaktStyle.canvas)
      } else if model.restoreUnavailable {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            BrandLogo(height: 28).padding(.bottom, 12)
            Text("Не удалось восстановить вход").font(.title3.weight(.semibold))
            Text(
              "Проверьте соединение и повторите попытку. Данные для входа сохранены на устройстве."
            )
            .font(.subheadline).foregroundColor(TaktStyle.muted)
            TaktAction(title: "Повторить", busy: model.loading) {
              Task { await model.restore() }
            }
            Button("Войти в другой аккаунт") { model.restoreUnavailable = false }
              .font(.subheadline).frame(minHeight: 44)
          }.frame(maxWidth: 450, alignment: .leading).padding(20)
        }.frame(maxWidth: .infinity).foregroundColor(TaktStyle.ink)
          .background(TaktStyle.canvas.ignoresSafeArea())
      } else if model.user == nil {
        LoginView().task { await model.refreshLoginMethods() }
      } else {
        ProjectsView().id(model.projectNavigation)
      }
    }
    .onOpenURL { model.handleInvitation($0) }
    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
      if let url = activity.webpageURL { model.handleInvitation(url) }
    }
    .sheet(
      item: Binding(
        get: {
          model.user != nil && !model.restoring ? model.invitation : nil
        },
        set: { value in
          if model.user != nil { model.invitation = value }
        })
    ) { link in
      InvitationPreviewView(link: link).id(link.id)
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

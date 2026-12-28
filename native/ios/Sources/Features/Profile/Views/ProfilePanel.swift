import SwiftUI
import TaktCore
import UIKit

struct ProfilePanel: View {
  @EnvironmentObject private var model: AppStore
  var body: some View {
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
          Label("Выйти из аккаунта", systemImage: "rectangle.portrait.and.arrow.right").frame(
            minHeight: 44)
        }
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

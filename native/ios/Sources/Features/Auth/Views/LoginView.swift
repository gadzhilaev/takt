import SwiftUI
import TaktCore

struct LoginView: View {
  @EnvironmentObject private var model: AppStore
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

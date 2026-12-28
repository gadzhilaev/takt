import SwiftUI
import TaktCore

struct EmailView: View {
  let action: EmailAction
  let didReset: (String) -> Void
  @EnvironmentObject private var model: AppStore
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
        await model.loadProjects()
      case .reset:
        try await model.api.confirmReset(email: recipient, code: code, password: password)
        didReset(recipient)
        dismiss()
      }
    } catch { self.error = error.localizedDescription }
  }
}

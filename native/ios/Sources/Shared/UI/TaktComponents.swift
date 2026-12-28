import SwiftUI
import TaktCore
import UIKit

struct BrandLogo: View {
  var height: CGFloat = 40
  var body: some View {
    TaktStyle.image("TaktLogo").resizable().scaledToFit()
      .frame(width: height * 425 / 160, height: height).accessibilityLabel("Takt")
  }
}

struct AuthPage<Content: View, Footer: View>: View {
  @Environment(\.colorScheme) private var scheme
  let title: String
  let explanation: String
  @ViewBuilder let content: (Bool) -> Content
  @ViewBuilder let footer: () -> Footer
  var body: some View {
    GeometryReader { frame in
      let compact = frame.size.height < 670
      let edge: CGFloat = compact ? 12 : 20
      ScrollView {
        VStack(spacing: compact ? 8 : 18) {
          BrandLogo(height: compact ? 32 : 40).padding(.bottom, compact ? 0 : 6)
          VStack(spacing: 0) {
            Text(title).font(.title2.weight(.semibold)).foregroundColor(TaktStyle.ink)
              .accessibilityAddTraits(.isHeader)
            if !explanation.isEmpty {
              Text(explanation).font(.subheadline).foregroundColor(TaktStyle.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            }
            VStack(spacing: 0) { content(compact) }.padding(.top, compact ? 12 : 24)
          }
          .padding(.top, compact ? 14 : 26).padding(.bottom, compact ? 14 : 22)
          .padding(.horizontal, compact ? 14 : 22)
          .frame(maxWidth: .infinity)
          .background(TaktStyle.panel, in: RoundedRectangle(cornerRadius: 16))
          .overlay(RoundedRectangle(cornerRadius: 16).stroke(TaktStyle.ink.opacity(0.08)))
          footer()
        }.frame(maxWidth: 420)
          .frame(maxWidth: .infinity, minHeight: max(0, frame.size.height - 2 * edge))
          .padding(.horizontal, frame.size.width < 350 ? 14 : 20)
          .padding(.vertical, edge)
      }.scrollDismissesKeyboardIfAvailable()
    }.background(
      LinearGradient(
        colors: (scheme == .dark ? ["12151A", "171C22"] : ["E9F1F3", "F4F7F8", "E9EDF2"])
          .map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom
      ).ignoresSafeArea()
    )
  }
}

struct AccountField<Content: View>: View {
  let icon: String
  @ViewBuilder let content: () -> Content
  @Environment(\.isEnabled) private var enabled
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: icon).font(.system(size: 17)).frame(width: 22).accessibilityHidden(true)
      content()
    }.font(.subheadline).foregroundColor(TaktStyle.ink)
      .padding(.leading, 12).padding(.trailing, 6)
      .frame(maxWidth: .infinity, minHeight: 48)
      .background(TaktStyle.surface, in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).stroke(TaktStyle.line).allowsHitTesting(false))
      .opacity(enabled ? 1 : 0.65)
  }
}

struct PasswordEntry: View {
  let label: String
  @Binding var text: String
  var newPassword = false
  var focusRequest = 0
  @State private var visible = false
  @FocusState private var active: Bool
  var body: some View {
    AccountField(icon: "lock") {
      Group {
        if visible {
          TextField(label, text: $text, prompt: Text(label).foregroundColor(TaktStyle.muted))
            .textInputAutocapitalization(.never).disableAutocorrection(
              true)
        } else {
          SecureField(label, text: $text, prompt: Text(label).foregroundColor(TaktStyle.muted))
        }
      }.focused($active).onChange(of: focusRequest) { _ in active = true }.textContentType(
        newPassword ? .newPassword : .password
      )
      .accessibilityLabel(label)
      Button {
        let focused = active
        visible.toggle()
        if focused { Task { @MainActor in active = true } }
      } label: {
        Image(systemName: visible ? "eye.slash" : "eye").frame(width: 44, height: 44)
      }.buttonStyle(.plain).accessibilityLabel(visible ? "Скрыть пароль" : "Показать пароль")
    }
  }
}

struct TaktAction: View {
  let title: String
  let busy: Bool
  var enabled = true
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Group {
        if busy {
          ProgressView().tint(.white)
        } else {
          Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
        }
      }.padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44)
        .foregroundColor(.white)
        .background(TaktStyle.primary, in: RoundedRectangle(cornerRadius: 8))
    }.buttonStyle(.plain).disabled(busy || !enabled).opacity(enabled ? 1 : 0.65)
  }
}

struct SnapshotNotice: View {
  let offline: Bool
  let date: Date?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: offline ? "wifi.slash" : "arrow.clockwise.circle")
        .accessibilityHidden(true)
      if let date {
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        Text((offline ? "Нет сети" : "Не удалось обновить") + " · Данные от " + time)
      } else {
        Text(offline ? "Нет сети" : "Не удалось обновить данные")
      }
    }
    .font(.footnote).foregroundColor(TaktStyle.muted)
    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    .accessibilityElement(children: .combine)
  }
}

import SwiftUI
import UIKit

private final class BrandBundle: NSObject {}

enum TaktStyle {
  // Mobile colors follow mobile/lib/core/theme.dart and kanban_colors.dart.
  static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      uiColor: UIColor { traits in
        let code = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat((code >> 16) & 255) / 255,
          green: CGFloat((code >> 8) & 255) / 255,
          blue: CGFloat(code & 255) / 255, alpha: 1)
      })
  }
  static let ink = adaptive(0x202938, 0xE7EBEF)
  static let muted = adaptive(0x667485, 0xAEB8C3)
  static let teal = adaptive(0x315F72, 0x6A9AAB)
  static let primary = Color(hex: "315F72")
  static let canvas = adaptive(0xE9EDF2, 0x22272E)
  static let surface = adaptive(0xFFFFFF, 0x353D47)
  static let panel = adaptive(0xFFFFFF, 0x1A1E24)
  static let line = adaptive(0xDCE2E7, 0x46505B)
  static let strongLine = adaptive(0xC5CED6, 0x556170)
  static let soft = adaptive(0xF1F3F5, 0x2D343D)
  static let error = adaptive(0xB42318, 0xFFA599)
  static func image(_ name: String) -> Image {
    Image(name, bundle: Bundle(for: BrandBundle.self))
  }
}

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

enum TaktSection: String, CaseIterable {
  case home = "Главная"
  case board = "Доска"
  case mine = "Мои задачи"
  case digest = "Сводка"
  case profile = "Профиль"

  var icon: String {
    switch self {
    case .home: "NavHome"
    case .board: "NavBoard"
    case .mine: "NavMine"
    case .digest: "NavDigest"
    case .profile: "NavProfile"
    }
  }
}

struct TaktTabs: View {
  let projectOpen: Bool
  let selected: TaktSection
  let change: (TaktSection) -> Void
  @Environment(\.sizeCategory) private var size
  var body: some View {
    let sections: [TaktSection] = projectOpen ? TaktSection.allCases : [.home, .profile]
    let large = size >= .extraExtraLarge
    VStack(spacing: 0) {
      Divider()
      HStack(spacing: 0) {
        ForEach(sections, id: \.self) { item in
          Button {
            change(item)
          } label: {
            VStack(spacing: 4) {
              TaktStyle.image(item.icon).resizable().renderingMode(.template).scaledToFit()
                .frame(width: 22, height: 22).accessibilityHidden(true)
              Text(item.rawValue)
                .font(.caption2.weight(item == selected ? .bold : .medium))
                .multilineTextAlignment(.center).lineLimit(large && item == .mine ? 2 : 1)
                .minimumScaleFactor(0.72)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(minHeight: large && projectOpen ? 34 : 0, alignment: .top)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: large ? 72 : 56)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundColor(item == selected ? TaktStyle.teal : TaktStyle.muted)
          .accessibilityLabel(item.rawValue)
          .accessibilityAddTraits(item == selected ? .isSelected : [])
        }
      }
    }.background(TaktStyle.panel.ignoresSafeArea(edges: .bottom))
  }
}

struct ProfilePanel: View {
  @EnvironmentObject private var model: AppModel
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

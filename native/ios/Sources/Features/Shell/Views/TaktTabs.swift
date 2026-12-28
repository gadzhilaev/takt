import SwiftUI
import TaktCore
import UIKit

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

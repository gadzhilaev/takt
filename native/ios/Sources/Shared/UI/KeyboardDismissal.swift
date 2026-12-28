import SwiftUI
import TaktCore

extension View {
  @ViewBuilder func scrollDismissesKeyboardIfAvailable() -> some View {
    if #available(iOS 16.0, *) { self.scrollDismissesKeyboard(.interactively) } else { self }
  }
}

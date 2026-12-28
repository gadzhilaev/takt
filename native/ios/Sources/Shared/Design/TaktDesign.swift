import SwiftUI
import TaktCore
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
